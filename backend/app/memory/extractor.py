import asyncio
import time
from datetime import datetime, timezone, timedelta
from sqlalchemy import select
from app.db.database import async_session_factory
from app.models.chat import ChatMessage
from app.models.chat import ChatSession
from app.models.character import AICharacter
from app.models.memory import ProcessedExtraction
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from app.agent.llm_client import chat_completion as llm_call, TASK_MEMORY
from app.events.schema import EPISTEMIC_FACT, EPISTEMIC_INFERRED
from app.utils.logger import get_logger
from app.utils.timeutil import now_naive_utc
from app.memory.tool_experience import filter_tool_experience
from app.memory.setting_preferences import get_setting_preferences, may_suggest
from app.memory.speaker import resolve_speaker_from_content  # X-2（2026-08-18）：统一归属判定公共函数
from app.memory.meta_guard import is_meta_without_anchor  # 批次二任务1：元对话/情绪宣泄守卫

_logger = get_logger("memory.extractor")
BATCH_SIZE = 4  # C1（2026-08-18 降本）：2->4 条/批，调用次数 -30~50%，30min 节流不变
EXTRACT_MAX_TOKENS = 512  # v4-flash 是推理模型：200 会被 reasoning 全部吃掉导致空输出
_catchup_lock = asyncio.Lock()
EXTRACT_THROTTLE_SECONDS = 1800  # 2026-08-08：同角色 30 分钟最多提取一批
MAX_PENDING_PAIRS = 10         # 队列上限：达到强制提取（防节流期间无限累积）
MAX_PENDING_AGE = 600          # 队列滞留超时（秒）：凑不满批次时超时强制提取（2026-08-16 审计，防 source_id 永久占位）
# A41（2026-10-10，A37 批 4）：原先这里的两份进程内态都已迁出——
#   - ``_pending`` / ``_pending_ids`` → app/memory/extract_queue.py（对话配对落盘，重启不丢）
#   - ``_last_batch_at``（同角色批量提取节流）→ 持久化台账 periodic_state（见 _throttle_open）
# 「跨重启不丢」为什么是结构性的：队列的**唯一副本**在磁盘上（extract_queue 内部不缓存），
# 节流判据的唯一副本也在台账文件里；单测直接断言文件存在 + 换新进程后判据不变。
_THROTTLE_KEY = "extract_throttle:char:{character_id}"


def _throttle_key(character_id) -> str:
    return _THROTTLE_KEY.format(character_id=character_id)


def _throttle_open(character_id) -> bool:
    """距该角色上次批量提取是否已超出节流窗（True＝可以提取）。

    与旧式 ``time.time() - _last_batch_at.get(cid, 0) < EXTRACT_THROTTLE_SECONDS`` 取反逐字同判：
    台账里没有该 key（从未提取过）⇒ True，等价旧 ``.get(cid, 0)`` 用 0 造成的「不被节流」。
    失败方向说明：台账读不出时 ``is_due`` 判「从未跑过」⇒ True。这一步管的是**内部批处理**
    而非外发动作，最坏是多一次 LLM 调用；重复提取由 ``ProcessedExtraction`` 幂等表与
    「取出即出队」挡住，不会落两条相同记忆。反过来若判「不许提取」，落盘队列会永久积压。
    """
    return _ledger.is_due(_throttle_key(character_id),
                          timedelta(seconds=EXTRACT_THROTTLE_SECONDS))


def _mark_batch_taken(character_id) -> None:
    """记一次「本角色刚提取过一批」（节流起点），等价旧 ``_last_batch_at[cid] = time.time()``。"""
    _ledger.mark_done(_throttle_key(character_id))

SELF_STATEMENT_MAX_LEN = 200  # 自述（self_statement）正文长度上限（2026-08-23：控制篇幅，正文 ≤200 字，分段保留）

_SETTING_FORMAT = """CURATED: 长期稳定、几乎不会变的信息（用户硬档案/长期偏好/你们关系的稳定基线/你必须遵守的铁律）| 类别(fact/preference_profile/relationship_baseline/constraint) | 重要程度(1-5)
"""
_SETTING_RULES = """CURATED 只收「长期稳定/可编纂」的信息，一次性情绪、临时状态、短期事件不要写 CURATED；没有写"无"。
CURATED 修辞与高风险护栏（2026-10-11 加）：
1) 比喻、夸张、借代、调侃里的**喻体/字眼不是事实**——例如用户说"你像闹钟一样天天催我"，是在形容你提醒得勤，绝不能据此推断用户失眠、生病或在吃药；
2) 健康、身体状况、疾病、受伤、用药就医、财务、法律、人身安全等**高风险信息**，只有当用户**字面、明确、就事论事**地说过（例如原话"我最近贫血，医生让我补铁"）才允许写 CURATED；仅凭比喻、玩笑、猜测、间接字眼或你的联想，一律不写；
3) 每一条 CURATED 都要能在用户或你本轮的原话里找到**字面依据**；找不到依据的推断、脑补、合理化解释，一律丢弃。
"""
_PROMPT_TEMPLATE = """今天是{today}。从以下对话中提取值得记住的信息。描述视角：角色自己的内容用「我」第一人称，关于用户的信息必须用「用户」作主语（主语规则见末段）。

对话：
{conversation}

输出格式（每行一个，没有则写“无”）：
USER_INFO: 内容 | 重要程度(1-5)
EVENTS: 内容 | 重要程度(1-5)
PREFERENCES: 内容 | 重要程度(1-5)
BIO: 内容 | 重要程度(1-5)
STATUS: 内容 | 重要程度(1-5)
RELATIONSHIP: 内容 | 重要程度(1-5)
STAGE: 内容 | 重要程度(1-5)
{setting_format}INTENT: 面向未来的承诺/约定/到某个线索出现时要做的事（放宽口径：低置信也写，附置信标记便于评估；纯当下事实不写）| 类型(promise/cue) | 时间窗(YYYY-MM-DD~YYYY-MM-DD，不确定写无) | 线索词(逗号分隔，cue 必填，promise 可写无) | 置信(low/medium/high，默认 medium)

重要程度：1=无关紧要 2=普通 3=重要 4=很重要 5=极其重要
每条控制在75字以内。
BIO/RELATIONSHIP 规则（2026-08-18）：BIO 输出角色自述的完整最新表述（包含此前已确立的所有要点，不要只写本轮新出现的；若本轮有变化，在原基础上补充而非替换）；RELATIONSHIP 输出关系摘要的完整最新表述（合并此前关系要点，不要只写本轮内容）。BIO 与 RELATIONSHIP 各控制在 200 字以内，内容多时提炼精要（2026-08-23：控制自述与关系摘要篇幅）。
时间规则（2026-08-17）：用户说的"今天/昨天/前天/上周/最近"等相对时间，提取时写成具体日期（如 2026年8月16日）；不确定具体日期的用"前几天/前段时间"等中性表述，禁止原样保留相对时间词。
只提取对话中真实出现的事实信息点（用户喜好/经历/关系变化/重要事件/角色新设定），禁止抄录对话原文、角色扮演台词、动作描写（如“（笑了笑）”“（凑近）”）。输出的是提炼后的记忆，不是原文引用。如果对话重申、纠正了之前提过的同一信息，仍按最新表述输出即可（系统会自动合并更新，不要为了显得不同而改写意思）。
STAGE（舞台）专用于记录“非真实/临时性”内容，仅两类：
1) 小游戏内容：玩游戏（真心话大冒险、你问我答、互动小游戏、剧情游戏等）时发生的临时设定、游戏剧情、游戏内承诺与惩罚（如“学猫叫”“输了答应一个要求”“这轮算你赢”），只要对话在玩游戏，相关内容就归 STAGE；
2) AI 判别出的假话/虚构：对话中明显是玩笑、反话、虚构情节或用户明确说假的内容（如“我失忆了”但明显是玩笑）。
除此之外的日常对话（包括拥抱、照顾、一起洗澡、亲昵等角色互动）都是真实发生的，按常规类别正常记录，不要归入 STAGE。没有上述两类内容则写“无”。
用户性别与关系以对话开头的用户画像为准：用户为男性或关系未明确时，禁止用“她”指代用户，一律用“他”或用户昵称。
额外要求（2026-08-08 收紧）：同一信息在对话中出现多次时只提取一次；只提取用户明确说出或明确发生的事实，禁止推测、脑补或把AI猜测当事实（AI回复中提到的内容不代表用户喜欢/拥有它）；信息不明确时写"无"。
主语规则（2026-08-18 强化）：USER_INFO/EVENTS/PREFERENCES 条目中，关于用户的信息必须以「用户」开头或明确写出主语（如「用户喜欢喝美式咖啡」「用户说下周出差」「用户上周去了海边」），禁止用裸「我」开头描述用户的事（如「我注意到用户…」「我发现你…」应改写为「用户…」）；角色自己的设定与偏好用「我」开头（如「我喜欢吃辣」）；「我们一起/我们」类共同事件（如「我们一起看了海」）按对话归属：对话中有用户发言 → 归用户（写「用户」主语），仅 AI 单方内容 → 归角色。禁止无主语。
工具调用失败、超时或未连接只说明当次情况。不要把角色的工具能力、权限猜测或暂时故障写成记忆、自述或状态。同一段中的用户事实和明确要求照常提取。
{setting_rules}INTENT 只在用户明确表达了"未来要兑现的承诺/约定"或"某线索出现时提醒/做某事"时写一条；没有写"无"。拿不准时间就把时间窗写"无"、并给出≥2个线索词；既无时间又无线索、或只是随口一说的，不要写。置信：明确承诺/约定=high，明显线索命中=medium，随口一提/模糊意愿=low（低置信也建议写出，便于评估 G 写入质量；不愿判断时省略=medium 向后兼容）。"""

# 生成固定模板后才插入对话，避免把用户自己的文字当成格式提示替换。
def _template(suggest: bool) -> str:
    return _PROMPT_TEMPLATE.replace(
        "{setting_format}", _SETTING_FORMAT if suggest else "",
    ).replace("{setting_rules}", _SETTING_RULES if suggest else "")


EXTRACT_PROMPT = _template(True)
_PLAIN_EXTRACT_PROMPT = _template(False)

from app.memory.dialogue_filter import looks_like_raw_dialogue
from app.memory import extract_queue as _queue          # A41：待提取队列落盘（原进程内 _pending）
from app.scheduling import periodic_state as _ledger    # A41：批量提取节流判据（原 _last_batch_at）

def _get_val(response, key):
    for line in response.split("\n"):
        if line.strip().startswith(key + ":"):
            raw = line.strip()[len(key)+1:].strip()
            if " | " in raw:
                parts = raw.rsplit(" | ", 1)
                return parts[0].strip()
            return raw
    return ""

def _extract_epistemic(user_msg, ai_msg, user_id, character_id):
    """对话记忆提取的认知状态标注（World & Cognition P3）。
    - 用户消息在场 → 内容出自用户（FACT，speaker=user）
    - 仅 AI 单方内容 → AI 的表述（INFERRED，speaker=character）
    """
    if (user_msg or "").strip():
        return "user", user_id, EPISTEMIC_FACT
    return "character", character_id, EPISTEMIC_INFERRED


def _resolve_speaker(content, user_msg, ai_msg, user_id, character_id):
    """逐条解析记忆归属（2026-08-16 修复：批级判断把角色/用户偏好搞混）。
    X-2（2026-08-18）：判定逻辑收敛至 app.memory.speaker.resolve_speaker_from_content
    （推断词优先 → 「我」前缀 → 用户指代前缀 → 批级回退），本函数保留为薄封装以兼容既有调用与测试。
    """
    return resolve_speaker_from_content(content, user_msg, ai_msg, user_id, character_id)


def _is_empty_val(val: str) -> bool:
    """提取结果为空值标记（LLM 未输出有效内容：无/（无）/（空）等）"""
    return (val or "").strip() in {"无", "（无）", "(无)", "空", "（空）", "(空)", "无。", "（无）。", "空。"}


def _get_imp(response, key):
    """从 KEY: 内容 | N 格式中提取重要程度"""
    for line in response.split("\n"):
        if line.strip().startswith(key + ":"):
            raw = line.strip()[len(key)+1:].strip()
            if " | " in raw:
                parts = raw.rsplit(" | ", 1)
                try:
                    val = int(parts[1].strip())
                    return max(1, min(5, val))
                except ValueError:
                    pass
            return 2
    return 2


def _raw_val(response, key):
    """取 KEY: 整行值（不剥最后一列；INTENT 线索词是末列，不能走 _get_val 的剥离）。无则空串。"""
    for line in response.split("\n"):
        if line.strip().startswith(key + ":"):
            return line.strip()[len(key)+1:].strip()
    return ""


# ── 槽值规范化 L2（2026-09-21）：提示词直出 SLOT_VALUE 短语短值 ──
def _parse_slot_value_line(response: str) -> tuple[str, str] | None:
    """从 `SLOT_VALUE: 槽名|短值` 行解析出 (slot, value)；缺字段/格式错/未启用槽 → None。

    解析端优先取 SLOT_VALUE（上游提示词已要求短语级短值、禁整句），缺字段时调用方回落旧
    SLOT 行 + L1 规整（向后兼容，不破坏旧格式）。
    不用 ``_get_val``：避免其 `` | `` 重要度切分把无空格的「槽|值」误裁成只剩槽名。
    """
    for line in (response or "").split("\n"):
        s = line.strip()
        if not s.startswith("SLOT_VALUE:"):
            continue
        body = s[len("SLOT_VALUE:"):].strip()
        if not body or _is_empty_val(body):
            return None
        if "|" not in body:
            return None
        slot, _, value = body.partition("|")
        slot = slot.strip()
        value = value.strip()
        if not slot or not value:
            return None
        return slot, value
    return None


def _slot_fact_from_response(response: str, user_info_val: str, enabled_slots: list[str]) -> tuple[str, str] | None:
    """从提取响应解出 (slot, value) 候选供 ``upsert_user_fact``。

    - 优先 SLOT_VALUE 直出短语级短值（L2：提高入槽准确率，上游已要求短语、禁整句）；
    - 缺字段/格式错 → 回落旧 SLOT 行（或本地关键词归槽）+ USER_INFO 正文经 L1 规整
      （``normalize_slot_value``，向后兼容旧格式）；
    - 槽不在 ``enabled_slots``（未启用/非法）→ 返回 None，调用方落普通记忆、不污染槽位。

    纯函数、零 DB/LLM；写侧闸（``slot_value_reject_reason``）由 ``upsert_user_fact`` 把关，
    本函数**不改判据**（红线：闸不变、记忆写入语义不变）。
    """
    from app.memory.user_facts import MUTABLE_SLOTS, classify_slot
    from app.memory.slot_guard import normalize_slot_value

    sv = _parse_slot_value_line(response)
    if sv is not None and sv[0] in enabled_slots:
        return sv  # (slot, value) 直出短值
    # 回落旧解析：SLOT 行给槽名（否则本地关键词归槽），正文过 L1 规整
    slot_raw = (_get_val(response, "SLOT") or "").strip()
    slot = slot_raw if slot_raw in MUTABLE_SLOTS else classify_slot(user_info_val)
    if not slot or slot not in enabled_slots:
        return None
    norm = normalize_slot_value(slot, user_info_val)
    return slot, (norm if norm is not None else user_info_val)


# ── Ariadne 模块F/G：extractor 便车解析（2026-09-04，行协议新增两行输出）──
def _parse_curated_line(response: str):
    """CURATED: 内容 | 类别 | N → (content, kind, imp)；无则 None。

    类别白名单：fact/preference_profile/relationship_baseline/constraint（非法回落 fact）。
    """
    raw = _get_val(response, "CURATED")
    if not raw or _is_empty_val(raw):
        return None
    parts = [p.strip() for p in raw.split("|")]
    # _get_val 已剥掉重要度，这里形如 "内容 | 类别"
    content = parts[0]
    kind = parts[1] if len(parts) > 1 else "fact"
    imp = _get_imp(response, "CURATED")
    if kind not in ("fact", "preference_profile", "relationship_baseline", "constraint"):
        kind = "fact"
    return content, kind, imp


def _parse_due(raw: str, *, end: bool):
    """A39 批 2a：收 `YYYY-MM-DD[ T HH:MM[:SS]]`，返回 naive-北京时刻。

    只有日期时**保持旧口径**（起 00:00／止 23:59）⇒ 模型不写时刻就逐字节等于改动前；
    写了时刻就如实入库，`_is_date_scoped()`（认 23:59）因此不会再把时刻型承诺当成"当天全天"。
    解析失败按异常上抛，由调用侧一起置空（与旧行为一致）。
    """
    s = (raw or "").strip().replace("T", " ")
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"):
        try:
            return datetime.strptime(s, fmt)
        except ValueError:
            continue
    d = datetime.strptime(s, "%Y-%m-%d")
    return d.replace(hour=23, minute=59) if end else d


def _intent_time_window_spec(precise: bool) -> str:
    """INTENT 行的时间窗规格——**从提示词现取**，不另抄一份（抄一份就会漂）。

    关＝返回模板里原样那行；开＝把日期区间换成允许带 `HH:MM` 的写法，并明确要求
    "用户给了具体时刻才写时刻"，免得把"周末"这类模糊范围硬编成时刻。
    """
    line = next(l for l in EXTRACT_PROMPT.split("\n") if l.startswith("INTENT:"))
    if not precise:
        return line
    return line.replace(
        "时间窗(YYYY-MM-DD~YYYY-MM-DD，不确定写无)",
        "时间窗(YYYY-MM-DD~YYYY-MM-DD；用户给了具体时刻就写成 "
        "YYYY-MM-DD HH:MM~YYYY-MM-DD HH:MM，不确定写无)",
    )


def _apply_clock_precise(prompt: str, *, flags: dict | None = None) -> str:
    """A39 批 2a：默认关＝原样返回（逐字节旧行为）；开＝只换 INTENT 那一行的时间窗规格。

    抽成函数是为了**能被测**：内联版待在会调模型的函数里，测试碰不到＝这条闸没法验
    （"那段逻辑 pytest 根本跑不到"是本项目反复栽过的形态）。
    规格与提示词失配时不静默——记一条 WARNING，否则"闸开了但没生效"只会表现为"承诺还是提前发"。
    """
    try:
        if flags is None:
            from app.flags.agent_flags import AGENT_FLAGS as flags  # type: ignore[no-redef]
    except Exception:
        return prompt                       # 取闸失败按"关"处理：宁可少要时刻信息
    old, new = _intent_time_window_spec(False), _intent_time_window_spec(True)
    if old not in prompt:
        _logger.warning("A39 clock 精确时刻闸已开，但 INTENT 行没匹配上 ⇒ 本次提取仍按日期档出")
        return prompt
    return prompt.replace(old, new)


def _parse_intent_line(response: str):
    """INTENT: 内容 | 类型 | 时间窗 | 线索 | 置信(可选) → dict / None。时间窗解析失败返回 None 时间。

    用 _raw_val 取整行（线索词是末列，_get_val 会误剥），五种字段独立解析。
    置信=旧 4 段格式（无第 5 段）默认 medium，向后兼容既有数据与提示词。
    """
    raw = _raw_val(response, "INTENT")
    if not raw or _is_empty_val(raw):
        return None
    parts = [p.strip() for p in raw.split("|")]
    content = parts[0]
    if not content or len(content) < 3:
        return None
    kind = parts[1] if len(parts) > 1 and parts[1] in ("promise", "cue") else "promise"
    win = parts[2] if len(parts) > 2 else "无"
    cues_raw = parts[3] if len(parts) > 3 else "无"
    # 置信：第 5 段可选；旧 4 段格式默认 medium（向后兼容）
    confidence = (
        parts[4] if len(parts) > 4 and parts[4] in ("low", "medium", "high") else "medium"
    )
    due_start = due_end = None
    if win and win != "无" and "~" in win:
        try:
            a, b = [x.strip() for x in win.split("~", 1)]
            due_start = _parse_due(a, end=False)
            due_end = _parse_due(b, end=True)
        except Exception:
            due_start = due_end = None
    cues = []
    if cues_raw and cues_raw != "无":
        cues = [c.strip() for c in cues_raw.replace("，", ",").split(",") if c.strip()]
    return {"content": content, "kind": kind, "due_start": due_start, "due_end": due_end,
            "cue_terms": cues, "confidence": confidence}


def _truncate_sample(text: str, head: int = 100, tail: int = 100) -> str:
    """长文本头尾采样（M-P2-4）：超过 head+tail 字时保留头部 head 字与尾部 tail 字，
    中间用省略号连接，避免长倾诉消息的关键尾部信息被 150 字截断丢掉。
    """
    t = text or ""
    if len(t) <= head + tail:
        return t
    return t[:head] + "…" + t[-tail:]


def _merge_profile_text(current: str | None, new: str, max_len: int) -> str:
    """BIO/RELATIONSHIP 保守合并（M-P1-3，2026-08-18）：
    - 现值缺失 → 直接用新值（截断到上限）；
    - 新值长度 >= 现值长度 → 视为 LLM 输出了完整最新表述，替换现值；
    - 新值更短 → 可能只写了本轮新增/单侧面，保留现值并追加新值（防多面信息丢失）。
    追加用空行「\n\n」分段（自述/关系描述多段更可读），整体截断到 max_len。
    """
    cur = (current or "").strip()
    new = (new or "").strip()
    if not cur:
        return new[:max_len]
    if not new:
        return cur[:max_len]
    if len(new) >= len(cur):
        return new[:max_len]
    return (cur + "\n\n" + new)[:max_len]


async def _write_curated_item(character_id, user_id, content, kind, imp, source_id) -> bool:
    """把一条「长期编纂知识」落库（Ariadne 模块F 便车）。

    LLM 抽取＝推断，所以**显式**钉三件：未核实、非权威认知状态、置信度随重要度但封顶 0.6。
    不能只靠 `assert_curated` 的签名默认值——`merge_curated_evidence` 的 verify_state **只升不降**，
    默认值一旦哪天被改回 machine，同一条错误被第二次抽到时就会自动「转正」成机器确认。
    """
    from app.events.facts import (
        assert_curated,
        EPISTEMIC_UNVERIFIED,
        VERIFY_UNVERIFIED,
    )
    from app.memory.correction_evidence import was_corrected
    from app.memory.source_binding import pinned_source_uid
    async with async_session_factory() as db:
        # 同一消息的普通提取和设定建议可能指向同一条已纠正的旧值。
        originals = [content[:100]]
        if kind == "relationship_baseline":
            originals.append("关系: " + content[:100])
        for original in originals:
            if await was_corrected(db, user_id=user_id, character_id=character_id,
                                   source="chat", source_id=source_id, content=original,
                                   event_uid=pinned_source_uid()):
                return False
        row = await assert_curated(
            db, character_id=character_id, user_id=user_id, kind=kind,
            object_value=content, predicate="curated",
            source="extractor", source_event_id=str(source_id) if source_id else None,
            sources=[{"src": "chat_extract", "message_id": source_id, "imp": imp}],
            verify_state=VERIFY_UNVERIFIED,
            epistemic=EPISTEMIC_UNVERIFIED,
            confidence=max(0.3, min(0.6, float(imp or 2) / 5.0)),
        )
        if row is None:
            return False
        # 生成期间可能关掉建议。SQLite 取得写锁后重读，可同时撤回新增与合并证据，
        # 不把模型调用或语义查重放进写锁。未写成功时同文普通记忆仍按原规则处理。
        await db.flush()
        choice = await get_setting_preferences(db, character_id, user_id)
        if not choice or not choice["enabled"] or not choice["available"]:
            await db.rollback()
            return False
        await db.commit()
        return True


async def _stage_receipt_matches(db, *, receipt_key, uid, user_id, character_id,
                                 session_id, content, stage_kind, source_id) -> bool:
    """A failed commit is only benign when this exact generation's output is durable."""
    import hashlib
    import json

    from app.models.memory import MemoryWriteReceipt, StageMemory

    receipt = (await db.execute(
        select(MemoryWriteReceipt).where(
            MemoryWriteReceipt.authoritative == True,
            MemoryWriteReceipt.idempotency_key == receipt_key,
            MemoryWriteReceipt.source_event_uid == uid,
            MemoryWriteReceipt.character_id == character_id,
            MemoryWriteReceipt.owner_user_id == user_id,
            MemoryWriteReceipt.action == "stage_create",
        )
    )).scalar_one_or_none()
    if receipt is None:
        return False
    try:
        detail = json.loads(receipt.detail_json or "{}")
    except Exception:
        return False
    digest = hashlib.sha256(content.encode("utf-8")).hexdigest()
    if detail.get("stage_kind") != stage_kind or detail.get("content_sha256") != digest:
        return False
    try:
        stage_id = int(detail.get("stage_id"))
    except (TypeError, ValueError):
        return False
    stage_created_at = detail.get("stage_created_at")
    if not stage_created_at:
        return False
    stage = (await db.execute(
        select(StageMemory).where(
            StageMemory.id == stage_id,
            StageMemory.user_id == user_id,
            StageMemory.character_id == character_id,
            StageMemory.source_id == source_id,
            StageMemory.session_id == session_id,
            StageMemory.stage_kind == stage_kind,
            StageMemory.content == content,
        ).limit(1)
    )).scalar_one_or_none()
    if stage is None or stage.created_at is None:
        return False
    return stage.created_at.isoformat() == stage_created_at


async def _save_stage_once(*, user_id, character_id, session_id, content, stage_kind,
                           importance, source_id) -> bool:
    """Write one stage row exactly once per source generation.

    A receipt in the existing memory_write_receipts table is committed with the
    stage row. The receipt key contains the source UID, so two generations that
    reuse the same numeric message id cannot suppress each other. Legacy rows
    without a UID are not attributed to a generation; they are only used by the
    legacy no-UID path.
    """
    import hashlib
    import json

    from app.models.memory import MemoryWriteReceipt, StageMemory
    from app.memory import source_binding
    from sqlalchemy import or_

    binding = source_binding.pinned_source_binding()
    uid = binding.event_uid if binding is not None else None
    if binding is not None and (
            binding.owner_user_id != user_id or binding.character_id != character_id
            or binding.session_id != session_id):
        raise source_binding.SourceIdentityError("extraction_stage_scope")
    receipt_key = None
    if uid:
        digest = hashlib.sha256(content.encode('utf-8')).hexdigest()[:24]
        receipt_key = f"stage:{uid}:{stage_kind}:{digest}"[:128]

    async with async_session_factory() as db:
        await source_binding.guard_extraction_write(db)
        if receipt_key:
            exists = (await db.execute(
                select(MemoryWriteReceipt.id).where(
                    MemoryWriteReceipt.authoritative == True,
                    MemoryWriteReceipt.idempotency_key == receipt_key,
                ).limit(1)
            )).first()
            if exists is not None:
                if await _stage_receipt_matches(
                        db, receipt_key=receipt_key, uid=uid, user_id=user_id,
                        character_id=character_id, session_id=session_id, content=content,
                        stage_kind=stage_kind, source_id=source_id):
                    return False
                raise RuntimeError("stage_receipt_inconsistent")
        else:
            exists = (await db.execute(
                select(StageMemory.id).where(
                    StageMemory.user_id == user_id,
                    StageMemory.character_id == character_id,
                    StageMemory.source_id == source_id,
                    or_(StageMemory.session_id == session_id, StageMemory.session_id.is_(None)),
                    StageMemory.stage_kind == stage_kind,
                    StageMemory.content == content,
                ).limit(1)
            )).first()
            if exists is not None:
                return False
        stage = StageMemory(
            user_id=user_id, character_id=character_id, session_id=session_id,
            content=content, stage_kind=stage_kind, importance=importance,
            source_id=source_id,
        )
        db.add(stage)
        await db.flush()
        await db.refresh(stage)
        if receipt_key:
            db.add(MemoryWriteReceipt(
                character_id=character_id, memory_id=None, action="stage_create",
                reason="stage output", detail_json=json.dumps({
                    "stage_kind": stage_kind,
                    "content_sha256": hashlib.sha256(content.encode('utf-8')).hexdigest(),
                    "stage_id": stage.id,
                    "stage_created_at": stage.created_at.isoformat() if stage.created_at else None,
                }, ensure_ascii=False),
                source_event_uid=uid, owner_user_id=user_id,
                actor_kind="character", actor_user_id=character_id,
                authoritative=True, idempotency_key=receipt_key,
            ))
        try:
            await db.commit()
        except Exception:
            await db.rollback()
            valid = False
            if receipt_key:
                try:
                    valid = await _stage_receipt_matches(
                        db, receipt_key=receipt_key, uid=uid, user_id=user_id,
                        character_id=character_id, session_id=session_id, content=content,
                        stage_kind=stage_kind, source_id=source_id)
                except Exception:
                    valid = False
            if valid:
                return False
            raise
        return True


async def extract_single(session_id, character_id, user_id, user_msg, ai_msg, source_id=None,
                         *, source_event_uid=None):
    from app.memory import source_binding
    if not source_binding.enabled() and source_event_uid is None:
        return await _extract_single(session_id, character_id, user_id, user_msg, ai_msg, source_id)
    async with async_session_factory() as db:
        binding = await source_binding.validate_extraction_source(
            db, user_id=user_id, character_id=character_id, session_id=session_id,
            source_id=source_id, user_message=user_msg, expected_uid=source_event_uid)
    with source_binding.pin_extraction_source(binding, source_id):
        return await _extract_single(session_id, character_id, user_id, user_msg, ai_msg, source_id)


async def _extract_single(session_id, character_id, user_id, user_msg, ai_msg, source_id=None):
    from app.memory import source_binding
    suggest = False
    conv = f"用户: {_truncate_sample(user_msg)}\nAI: {_truncate_sample(ai_msg)}"
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.user import User
        from app.models.character import AICharacter
        from app.agent.user_profile import gender_cn
        async with async_session_factory() as db:
            user = await db.get(User, user_id)
            ch = await db.get(AICharacter, character_id)
            suggest = may_suggest(ch, user_id)
            partners = (
                await db.execute(select(AICharacter).where(
                    AICharacter.user_id == user_id, AICharacter.is_partner == True
                ))
            ).scalars().all()
        parts = []
        if user:
            parts.append(f"用户性别: {gender_cn(user.gender)}")
        if partners:
            pp = partners[0]
            parts.append(f"用户的对象: {pp.name}（{gender_cn(pp.gender)}），对象不是当前AI")
        if ch:
            rt = ch.relation_type or "朋友"
            parts.append(f"当前AI角色({ch.name})与用户的关系: {rt}")
        if parts:
            conv = f"用户画像(仅用于区分身份；提取记忆时不要把其他角色的事记到当前AI头上): {'；'.join(parts)}\n{conv}"
    except Exception:
        pass
    _bj = datetime.now(timezone(timedelta(hours=8)))
    _today_str = f"{_bj.year}年{_bj.month}月{_bj.day}日"
    template = EXTRACT_PROMPT if suggest else _PLAIN_EXTRACT_PROMPT
    prompt = template.format(conversation=conv, today=_today_str)
    prompt = _apply_clock_precise(prompt)
    # §20（2026-09-04）：开 global_user_facts 时，借用同一次提取让 LLM 多吐一个 SLOT 归槽字段
    # （不新增 LLM 调用）；关=原 prompt 逐字节一致（零行为变化）。
    # 细粒度（2026-09-10）：只提示【已启用槽】，全关则整段不追加（零行为）。
    try:
        from app.memory.user_facts import MUTABLE_SLOTS, enabled_user_fact_slots_for
        # A5（2026-09-19）：按该账号解析启用槽（用户级覆盖优先），避免用全局值冒充 per-user。
        _enabled_slots = await enabled_user_fact_slots_for(user_id)
        if _enabled_slots:
            _slot_lines = [f'  - "{s}"：{MUTABLE_SLOTS[s][0]}' for s in _enabled_slots]
            prompt += (
                '\n额外要求：若上方 USER_INFO 属于用户可变近况（工作/学业、感情、居住、'
                '进行中计划、身体状态等），另输出两行：\n'
                'SLOT: <命中槽名，或 无>\n'
                'SLOT_VALUE: <槽名>|<短语级短值>\n'
                '短值须为 2~12 字短语，禁止整句/叙述句/角色扮演台词/含标点或引号的聊天行；'
                '拿不准就写「SLOT_VALUE: 无」。\n'
                + "候选槽：\n" + "\n".join(_slot_lines)
                + '\n示例：USER_INFO「用户最近在备考考研，每天刷题」→ '
                'SLOT: goal_state / SLOT_VALUE: goal_state|备考考研'
            )
    except Exception:
        pass
    await source_binding.check_extraction_source()
    response = await llm_call(messages=[{"role":"user","content":prompt}], temperature=0.1, max_tokens=EXTRACT_MAX_TOKENS, task=TASK_MEMORY)
    _logger.info("Raw: %.120s", response)
    if not response:
        raise RuntimeError("memory_extraction_empty_response")
    await source_binding.check_extraction_source()

    response = filter_tool_experience(response)
    saved = 0
    from app.flags.agent_flags import AGENT_FLAGS as _flags
    _intent_enabled = bool(_flags.get("prospective_intent_enabled", False))
    # 只有确实写入的同一条建议才互斥。不能因候选解析成功或子串相同吞掉独立偏好。
    recorded_candidate = None
    if suggest and _flags.get("curated_knowledge", False):
        try:
            candidate = _parse_curated_line(response)
            if candidate and candidate[2] >= 4 and not looks_like_raw_dialogue(candidate[0]):
                content, kind, imp = candidate
                if await _write_curated_item(character_id, user_id, content, kind, imp, source_id):
                    recorded_candidate = content
                    saved += 1
        except source_binding.SourceIdentityError:
            raise
        except Exception as e:
            _logger.warning("Curated extract failed char=%d: %s", character_id, e)

    # 舞台/扮演记忆：分流到 stage_memories（不进入常规记忆库，防止游戏/假话内容污染真实记忆）
    import re as _re
    _game_text = f"{user_msg or ''} {ai_msg or ''}"
    _game_convo = bool(_re.search(r"(真心话|大冒险|你问我答|互动小游戏|扮演游戏|玩.{0,8}(?:游戏|大冒险))", _game_text))
    def _is_game_content(val: str) -> bool:
        return bool(_re.search(r"(真心话|大冒险|你问我答|这轮|这局|游戏|惩罚|承诺|扮演|输了|赢了)", val or ""))
    stage_val = _get_val(response, "STAGE")
    if stage_val and stage_val != "无" and len(stage_val) >= 2 and not looks_like_raw_dialogue(stage_val):
        stage_imp = _get_imp(response, "STAGE")
        try:
            created = await _save_stage_once(
                user_id=user_id, character_id=character_id, session_id=session_id,
                content=stage_val[:200], stage_kind="roleplay",
                importance=stage_imp, source_id=source_id)
            if created:
                saved += 1
                _logger.info("Stage saved char=%d: %.60s", character_id, stage_val)
        except source_binding.SourceIdentityError:
            raise
        except Exception as e:
            _logger.warning("Stage save failed char=%d: %s", character_id, e)
            raise

    for key, mtype in [("USER_INFO","user_info"),("EVENTS","event"),("PREFERENCES","preference")]:
        val = _get_val(response, key)
        if val and len(val) >= 2 and not looks_like_raw_dialogue(val) and not _is_empty_val(val):
            imp = _get_imp(response, key)
            # 游戏轮兜底：LLM 未归 STAGE 但明确是小游戏相关内容时强制转舞台
            if _game_convo and _is_game_content(val):
                try:
                    created = await _save_stage_once(
                        user_id=user_id, character_id=character_id, session_id=session_id,
                        content=val[:200], stage_kind="game",
                        importance=imp, source_id=source_id)
                    if created:
                        saved += 1
                        _logger.info("Stage(game) saved char=%d: %.60s", character_id, val)
                except source_binding.SourceIdentityError:
                    raise
                except Exception as e:
                    _logger.warning("Stage(game) save failed char=%d: %s", character_id, e)
                    raise
                continue
            if key == "PREFERENCES" and val == recorded_candidate:
                continue
            from app.memory import save_memory
            _spk_type, _spk_id, _epi = _resolve_speaker(val, user_msg, ai_msg, user_id, character_id)
            # §20（2026-09-04）：USER_INFO → 归槽 upsert 用户级事实 + 旧值失效；
            # 细粒度（2026-09-10）：命中槽且该槽【已启用】才归槽；全关则与现状一致落 extracted。
            # 批次二任务1（元对话 & 情绪宣泄守卫，纯规则先拦、fail-open）：讨论 AI 本身 /
            # 系统 / 记忆机制 / 报错 / 情绪宣泄，且无真实用户事实锚点（人名/职业/位置/稳定偏好）
            # → 不是用户恒久事实：降级 event + sub_type=meta_guard（classify_tense 恒判 episodic
            # 只作往事），且不做槽位 upsert（不污染跨角色权威现状）。
            _meta_downgrade = mtype == "user_info" and is_meta_without_anchor(val)
            if _meta_downgrade:
                mtype = "event"
                _logger.info("Meta-dialogue downgraded char=%d: %.50s", character_id, val)
            if mtype == "user_info":
                from app.memory.user_facts import (
                    upsert_user_fact, settle_location_on_home_return,
                )
                # L2（2026-09-21）：优先 SLOT_VALUE 直出短语级短值；旧格式（无 SLOT_VALUE 行）
                # 回落 L1 规整（normalize_slot_value），向后兼容、不破坏旧格式。
                cand = _slot_fact_from_response(response, val, _enabled_slots)
                if cand is not None:
                    # 同一聊天的旧提取结果也不能先经槽位同步把纠正前的说法写回。
                    if source_id:
                        from app.memory.correction_evidence import was_corrected
                        from app.memory.source_binding import pinned_source_uid
                        async with async_session_factory() as check_db:
                            if await was_corrected(check_db, user_id=user_id, character_id=character_id,
                                                   source="chat", source_id=source_id, content=val[:100],
                                                   event_uid=pinned_source_uid()):
                                continue
                    slot, _slot_val = cand
                    memory = await save_memory(
                        user_id=user_id, character_id=character_id, memory_type=mtype,
                        content=val[:100], importance=imp, source="chat", sub_type=slot,
                        source_id=source_id, speaker_type=_spk_type, speaker_id=_spk_id, epistemic_status=_epi,
                    )
                    if memory is None:
                        continue
                    saved += 1
                    if not await settle_location_on_home_return(user_id, user_msg or val):
                        change = await upsert_user_fact(user_id, slot, _slot_val, source="chat")
                        if change is not None:
                            from app.memory.cross_char_sync import stale_character_slot_memory
                            # 新旧值可能共享前缀，不能把刚落库的这一行一并停用。
                            await stale_character_slot_memory(
                                character_id, slot, change[0], user_id=user_id, exclude_id=memory.id,
                            )
                    continue
            memory = await save_memory(
                user_id=user_id, character_id=character_id, memory_type=mtype,
                content=val[:100], importance=imp, source="chat",
                sub_type="meta_guard" if _meta_downgrade else "extracted",
                source_id=source_id, speaker_type=_spk_type, speaker_id=_spk_id, epistemic_status=_epi,
            )
            if memory is not None:
                saved += 1

    # BIO 只更新角色自述 self_statement（不写记忆、不覆盖用户背景信息 bio，2026-08-14 拍板）；STATUS 只更新 current_status；RELATIONSHIP 存为 insight（同时更新关系描述）
    bio_val = _get_val(response, "BIO")
    if bio_val and len(bio_val) >= 2 and not looks_like_raw_dialogue(bio_val):
        from app.models.character import AICharacter
        async with async_session_factory() as db:
            await source_binding.guard_extraction_write(db)
            c = (await db.execute(select(AICharacter).where(AICharacter.id == character_id))).scalar_one_or_none()
            if c:
                # M-P1-3：覆盖写 → 保守合并（新值长度 >= 现值时替换，否则保留现值 + 追加新值），
                # 防单批只输出单侧面时把角色既有自述多面信息覆盖丢失。
                c.self_statement = _merge_profile_text(c.self_statement, bio_val, SELF_STATEMENT_MAX_LEN)
                await db.commit()
                saved += 1

    status_val = _get_val(response, "STATUS")
    if status_val and len(status_val) >= 2:
        from app.models.character import AICharacter
        async with async_session_factory() as db:
            await source_binding.guard_extraction_write(db)
            c = (await db.execute(select(AICharacter).where(AICharacter.id == character_id))).scalar_one_or_none()
            if c:
                c.current_status = status_val[:200]
                await db.commit()
                saved += 1


    rel = _get_val(response, "RELATIONSHIP")
    if rel and rel != "无" and len(rel) >= 2 and not looks_like_raw_dialogue(rel):
        imp = _get_imp(response, "RELATIONSHIP")
        from app.memory import save_memory
        _spk_type, _spk_id, _epi = _resolve_speaker(rel, user_msg, ai_msg, user_id, character_id)
        memory = await save_memory(
            user_id=user_id, character_id=character_id, memory_type="insight", content="关系: " + rel[:100],
            importance=imp, source="chat", sub_type="relationship", source_id=source_id,
            speaker_type=_spk_type, speaker_id=_spk_id, epistemic_status=_epi,
        )
        if memory is not None:
            # 同源旧值可能已被用户纠正。写入遭拒时不能绕道改写关系摘要。
            async with async_session_factory() as db:
                await source_binding.guard_extraction_write(db)
                c = await db.get(AICharacter, character_id)
                if c:
                    c.relationship_summary = _merge_profile_text(c.relationship_summary, rel, 200)
                    await db.commit()
            saved += 1

    # ── Ariadne 模块G：前瞻意图便车（零新增 LLM；写入 flag 关=零行为）──
    if _intent_enabled:
        try:
            pi = _parse_intent_line(response)
            # 落地审查派工（2026-09-06）：INTENT 输出观测——Raw 日志仅前 120 字符看不到尾部
            # INTENT 行，trigger 段拍板（G 前瞻触发段 3-7 天观察）需要「输出率/写出率」数据。
            # 观测自带内层兜底：obs 异常绝不影响 upsert 主链路（fail-open）。
            try:
                from app.memory.observability import obs_event
                obs_event(character_id, "prospective_intent_extract",
                          {"written": bool(pi and pi.get("content")),
                           "kind": (pi or {}).get("kind"),
                           "confidence": (pi or {}).get("confidence"),
                           "content": ((pi or {}).get("content") or "")[:60]})
            except Exception:
                pass
            if pi and not looks_like_raw_dialogue(pi["content"]):
                from app.scheduling.prospective_intent import upsert_intent
                await upsert_intent(
                    user_id=user_id, character_id=character_id, content=pi["content"],
                    kind=pi["kind"], cue_terms=pi["cue_terms"],
                    due_start=pi["due_start"], due_end=pi["due_end"],
                    source_message_id=source_id, chat_session_id=session_id,
                    confidence=pi.get("confidence", "medium"),
                )
        except Exception as e:
            raise RuntimeError("prospective_intent_not_committed") from e

    if saved: _logger.info("Extracted %d for char=%d", saved, character_id)
    # 无论是否有值得记的信息，只要 LLM 返回了有效文本就标记已处理（避免 catchup 重复提取）
    if source_id is not None:
        await _mark_processed(source_id)
    return saved

def _pending_remove_uid(session_id: int, uid: int, source_event_uid=None) -> None:
    """从主链路队列移除已提取的源消息（catchup／截断保底提取后调用，防主链路重复提取）。

    A41：队列本体迁到 app/memory/extract_queue.py（落盘）；**函数名保持不动**——
    chat_tooling.py 按名导入、test_arbiter_seam.py 按名钉住这条接缝。
    """
    _queue.remove_source(session_id, uid, source_event_uid)


async def add_chat_memory_extraction(session_id, character_id, user_id, user_msg, ai_msg,
                                     source_id=None, source_event_uid=None):
    _now = time.time()
    _uid = None
    if source_id is not None:
        try:
            from app.memory import source_binding
            if source_binding.enabled() or source_event_uid is not None:
                async with async_session_factory() as _sdb:
                    binding = await source_binding.validate_extraction_source(
                        _sdb, user_id=user_id, character_id=character_id,
                        session_id=session_id, source_id=source_id, user_message=user_msg,
                        expected_uid=source_event_uid)
                    _uid = binding.event_uid
        except Exception:
            _uid = None
            if source_event_uid is not None:
                _logger.warning("Memory extraction source stale, skip enqueue session=%s source=%s",
                                session_id, source_id)
                return
    _q = _queue.add(session_id, {"user_message": user_msg, "ai_response": ai_msg,
                                 "source_id": source_id, "source_event_uid": _uid,
                                 "ts": _now})
    _stale = any(_now - float(p.get("ts") or _now) > MAX_PENDING_AGE for p in _q)  # 2026-08-16 审计：滞留超时强制提取
    if len(_q) < BATCH_SIZE and not _stale:
        return
    # 2026-08-08 节流：同角色 30 分钟最多提取一批；节流中继续累积，达到上限/滞留超时强制提取
    if not _throttle_open(character_id) and len(_q) < MAX_PENDING_PAIRS and not _stale:
        return
    from app.memory.extraction_worker import process_session
    await process_session(session_id, character_id, user_id)

async def _mark_processed(source_id: int):
    """记录该用户消息已完成记忆提取（幂等）"""
    from app.memory import source_binding
    try:
        async with async_session_factory() as db:
            await source_binding.guard_extraction_write(db)
            stmt = sqlite_insert(ProcessedExtraction).values(user_message_id=source_id).prefix_with("OR IGNORE")
            await db.execute(stmt)
            await db.commit()
    except source_binding.SourceIdentityError:
        raise
    except Exception as e:
        _logger.warning("Mark processed failed id=%s: %s", source_id, e)


async def _load_processed_ids() -> set[int]:
    async with async_session_factory() as db:
        rows = (await db.execute(select(ProcessedExtraction.user_message_id))).scalars().all()
    return set(rows)


def _pair_user_ai(msgs) -> list[tuple]:
    """把消息序列配对为「用户消息, 其后第一条 AI 消息」对（M-P2-4）：
    跳过中间连续的用户消息，保证 [U1, U2, A1] 时 U1 也能与 A1 配对提取。
    """
    pairs: list[tuple] = []
    for i, m in enumerate(msgs):
        if getattr(m, "sender_type", None) != "user":
            continue
        ai = next((nxt for nxt in msgs[i + 1:] if getattr(nxt, "sender_type", None) == "ai"), None)
        if ai is not None:
            pairs.append((m, ai))
    return pairs


async def catchup_extract_all():
    """补采最近 2 小时未提取的消息对；带防重入 + 已处理去重（修复每 15 分钟重复扫描同一批消息的问题）"""
    if _catchup_lock.locked():
        _logger.info("Catchup skipped: previous run still active")
        return
    async with _catchup_lock:
        _logger.info("Catchup")
        from app.memory.extraction_worker import drain_due
        await drain_due()
        cutoff = now_naive_utc() - timedelta(hours=2)
        processed = await _load_processed_ids()
        async with async_session_factory() as db:
            # 只补采仍处于活跃状态的角色的会话（过滤已删除角色，避免给残留角色写记忆）
            sessions = (await db.execute(
                select(ChatSession)
                .join(AICharacter, AICharacter.id == ChatSession.character_id)
                .where(ChatSession.is_active == True, AICharacter.is_active == True)
            )).scalars().all()
            # 账号门禁：不存在/disabled_at/deleted_at 的账号不得被补采绕过（与主链/ drain 同判）。
            from app.models.user import User
            users_by_id = {}
            if sessions:
                user_rows = (await db.execute(
                    select(User).where(User.id.in_([s.user_id for s in sessions]))
                )).scalars().all()
                users_by_id = {r.id: r for r in user_rows}
        for s in sessions:
            try:
                user = users_by_id.get(s.user_id)
                if user is None or user.deleted_at is not None or user.disabled_at is not None:
                    continue
                # 2026-08-08 节流：与主链路同节奏，同角色 30 分钟最多补采一批（A41：同一把台账锁）
                if not _throttle_open(s.character_id):
                    continue
                async with async_session_factory() as db:
                    msgs = (await db.execute(select(ChatMessage).where(ChatMessage.session_id == s.id, ChatMessage.created_at >= cutoff).order_by(ChatMessage.created_at.asc()))).scalars().all()
                new_pairs = 0
                for um, am in _pair_user_ai(msgs):
                    uid = um.id
                    from app.memory import source_binding
                    source_uid = getattr(um, "source_event_uid", None)
                    if source_binding.enabled() and not source_uid:
                        _logger.warning("Catchup source identity missing id=%s", uid)
                        continue
                    if uid in processed or _queue.is_pending(uid, source_uid):
                        continue
                    proof = {"source_event_uid": source_uid} if source_uid else {}
                    await extract_single(s.id, s.character_id, s.user_id, um.content, am.content,
                                         source_id=uid, **proof)
                    processed.add(uid)
                    new_pairs += 1
                    _pending_remove_uid(s.id, uid, source_uid)
                    await asyncio.sleep(0.3)
                if new_pairs:
                    _mark_batch_taken(s.character_id)
                    _logger.info("Catchup session=%d new_pairs=%d", s.id, new_pairs)
            except Exception as e:
                _logger.warning("Catchup s=%d: %s", s.id, e)
        _logger.info("Catchup done")
