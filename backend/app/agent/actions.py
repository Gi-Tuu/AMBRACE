"""AgentAction 统一解析层（Phase A，2026-08-16）

把散落在 chat_service 等处的「标记驱动工具调用」解析收敛为统一 AgentAction 表达：
[SEARCH] / [GEN_IMAGE] / [IMG_TEXT] / [CAL_NOTE] / [MEMO] / [CAL_DONE] / [MEMO_DONE] / [timer] / 【状态更新】
仍是 LLM 输出标记（AgentAction 的序列化形式）。本层统一 parse_actions / strip_actions，
并保留旧版各提取函数（行为与文案完全一致，供 chat_service 等调用点无缝切换）。
"""
import json
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any

from app.utils.logger import get_logger

_logger = get_logger("agent.actions")

# ── 动作类型（与方案 5.1 AgentAction.action_type 对齐）──
SEARCH = "SEARCH"
RECALL = "RECALL"
GEN_IMAGE = "GEN_IMAGE"
IMG_TEXT = "IMG_TEXT"
CAL_NOTE = "CAL_NOTE"
MEMO = "MEMO"
# 批 G4（2026-09-26）：[CAL_DONE]/[MEMO_DONE] → 把「已经结束」的小手机日历/备忘条目标记完成
NOTE_DONE = "NOTE_DONE"
DEVICE_OBSERVE = "DEVICE_OBSERVE"
DEVICE_ACT = "DEVICE_ACT"
MOMENT = "MOMENT"
TIMER = "TIMER"
STATUS_UPDATE = "STATUS_UPDATE"

ACTION_TYPES = (SEARCH, RECALL, GEN_IMAGE, IMG_TEXT, CAL_NOTE, MEMO, NOTE_DONE, TIMER, STATUS_UPDATE, DEVICE_OBSERVE, DEVICE_ACT, MOMENT)


@dataclass
class AgentAction:
    """统一动作表达：LLM 输出的标记文本 → 结构化动作（保留 raw 用于幂等/审计）"""

    action_type: str
    payload: dict
    raw: str
    idempotency_key: str | None = None

    def to_step(self) -> dict:
        """转 trace 步骤（截断长字段，避免 steps_json 过大）"""
        out: dict[str, Any] = {"action": self.action_type}
        for k, v in (self.payload or {}).items():
            if isinstance(v, str) and len(v) > 80:
                out[k] = v[:80] + "…"
            else:
                out[k] = v
        return out


# ── 标记正则（与旧 chat_service 完全一致，兼容中英文括号；注释标注出处）──
_SEARCH_RE = re.compile(r"[\[【]\s*SEARCH\s*[\]】]\s*(.*?)(?:[\[【]\s*/SEARCH\s*[\]】]|$)", re.M | re.S)
# [RECALL]查询词[/RECALL]（Ariadne 模块 B，2026-09-04）：按需二跳联想检索标记；与 SEARCH 同构
# （兼容中英文/全半角括号、闭合标签可省略）；标记内允许「时间=YYYY-MM；查询」轻量前缀语法，
# 由 loop.run_recall_loop 解析，本层只做提取与剥离。
_RECALL_RE = re.compile(r"[\[【]\s*RECALL\s*[\]】]\s*(.*?)(?:[\[【]\s*/RECALL\s*[\]】]|$)", re.M | re.S)
# 生图标记（P0'，2026-09-10 容错）：模型常漏写 [/GEN_IMAGE] / [/IMG_TEXT]（现场 session 11 的
# 11521/11522 两条消息），旧「开+闭」成对正则提取失败 → 既不触发生图也不剥离标记，标记原样落库。
# 容错策略：闭合标签可选，且**闭合分支优先**（有闭合时语义与旧版逐字一致，含跨行画面描述）；
# 无闭合时按边界截断，绝不吞掉后续标记——
#   GEN_IMAGE：下一个标记（[ / 【）→ 段尾（空行）→ 文末（画面描述可能换行，故不以行尾为界）；
#   IMG_TEXT：下一个标记（[ / 【）→ 行尾 → 文末（提示词要求配文为 12 字内单行）。
# 双分支写在同一正则内，finditer/sub 单次调用即可兼容两种形态；正文提取统一走 _marker_body。
# P1-4（2026-09-16）：容忍全/半角方括号、标记内空白与大小写漂移（【GEN_IMAGE】/[ GEN_IMAGE ]），
# 避免变体标记漏剥把整段生图 prompt 留在可见正文里。
_GEN_IMAGE_RE = re.compile(
    r"[\[【]\s*GEN_IMAGE\s*[\]】](?:(.*?)[\[【]\s*/\s*GEN_IMAGE\s*[\]】]|(.*?)(?=[\[【]|\r?\n[ \t]*\r?\n|\Z))",
    re.S | re.IGNORECASE,
)
_IMG_TEXT_RE = re.compile(
    r"[\[【]\s*IMG_TEXT\s*[\]】](?:(.*?)[\[【]\s*/\s*IMG_TEXT\s*[\]】]|(.*?)(?=[\[【]|\r?\n|\Z))",
    re.S | re.IGNORECASE,
)
# 孤立闭合标签（开标签缺失/重复闭合的漏网产物）：任何情况下都不该出现在展示文本里
_IMG_ORPHAN_CLOSE_RE = re.compile(r"[\[【]\s*/\s*(?:GEN_IMAGE|IMG_TEXT)\s*[\]】]", re.IGNORECASE)
# 裸开标签（无正文/变体）：只用于「剥标记本身」的兜底，不吞后续正文
_IMG_OPEN_ONLY_RE = re.compile(r"[\[【]\s*/?\s*(?:GEN_IMAGE|IMG_TEXT)\s*[\]】]", re.IGNORECASE)
# 兼容英文/中文括号、闭合标签可省略（无闭合时取到行尾）；2026-08-14 修复 AI 输出【CAL_NOTE】无闭合导致不落库
_CAL_NOTE_RE = re.compile(r"[\[【]\s*CAL_NOTE\s*[\]】]\s*(.*?)(?:[\[【]\s*/CAL_NOTE\s*[\]】]|$)", re.M)
_MEMO_RE = re.compile(r"[\[【]\s*MEMO\s*[\]】]\s*(.*?)(?:[\[【]\s*/MEMO\s*[\]】]|$)", re.M)
# 小手机备注「标记完成」（批 G4，2026-09-26）：模型读小手机清单时，把已经结束（办完/过期）的条目
# 打成完成 —— [CAL_DONE]关键词[/CAL_DONE] / [MEMO_DONE]关键词[/MEMO_DONE]（兼容中英文括号、闭合可省到
# 行尾，与 CAL_NOTE/MEMO 同构；关键词只需能唯一认出清单里那一条，执行侧按片段 LIKE 匹配）。
# 两条标记共用 action_type=NOTE_DONE，靠 payload["type"] 区分日历/备忘（ToolRegistry 单点登记）。
_CAL_DONE_RE = re.compile(r"[\[【]\s*CAL_DONE\s*[\]】]\s*(.*?)(?:[\[【]\s*/CAL_DONE\s*[\]】]|$)", re.M)
_MEMO_DONE_RE = re.compile(r"[\[【]\s*MEMO_DONE\s*[\]】]\s*(.*?)(?:[\[【]\s*/MEMO_DONE\s*[\]】]|$)", re.M)
# [timer:20m] / 【计时器:30分钟】（与 promise_parser 同源，仅识别不执行）
_TIMER_RE = re.compile(
    r"[\[【]\s*(?:timer|计时器)\s*[:：]\s*\d+\s*(?:h|小时|m|min|分钟|s|秒)?\s*[\]】]",
    re.IGNORECASE,
)
# 【状态更新：…】（与 response_parser 同源，仅识别；正文剥离仍走 parse_response）
_STATUS_UPDATE_RE = re.compile(r"[「\[【]\s*状态更新\s*[:：]\s*(.*?)[」\]】]")
_DEVICE_OBSERVE_RE = re.compile(r"[\[【]\s*DEVICE_OBSERVE\s*[\]】]\s*(.*?)(?:[\[【]\s*/DEVICE_OBSERVE\s*[\]】]|$)", re.M | re.S)
_DEVICE_ACT_RE = re.compile(r"[\[【]\s*DEVICE_ACT\s*[\]】]\s*(.*?)(?:[\[【]\s*/DEVICE_ACT\s*[\]】]|$)", re.M | re.S)
_MOMENT_RE = re.compile(r"[\[【]\s*MOMENT\s*[\]】](.*?)[\[【]\s*/\s*MOMENT\s*[\]】]", re.S | re.I)
_MOMENT_STRIP_RE = re.compile(r"[\[【]\s*MOMENT\s*[\]】].*?(?:[\[【]\s*/\s*MOMENT\s*[\]】]|\Z)", re.S | re.I)
_MOMENT_CLOSE_RE = re.compile(r"[\[【]\s*/\s*MOMENT\s*[\]】]", re.I)
_MOMENT_NESTED_RE = re.compile(
    r"[\[【]\s*/?\s*(?:MOMENT|SEARCH|RECALL|GEN_IMAGE|IMG_TEXT|MEMO(?:_DONE)?|CAL_(?:NOTE|DONE)"
    r"|DEVICE_(?:OBSERVE|ACT)|timer|计时器|记忆|自述|状态更新|策略|推理|cron|mcp\.)", re.I,
)


def extract_moment(text: str) -> str | None:
    """Only a complete model decision can request a publication."""
    match = _MOMENT_RE.search(text or "")
    if match:
        content = match.group(1).strip()
        if 5 <= len(content) <= 1000 and not _MOMENT_NESTED_RE.search(content):
            return content
    return None


def strip_moment(text: str) -> str:
    return _MOMENT_CLOSE_RE.sub("", _MOMENT_STRIP_RE.sub("", text or "")).rstrip()

# MCP 工具标记（Phase 2，2026-08-26）：[mcp.<server>.<tool>]{JSON 参数}[/mcp.<server>.<tool>]
# 兼容全/半角方括号；args 建议 JSON 对象（非 JSON 时按文本兜底）。
# P4-B（2026-08-29）：闭合标签用反向引用 \1 强制与开始标签的 server.tool 一致，
# 避免 [mcp.a.tool1]{...}[/mcp.a.tool2] 这种不匹配标签也被当作同一工具调用。
_MCP_TOOL_RE = re.compile(
    r"[\[【]\s*mcp\.([A-Za-z0-9_.-]+)\s*[\]】]\s*(.*?)[\[【]\s*/mcp\.\1\s*[\]】]",
    re.S,
)


def extract_search(text: str) -> tuple[str, str | None]:
    """提取自主搜索标记，返回 (清理后文本, 查询词或None)；与旧 chat_service._extract_search 一致"""
    if not text:
        return text, None
    m = _SEARCH_RE.search(text)
    if not m:
        return text, None
    query = m.group(1).strip()
    clean = _SEARCH_RE.sub("", text).rstrip()
    return clean, query or None


def extract_recall(text: str) -> tuple[str, str | None]:
    """提取记忆联想检索标记，返回 (清理后文本, 检索词或 None)；与 extract_search 同构（模块 B）"""
    if not text:
        return text, None
    m = _RECALL_RE.search(text)
    if not m:
        return text, None
    query = (m.group(1) or "").strip()
    clean = _RECALL_RE.sub("", text).rstrip()
    return clean, query or None


def _marker_body(m: "re.Match[str]") -> str:
    """取「闭合/无闭合」双分支标记的正文（groups 里第一个非 None 分支；P0' 容错用）"""
    for g in m.groups():
        if g is not None:
            return g
    return ""


def _extract_done_match(text: str, pattern: "re.Pattern[str]") -> str | None:
    """提取 [CAL_DONE]/[MEMO_DONE] 的关键词（≤60 字）；无标记/空正文 → None（批 G4）"""
    if not text:
        return None
    m = pattern.search(text)
    if not m:
        return None
    return ((m.group(1) or "").strip()[:60]) or None


# ── P1-4（2026-09-16）：生图 prompt 只进 meta，绝不进可见 content ──────────────
# 配文（[IMG_TEXT]）提示词要求 12 字内；超过此长度与落库截断（io.py 60 字）同口径，
# 一律判为「不是配文」（防整段生图 prompt 被当配文上屏）。
_CAPTION_MAX_LEN = 60


def _norm_for_cmp(s: str) -> str:
    return re.sub(r"\s+", "", s or "")


def is_bare_image_prompt(visible: str, prompt: str | None) -> bool:
    """可见文本是否「就是生图 prompt 本身」（无独立文案/正文）。

    归一化去空白后完全相同、互为子串（≥8 字）、或 ≥70% 字符来自 prompt → 判为裸 prompt。
    prompt 缺失/为空 → 一律 False（不误伤正文）。
    """
    a = _norm_for_cmp(visible)
    b = _norm_for_cmp(prompt)
    if not a or not b:
        return False
    if a == b:
        return True
    if len(a) >= 8 and (a in b or b in a):
        return True
    try:
        from difflib import SequenceMatcher
        matched = sum(bl.size for bl in SequenceMatcher(None, a, b).get_matching_blocks())
        return matched / len(a) > 0.7
    except Exception:
        return False


def sanitize_image_prompt(prompt: str | None) -> str:
    """画面描述清洗：去掉混入的标记/闭合标签残片，保留描述正文（只进 meta，不上屏）。"""
    t = (prompt or "").strip()
    if not t:
        return ""
    t = _IMG_ORPHAN_CLOSE_RE.sub("", t)
    t = _IMG_OPEN_ONLY_RE.sub("", t)
    return t.strip()


def sanitize_image_caption(caption: str | None, prompt: str | None = None) -> str | None:
    """图片消息配文（[IMG_TEXT]）清洗：剥净标记残片；空配文或裸 prompt → None（前端不渲染配文）。

    绝不允许把生图 prompt 当作图片消息 content 落库（P1-4 核心约束）。
    配文提示词要求 12 字内，故超长（> _CAPTION_MAX_LEN，与落库截断同口径）一律判非配文。
    """
    if not caption:
        return None
    t = _IMG_ORPHAN_CLOSE_RE.sub("", caption)
    t = _IMG_OPEN_ONLY_RE.sub("", t).strip()
    if not t or len(t) > _CAPTION_MAX_LEN or is_bare_image_prompt(t, prompt):
        return None
    return t


def strip_image_residue(text: str) -> str:
    """兜底剥离无闭合/变体生图标记及其同行 prompt（展示/落库路径共用，P1-4）。

    与 extract_gen_image 的差异：不解析、只剥标记与「标记后同行描述」，用于任何
    可能把生图 prompt 暴露到可见文本的路径做最后一道清洗。
    """
    if not text:
        return text
    return re.sub(
        r"[\[【]\s*/?\s*(?:GEN_IMAGE|IMG_TEXT)\s*[\]】][^\n]*",
        "",
        text,
        flags=re.IGNORECASE,
    )


def extract_gen_image(text: str) -> tuple[str, str | None, str | None]:
    """提取生图标记，返回 (清理后的文本, 画面描述或None, 图片消息文案或None)。

    P0'（2026-09-10）：闭合标签可选——漏写 [/GEN_IMAGE]/[/IMG_TEXT] 时仍提取并剥离，
    返回值语义与截断规则（配文 60 字上限在落库侧）保持不变；孤立闭合标签一并清除。
    P1-4（2026-09-16）：先取画面描述，再对照它清洗配文（同一段文字不可能既是配文又是 prompt）；
    正文若剥完只剩 prompt 本身（无独立正文）则回退为空串（不允许裸 prompt 进可见 content）。
    """
    if not text:
        return text, None, None
    # 先解析画面描述：配文的「裸 prompt」判定必须拿它对照（否则 [IMG_TEXT] 里抄一遍
    # 同样的 prompt 会被当成人设文案落库 → 整段 prompt 上屏，P1-4 现场形态）
    m = _GEN_IMAGE_RE.search(text)
    prompt = sanitize_image_prompt(_marker_body(m).strip()) if m else ""
    img_text = None
    t = _IMG_TEXT_RE.search(text)
    if t:
        img_text = sanitize_image_caption(_marker_body(t).strip() or None, prompt or None)
        text = _IMG_TEXT_RE.sub("", text)
    elif "[IMG_TEXT]" in text:
        # 格式漂移告警（不改变行为）：有开标签却没提出正文，说明标记形态又变了
        _logger.warning("IMG_TEXT marker present but not extracted: %s", text[:80])
    if not m:
        if "[GEN_IMAGE]" in text:
            _logger.warning("GEN_IMAGE marker present but not extracted: %s", text[:80])
        if _IMG_ORPHAN_CLOSE_RE.search(text):
            text = _IMG_ORPHAN_CLOSE_RE.sub("", text).rstrip()
        return text, None, img_text
    clean = _GEN_IMAGE_RE.sub("", text)
    clean = _IMG_ORPHAN_CLOSE_RE.sub("", clean).rstrip()
    clean = strip_image_residue(clean).rstrip()  # P1-4：变体/无闭合标记残片兜底剥净
    if is_bare_image_prompt(clean, prompt):   # 剥完只剩 prompt → 无可见正文
        clean = ""
    return clean, prompt or None, img_text


def _base_date_or_today(base_date: str | None):
    """A30（2026-10-05）：评测基准日解析。``None`` ＝本机北京日期（与历史行为逐字节相同）。

    畸形值**直接抛**：评测传了个坏锚点却静默退回本机时钟，量出来的分数会看着正常、
    实则跟着日历漂移（同一道题今天绿后天红），这种错必须当场炸。
    """
    if base_date is None:
        return datetime.now(timezone(timedelta(hours=8))).date()
    try:
        # 不截断再解析：`2026-03-10x` 这类尾巴带脏字符的串必须炸，不能被 [:10] 悄悄洗成合法值
        return datetime.strptime(str(base_date), "%Y-%m-%d").date()
    except ValueError as e:
        raise ValueError(f"base_date 必须是 'YYYY-MM-DD'，收到 {base_date!r}") from e


def extract_cal_note(text: str, *, base_date: str | None = None) -> tuple[str, str] | None:
    """提取日历备注标记，返回 (YYYY-MM-DD, 内容)；无标记返回 None。日期省略=今天（北京时间）；与旧一致

    `base_date`（A30）：相对词（今天/明天/后天）与省略日期的**换算基准日**。
    缺省 None 维持原行为；带 `time_anchor` 的评测题必须显式传入，否则尺子跟着日历走。
    """
    if not text:
        return None
    m = _CAL_NOTE_RE.search(text)
    if not m:
        return None
    raw = m.group(1).strip()
    if not raw:
        return None
    today = _base_date_or_today(base_date)
    head = raw[:10]
    if len(head) == 10 and head[4] == "-" and head[7] == "-":
        note_date = head
        content = raw[11:].strip()
    elif raw[:2] in ("今天", "明天", "后天"):
        offset = {"今天": 0, "明天": 1, "后天": 2}[raw[:2]]
        note_date = (today + timedelta(days=offset)).isoformat()
        content = raw[2:].strip()
    else:
        note_date = today.isoformat()
        content = raw
    if not content:
        return None
    return note_date, content[:100]


def extract_memo(text: str) -> str | None:
    """提取备忘录标记，返回内容（≤80 字）；无标记返回 None；与旧 _extract_memo 一致

    A30 批 1：正文过写侧定形（app/memory/normalize.py），载荷形状与 parse_actions 同源。
    """
    from app.memory.normalize import normalize_memory_text
    if not text:
        return None
    m = _MEMO_RE.search(text)
    if not m:
        return None
    content = normalize_memory_text(m.group(1).strip())
    if not content:
        return None
    return content[:80]


def extract_cal_done(text: str) -> str | None:
    """提取日历项「标记完成」关键词（[CAL_DONE]关键词[/CAL_DONE]）；无标记 → None（批 G4）"""
    return _extract_done_match(text, _CAL_DONE_RE)


def extract_memo_done(text: str) -> str | None:
    """提取备忘项「标记完成」关键词（[MEMO_DONE]关键词[/MEMO_DONE]）；无标记 → None（批 G4）"""
    return _extract_done_match(text, _MEMO_DONE_RE)


def extract_status_update(text: str) -> str | None:
    """识别【状态更新：…】标记（仅识别，正文剥离仍走 response_parser）"""
    if not text:
        return None
    m = _STATUS_UPDATE_RE.search(text)
    if not m:
        return None
    v = m.group(1).strip()
    return v or None


def strip_status_update(text: str) -> str:
    """剥离【状态更新：…】标记（P2-1：response_parser 正文清理用，与 _STATUS_UPDATE_RE 同源）"""
    if not text:
        return text
    return _STATUS_UPDATE_RE.sub("", text).strip()


def parse_mcp_actions(text: str) -> list[AgentAction]:
    """解析 MCP 工具标记（[mcp.<server>.<tool>]{json}[/mcp.<server>.<tool>]）。

    返回 AgentAction 列表（action_type=完整工具名 mcp.{server}.{tool}，payload=参数对象）；
    参数非合法 JSON 时按文本兜底（{"text": ...}）。不剥离正文（剥离请走 strip_actions）。
    """
    if not text:
        return []
    out: list[AgentAction] = []
    for m in _MCP_TOOL_RE.finditer(text):
        tool = "mcp." + m.group(1)
        arg_str = (m.group(2) or "").strip()
        args: dict = {}
        if arg_str:
            try:
                parsed = json.loads(arg_str)
            except Exception:
                parsed = None
            if isinstance(parsed, dict):
                args = parsed
            else:
                args = {"text": arg_str}
        out.append(AgentAction(tool, args, m.group(0)))
    return out


def parse_actions(text: str, *, base_date: str | None = None) -> list[AgentAction]:
    """统一解析：把文本里所有已知动作标记解析为 AgentAction 列表（LLM 输出标记=声明动作）。

    - 同一标记出现多次时逐条记录；执行仍走旧提取函数（取首条），本函数用于 trace / 后续 Agent Loop；
    - 不剥离正文，剥离请用 strip_actions；
    - `base_date`（A30）只影响 CAL_NOTE 的相对日期换算，缺省 None＝原行为（评测锚点用）。
    """
    if not text:
        return []
    moment_text = extract_moment(text)
    moment_raw = _MOMENT_RE.search(text)
    text = strip_moment(text)
    actions: list[AgentAction] = []
    for m in _SEARCH_RE.finditer(text):
        q = m.group(1).strip()
        if q:
            actions.append(AgentAction(SEARCH, {"query": q}, m.group(0)))
    for m in _RECALL_RE.finditer(text):
        q = (m.group(1) or "").strip()
        if q:
            actions.append(AgentAction(RECALL, {"query": q[:80]}, m.group(0)))
    # P1-4：配文与画面描述必须对照判定——同一段文字既作 GEN_IMAGE 又作 IMG_TEXT 时，
    # 配文应按「裸 prompt」剔除（先取画面描述，再判配文）
    _gen_prompt: str | None = None
    _gm = _GEN_IMAGE_RE.search(text)
    if _gm:
        _gen_prompt = sanitize_image_prompt(_marker_body(_gm).strip()) or None
    for m in _IMG_TEXT_RE.finditer(text):
        t = sanitize_image_caption(_marker_body(m).strip() or None, _gen_prompt)
        if t:
            actions.append(AgentAction(IMG_TEXT, {"text": t}, m.group(0)))
    for m in _GEN_IMAGE_RE.finditer(text):
        p = sanitize_image_prompt(_marker_body(m).strip())
        if p:
            actions.append(AgentAction(GEN_IMAGE, {"prompt": p}, m.group(0)))
    for _done_pat, _done_kind in ((_CAL_DONE_RE, "calendar"), (_MEMO_DONE_RE, "memo")):
        for m in _done_pat.finditer(text):
            _kw = (m.group(1) or "").strip()
            if _kw:
                actions.append(AgentAction(NOTE_DONE, {"type": _done_kind, "match": _kw[:60]}, m.group(0)))
    for m in _CAL_NOTE_RE.finditer(text):
        cal = extract_cal_note(m.group(0), base_date=base_date)
        if cal:
            actions.append(AgentAction(CAL_NOTE, {"date": cal[0], "text": cal[1]}, m.group(0)))
    # A30 批 1：[MEMO] 载荷落库前过写侧定形（与 extract_memo 同源，三跑逐字一致）
    from app.memory.normalize import normalize_memory_text
    for m in _MEMO_RE.finditer(text):
        content = normalize_memory_text(m.group(1).strip())
        if content:
            actions.append(AgentAction(MEMO, {"text": content[:80]}, m.group(0)))
    for m in _TIMER_RE.finditer(text):
        actions.append(AgentAction(TIMER, {"tag": m.group(0)}, m.group(0)))
    for m in _DEVICE_OBSERVE_RE.finditer(text):
        _target = (m.group(1) or "").strip()
        if _target:
            actions.append(AgentAction(DEVICE_OBSERVE, {"target_app": _target[:120]}, m.group(0)))
    for m in _DEVICE_ACT_RE.finditer(text):
        try:
            import json as _json
            _obj = _json.loads((m.group(1) or "").strip())
            if isinstance(_obj, dict):
                actions.append(AgentAction(DEVICE_ACT, _obj, m.group(0)))
        except Exception:
            pass
    su = extract_status_update(text)
    if su:
        actions.append(AgentAction(STATUS_UPDATE, {"text": su}, text))
    # MCP 工具标记（Phase 2）：action_type=完整工具名，供按名路由到 ToolRunner
    actions.extend(parse_mcp_actions(text))
    if moment_text is not None:
        actions.append(AgentAction(MOMENT, {"text": moment_text}, moment_raw.group(0)))
    return actions


# 剥离顺序：SEARCH 允许无闭合到行尾，需先剥离避免吞掉后续标记；
# P0'：IMG_TEXT/GEN_IMAGE 的无闭合分支以「下一个标记」为界，故不会吞掉后面的 CAL_NOTE/MEMO；
# 末位 _IMG_ORPHAN_CLOSE_RE 清孤立闭合标签，保证展示文本零标记残留。
_STRIP_PATTERNS = [
    _SEARCH_RE, _RECALL_RE, _IMG_TEXT_RE, _GEN_IMAGE_RE, _CAL_DONE_RE, _MEMO_DONE_RE,
    _CAL_NOTE_RE, _MEMO_RE, _TIMER_RE,
    _MCP_TOOL_RE, _DEVICE_OBSERVE_RE, _DEVICE_ACT_RE, _IMG_ORPHAN_CLOSE_RE,
    _MOMENT_STRIP_RE, _MOMENT_CLOSE_RE,
]


def strip_actions(text: str) -> str:
    """统一剥离动作标记（SEARCH/GEN_IMAGE/IMG_TEXT/CAL_NOTE/MEMO/CAL_DONE/MEMO_DONE/timer）。

    P0'（2026-09-10）：GEN_IMAGE/IMG_TEXT 的开标签即便没有闭合标签也一律剥离，
    禁止 `[GEN_IMAGE]` / `[IMG_TEXT]` 字样残留到展示文本。
    状态更新/自述/记忆等 response_parser 链路标记不在此剥离（仍由 parse_response 处理）。
    """
    if not text:
        return text
    cleaned = strip_moment(text)
    for pat in _STRIP_PATTERNS:
        cleaned = pat.sub("", cleaned)
    return cleaned.rstrip()


def actions_to_steps(actions: list[AgentAction]) -> list[dict]:
    """AgentAction 列表 → trace steps_json（截断长字段）"""
    return [a.to_step() for a in actions]
