"""LLM 回复解析器：提取记忆、自述更新、状态更新，拆分长回复"""
import re
from app.utils.logger import get_logger

_logger = get_logger("agent.response_parser")

# ── 个人信息提取正则 ──
_INFO_PATTERNS = [
    (r"(?:我叫|我是|名字叫|呼唤我|喊我|可以叫我)\s*(\S{1,8})", "user_info", "用户的名字"),
    (r"(?:我今年|年龄|岁数|我\s*\d{1,3}\s*岁)", "user_info", "用户的年龄"),
    (r"(?:我(?:喜欢|爱吃|爱喝|最爱|超爱|特别喜欢|好喜欢|比较喜欢)\s*(\S+?)(?:呢|啊|呀|哈|的|$))", "preference", "用户的喜好"),
    (r"(?:我(?:讨厌|不喜欢|受不了|害怕|反感|吃不了|不能吃)\s*(\S+?)(?:呢|啊|呀|哈|的|$))", "preference", "用户的厌恶"),
    (r"(?:我住在|我家在|我来自|我是.*?人|我的家在)\s*(\S+?)(?:的|呢|啊|$)", "user_info", "用户所在地"),
    (r"(?:我在|我从事|我的工作|我是.*?(?:学生|老师|工程师|设计师|程序员|医生|护士|律师|经理|销售|运营|产品))", "user_info", "用户的职业"),
    (r"(?:我想要|我想去|我想吃|我想买|打算去|准备去)\s*(\S+)(?:呢|啊|哈|的|$)", "preference", "用户的愿望"),
    (r"(?:好喜欢|好爱|爱上|喜欢上)\s*(\S{1,6})", "user_info", "用户的情感"),
    (r"(?:我今天|昨天|前天|刚才|刚刚)\s*(\S+)", "event", "用户的活动"),
    (r"(?:我叫|我是|名字叫|呼唤我|记得我叫|记得我)\s*(\S{1,8})\s*(?:啊|呢|吗|哈|的|$)", "user_info", "用户的名字"),
]

_EMOTIONAL_KEYWORDS = [
    "生气", "伤心", "难过", "愤怒", "委屈", "哭", "气", "讨厌",
    "恨你", "混蛋", "滚开", "不想理你", "分手", "绝交",
    "开心", "幸福", "感动", "爱", "喜欢", "想你",
]


def extract_info_from_message(text: str) -> list[dict]:
    """从消息中用正则提取个人信息（2026-09-17 批次二任务1：title 证据锚点 + 元对话守卫）。

    - title 证据锚点：「用户的名字」要求捕获 token 像人名、「用户的职业」要求含职业语义词；
      不满足 → 泛化 title（「一段对话」）并把类型降为 event（classify_tense 恒判 episodic，
      不进恒久画像）。生产实证：id=9814「我是个失败的爱人」被 `我是` 正则抓成「用户的名字」。
    - 元对话/情绪宣泄守卫：整条消息命中元对话词且无真实事实锚点（人名/职业/位置/稳定偏好）
      → 全部候选降级为 event + 泛化 title（讨论 AI/记忆机制/报错/气话不是用户事实）。
    纯规则、零额外调用；守卫自身异常 fail-open（退回旧行为，不阻塞提取）。
    """
    try:
        from app.memory.meta_guard import GENERIC_TITLE, apply_title_anchor, is_meta_without_anchor
        _meta = is_meta_without_anchor(text)
    except Exception:
        GENERIC_TITLE, apply_title_anchor, _meta = "一段对话", None, False
    memories = []
    for pattern, mem_type, title_prefix in _INFO_PATTERNS:
        if not re.search(pattern, text):
            continue
        title = title_prefix
        title_ok = True
        if apply_title_anchor is not None:
            title, title_ok = apply_title_anchor(title_prefix, text)
        if _meta or not title_ok:
            memories.append({
                "type": "event",
                "title": GENERIC_TITLE,
                "content": text[:100],
                "importance": 2,
            })
            continue
        memories.append({
            "type": mem_type,
            "title": title,
            "content": text[:100],
            "importance": 2,
        })
    return memories


# 独立表情行：emoji 开头 + 空格 + 短名称（AI 适机发表的"表情包"消息）
_EMOJI_LINE_RE = re.compile(
    r"^[\U0001F000-\U0001FAFF\U0001F300-\U0001F5FF\u2600-\u27BF\u2B00-\u2BFF\uFE0F\u2764]+\s*\S{1,10}$"
)


def _is_emoji_line(line: str) -> bool:
    """识别独立表情行（如 '😹 猫猫笑哭'），用于把 AI 的表情拆成单独消息块"""
    return bool(line.strip()) and bool(_EMOJI_LINE_RE.match(line.strip()))


# 非对话文本（动作/神态括号块）识别：全角/半角、成对、无嵌套、<=80 字（2026-08-11 由 40 调高）
_STAGE_BLOCK_RE = re.compile(r"([（(][^（）()]{1,80}[）)])")


def _split_by_stage_blocks(text: str) -> list[str]:
    """非对话文本（括号块）作为气泡分开点（2026-08-08 用户建议）：
    - 前导括号（该段开头）→ 归属本气泡开头（前端显示上方小字 + ↓）；
    - 其余括号 → 拼到前一段末尾并结束该段（前端显示下方小字 + ↑），其后文本进入新气泡；
    - 连续多个括号合并到同一段末尾；无括号文本原样返回。"""
    if not text or not re.search(r"[（(]", text):
        return [text] if text.strip() else []
    parts = _STAGE_BLOCK_RE.split(text)
    chunks: list[str] = []
    cur = ""
    depth = 0
    for part in parts:
        if not part:
            continue
        if _STAGE_BLOCK_RE.fullmatch(part.strip()):
            if depth > 0:
                # 2026-09-15：前面还有未闭合开括号 → 这里的「闭合」只是外层括号的收尾，
                # 不能当气泡分开点，否则一个括号段会被切成两个气泡
                cur += part
                depth = _bracket_depth(depth, part)
                continue
            if cur.strip():
                cur += part  # 括号归属前一段末尾 → 该气泡结束
                chunks.append(cur)
                cur = ""
            else:
                cur = part  # 前导括号：留在本气泡开头（上方小字）
            depth = _bracket_depth(depth, part)
        else:
            cur += part
            depth = _bracket_depth(depth, part)
    if cur.strip():
        chunks.append(cur)
    return [c.strip() for c in chunks if c.strip()]


# ── 增量流式语义切块（SSE 真流式链路）─────────────────────────────
# 开/闭括号配对：用于判断「未闭合括号」并保持块边界单调（不闪退、不把块切进标记/神态块中间）。
_OPEN_MAP = {"【": "】", "[": "]", "（": "）", "(": ")"}
_CLOSE_CHARS = tuple(_OPEN_MAP.values())


def _bracket_depth(depth: int, text: str) -> int:
    """在已有深度 depth（≥0，来自前文）上累计 text 的括号开合，返回新深度（下限 0）。

    >0 表示仍有未闭合开括号：切分时必须把该段并入下一块，不得在括号中间落刀
    （2026-09-15 真机缺陷：角色 sam 的「（推理…」与「）正文」被切成两个气泡，
    逐块的 extract_leading_bracket_reasoning 两端都不匹配 → 推理原文连括号上屏）。
    """
    for ch in text:
        if ch in _OPEN_MAP:
            depth += 1
        elif ch in _CLOSE_CHARS and depth > 0:
            depth -= 1
    return depth

# 展示层需剥离的正文标记（与 parse_response / actions 同源；仅剥离「已闭合」标记）
_DISPLAY_STRIP_PATTERNS = [
    re.compile(r"[\[【]\s*(?:策略|记忆|自述更新|自述删除|状态更新)\s*[：:][^\]】]*[\]】]"),
    # 推理标记（2026-09-12 容错）：冒号可选（模型实测会写【推理】（…）】无冒号形态），
    # 字面「推理」限定避免误伤普通方括号文本。
    re.compile(r"[\[【]\s*推理\s*[：:]?[^\]】]*[\]】]", re.IGNORECASE),
    # 自造标记族（2026-09-18）：模型会给自己加「定时备注」，如现场那条
    # 「（搁下围裙…）先把饭吃了。[cron: 今晚与轩一起洗澡]」——cron 不在任何内核标记约定里，
    # 属模型自造；只按字面关键字剥离，**不放开通用方括号**（避免误伤 [笑] 这类正文）。
    re.compile(r"[\[【]\s*cron\s*[：:]?[^\]】]*[\]】]", re.IGNORECASE),
]

# 展示层需剥离的「尾部未闭合结构化标记」兜底正则（M2-S5）。收敛到一处常量，
# 供 parse_response 与微信出口净文（wechat_text）共用，避免两处漂移。
# 只匹配「紧跟 [ 或 【 的已知标记关键字」，未闭合到行尾即剥离；普通文本括号/方括号不受影响。
UNCLOSED_MARKER_TAIL_RE = re.compile(
    r"[\[【]\s*(?:记忆|自述更新|自述删除|自述|状态更新|策略|推理|timer|SEARCH|CAL_DONE|MEMO_DONE|CAL_NOTE|MEMO|MOMENT|/MOMENT|cron)[^\]】]*$",
    re.IGNORECASE,
)


def _emit_marker_stripped(sample: str, where: str) -> None:
    """剥离「模型自造 / 未登记标记」时记一条轻量埋点（失败静默，不影响主链路）。

    用途（2026-09-18 新增）：量化此类穿帮的出现频率——现场是 sam 正文尾部出现
    `[cron: 今晚与轩一起洗澡]`；走既有 memory obs 通道（受 `memory_trace_debug` 控制，默认开）。
    """
    try:
        from app.memory.observability import obs_event

        obs_event(None, "marker_stripped", {"where": where, "sample": (sample or "")[:40]})
    except Exception:
        pass


def strip_unclosed_markers(text: str) -> str:
    """剥离尾部未闭合的已知结构化标记（截断/漏网产物）；普通文本括号/方括号不受影响。

    与 parse_response 的 M2-S5 兜底逻辑完全一致（同一正则、同一 ``[:m.start()].rstrip()`` 语义），
    供微信出口净文（wechat_text）等对外渠道复用，防止标记泄漏。
    """
    if not text:
        return text
    m = UNCLOSED_MARKER_TAIL_RE.search(text)
    if m:
        _emit_marker_stripped(text[m.start():], "unclosed_tail")
        return text[: m.start()].rstrip()
    return text


# §4.6（2026-09-09）：流结束时对「最后一个未闭合开括号→结尾」的回收扫描——
# 该段在 feed 期间被 _find_hold_index 一直 hold（不进展示也不进 clean）。若它**不是**已知
# 动作/结构化标记的前缀，说明只是普通文本括号未闭合（如截断的「（笑着摆手」），
# 则丢弃悬空开括号本身、保留其后正文；命中已知标记前缀则维持原策略整段丢弃
# （标记段不入展示，由 marker_truncated 埋点 + 通道 B 补提兜底）。
_UNCLOSED_TAIL_MARKER_RE = re.compile(
    r"^[\[【]\s*(?:记忆|自述更新|自述删除|自述|状态更新|策略|推理|timer|计时器|cron"
    r"|SEARCH|RECALL|GEN_IMAGE|IMG_TEXT|CAL_DONE|MEMO_DONE|CAL_NOTE|MEMO|MOMENT|/MOMENT|mcp\.)",
    re.IGNORECASE,
)


def _find_hold_index(raw: str) -> int:
    """返回最后一个未闭合开括号的位置（从该位置起需要 hold，保证展示文本单调）。

    把 `【` `[` `（` `(` 视为可能开始标记/神态块的开括号，若尾部留有未闭合开括号，
    则该开括号及其后文本暂不进入展示层（等待闭合），避免块被切进括号中间。
    """
    stack: list[tuple[int, str]] = []
    for i, ch in enumerate(raw):
        if ch in _OPEN_MAP:
            stack.append((i, ch))
        elif ch in ("】", "]", "）", ")"):
            if stack and _OPEN_MAP[stack[-1][1]] == ch:
                stack.pop()
    if stack:
        return stack[-1][0]
    return len(raw)


def strip_stream_display(text: str) -> str:
    """剥离展示层不需要的正文标记（推理/记忆/自述/状态/策略 + 工具动作标记）。

    仅作用于「已闭合」标记（未闭合部分由 _find_hold_index 提前 hold），返回干净展示文本。
    P1-4（2026-09-16）：最后再过一道生图残片清洗（无闭合/变体 [GEN_IMAGE]/[IMG_TEXT]
    及其同行 prompt），保证生图 prompt 绝不进可见正文。
    """
    if not text:
        return text
    out = text
    for pat in _DISPLAY_STRIP_PATTERNS:
        _hit = pat.search(out)
        # 只为「自造标记（cron）」记埋点：推理/记忆等常规标记每轮都在剥，埋点会被刷爆。
        if _hit and "cron" in _hit.group(0).lower():
            _emit_marker_stripped(_hit.group(0), "display_closed")
        out = pat.sub("", out)
    # 工具动作标记（SEARCH/GEN_IMAGE/IMG_TEXT/CAL_NOTE/MEMO/timer）统一剥离
    try:
        from app.agent.actions import strip_actions
        out = strip_actions(out)
        from app.agent.actions import strip_image_residue
        out = strip_image_residue(out)
    except Exception:
        pass
    return out


class IncrementalResponseChunker:
    """增量语义切块器：边流式接收 LLM 增量，边按句子/情绪边界切出「完整块」。

    行为与 split_response 尽量对齐（句末标点 + 3 句/80 字成块；情绪态整段不拆），
    同时保证：
    - 块边界单调（不闪退）：未闭合的 `【`/`[`/`（`/`(` 及其后文本暂不入块；
    - 生成结束调用 flush() 冲刷最后一块；
    - 块文本为「剥离展示标记后」的干净正文（与落库正文一致）。
    """

    def __init__(self, emotional_state: str = "", max_sentences: int = 3, max_len: int = 80):
        self._raw = ""
        self._scan_pos = 0
        self._brackets: list[tuple[int, str]] = []
        self._has_markers = False
        self._clean = ""
        self._block = ""
        self.disp_delta = ""  # 本次 feed 产生的增量展示文本（供上游 typewriter 推送）
        self._emotional = emotional_state in ("angry", "sad", "upset")
        self._max_s = int(max_sentences or 3)
        self._max_len = int(max_len or 80)

    @property
    def clean_text(self) -> str:
        """当前累计的干净展示文本（所有标记已剥离，供生成结束落库）。"""
        return self._clean

    def feed(self, delta: str) -> list[str]:
        """喂入增量文本，返回本轮切出的完整块（可能为空）；增量展示文本存 disp_delta。"""
        self.disp_delta = ""
        if not delta:
            return []
        self._raw += delta
        self.disp_delta = self._recompute_clean()
        if not self.disp_delta:
            return []
        if self._emotional:
            self._block += self.disp_delta
            return []
        self._block += self.disp_delta
        return self._emit_blocks()

    def _advance_hold(self) -> int:
        """Scan only newly received characters; retain the original last-open-bracket rule."""
        for index in range(self._scan_pos, len(self._raw)):
            ch = self._raw[index]
            if ch in _OPEN_MAP:
                self._brackets.append((index, ch))
                if ch in "[【":
                    self._has_markers = True
            elif ch in _CLOSE_CHARS and self._brackets and _OPEN_MAP[self._brackets[-1][1]] == ch:
                self._brackets.pop()
        self._scan_pos = len(self._raw)
        return self._brackets[-1][0] if self._brackets else self._scan_pos

    def _recompute_clean(self) -> str:
        """按未闭合括号定位 hold 点，剥离已闭合标记，返回本次新增的干净展示文本。"""
        hold = self._advance_hold()
        if self._has_markers:
            # Complex markers keep the shared cleaner and its exact replacement order.
            clean = strip_stream_display(self._raw[:hold])
            extends_previous = clean.startswith(self._clean)
        else:
            # Without a square opener none of the shared marker patterns can match.
            # Cleaning only trims the suffix, so both old and new clean text are raw prefixes.
            clean = self._raw[:hold].rstrip()
            extends_previous = len(clean) >= len(self._clean)
        if not extends_previous:
            # 防御：理论上不会发生（committed 前缀只增长），发生则丢弃本次增量，保证单调
            self._clean = clean
            return ""
        new = clean[len(self._clean):]
        self._clean = clean
        return new

    def _emit_blocks(self) -> list[str]:
        """把积累块按句子边界切出完整块（3 句/80 字规则），剩余留在 _block。"""
        if not self._block:
            return []
        blocks, rem = self._split_sentences(self._block)
        self._block = rem
        return blocks

    def _split_sentences(self, buf: str) -> tuple[list[str], str]:
        sents = re.split("(?<=[。！？!?；;…])", buf)
        incomplete = sents[-1] if sents else ""
        complete = sents[:-1]
        out: list[str] = []
        acc = ""
        acc_len = 0
        cnt = 0
        depth = 0
        for s in complete:
            s = s.strip()
            if not s:
                continue
            acc += s
            acc_len += len(s)
            cnt += 1
            depth = _bracket_depth(depth, s)
            # 2026-09-15：未闭合括号不落刀（并入下一块），否则括号段被切成两个气泡
            if depth <= 0 and (cnt >= self._max_s or acc_len > self._max_len):
                out.append(acc)
                acc = ""
                acc_len = 0
                cnt = 0
        rem = (acc + incomplete).strip() if acc else incomplete.strip()
        return out, rem

    def flush(self) -> list[str]:
        """流结束：冲刷最后一块（含残余缓冲）。

        §4.6：冲刷前先对「最后一个未闭合开括号→结尾」做一次回收扫描，把悬空括号之后的
        正文捞回来（原实现该段随 hold 一起被丢弃，只有括号本身是垃圾）。
        """
        if self._emotional:
            text = self._clean.strip()
            self._reset()
            return [text] if text else []
        recovered = self._recover_dangling_tail()
        if recovered:
            self._clean += recovered
            self._block += recovered
        # 处理可能残余的完整块 + 强制冲刷不足一块的剩余
        blocks, rem = self._split_sentences(self._block)
        out = list(blocks)
        if rem:
            out.append(rem)
        self._reset()
        return [b for b in out if b.strip()]

    def _recover_dangling_tail(self) -> str:
        """回收「最后一个未闭合开括号→结尾」的正文（§4.6）。

        feed 期间该段被 hold 住不进展示；流结束时若它不是已知动作/结构化标记的前缀，
        只丢弃悬空的开括号本身、保留其后正文（否则维持原策略整段丢弃）。
        返回空串表示无需回收（无悬空括号，或该段是标记前缀）。
        """
        hold = self._advance_hold()
        if hold >= len(self._raw):
            return ""
        tail = self._raw[hold:]
        if _UNCLOSED_TAIL_MARKER_RE.match(tail):
            return ""
        body = strip_unclosed_markers(tail[1:])  # 丢悬空开括号本身
        return strip_stream_display(body)

    def _reset(self) -> None:
        self._raw = ""
        self._scan_pos = 0
        self._brackets: list[tuple[int, str]] = []
        self._has_markers = False
        self._clean = ""
        self._block = ""
        self.disp_delta = ""


def _strip_leading_bracket_reasoning(text: str) -> str:
    """先剥后切（2026-09-15）：切分前对整段剥离开头的中文括号内心活动 + 尾部未闭合标记残片。

    与落库清洗 _sanitize_persist_text 同源（extract_leading_bracket_reasoning +
    strip_unclosed_markers），只是不剥动作标记（切分不该吞掉动作内容）。
    剥离后为空 = 整段都是推理（无可见正文）→ 原样返回，交给下游 degraded 兜底，
    绝不因剥离把回复变没。
    """
    if not text or text[0] not in "（(":
        return text
    try:
        from app.agent.context.reasoning_prompt import extract_leading_bracket_reasoning
        visible, _extra = extract_leading_bracket_reasoning(text)
    except Exception:
        return text
    visible = strip_unclosed_markers(visible).strip()
    return visible or text


def split_response(text: str, emotional_state: str = "") -> list[str]:
    """将长回复拆分成多条消息块（chunked 回复用）；独立表情行单独成块；
    普通态下括号块（动作/神态）作为新的气泡分开点（情绪态保持整段连贯不拆）"""
    text = text.strip()
    if not text:
        return [text]
    # 2026-09-15：先剥后切——整段先剥一次开头的括号内心活动 + 尾部未闭合标记残片，
    # 保证开头的括号推理不进切分（切分后逐块剥离时两段都不匹配 → 推理原文上屏）。
    text = _strip_leading_bracket_reasoning(text)
    # 先抽出独立表情行，其余正文按原逻辑拆分
    emoji_lines = []
    body_parts = []
    for ln in text.split("\n"):
        if _is_emoji_line(ln):
            emoji_lines.append(ln.strip())
        else:
            body_parts.append(ln)
    body = "\n".join(body_parts).strip()
    if not body:
        return emoji_lines if emoji_lines else [text]

    is_emo = False
    if emotional_state in ("angry", "sad", "upset"):
        is_emo = True
    # 情绪判定基于剥离括号块后的正文（避免"（气喘吁吁）"的"气"误触发情绪态导致整段不拆）
    _body_no_stage = _STAGE_BLOCK_RE.sub("", body)
    if any(kw in _body_no_stage for kw in _EMOTIONAL_KEYWORDS) or len(body) > 200:
        is_emo = True
    if is_emo:
        chunks = [body]
    else:
        sentences = re.split("(?<=[。！？])", body)
        sentences = [s.strip() for s in sentences if s.strip()]
        if not sentences:
            chunks = [body]
        else:
            chunks = []; cur = []; clen = 0; depth = 0
            for s in sentences:
                cur.append(s); clen += len(s)
                depth = _bracket_depth(depth, s)
                # 2026-09-15：未闭合括号不落刀（并入下一块），闭合后或文本结束时再切
                if depth <= 0 and (len(cur) >= 3 or clen > 80):
                    chunks.append("".join(cur)); cur = []; clen = 0
            if cur: chunks.append("".join(cur))
            if not chunks:
                chunks = [body]
        # 2026-08-08：括号块作为气泡分开点（仅普通态；情绪态已整段返回不拆）
        _final = []
        for _c in chunks:
            _final.extend(_split_by_stage_blocks(_c))
        chunks = _final or chunks
    # 表情行追加到正文之后（AI 先说句话再发表情）
    return chunks + emoji_lines


def parse_response(response: str, state: dict) -> dict:
    """解析 LLM 回复，提取记忆/自述/状态更新，返回更新后的 state"""
    # M1-S11（2026-08-31）/M2-S5：marker_truncated——尾部存在未闭合【/[ 标记疑似被 max_tokens 截断，
    # 登记埋点并置 state["marker_truncated"]（chat_service 据此触发通道 B 优先补提）；
    # 须在剥离任何标记前检查原始回复
    from app.memory.observability import note_marker_truncation
    state["marker_truncated"] = note_marker_truncation(response, state.get("character_id"))

    # 0. 认知循环 v2.1：剥离规划策略行（【策略：…；长度：…】），正文解析逻辑不变
    _strategy_match = re.search(r"[\[【]\s*策略\s*[：:]\s*([^\]】]+)[\]】]", response)
    if _strategy_match:
        state["plan_strategy"] = _strategy_match.group(1).strip()
        response = re.sub(r"[\[【]\s*策略\s*[：:][^\]】]*[\]】]\s*", "", response).strip()
    else:
        state["plan_strategy"] = None

    # 0.5 推理内容（2026-08-10；2026-09-12 容错）：角色开启「思考过程」时模型在开头输出
    #     【推理：…】/【推理】…】（无冒号、内容可含括号——生产 id=11642 实证）。
    #     解析进 state["reasoning"]（落库 extra_meta，前端气泡顶部展示），并从正文剥离。
    _reasoning_head = re.match(r"[\[【]\s*推理\s*(?:[：:]\s*)?(?:[\]】]\s*)?", response, re.IGNORECASE)
    if _reasoning_head:
        rest = response[_reasoning_head.end():]
        _line_end = rest.find("\n")
        _line = rest if _line_end == -1 else rest[:_line_end]
        _after_line = "" if _line_end == -1 else rest[_line_end + 1:]
        _rs = _line.rstrip()
        if _rs and _rs[-1] in "】]":
            # 常规形态：标记单独成行、以闭合收尾 → 内容取到行末闭合，内容里的括号原样保留
            _content = _rs[:-1].strip()
            response = _after_line.strip()
        else:
            _first = -1
            for _ch in ("】", "]"):
                _p = _line.find(_ch)
                if _p != -1 and (_first == -1 or _p < _first):
                    _first = _p
            if _first != -1:
                # 标记与正文同行的畸形形态 → 内容取到第一个闭合，其余一律留作正文（绝不吞回复）
                _content = _line[:_first].strip()
                response = (_line[_first + 1:] + _after_line).strip()
            else:
                # 无闭合（截断）：只剥掉标记本身，正文原样保留——宁可把这段当正文，也不能让整条回复消失
                _content = ""
                response = rest.strip()
        # 与挡位 2 的关系（口径：丢弃）：state["reasoning"] 已有原生思考（level 2 的
        # reasoning_content）时，标记行内容**丢弃不覆盖**——避免「两段思考」；正文仍剥离。
        if _content and not state.get("reasoning"):
            # 思考第一人称化（2026-09-10）：与挡位 2 共用上屏归一管线（名字自称→我、用户→昵称、剥穿帮）
            from app.agent.context.reasoning_prompt import normalize_reasoning_for_display
            state["reasoning"] = normalize_reasoning_for_display(
                _content, state.get("character_name"), state.get("user_name"))
    # 无【推理】标记时不覆盖 state["reasoning"]：深度思考挡位（level 2）的
    # reasoning_content 已由 nodes.generate_response 写入，避免被清空

    # 1. 提取【记忆: ...】标记
    memory_pattern = r"[\[【]\s*记忆\s*[：:]\s*(.*?)[\]】]"
    memory_matches = re.findall(memory_pattern, response)

    # 清理回复文本
    text = re.sub(r"\s*[\[【]\s*记忆\s*[：:].*?[\]】]\s*", "", response).strip()
    state["ai_response"] = text

    # 2. 收集新记忆
    new_memories = []

    # A30 批 1：【记忆：】通道要落库的正文过写侧定形（只改正文形状，不改通道名判定口径）
    from app.memory.normalize import normalize_memory_text
    from app.memory.tool_experience import strip_tool_limits

    for mem_content in memory_matches:
        mem_content = strip_tool_limits(mem_content.strip())
        if not mem_content:
            continue
        new_memories.append({
            "type": "user_info", "title": "",
            "content": normalize_memory_text(mem_content.strip()), "importance": 2,
        })

    # 用户信息只从"用户消息"中提取；AI 回复文本含台词（如"爱上我了吧"），
    # 若也跑正则会把 AI 自己的话当成用户信息落库（身份混淆），2026-08-06 移除。
    if not new_memories:
        info_memories = extract_info_from_message(state.get("user_message", ""))
        new_memories.extend(info_memories)

    state["new_memories"] = new_memories or []
    state["should_update_memory"] = bool(new_memories)

    # 3. 检测自述更新
    bio_update = None
    bio_match = re.search(r"[「\[【]自述更新\s*[:：]\s*(.*?)[」\]】]", response)
    if bio_match:
        bio_update = strip_tool_limits(bio_match.group(1).strip()) or None
    bio_del = re.search(r"[「\[【]自述删除\s*[:：]\s*(.*?)[」\]】]", response)
    if bio_del:
        del_keyword = bio_del.group(1).strip()
        current_bio = state.get("character_info", {}).get("self_statement", "")
        if del_keyword and current_bio:
            new_bio = re.sub(re.escape(del_keyword), "", current_bio).strip().strip(",。，。")
            if new_bio != current_bio:
                bio_update = new_bio
    state["bio_update"] = bio_update
    # 剥离自述标记（2026-08-14：自述是内部动作，不入正文）
    response = re.sub(r"[「\[【]\s*自述(?:更新|删除)\s*[：:].*?[」\]】]\s*", "", response).strip()

    # 4. 检测状态更新（剥离标记：改为前端气泡下方小字，不入正文；P2-1：正则收敛到 app.agent.actions）
    from app.agent.actions import extract_status_update, strip_status_update
    state["status_update"] = strip_tool_limits(extract_status_update(response) or "") or None
    response = strip_status_update(response)

    # 更新正文：基于剥离记忆后的 text 再剥离自述/状态（第1步的 text 才是记忆清理后的正文）
    state["ai_response"] = re.sub(
        r"[「\[【]\s*(?:自述(?:更新|删除)|状态更新)\s*[：:].*?[」\]】]\s*", "", text
    ).strip()

    # M2-S5（2026-08-31）：标记泄漏兜底——正文末尾残留未闭合的已知标记片段（截断产物）强剥，
    # 只剥已知标记前缀（记忆/自述/状态/策略/推理/timer/SEARCH/CAL_NOTE/MEMO），普通文本方括号不受影响
    state["ai_response"] = strip_unclosed_markers(state["ai_response"])

    state["intent"] = "chat"
    return state
