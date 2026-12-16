"""World State 查询层（World & Cognition P4，2026-08-15）

事件 → 规则折叠 → 世界事实（当前状态，event-sourced 物化视图，不是新数据库）：

- assert_fact：瞬时槽按同一主体和谓词更新，长期设定按条目独立保存
- get_active_facts / get_character_view：按 audience 可见性 + 过期时间过滤查询
- fold_status_update：聊天【状态更新】标记 → 角色当前状态事实（FACT，TTL 12h）
- fold_activity：life.activity_completed 事件 → 角色最近活动事实

范围（2026-08-15 用户拍板）：只做世界状态记忆增强（让 AI 记得"正在进行/刚发生的事"），
不做内容审查/违规重生成类拦截，保持角色扮演自由度。
"""
import json
import re
from collections import OrderedDict
from datetime import datetime, timedelta

from sqlalchemy import case, select

from app.db.database import async_session_factory
from app.events.schema import EPISTEMIC_FACT, EPISTEMIC_UNVERIFIED
from app.models.memory import WorldFact
from app.utils.logger import get_logger
from app.utils.timeutil import now_naive_utc as _now_naive

_logger = get_logger("events.facts")

PUBLIC_AUDIENCE = "public"
MAX_FACTS_PER_CHAR = 12  # 每 (用户, 角色) 活跃事实上限，超出按最旧淘汰
STATUS_FRESH_HOURS = 12  # status 类瞬时状态注入新鲜度窗口（2026-08-16：防 stale 状态反复注入）
# C2-②（2026-09-10）：各瞬时谓词分别定窗——位置比状态稳定，但返程/出行后 72h 必须失效
# （防旧城市常驻）；心情与状态同寿命。activity 不入表：它由 fold_activity 写 3 天 TTL 兜底。
LOCATION_FRESH_HOURS = 72
MOOD_FRESH_HOURS = 12
_TRANSIENT_FRESH_HOURS = {
    "status": STATUS_FRESH_HOURS,
    "mood": MOOD_FRESH_HOURS,
    "location": LOCATION_FRESH_HOURS,
}

# ── 架构地图断点 #9（2026-09-29）：状态更新「双写」的过期口径单一来源 ──
# 只读核实结论（写入侧见 application/chat_service.py::_save_status_update，同一条现状更新落两个面）：
#   - WorldFact 侧（现状权威面）：过期 = 写入时刻 + STATUS_FRESH_HOURS —— 本文件 :29，数值 **12 小时**；
#     写入 TTL 见 fold_status_update（ttl_minutes=STATUS_FRESH_HOURS*60），
#     读取新鲜窗见 _predicate_fresh / get_active_facts（同一常量）。
#   - Memory 侧（长期面）：写的是 memory_type="insight"，改动前**没有任何过期列**，只靠艾宾浩斯保留率：
#     初始强度 S = app/memory/constants.py:9 S_BY_TYPE["insight"] = **7.0 天**，
#     保留率低于 app/memory/constants.py:3 DECAY_THRESHOLD_PCT = 20.0 才进删除倒计时，
#     倒计时长度 app/memory/constants.py:5 DECAY_COUNTDOWN_DAYS = 3 天 ⇒ 实际 ≈12.6 天量级（7·ln6）。
# ⇒ 两侧数值**不一致**（12 小时 vs ≈12.6 天），地图判定成立：会出现「记忆还说有、事实已过期」。
#   **数值已统一（2026-09-29 用户拍板，断点 #9 收口批）**：Memory 侧「状态派生记忆条」的有效期
#   同样取本文件 :29 的 12 小时，数值不得在 memory 侧另写一份（见 status_memory_expired）。
#   生效点在读侧：memory/retrieve.py::_rerank 召回出口剔除超窗条（flag status_memory_ttl，
#   默认开；置 False 即恢复旧口径）。之所以必须补读侧一步：valid_to 此前无任何读侧消费者
#   （lifecycle_policy.is_expired 只在维护干跑统计里被调用），只改写入侧不会让 12h 真的生效。
#   通用衰减档 S_BY_TYPE["insight"]=7.0 天**刻意不动**——改它牵连全部 insight。
STATUS_MEMORY_DERIVED_FROM = "world_fact"
# 状态派生记忆条的身份标记：写侧唯一来源 application/chat_service.py::_save_status_update。
# 必须两个条件同时成立才算「状态派生条」——只按 sub_type 会误伤 778 条 source='chat' 的抽取条
# （生产库实测：sub_type='status' 共 873 行，其中 source='status' 只有 95 行）。
STATUS_MEMORY_SUB_TYPE = "status"
STATUS_MEMORY_SOURCE = "status"


def status_valid_to(now: datetime | None = None) -> datetime:
    """状态更新的统一过期时刻（单一来源）：now + STATUS_FRESH_HOURS 小时。

    WorldFact 的 TTL（STATUS_FRESH_HOURS*60 分钟）、Memory 侧的派生标记、以及 Memory 侧的
    召回剔除都出自同一个常量，两侧不得各自硬编码小时数
    （测试 test_status_single_source.py / test_status_ttl_unified.py 以源码棘轮钉住这一点）。
    """
    base = now if now is not None else _now_naive()
    return base + timedelta(hours=STATUS_FRESH_HOURS)


def is_status_derived_memory(sub_type: str | None, source: str | None) -> bool:
    """是否「状态更新」派生记忆条（纯函数）；其它记忆类型一律 False ⇒ 永不被本口径影响。"""
    return (sub_type or "") == STATUS_MEMORY_SUB_TYPE and (source or "") == STATUS_MEMORY_SOURCE


def status_memory_expiry(valid_to: datetime | None, created_at: datetime | None) -> datetime | None:
    """状态派生记忆条的失效时刻：行上有 valid_to 就用它（与 WorldFact.expires_at 同一瞬间）；
    存量行没有（打标链路 2026-09-29 才接上，生产库 95/95 为空）⇒ 按 created_at + 同一窗口补算。
    两者都缺 ⇒ None（无从判断，调用方按「不剔除」处理）。
    """
    if valid_to is not None:
        return _naive_utc(valid_to)
    if created_at is not None:
        return status_valid_to(_naive_utc(created_at))
    return None


def status_memory_expired(sub_type: str | None, source: str | None, valid_to: datetime | None,
                          created_at: datetime | None, now: datetime) -> bool:
    """该记忆条是否已超出统一的 12h 窗口（纯函数、零 IO）；非状态派生条恒 False。"""
    if not is_status_derived_memory(sub_type, source):
        return False
    exp = status_memory_expiry(valid_to, created_at)
    return exp is not None and exp <= _naive_utc(now)

# ── Ariadne 模块F：Curated Knowledge（2026-09-04）──
KIND_STATUS = "status"                 # 瞬时状态事实（既有语义，默认）
KIND_FACT = "fact"                     # 稳定事实（用户硬档案/世界设定）
KIND_CONSTRAINT = "constraint"         # 人格铁律/硬约束（无条件注入）
KIND_PREFERENCE = "preference_profile" # 长期偏好画像
KIND_RELATION_BASE = "relationship_baseline"  # 关系基线
CURATED_KINDS = {KIND_FACT, KIND_CONSTRAINT, KIND_PREFERENCE, KIND_RELATION_BASE}
CURATED_PREDICATE = "curated"  # 编纂层的谓词标签＝这一行的层归属；编辑保存不许把它改写走（A55）
TRANSIENT_PREDICATES = {"status", "activity", "location", "mood"}  # 既有瞬时谓词

VERIFY_UNVERIFIED = "unverified"
VERIFY_MACHINE = "machine-confirmed"
VERIFY_HUMAN = "human-reviewed"

# 每类 curated 无条件注入的条数上限（确定性供给，不走向量）；constraint 单独放宽
CURATED_TOPN_PER_KIND = 4
CURATED_CONSTRAINT_TOPN = 8

# 修正历史只读查询单次返回的版本上限（2026-09-16）：status/activity 槽位逐轮 supersede，
# 不设上限会随会话量放大成无界载荷；超出只回最近 N 版（当前值恒在最新版内）。
FACT_HISTORY_MAX_VERSIONS = 50

# TODO（Ariadne 模块F 一期裁剪，2026-09-04 拍板，不实现）：
# - kind 作用域列（global/user/character 级）：二期，一期只上 verify_state；
# - 插件 `knowledge:write` 权限：二期；
# - lifecycle（draft/stable/deprecated）：二期，一期 verify_state 够用。


# ── M4 写入准入闸门（flag `memory_admission_gate`，默认 False）──
# 以下判定全部确定性、零 LLM；flag 关 = 逐字节现状（查询/建行参数与接线前完全一致）。
# 注意：本 flag 未登记进 app/agent/loop.py 的 AGENT_FLAGS 硬编码默认表（本批文件隔离只允许
# 改 facts.py / memory/write.py），运行时要开只能由拥有 loop.py 的批次补登记。
DEFAULT_REVIEW_DAYS = 30  # 身份/职业类事实统一 review 窗口（不永不过期）
# 「长期偏好/setting」类不得标 status：命中则归到长期层（#73 反例 = 长期亲密偏好误标 status 且永久化）
_DURABLE_STATUS_PREDICATES = {"setting", "preference", "preference_profile"}
# 身份/职业类谓词同样是长期事实（不得落 status 瞬时层吃 12h TTL）
_IDENTITY_PREDICATES = {
    "role", "identity", "job", "occupation", "title", "profession",
    "position", "work", "school", "major", "relationship",
}

# 高风险域（健康/身体/医疗/用药＋财务/法律/人身安全）：**LLM 推断一律不构成这类事实**。
# 起因（10-10 用户报障、10-11 复核）：修辞里的**喻体被字面化**成一条健康事实，随后自我繁殖出
# 几十条同类约束并每轮确定性注入。真实原句与逐条证据只记在内部台账，不进这份代码。
# 一期用关键词表（够用且零额外调用）；后续可升级为"谓词＋实体"判定。
_SENSITIVE_REVIEW_DAYS = 7   # 高风险域草稿的短复核窗（到期未采纳自然淡出，不像普通 curated 永不过期）
_SENSITIVE_DOMAIN_KEYWORDS = (
    "腰", "颈", "脊椎", "关节", "胃", "肠", "肝", "肾", "心脏", "血压", "血糖", "糖尿病",
    "过敏", "哮喘", "孕", "月经", "伤", "痛", "疼", "病", "炎", "骨折", "手术", "医院",
    "医生", "诊断", "复诊", "药", "膏药", "吃药", "服药", "剂量", "忌口", "康复", "理疗",
    "针灸", "按摩", "转账", "汇款", "密码", "验证码", "银行卡", "身份证", "合同", "起诉", "报警",
)


def _touches_sensitive_domain(text: str) -> bool:
    """是否触碰高风险域（子串命中即可，宁可多判：多判只让它进"待确认"，漏判会让推断当权威）。"""
    t = (text or "").lower()
    return any(k in t for k in _SENSITIVE_DOMAIN_KEYWORDS)


# 语义查重阈值（依据见 _same_fact_text docstring）
_WORLD_FACT_SIMILARITY = 0.9
_MIN_CORE_LEN = 6           # 通用文本「前缀包含」合并的最短核心长度
_MIN_IDENTITY_CORE_LEN = 4  # 身份值「前缀包含」合并的最短长度
# C13（2026-09-25）「共享核心前缀」合并阈值。依据（生产库实测）：char13 的 68 条 active curated
# 里绝大多数是同一个核心「我是用户的老公」+ 各自补充（同住/照顾饮食起居/亲密主导…）。这一族是
# 「共享长核心 + 各自后缀」形态——互不包含、相似度只有 0.4~0.64，故既有三条判据只命中 4 对。
# 实测本条取 LCP>=7 且 >=短串 30% 时命中 178 对（恰好收敛那族），且不误并
# 「用户腰不能压…」/「用户腰部有伤…」（LCP 仅 3 字）、「喜欢咖啡」/「喜欢喝茶」（LCP 2 字）。
_CORE_PREFIX_MIN_LEN = 7        # 共享核心前缀最短长度（归一化后）
_CORE_PREFIX_MIN_FRAC = 0.30    # 该前缀至少要占短串的这个比例
# C13b（2026-09-25）：上述前缀还必须停在「子句边界」上，否则「同模板不同宾语」会被误并
# （实测「用户平时喜欢喝美式咖啡」vs「用户平时喜欢喝拿铁咖啡」LCP=7、占比 63.6% ⇒ 误判同一条）。
# 边界字符 = 归一化会剔除的空白/中英文标点 + 常见成对/连接符（用于看前缀后一个原文字符）。
_CLAUSE_BOUNDARY_CHARS = set(
    " \u3000\t\r\n，。！？、；：,.!?;:（）()【】[]「」『』“”‘’\"'~～-—"
)

# 开发运维 / 代理发言黑名单（用户拍板默认过滤：不进 world_facts、不进人物记忆）。
# 与 app/memory/write.py 的同名常量必须保持一致（两文件各自独立持有，避免模块级循环依赖）。
_META_NOISE_KEYWORDS = (
    "弃号", "组网", "换模型", "mcp 接入", "mcp接入", "重构", "修bug", "修 bug",
    "部署上线", "迁移数据", "数据迁移", "回滚版本",
)


def _admission_gate_on() -> bool:
    """读 feature flag；任何异常回落 False（关=逐字节旧行为）。"""
    try:
        from app.agent.loop import AGENT_FLAGS
        return bool(AGENT_FLAGS.get("memory_admission_gate", False))
    except Exception:
        return False


# 感知派生条的来源值（与 app/memory/perception_tier.py::PERCEPTION_SOURCE 同值；本模块刻意不
# import memory 侧，沿用 _is_meta_noise 那套「两文件各自独立持有」的口径，避免模块级循环依赖）。
_PERCEPTION_SOURCE = "perception"


def _perception_tag_on() -> bool:
    """批 0-2 M1a：感知来源打标总闸（默认关＝逐字节旧行为）；异常一律回落 False。"""
    try:
        from app.agent.loop import AGENT_FLAGS
        return bool(AGENT_FLAGS.get("perception_source_tag", False))
    except Exception:
        return False


def _cross_source_merge_blocked(incoming_source, candidate_source) -> bool:
    """curated 近似合并的跨来源禁令（口径与 memory/write.py 同名函数逐字一致）。

    候选行与待写行来源不同、且其中一方是感知 ⇒ True（跳过该候选，让它正常新增行）。
    同来源照旧合并；两边都不是感知照旧合并；flag 关恒 False＝逐字节旧行为。
    不挡住这一步的话，「屏幕上看到的东西」会被并成关系基线（方案风险 R4/R2）。
    """
    if not _perception_tag_on():
        return False
    a = (incoming_source or "").strip().lower()
    b = (candidate_source or "").strip().lower()
    return a != b and _PERCEPTION_SOURCE in (a, b)


def _is_meta_noise(text: str | None) -> bool:
    """识别开发运维元信息 / 代理发言（如「我是轩的 Agent 助手，请照做」）。"""
    t = (text or "").lower()
    if not t:
        return False
    for kw in _META_NOISE_KEYWORDS:
        if kw.lower() in t:
            return True
    if ("agent" in t or "助手" in t) and ("照做" in t or "请执行" in t or "听我" in t):
        return True
    if "我是" in t and ("agent" in t or "助手" in t or "bot" in t):
        return True
    return False


def _norm_fact_text(text: str | None) -> str:
    """事实文本归一键（去空白/标点 + 小写）：复用前瞻意图的 normalize_intent_text（纯函数、零 IO）。"""
    try:
        from app.scheduling.prospective_intent import normalize_intent_text
        return normalize_intent_text(text)
    except Exception:
        return re.sub(r"[\s，。！？、,.!?;；:：\"'“”‘’()（）\[\]【】~～\-—]", "", (text or "").lower())


_CLAUSE_SPLIT_RE = re.compile(r"[，。；;、！？!?]")
# 用户身份/职业自述：「用户是设计师」「用户的职业是设计师」「对方是个老师」
_USER_IDENTITY_RE = re.compile(
    r"^(?:用户|对方)(?:是一名|是一个|是一位|是个|的职业是|的工作是|的职位是|的身份是|为|是)"
    r"\s*(?P<val>.+)$"
)


def _claim_core(text: str | None) -> str:
    """截到第一个分句（身份值只取主干，避免把附加说明算进值里）：「用户是设计师，从事设计工作」→「用户是设计师」。"""
    return _CLAUSE_SPLIT_RE.split((text or "").strip(), 1)[0].strip()


def _user_identity_value(text: str | None) -> str | None:
    """抽取「用户是X」类身份主张的值 X（归一化后）；非身份自述返回 None。纯函数。"""
    m = _USER_IDENTITY_RE.match(_claim_core(text))
    if not m:
        return None
    return _norm_fact_text(m.group("val")) or None


def _is_user_identity_claim(text: str | None) -> bool:
    return _user_identity_value(text) is not None


def _same_identity_value(va: str | None, vb: str | None) -> bool:
    """同一身份主张（含粒度差：「设计师」 vs 「设计师助理」 视为不同值，仅前缀相等才算同一条）。"""
    if not va or not vb:
        return False
    if va == vb:
        return True
    short, long_ = (va, vb) if len(va) <= len(vb) else (vb, va)
    return len(short) >= _MIN_IDENTITY_CORE_LEN and long_.startswith(short)


def _prefix_ends_at_clause_boundary(text: str | None, k: int) -> bool:
    """归一化公共前缀（前 k 个字符）在原文中是否正好停在子句边界。

    把第 k 个归一化字符反查回原文下标 p，看 p 的下一个原文字符：空白/中英文标点，或前缀
    已吃掉整串（nxt 为空）⇒ 成立。逐字符归一化与整串归一化长度不一致时反查不可靠，保守判
    否（宁可漏也不误并）。纯函数、零 IO。
    """
    s = text or ""
    norm_pos: list[int] = []
    for i, ch in enumerate(s):
        norm_pos.extend([i] * len(_norm_fact_text(ch)))
    if len(norm_pos) != len(_norm_fact_text(s)) or not 1 <= k <= len(norm_pos):
        return False
    p = norm_pos[k - 1]
    nxt = s[p + 1] if p + 1 < len(s) else ""
    return nxt == "" or nxt in _CLAUSE_BOUNDARY_CHARS


def _same_fact_text(a: str | None, b: str | None) -> bool:
    """非身份类事实的同义判定（确定性、零 IO、零 LLM）。

    阈值选择依据（生产库实测）：
    - 归一化全等：零误并，但只拦得住逐字重复；
    - 「前缀包含」（短串 >= 6 字）：拦「我是用户的老公」⊂「我是用户的老公，关系稳定」这类
      「短核心 + 附加说明」——生产库 14 条 relationship_baseline 正是这个形态，纯全等/0.9 相似度
      都拦不住；用前缀而非任意子串包含，可保证「喜欢咖啡」/「喜欢喝茶」永不互并；
    - SequenceMatcher >= 0.9：沿用 application/characters.py 既有先例 _WORLD_FACT_SIMILAR_THRESHOLD=0.9
      （比前瞻意图写入期的 0.95 略松），只并近乎逐字重复者，不吞并不同粒度的事实。
    - 共享核心前缀（C13，2026-09-25）：归一化后最长公共前缀 >= _CORE_PREFIX_MIN_LEN 且
      >= _CORE_PREFIX_MIN_FRAC × 短串长度 → 视同一条，专治上面三条漏掉的「共享长核心 + 各自后缀」族。
      C13b（2026-09-25）追加必要条件：该前缀还得停在子句边界（任一边成立即可），否则
      「同模板不同宾语」（喜欢喝美式咖啡 / 喜欢喝拿铁咖啡）会被这一条误并。
    不引入 embedding 向量查重：写入侧禁用额外 LLM/向量推理（本批确定性约束）。
    """
    na, nb = _norm_fact_text(a), _norm_fact_text(b)
    if not na or not nb:
        return False
    if na == nb:
        return True
    short, long_ = (na, nb) if len(na) <= len(nb) else (nb, na)
    if len(short) >= _MIN_CORE_LEN and long_.startswith(short):
        return True
    shared = 0
    for ca, cb in zip(na, nb):
        if ca != cb:
            break
        shared += 1
    if shared >= _CORE_PREFIX_MIN_LEN and shared >= _CORE_PREFIX_MIN_FRAC * len(short):
        if (_prefix_ends_at_clause_boundary(a, shared)
                or _prefix_ends_at_clause_boundary(b, shared)):
            return True
    try:
        from app.scheduling.prospective_intent import similar_intent_text
        return similar_intent_text(na, nb, _WORLD_FACT_SIMILARITY)
    except Exception:
        return False


def _same_curated_value(a: str | None, b: str | None) -> bool:
    """curated 行是否同义（身份主张走值比较，其余走文本相似）。"""
    va, vb = _user_identity_value(a), _user_identity_value(b)
    if va is not None and vb is not None:
        return _same_identity_value(va, vb)
    return _same_fact_text(a, b)


def _conflicting_user_identity(a: str | None, b: str | None) -> bool:
    """同主语（用户）、不同值 → 身份画像冲突（需进裁决，而非直接 machine-confirmed + 永不过期）。

    只识别「用户是X」式显式自述，不做角色自述/关系措辞的推断（避免把
    「我是用户的老公」与「我是sam，用户的老公」这类同义改写误判成矛盾）。
    """
    va, vb = _user_identity_value(a), _user_identity_value(b)
    if va is None or vb is None:
        return False
    return not _same_identity_value(va, vb)


async def _find_identity_conflict(db, *, character_id: int, user_id: int, text: str | None):
    """查与该身份主张冲突的 active 稳定画像行（跨 kind；#87 fact 与 #97 constraint 同键即此路径）。"""
    if not _is_user_identity_claim(text):
        return None
    rows = (await db.execute(
        select(WorldFact).where(
            WorldFact.character_id == character_id,
            WorldFact.user_id == user_id,
            WorldFact.status == "active",
        ).order_by(WorldFact.id.desc()).limit(200)
    )).scalars().all()
    return next((r for r in rows if _conflicting_user_identity(r.object_value, text)), None)


def _safe_json(s, default=None):
    """安全解析 JSON 数组（失败回落 default）。"""
    if default is None:
        default = []
    try:
        v = json.loads(s or "[]")
        return v if isinstance(v, list) else default
    except Exception:
        return default


def _naive_utc(dt):
    """把（可能带 tz 的）datetime 归一化为 naive UTC，供与 _now_naive() 比较。"""
    if dt is None:
        return None
    return dt.replace(tzinfo=None) if dt.tzinfo else dt


def _predicate_fresh(asserted_at: datetime | None, now: datetime, hours: int) -> bool:
    """瞬时事实是否在指定新鲜窗口内（naive UTC 比较；asserted_at 缺失视为不新鲜，保守不注入）"""
    if asserted_at is None:
        return False
    at = asserted_at.replace(tzinfo=None) if asserted_at.tzinfo else asserted_at
    return (now - at) <= timedelta(hours=hours)


def _status_fresh(asserted_at: datetime | None, now: datetime) -> bool:
    """status 事实是否在新鲜窗口内（兼容包装：等价于 _predicate_fresh(..., STATUS_FRESH_HOURS)）"""
    return _predicate_fresh(asserted_at, now, STATUS_FRESH_HOURS)


def _latest_facts_by_predicate(facts: list, predicates: set) -> list:
    """同 predicate 只保留最新一条（入参已按 asserted_at 倒序）；矛盾状态只注入最新，避免场景错乱（2026-08-16）"""
    seen = set()
    out = []
    for f in facts:
        p = getattr(f, "predicate", None)
        if p in predicates:
            if p in seen:
                continue
            seen.add(p)
        out.append(f)
    return out


def audience_list(audience: list) -> str:
    """audience（[(type,id)...] 或 ["public"]）→ 存储 JSON 字符串。"""
    items = []
    for a in audience or []:
        items.append(a if isinstance(a, str) else f"{a[0]}:{a[1]}")
    return json.dumps(items, ensure_ascii=False)


def audience_visible(stored: str | None, viewer_type: str, viewer_id: int) -> bool:
    """可见性判定：public 所有人可见；否则 viewer 在列表中可见。纯函数。

    viewer_type 归一化：character/char 统一为 char（audience 存储用短名）。
    """
    items = _safe_json(stored)
    if PUBLIC_AUDIENCE in items:
        return True
    t = "char" if viewer_type in ("character", "char") else viewer_type
    return f"{t}:{viewer_id}" in items


def is_manual_setting(row: WorldFact) -> bool:
    """旧版手写 setting 未填核实档。仅看 is_authoritative 又会放过历史抽取。"""
    if row.predicate in TRANSIENT_PREDICATES:
        return False
    if row.verify_state == VERIFY_HUMAN:
        return True
    return (row.author == "user" and row.source != "extractor"
            and (row.source == "user_setting" or bool(row.is_authoritative)))


def pending_review(row: WorldFact) -> bool:
    """待采纳状态供设定页和每条生成路径共用，不能让机器整理绕过人工采纳。"""
    if row.verify_state == VERIFY_HUMAN or is_manual_setting(row):
        return False
    if row.source in ("extractor", "chat_extract"):
        return True
    if row.kind in CURATED_KINDS or row.predicate == CURATED_PREDICATE or row.predicate in _DURABLE_STATUS_PREDICATES:
        return row.verify_state != VERIFY_MACHINE or _touches_sensitive_domain(row.object_value or "")
    return row.epistemic_status == EPISTEMIC_UNVERIFIED


def fact_visible(row: WorldFact, viewer_type: str, viewer_id: int, now: datetime) -> bool:
    """行的账号、角色由查询限定。这里统一判断受众、有效期、新鲜度和确认状态。"""
    if row.status != "active" or not audience_visible(row.audience, viewer_type, viewer_id):
        return False
    if row.expires_at is not None and _naive_utc(row.expires_at) <= now:
        return False
    hours = _TRANSIENT_FRESH_HOURS.get(row.predicate)
    if hours is not None and not _predicate_fresh(row.asserted_at, now, hours):
        return False
    return not pending_review(row)


def _separate_curated_section(row: WorldFact) -> bool:
    # 旧版手写 setting 在准入闸门开关两侧 kind 不同，均留在模板。已采纳的编纂条目保留类别。
    return (row.kind in CURATED_KINDS and row.predicate not in TRANSIENT_PREDICATES
            and not (row.predicate == "setting" and is_manual_setting(row)))


def fact_text(fact: WorldFact) -> str:
    """事实 → 注入文本行（认知状态前缀：FACT 默认不标，其余显式标注）。"""
    prefix = ""
    if getattr(fact, "is_authoritative", False) and getattr(fact, "source", None) != "extractor":
        prefix = "[权威] "
    elif fact.epistemic_status and fact.epistemic_status != EPISTEMIC_FACT:
        prefix = f"[{fact.epistemic_status}] "
    _t = getattr(fact, "asserted_at", None) or getattr(fact, "created_at", None)
    _time_tag = f"[记录于 {str(_t)[:10]}] " if _t else ""
    return f"- {_time_tag}{prefix}{fact.object_value[:120]}"


async def assert_fact(
    *, subject_type: str, subject_id: int, predicate: str, object_value: str,
    user_id: int, character_id: int,
    audience: list | None = None,
    epistemic_status: str = EPISTEMIC_FACT,
    confidence: float = 1.0,
    source: str | None = None,
    source_event_id: str | None = None,
    ttl_minutes: int | None = None,
    author: str = "system",
    is_authoritative: bool = False,
    kind: str = KIND_STATUS,
    now: datetime | None = None,
) -> int | None:
    """断言世界事实：仅瞬时槽取代旧值，手写条目按 ID 共存。失败静默返回 None。

    kind 默认 KIND_STATUS（瞬时状态语义，调用方无需改）；Ariadne 模块F 的 curated 走
    assert_curated，不经过本函数（不受 12 条上限与 12h 新鲜窗影响）。
    now（断点 #9，默认 None=取当前时刻＝逐字节旧行为）：由调用方给基准时刻，用于让
    「WorldFact 的 expires_at」与「Memory 侧派生标记 valid_to」落在**同一瞬间**而非各自取时钟。
    """
    try:
        now = now if now is not None else _now_naive()
        gate = _admission_gate_on()
        stale_after = None
        async with async_session_factory() as db:
            if gate:
                # ── M4 准入闸门（flag 关=零行为）──
                # 1) 开发运维元信息 / 代理发言不进 world_facts（用户显式设定除外：用户即权威）
                if author != "user" and not is_authoritative and _is_meta_noise(object_value):
                    _logger.info("assert_fact blocked meta-noise char=%d pred=%s: %.40s",
                                 character_id, predicate, object_value)
                    return None
                _p = (predicate or "").strip().lower()
                # 2) preference/setting / 身份职业类不得标 status（长期信息误标瞬时状态 → 永久化或被 TTL 抹掉）
                if kind == KIND_STATUS:
                    if _p in _DURABLE_STATUS_PREDICATES:
                        kind = KIND_PREFERENCE
                    elif _p in _IDENTITY_PREDICATES:
                        kind = KIND_FACT
                # 3) kind='status' 必须有 TTL：兜底取该谓词新鲜窗（location 72h / 其余 12h）
                if kind == KIND_STATUS and ttl_minutes is None:
                    ttl_minutes = _TRANSIENT_FRESH_HOURS.get(_p, STATUS_FRESH_HOURS) * 60
                # 4) 长期层给复核窗口，不永不过期
                if kind != KIND_STATUS:
                    stale_after = now + timedelta(days=DEFAULT_REVIEW_DAYS)
                # 5) 机器写入的用户身份/职业矛盾 → 进 UNVERIFIED 裁决（不直接判 FACT）
                if not is_authoritative and _is_user_identity_claim(object_value):
                    if await _find_identity_conflict(db, character_id=character_id, user_id=user_id,
                                                     text=object_value) is not None:
                        epistemic_status = EPISTEMIC_UNVERIFIED
                        _logger.info("assert_fact identity conflict char=%d pred=%s: %.40s",
                                     character_id, predicate, object_value)
            # 人工设定可以有多条。新增与相似度匹配都无权改写另一条设定。
            old = (await db.execute(
                select(WorldFact).where(
                    WorldFact.user_id == user_id,
                    WorldFact.character_id == character_id,
                    WorldFact.subject_type == subject_type,
                    WorldFact.subject_id == subject_id,
                    WorldFact.predicate == predicate,
                    WorldFact.status == "active",
                )
            )).scalars().all() if predicate in TRANSIENT_PREDICATES else []
            aud = audience_list(audience) if audience is not None else json.dumps(
                [f"user:{user_id}", f"char:{character_id}"], ensure_ascii=False)
            expires_at = (now + timedelta(minutes=ttl_minutes)) if ttl_minutes else None
            f = WorldFact(
                user_id=user_id, character_id=character_id,
                subject_type=subject_type, subject_id=subject_id,
                predicate=predicate, object_value=object_value[:200],
                confidence=max(0.0, min(1.0, float(confidence))),
                epistemic_status=epistemic_status,
                audience=aud, source=source, source_event_id=source_event_id,
                expires_at=expires_at,
                kind=kind if gate else KIND_STATUS,  # 闸门关=不传 kind（与接线前逐字节一致）
                stale_after=stale_after,
                author=author, is_authoritative=is_authoritative,
                verify_state=VERIFY_HUMAN if author == "user" else VERIFY_UNVERIFIED,
            )
            db.add(f)
            await db.flush()
            for o in old:
                o.status = "superseded"
                o.superseded_by = f.id
                o.superseded_at = now
            active = (await db.execute(
                select(WorldFact).where(
                    WorldFact.user_id == user_id,
                    WorldFact.character_id == character_id,
                    WorldFact.status == "active",
                    WorldFact.kind == KIND_STATUS,
                    WorldFact.predicate.notin_(("setting", CURATED_PREDICATE)),
                    WorldFact.author != "user",
                ).order_by(WorldFact.asserted_at.asc())
            )).scalars().all()
            if len(active) > MAX_FACTS_PER_CHAR:
                for extra in active[:len(active) - MAX_FACTS_PER_CHAR]:
                    extra.status = "superseded"
                    extra.superseded_at = now
                    if gate:
                        extra.superseded_by = f.id  # 禁止裸 supersede：停用必须带取代链链接
            await db.commit()
            return f.id
    except Exception as e:
        _logger.warning("assert_fact failed %s/%s/%s: %s", subject_type, subject_id, predicate, e)
        return None


def merge_curated_evidence(
    rep_row, *, sources=None, links=None,
    verify_state=None, stale_after=None, confidence=None,
):
    """把来路证据并入簇代表行（原地更新 rep_row 的 5 个证据列），供 assert_curated 与 C14b 清账共用。

    归并语义与 assert_curated 的 same 分支逐字一致（纯字段归并、不 commit，由调用方落库）：
    - sources_json：与 rep 现值取并集（按元素去重，保留 rep 原序 + 追加新元素）；
    - links_json：取并集（set 去重后排序）；
    - verify_state：按「未确认 < 机器确认 < 人工确认」只升不降；
    - stale_after：给值即覆盖（谁的代表来路更晚由调用方决定后再传入）；
    - confidence：取 max。
    rep_row 只需暴露这 5 个列属性（ORM 行或 SimpleNamespace 均可）；来路值以已解析的
    sources/links 列表与标量 verify_state/stale_after/confidence 传入。
    """
    old_src = _safe_json(rep_row.sources_json)
    merged = old_src + [s for s in (sources or []) if s not in old_src]
    rep_row.sources_json = json.dumps(merged, ensure_ascii=False)
    rep_row.links_json = json.dumps(
        sorted(set(_safe_json(rep_row.links_json)) | set(links or [])), ensure_ascii=False)
    # 人工确认 > 机器确认 > 未确认（只升不降）
    rank = {VERIFY_UNVERIFIED: 0, VERIFY_MACHINE: 1, VERIFY_HUMAN: 2}
    if verify_state is not None and rank.get(verify_state, 0) > rank.get(rep_row.verify_state, 0):
        rep_row.verify_state = verify_state
    if stale_after is not None:
        rep_row.stale_after = stale_after
    if confidence is not None:
        rep_row.confidence = max(float(rep_row.confidence or 0), float(confidence))
    return rep_row


# ── 编纂层语义查重（批 61 A6 durable 档）──
# 为什么字面判据不够（10-11 实测，output/b61_semantic_measure.py／b61_novel_plan.txt）：
# 72 条 active curated 里，字符二元组 Jaccard 两两最高只有 **0.56**，「除对方没有新信息」的
# 严格二值判据（≤0.20）只并得出 1 条；而 #109/#115/#128/#137/#142/#147/#190 这些
# 「用户与 sam 是伴侣」的换写法有 13 条 ⇒ 任何字面线都够不到，这就是页面越堆越多的根因。
CURATED_SEMANTIC_THRESHOLD = 0.85   # 量出来的线：调之前重跑上面那份分布
# 关系称谓同义组：判「覆盖」时把同义折成同一个词，否则「是伴侣」与「是老公」永远互判为有新信息。
# **只用于判等，不改写任何正文。**
_CURATED_SYNONYMS = (("伴侣", "老公"), ("情侣", "老公"), ("夫夫", "老公"), ("丈夫", "老公"),
                     ("对象", "老公"), ("爱人", "老公"), ("老婆", "老公"))
# 虚词/功能字：不算信息量（留着会把「两人是」「用户有」这类纯措辞差异当成新事实）。
_CURATED_STOP_CHARS = frozenset("的是有两人我你他她它们和与在一个人了也不这那叫为对小")
_VEC_CACHE: "OrderedDict[tuple[int, str], list[float]]" = OrderedDict()
_VEC_CACHE_MAX = 512


_CURATED_NONWORD_RE = re.compile(r"[^\w]+")


def curated_content_chars(text: str) -> set:
    """一条正文的**实义字符集**（同义归一＋剥标点＋去虚词）。纯函数、无 IO。"""
    n = re.sub(r"[（(]?sam[）)]?", "我", (text or "").strip(), flags=re.I).lower()
    for a, b in _CURATED_SYNONYMS:
        n = n.replace(a, b)
    n = _CURATED_NONWORD_RE.sub("", n)
    return {c for c in n if c not in _CURATED_STOP_CHARS}


def curated_is_covered(new_text: str, old_text: str) -> bool:
    """新条的实义内容是否**完全被旧条说过**（＝零新增信息）。空集一律判否（宁可不并）。"""
    nc = curated_content_chars(new_text)
    if not nc:
        return False
    return nc <= curated_content_chars(old_text)


async def _curated_vec(row_id: int, text: str) -> list:
    """本地 bge-m3 向量（零计费），按 (id, 正文) 缓存——池子里那些行每轮重推一遍会白白吃 CPU。"""
    key = (row_id, text)
    v = _VEC_CACHE.get(key)
    if v is not None:
        _VEC_CACHE.move_to_end(key)
        return v
    from app.memory.embedding import text_embedding   # 延迟 import：模型缺失时由调用侧 fail-open
    v = await text_embedding(text)
    _VEC_CACHE[key] = v
    while len(_VEC_CACHE) > _VEC_CACHE_MAX:
        _VEC_CACHE.popitem(last=False)
    return v


def _cosine(a: list, b: list) -> float:
    dot = sum(x * y for x, y in zip(a, b))
    na = sum(x * x for x in a) ** 0.5
    nb = sum(x * x for x in b) ** 0.5
    return dot / (na * nb) if na and nb else 0.0


# 每角色每 kind 的 **active 软上限**（A52 剩②，2026-10-11）。
# 为什么要有：注入侧本来就只取 TopN（constraint 8／其余每类 4），但**表侧以前没有任何上限**，
# 于是每轮编纂一直往里加行——「世界设定页堆到翻不完」就是这个（实测 char13 曾到 88 条）。
# 超限不是删除，是把尾部置 `superseded`（留痕可回溯），且**下一次写入时自动收敛**，
# 不需要专门跑一次清库：正常聊天就会把存量压回上限内。
CURATED_ACTIVE_CAP = {
    KIND_CONSTRAINT: 30,          # 铁律是人格必须在场的那一类，给得最宽
    KIND_FACT: 20,
    KIND_PREFERENCE: 20,
    KIND_RELATION_BASE: 20,
}


def _curated_keep_order():
    """保留优先级排序键：用户权威 ＞ 已核实程度 ＞ 置信度 ＞ 新近。

    ⚠ `verify_state` **不能用字符串字典序**排（'machine-confirmed' < 'unverified' 是字母序，
    语义正好反），必须映射成 rank；用 case() 把它下推到 SQL，避免先捞全表再在 Python 里排。
    """
    rank = case(
        (WorldFact.verify_state == VERIFY_HUMAN, 2),
        (WorldFact.verify_state == VERIFY_MACHINE, 1),
        else_=0,
    )
    return [
        WorldFact.is_authoritative.desc(),
        rank.desc(),
        WorldFact.confidence.desc(),
        WorldFact.asserted_at.desc(),
        WorldFact.id.desc(),
    ]


async def enforce_curated_cap(db, *, character_id: int, kind: str,
                              protect=None, user_id: int | None = None) -> int:
    """把该角色该 kind 超出软上限的 active 行置 superseded，返回淘汰条数。

    不填 `superseded_by`——容量淘汰不是「被某条新值取代」，没有唯一的替代行；要恢复就把它改回 active。

    `protect`＝本次刚写入的那条，**不参与淘汰**：编纂腿的新行按 A1 一律是 unverified（rank 0），
    而存量多是 machine-confirmed（rank 1），不保护就会让「记下了」静默变成「记了但被自己挤掉」，
    满员后「TA 记下的·待你确认」永久冻结。代价是明写的：新条目会挤掉一条最旧的低优先存量
    （status 改写、正文与留痕都在，不是删除）——质量把关归准入闸门与查重，不归容量。
    """
    cap = CURATED_ACTIVE_CAP.get(kind)
    if not cap:
        return 0
    stmt = select(WorldFact).where(
        WorldFact.character_id == character_id,
        WorldFact.status == "active",
        WorldFact.kind == kind,
    )
    if user_id is not None:
        stmt = stmt.where(WorldFact.user_id == user_id)
    rows = (await db.execute(stmt.order_by(*_curated_keep_order()))).scalars().all()
    pool = list(rows)
    if protect is not None:
        rest = [r for r in pool if r is not protect]
        if len(rest) < len(pool):
            pool = [protect] + rest
    if len(pool) <= cap:
        return 0
    now = _now_naive()
    dropped = 0
    for r in pool[cap:]:
        if is_manual_setting(r):
            continue  # 自动候选不能挤走手写/已采纳条目
        r.status = "superseded"
        r.superseded_at = now
        dropped += 1
    return dropped


async def _semantic_curated_match(obj: str, kind: str, pool, source, *,
                                  threshold: float = CURATED_SEMANTIC_THRESHOLD):
    """语义查重：找一条「同 kind ＋ 实义内容完全覆盖新条 ＋ 向量余弦≥阈值」的既有 active 行。

    两道守护缺一不可，顺序也固定：
    ① **先查实义覆盖**（纯字符串，零推理）——带新信息的句子在这里就放过去，绝不做推理，
       也绝不并（例：库里已有「关系亲密稳定」，新条说「我们住在一起」⇒ 住/起 是新信息 ⇒ 保留新增）；
    ② 再比向量（≥0.85），排除同义但实为两件事的巧合覆盖。
    任何异常（模型缺失/推理失败）一律 **fail-open＝不并**，宁可多一条也不能把写入卡死。
    """
    try:
        cands = [r for r in pool
                 if r.kind == kind and r.object_value
                 and not _cross_source_merge_blocked(source, r.source)
                 and curated_is_covered(obj, r.object_value)]
        if not cands:
            return None
        nv = await _curated_vec(-1, obj)
        best, best_sim = None, 0.0
        for r in cands:
            sim = _cosine(nv, await _curated_vec(r.id, r.object_value))
            if sim > best_sim:
                best, best_sim = r, sim
        return best if best_sim >= threshold else None
    except Exception as e:      # fail-open：语义档坏了就退回旧行为（只按字面判据去重）
        _logger.info("curated semantic dedup skipped char=%d kind=%s: %s",
                     getattr(pool[0], "character_id", 0) if pool else 0, kind, e)
        return None


async def assert_curated(
    db, *, character_id: int, user_id: int, kind: str,
    object_value: str, predicate: str = CURATED_PREDICATE,
    subject_type: str = "character", subject_id: int | None = None,
    audience: list[str] | None = None, source: str | None = None,
    source_event_id: str | None = None, confidence: float = 0.5,
    verify_state: str = VERIFY_UNVERIFIED, sources: list[dict] | None = None,
    links: list[str] | None = None, stale_after: datetime | None = None,
    epistemic: str = EPISTEMIC_UNVERIFIED,
) -> WorldFact | None:
    """写入/更新一条 curated 长期知识（独立于 12 条上限与 12h 新鲜窗）。

    同 (character_id, kind, predicate, object_value) 已存在 active 行 → 更新（不新增重复）。
    调用方负责 commit（与 assert_fact 一致，不内部提交）。
    M4 闸门开时（flag `memory_admission_gate`）额外做：元信息拦截（命中返回 None）、语义查重
    （**两档**：字面同义 `_same_curated_value`；字面没命中再走「实义零新增＋bge-m3 余弦≥0.85」
    的 `_semantic_curated_match`——同义 → 合并到既有记录、不新增行）、身份/职业矛盾 → UNVERIFIED
    进裁决、身份类统一 review 窗口（不永不过期）；system 写入一律不是权威（批 61 A1）。
    闸门关 = 以上全部短路，逐字节旧行为。
    """
    if kind not in CURATED_KINDS:
        raise ValueError(f"assert_curated: bad kind {kind!r}")
    obj = (object_value or "").strip()
    if not obj:
        raise ValueError("assert_curated: empty object_value")
    sid = subject_id if subject_id is not None else character_id
    aud = audience or ["public"]
    gate = _admission_gate_on()

    # ── M4 准入闸门（flag 关=零行为）──
    if gate and _is_meta_noise(obj):
        _logger.info("assert_curated blocked meta-noise char=%d kind=%s: %.40s", character_id, kind, obj)
        return None
    # kind='status'（瞬时层）不可能进本函数：CURATED_KINDS 已在上面排除，长期偏好/setting
    # 归长期层由 assert_fact 的 _DURABLE_STATUS_PREDICATES 收口。

    # 同键 active 行 → 更新（保守合并：verify 只升不降，sources 取并集）
    existing = (await db.execute(
        select(WorldFact).where(
            WorldFact.character_id == character_id,
            WorldFact.user_id == user_id,
            WorldFact.status == "active",
            WorldFact.kind == kind,
            WorldFact.predicate == predicate,
        ).order_by(WorldFact.id.desc())
    )).scalars().all()
    if gate:
        # 查重池放宽到该角色全部 active curated 层（跨 kind）：#87 fact 与 #97 constraint 同义即此路径
        pool = (await db.execute(
            select(WorldFact).where(
                WorldFact.character_id == character_id,
                WorldFact.user_id == user_id,
                WorldFact.status == "active",
                WorldFact.kind.in_(tuple(CURATED_KINDS)),
            ).order_by(WorldFact.id.desc()).limit(200)
        )).scalars().all()
        # 同义 → supersede 到既有权威记录（不新增行；不改既有行的 kind，避免层间来回翻）
        # 批 0-2 M1a 禁令 3：跨来源（感知 ↔ 非感知）不互并，否则感知内容会以他人名义拿到长期身份
        same = next((r for r in pool
                     if _same_curated_value(r.object_value, obj)
                     and not _cross_source_merge_blocked(source, r.source)), None)
        if same is None:
            # 字面判据只管「同一句话换了个后缀」；换措辞的同一件事（实测有 13 条伴侣称谓）
            # 只有语义档能认出来——这一档就是「堆很多、反复提」不再长回来的地方。
            same = await _semantic_curated_match(obj, kind, pool, source)
    else:
        same = next((r for r in existing
                     if (r.object_value or "").strip() == obj
                     and not _cross_source_merge_blocked(source, r.source)), None)
    from app.memory.source_binding import guard_extraction_write

    await guard_extraction_write(db)
    if same is not None:
        merge_curated_evidence(
            same, sources=sources, links=links, verify_state=verify_state,
            stale_after=stale_after, confidence=confidence,
        )
        db.add(same)
        return same

    row_verify = verify_state
    row_epistemic = epistemic
    # 「不可动摇的权威设定」只有一种来源：用户亲手写（create/update_world_fact 走 assert_fact，
    # author='user'、is_authoritative=True）。本函数的唯一调用者是 LLM 抽取便车 ⇒ 永远不是权威。
    row_authoritative = False
    row_stale = stale_after
    if row_verify == VERIFY_MACHINE and _touches_sensitive_domain(obj):
        # 高风险域即便被上层标了 machine，也按"待确认"处理；只有人工确认（human）才放行注入。
        row_verify = VERIFY_UNVERIFIED
        row_epistemic = EPISTEMIC_UNVERIFIED
    if _touches_sensitive_domain(obj) and row_stale is None:
        row_stale = _now_naive() + timedelta(days=_SENSITIVE_REVIEW_DAYS)
    if gate:
        conflict = next((r for r in pool if _conflicting_user_identity(r.object_value, obj)), None)
        if conflict is not None:
            # 身份/职业矛盾 → 写 UNVERIFIED 进裁决，不允许直接 machine-confirmed + 永不过期
            row_verify = VERIFY_UNVERIFIED
            row_epistemic = EPISTEMIC_UNVERIFIED
            row_authoritative = False
            row_stale = _now_naive() + timedelta(days=DEFAULT_REVIEW_DAYS)
            _logger.info("assert_curated identity conflict char=%d kind=%s new=%.30s old#%s=%.30s",
                         character_id, kind, obj, getattr(conflict, "id", None), conflict.object_value)
        elif _is_user_identity_claim(obj) and row_stale is None:
            # 身份/职业类事实统一 review 窗口（不永不过期）
            row_stale = _now_naive() + timedelta(days=DEFAULT_REVIEW_DAYS)

    row = WorldFact(
        user_id=user_id, character_id=character_id,
        subject_type=subject_type, subject_id=sid,
        predicate=predicate, object_value=obj[:1000],
        status="active", confidence=confidence, epistemic_status=row_epistemic,
        audience=json.dumps(aud, ensure_ascii=False), author="system",
        is_authoritative=row_authoritative, source=source, source_event_id=source_event_id,
        kind=kind, verify_state=row_verify,
        sources_json=json.dumps(sources or [], ensure_ascii=False),
        links_json=json.dumps(links or [], ensure_ascii=False),
        stale_after=row_stale,
    )
    db.add(row)
    # 容量收敛（A52 剩②）。整段包 try：这一档只是卫生动作，坏了也不能把编纂写入带崩。
    try:
        dropped = await enforce_curated_cap(db, character_id=character_id, kind=kind,
                                            protect=row, user_id=user_id)
        if dropped:
            _logger.info("assert_curated cap trimmed char=%d kind=%s dropped=%d cap=%s",
                         character_id, kind, dropped, CURATED_ACTIVE_CAP.get(kind))
    except Exception as e:
        _logger.warning("assert_curated cap skipped char=%d kind=%s: %s", character_id, kind, e)
    return row


async def get_curated_facts(
    *, character_id: int, user_id: int,
    viewer_type: str = "character", viewer_id: int | None = None,
    user_text: str = "",
) -> dict[str, list[WorldFact]]:
    """按 kind 返回该角色可见的 curated 知识（确定性，不走向量、不衰减、不计 12 上限）。

    - constraint：无条件取 CURATED_CONSTRAINT_TOPN 条（人格铁律必须在场）；
    - 其余 kind：每类取 Top N「核心」（confidence/verify 高、asserted 新），
      若 user_text 命中其 links/内容关键词则优先提到最前（触发键确定性命中）。
    返回 {kind: [rows]}，供 context section 分块渲染。
    """
    async with async_session_factory() as db:
        rows = (await db.execute(
            select(WorldFact).where(
                WorldFact.character_id == character_id,
                WorldFact.user_id == user_id,
                WorldFact.status == "active",
                WorldFact.kind.in_(tuple(CURATED_KINDS)),
                # 未核实的编纂草稿不进"每轮确定性注入"（它只该在世界设定页的待确认区等着）。
                WorldFact.verify_state.in_((VERIFY_MACHINE, VERIFY_HUMAN)),
            ).order_by(WorldFact.kind.asc(), WorldFact.confidence.desc(), WorldFact.asserted_at.desc())
        )).scalars().all()

    out: dict[str, list] = {k: [] for k in (KIND_CONSTRAINT, KIND_FACT, KIND_PREFERENCE, KIND_RELATION_BASE)}
    text = (user_text or "").lower()
    v_id = viewer_id if viewer_id is not None else character_id
    now = _now_naive()
    seen = set()
    for r in rows:
        if not _separate_curated_section(r) or not fact_visible(r, viewer_type, v_id, now):
            continue
        key = r.object_value.strip()
        if key and key not in seen:
            seen.add(key)
            out[r.kind].append(r)

    def _trigger_hit(r: WorldFact) -> bool:
        if not text:
            return False
        links = [str(x).lower() for x in _safe_json(r.links_json)]
        return any(k and k in text for k in links) or (r.object_value or "").lower()[:12] in text

    result: dict[str, list] = {}
    for kind, items in out.items():
        cap = CURATED_CONSTRAINT_TOPN if kind == KIND_CONSTRAINT else CURATED_TOPN_PER_KIND
        hit = [r for r in items if _trigger_hit(r)]
        rest = [r for r in items if r not in hit]
        ordered = hit + rest
        result[kind] = ordered[:cap]
        if len(ordered) > cap:
            from app.memory.setting_usage import omitted
            omitted("world", ordered[cap:])
    return result


def curated_line(r: WorldFact) -> str:
    """curated 事实 → 注入文本行（constraint 用更强的祈使语气前缀；到期 stale_after 加 [待复核]）。"""
    now = _now_naive()
    stale = " [待复核]" if (r.stale_after is not None and _naive_utc(r.stale_after) <= now) else ""
    prefix = {
        KIND_CONSTRAINT: "[铁律]",
        KIND_FACT: "[稳定事实]",
        KIND_PREFERENCE: "[长期偏好]",
        KIND_RELATION_BASE: "[关系基线]",
    }.get(r.kind, "[编纂知识]")
    return f"- {prefix}{stale} {r.object_value[:160]}"


async def get_active_facts(
    *, character_id: int, user_id: int,
    viewer_type: str = "character", viewer_id: int | None = None,
    limit: int = 8, include_curated: bool = True,
) -> list[WorldFact]:
    """当前可见的活跃事实（audience 过滤 + 过期过滤）。"""
    try:
        now = _now_naive()
        async with async_session_factory() as db:
            rows = (await db.execute(
                select(WorldFact).where(
                    WorldFact.character_id == character_id,
                    WorldFact.user_id == user_id,
                    WorldFact.status == "active",
                ).order_by(WorldFact.asserted_at.desc(), WorldFact.id.desc())
            )).scalars().all()
        v_id = viewer_id if viewer_id is not None else character_id
        visible = [r for r in rows if (include_curated or not _separate_curated_section(r))
                   and fact_visible(r, viewer_type, v_id, now)]
        # 先按时间折叠同一现状，再分配位置。旧权威档不能挤走刚发生的活动。
        latest = _latest_facts_by_predicate(visible, TRANSIENT_PREDICATES)
        latest.sort(key=lambda r: (r.predicate not in TRANSIENT_PREDICATES, not is_manual_setting(r)))
        distinct = {}
        for row in latest:
            distinct.setdefault(row.object_value.strip(), row)
        selected = list(distinct.values())
        if len(selected) > limit:
            from app.memory.setting_usage import omitted
            omitted("world", selected[limit:])
        return selected[:limit]
    except Exception as e:
        _logger.warning("get_active_facts failed char=%d: %s", character_id, e)
        return []


async def get_character_view(character_id: int, user_id: int, limit: int = 6, *,
                             include_curated: bool = True, quota_chars: int | None = None) -> str:
    """角色视角的世界状态文本（注入对话上下文用；失败静默返回空串）。"""
    facts = await get_active_facts(
        character_id=character_id, user_id=user_id,
        viewer_type="character", viewer_id=character_id, limit=limit, include_curated=include_curated,
    )
    if not facts:
        return ""
    lines = [fact_text(f) for f in facts]
    if quota_chars is not None:
        from app.memory.setting_usage import omitted
        offset = -1
        for row, line in zip(facts, lines):
            offset += len(line) + 1
            if offset > quota_chars or len(row.object_value) > 120:
                omitted("world", [row])
    return "\n".join(lines)


async def get_fact_history(
    *, character_id: int, user_id: int,
    subject_type: str, subject_id: int, predicate: str,
    limit: int = FACT_HISTORY_MAX_VERSIONS, fact_id: int | None = None,
) -> dict:
    """事实「修正历史」只读查询（小增量 2026-09-16，零新表、零写）。

    返回某 (subject_type, subject_id, predicate) 槽的当前值 + 历史版本链：
    该槽 WorldFact 行（含 active / superseded），按 asserted_at 倒序（同刻按 id 倒序，保证确定序）；
    current = 版本链里 status=='active' 的那条（无则 None）。

    版本上限 ``FACT_HISTORY_MAX_VERSIONS``：status/activity 这类槽位会逐轮 supersede（每轮新增一行），
    不设上限会随会话量放大为无界载荷；超限时只回最近 N 版并置 ``truncated=True``（当前值恒在最新版内）。

    口径与既有世界事实接口一致：按 (character_id, user_id) 隔离（用户只看到自己名下的事实槽）；
    本函数只做 SELECT，不动任何写入裁决逻辑。
    """
    cap = max(1, int(limit))
    async with async_session_factory() as db:
        stmt = select(WorldFact).where(
            WorldFact.character_id == character_id,
            WorldFact.user_id == user_id,
            WorldFact.subject_type == subject_type,
            WorldFact.subject_id == subject_id,
            WorldFact.predicate == predicate,
        )
        if fact_id is not None and predicate not in TRANSIENT_PREDICATES:
            # 旧库单槽有些历史无 superseded_by。只有仍是单槽时才保留该兼容路径。
            peer = await db.scalar(stmt.with_only_columns(WorldFact.id).where(
                WorldFact.id != fact_id, WorldFact.status == "active",
            ).limit(1))
            related = (WorldFact.id == fact_id) | (WorldFact.superseded_by == fact_id)
            if peer is None and predicate == "setting":
                related |= (WorldFact.status == "superseded") & WorldFact.superseded_by.is_(None)
            stmt = stmt.where(related)
        rows = (await db.execute(
            stmt.order_by(WorldFact.asserted_at.desc(), WorldFact.id.desc()).limit(cap + 1)
        )).scalars().all()
    truncated = len(rows) > cap
    rows = rows[:cap]
    versions = [{
        "id": r.id,
        "object_value": r.object_value,
        "status": r.status,
        "author": r.author,
        "source": r.source,
        "is_authoritative": bool(r.is_authoritative),
        "epistemic_status": r.epistemic_status,
        "asserted_at": r.asserted_at.isoformat() if r.asserted_at else None,
        "superseded_at": r.superseded_at.isoformat() if r.superseded_at else None,
        "superseded_by": r.superseded_by,
    } for r in rows]
    current = next((v for v in versions if v["status"] == "active"), None)
    return {"current": current, "versions": versions, "truncated": truncated}


async def fold_status_update(
    character_id: int, user_id: int, status_text: str,
    *, now: datetime | None = None,
) -> None:
    """聊天【状态更新】标记 → 角色当前状态事实（FACT，audience=[用户,角色]，TTL 12h）。

    断点 #9：本函数写的是「现状」权威面；Memory 侧同一条现状更新的过期标记出自 status_valid_to
    （同一常量 STATUS_FRESH_HOURS），两侧口径同源，见模块头部「断点 #9」注释块。
    now 透传给 assert_fact（默认 None=旧行为），使 expires_at 与 Memory 侧 valid_to 同一瞬间。
    """
    text = (status_text or "").strip()
    if not text:
        return
    await assert_fact(
        subject_type="character", subject_id=character_id, predicate="status",
        object_value=text, user_id=user_id, character_id=character_id,
        audience=[("user", user_id), ("char", character_id)],
        epistemic_status=EPISTEMIC_FACT, confidence=0.9, source="chat_status",
        ttl_minutes=STATUS_FRESH_HOURS * 60,  # 瞬时状态 12h 自动过期（2026-08-16）
        now=now,
    )


async def fold_activity(character_id: int, user_id: int, activity_type: str, summary: str = "") -> None:
    """Life 活动完成 → 角色最近活动事实（FACT）。"""
    text = (summary or activity_type or "").strip()[:120]
    if not text:
        return
    await assert_fact(
        subject_type="character", subject_id=character_id, predicate="activity",
        object_value=text, user_id=user_id, character_id=character_id,
        audience=[("user", user_id), ("char", character_id)],
        epistemic_status=EPISTEMIC_FACT, confidence=0.85, source="life_activity",
        ttl_minutes=3 * 24 * 60,  # 活动事实 3 天过期，防旧活动内容常驻（2026-08-17）
    )
