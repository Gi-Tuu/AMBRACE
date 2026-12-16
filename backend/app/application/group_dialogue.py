"""群聊一轮内的公开发言与复读判定。只读本群普通消息，无全局缓存或额外模型。"""
import re
import unicodedata

from sqlalchemy import select

from app.models.chat import ChatGroupMessage

# 判重比展示多看几轮。不能把整个窗口重新放进每个角色的提示。
_HISTORY_LIMIT = 16
_MIN_ECHO = 8  # 短应答允许多人附和
_CLAUSE_BREAK = re.compile(r"[，,](?!\d)")
_REPEAT_REQUEST = re.compile(
    r"复述|重[复複](?:一[遍次下]|刚才|剛才)|跟[着著]?我[念读讀说說]|再[说說讲講念读讀发發]一[遍次下]|"
    r"按原[话話文样樣]|原[话話文样樣][说說发發]|照[着著]?[念读讀抄]|[都只]回[复覆答]?[\s「“‘\"'：:]|"
    r"\b(?:repeat (?:after me|that|it)|say (?:that |it )?again|verbatim)\b", re.I,
)
_NO_REPEAT = re.compile(
    r"(?:别|別|不要|不用|不许|请勿|禁止|无需|拒绝|避免).{0,6}(?:重复|重複|复述|再[说說讲講念读讀发發]|照抄)|"
    r"\b(?:do not|don['’]t|never) (?:repeat|say)\b", re.I,
)
# 只忽略包装词，不按整体相似度删除内容。时间、数字、否定、地点和疑问都可能是新信息。
_PRELUDE = re.compile(r"^(?:嗯|哈哈|对呀|对啊|是啊|没错|我也?[觉覺]得)+")
_SENTENCE_BREAK = re.compile(r"(?<=[。！？!?；;\n])(?=[^。！？!?；;\n])|(?<=\.)(?=\s)")
_QUOTED = re.compile(r'[“”「」『』"]')
_DATE_PREFIX = re.compile(r"^\[\d{4}-\d\d-\d\d\] ")


def _key(text: str) -> str:
    """比较键只用来匹配，实际发送始终截取原文。"""
    text = unicodedata.normalize("NFKC", text).casefold()
    # 保留词间空格、数字间分隔符及有含义的符号，如 1.5、-3、C++。
    text = re.sub(r"(?<!\d)[.,:]|[.,:](?!\d)|[!。、;…~‘’“”「」『』]", "", text)
    text = " ".join(text.split())
    text = re.sub(r"(?<=[\u3400-\u9fff]) | (?=[\u3400-\u9fff])", "", text)
    core = _PRELUDE.sub("", text).rstrip("啊呀啦哦呢吧嘛哇～")
    return core if len(core) >= 6 else text


def _parts(text: str) -> list[str]:
    # 不在引号或引用块内剪句。完整句以外的片段留给角色自己表达。
    if _QUOTED.search(text) or text.startswith(">"):
        return [text]
    return _SENTENCE_BREAK.split(text)


class GroupTurn:
    """每次生成独立创建。只有通过检查的台词可以成为后续角色的接话依据。"""

    def __init__(self, recent, user_message: str = ""):
        self.recent = recent  # 新到旧
        self.replies: list[dict] = []
        self.spoken: set[int] = set()
        self._allow_repeat = bool(_REPEAT_REQUEST.search(user_message) and not _NO_REPEAT.search(user_message))
        self._keys: set[str] = set()
        for row in recent:
            if row.sender_type == "ai":
                self._remember(row.content)
        if user_message:
            key = _key(user_message)
            if len(key) >= 12:
                self._keys.add(key)

    def _remember(self, text: str) -> None:
        for part in [text, *_parts(text)]:
            key = _key(part)
            if len(key) >= _MIN_ECHO:
                self._keys.add(key)

    @property
    def guidance(self) -> str:
        if self._allow_repeat:
            return "用户要求复述时按原意回答。"
        return ("已经说过的事不用重讲，也不要换个语气词再说一遍。"
                "有新信息就直接补充，有不同想法就说自己的看法，没必要人人表态。")

    def _trim_intro(self, part: str) -> str:
        """上一整句变成本句的引子时，只去掉足够长、确实重复的开头。"""
        if _QUOTED.search(part) or part.startswith(">"):
            return part
        for split in _CLAUSE_BREAK.finditer(part):
            if split.start() < 12:
                continue
            intro = _key(part[:split.start()])
            if len(intro) >= 12 and intro in self._keys:
                tail = part[split.end():].lstrip()
                # 不把反问、否定或仅剩语气词的短尾巴切成孤句。
                if ("?" not in tail and "？" not in tail and len(_key(tail)) >= 6
                        and not tail.startswith(("不是", "不对", "才怪", "并不"))):
                    return tail
        return part

    def accept(self, cid: int, text: str) -> bool:
        if cid in self.spoken or not text.strip():
            return False
        text = text.strip()
        if not self._allow_repeat:
            if _key(text) in self._keys:
                return False
            kept = []
            seen = set()
            for part in _parts(text):
                part = self._trim_intro(part)
                key = _key(part)
                if key in self._keys or key in seen:
                    continue
                if len(key) >= _MIN_ECHO:
                    seen.add(key)
                kept.append(part)
            text = "".join(kept).strip()
            if not text or _key(text) in self._keys:
                return False
        self.spoken.add(cid)
        self.replies.append({"character_id": cid, "content": text})
        self._remember(text)
        return True

    def history(self, char_map: dict, user_name: str, *, count=6, width=80) -> str:
        lines = []
        seen = set()
        for row in self.recent[:count]:
            if row.sender_type == "user":
                who = user_name
            else:
                char = char_map.get(row.character_id)
                who = char.name if char else f"角色{row.character_id}"
                key = _key(row.content)
                identity = (row.character_id, key)
                if identity in seen:
                    continue
                if len(key) >= _MIN_ECHO:
                    seen.add(identity)
            lines.append(f"[{who}] {row.content[:width]}")
        return "\n".join(reversed(lines)) or "（群聊刚开始）"

    def distinct_facts(self, facts: list[str], char_map: dict) -> list[str]:
        """仅跳过近期已经逐字呈现的群记忆。压缩摘要、旧事实及不同发言人均保留。"""
        visible = set()
        for row in self.recent[:6]:
            char = char_map.get(row.character_id)
            who = "用户" if row.sender_type == "user" else (char.name if char else "角色")
            visible.add(f"{who}：{row.content[:80]}")
        result = []
        for fact in facts:
            parts = _DATE_PREFIX.sub("", fact).split("；")
            if not all(part in visible for part in parts):
                result.append(fact)
        return result


async def load_group_turn(db, group_id: int, *, user_message="", before_id=None) -> GroupTurn:
    query = select(ChatGroupMessage).where(
        ChatGroupMessage.group_id == group_id,
        ChatGroupMessage.msg_type == "normal",
    )
    if before_id is not None:
        query = query.where(ChatGroupMessage.id < before_id)
    rows = (await db.execute(
        query.order_by(ChatGroupMessage.id.desc()).limit(_HISTORY_LIMIT)
    )).scalars().all()
    return GroupTurn(rows, user_message)
