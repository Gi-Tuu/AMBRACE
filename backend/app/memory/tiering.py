"""分层衰减（M2-S2，2026-08-31，WikiSkill 式）：高置信持久、低置信可退化。

规则（纯函数，可单测；flag `memory_tiered_decay` 默认关，开启后列表、详情与结算同步生效）：
- 低置信推测（INFERRED/UNVERIFIED 且 reliability<0.4）：S×0.8 加速退化，防推测长期污染；
- 高价值（is_core 或 确认≥2 或 有意义记忆）：S 下限抬到 14 天，且保留率跌破阈值时
  **冷归档**（is_archived=True），确认升档不缩短原曲线的 3 天缓冲；
- 高可靠事实（FACT 且 reliability≥0.8）：S 下限抬到 S_MAX_DAYS（60）、上限 180；
- 其余：维持现状。

effective_strength_days 在读取和结算时**派生**使用，不改存量 strength_days——
因此无需回填迁移；cold archive 可逆（is_archived=False 即恢复）。
辅助脚本：scripts/diagnostics/memory_tiering_snapshot.py（快照/回滚 memories 关键字段）。
"""
from app.memory.constants import S_DEFAULT, S_MAX_DAYS, S_MIN_DAYS

_TIER_FLAG = "memory_tiered_decay"


def tiered_decay_on() -> bool:
    try:
        from app.flags.agent_flags import AGENT_FLAGS
        return bool(AGENT_FLAGS.get(_TIER_FLAG, False))
    except Exception:
        return False


def _fields(mem) -> tuple:
    epistemic = (getattr(mem, "epistemic_status", None) or "FACT").upper()
    reliability = getattr(mem, "reliability_score", None)
    # Missing evidence is not full trust; an explicit zero must stay zero.
    reliable = float(reliability) if reliability is not None else 0.0
    is_core = bool(getattr(mem, "is_core", False))
    confirmed = int(getattr(mem, "confirmation_count", 0) or 0)
    has_meaning = bool(getattr(mem, "why_it_matters", None))
    return epistemic, reliable, is_core, confirmed, has_meaning


def _reliable_fact(epistemic: str, reliable: float) -> bool:
    return epistemic == "FACT" and reliable >= 0.8


def is_high_confidence(mem) -> bool:
    """高置信 = 核心 / 确认≥2 / 有意义 / FACT 且高可靠（四者其一）。"""
    epistemic, reliable, is_core, confirmed, has_meaning = _fields(mem)
    return is_core or confirmed >= 2 or has_meaning or _reliable_fact(epistemic, reliable)


def _ordinary_strength(base: float, epistemic: str, reliable: float, *, high_value=False) -> float:
    if epistemic in ("INFERRED", "UNVERIFIED") and reliable < 0.4:
        return max(S_MIN_DAYS, base * 0.8)
    return max(base, 14.0) if high_value else base


def effective_strength_days(mem) -> float:
    """只派生本轮强度。确认、晋升或补充意义均不能覆盖更高的事实保底。"""
    base = float(getattr(mem, "strength_days", None) or S_DEFAULT)
    epistemic, reliable, is_core, confirmed, has_meaning = _fields(mem)
    if _reliable_fact(epistemic, reliable):
        return min(180.0, max(base, S_MAX_DAYS))
    return _ordinary_strength(base, epistemic, reliable,
                              high_value=is_core or confirmed >= 2 or has_meaning)


def confirmation_grace_strength(mem) -> float | None:
    """确认升档前的普通曲线。天然高可靠的事实一直走冷归档，无倒计时可补。"""
    epistemic, reliable, _, confirmed, _ = _fields(mem)
    if confirmed < 2 or _reliable_fact(epistemic, reliable):
        return None
    base = float(getattr(mem, "strength_days", None) or S_DEFAULT)
    return _ordinary_strength(base, epistemic, reliable)


def should_cold_archive(mem, *, tiered: bool | None = None) -> bool:
    """保留率跌破阈值时：高置信记忆直接冷归档（is_archived=True，可逆），不进删除倒计时。"""
    if tiered is None:
        tiered = tiered_decay_on()
    if not tiered:
        return False
    if getattr(mem, "delete_at", None) is not None:
        return False  # flag 开启前已进倒计时的记忆维持现路径（到期删除）
    return is_high_confidence(mem)
