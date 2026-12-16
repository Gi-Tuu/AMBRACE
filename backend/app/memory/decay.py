"""记忆衰减：艾宾浩斯遗忘曲线（R=exp(-Δt/S)）惰性结算 + 阈值倒计时删除。

2026-08-05 改造：原恒定 3%-5%/日复合衰减改为指数遗忘——
保留率 R = exp(-Δt / S)，S 为记忆强度（天），importance = R * 120；
每次强化（写入查重命中/检索命中）S 递增、遗忘变慢，符合艾宾浩斯复习间隔递增规律。
"""
import math
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

from sqlalchemy import select

from app.db.database import async_session_factory
from app.memory import tiering
from app.models.memory import Memory
from app.utils.logger import get_logger
from app.memory.constants import (
    DECAY_THRESHOLD_PCT, DECAY_COUNTDOWN_DAYS, DECAY_MAX_PCT, S_DEFAULT,
)

from app.utils.timeutil import now_naive_utc as _now_naive

_logger = get_logger("memory.decay")


def retention_pct(dt_days: float, strength_days: float) -> float:
    """艾宾浩斯保留率：R=exp(-Δt/S)，×120 得百分比重要度并钳制 [0, DECAY_MAX_PCT]，展示与结算共用"""
    s = float(strength_days or S_DEFAULT)
    return min(DECAY_MAX_PCT, max(0.0, math.exp(-dt_days / s) * DECAY_MAX_PCT))


@dataclass(frozen=True, slots=True)
class DecayPolicy:
    tiered: bool
    active_only: bool

    @classmethod
    def current(cls):
        from app.memory.service import _active_status_required
        return cls(tiering.tiered_decay_on(), _active_status_required())


@dataclass(frozen=True, slots=True)
class DecaySnapshot:
    importance: float
    strength_days: float
    elapsed_days: float | None
    frozen: bool


def decay_snapshot(mem, now: datetime, policy: DecayPolicy) -> DecaySnapshot:
    """同一时点的只读投影，保留未舍入分数给星级、排序和结算。"""
    strength = (tiering.effective_strength_days(mem) if policy.tiered
                else float(mem.strength_days or S_DEFAULT))
    score = float(mem.importance or 0)
    if (mem.is_locked or mem.is_pinned or getattr(mem, "is_archived", False)
            or mem.delete_at is not None or mem.memory_type == "working_state"
            or (policy.active_only and getattr(mem, "status", "active") not in (None, "active"))):
        return DecaySnapshot(score, strength, None, True)
    base = mem.last_reinforce_at or mem.decay_base_at or mem.created_at
    if base is None:
        return DecaySnapshot(score, strength, None, False)
    if base.tzinfo is not None:
        base = base.astimezone(timezone.utc).replace(tzinfo=None)
    if now.tzinfo is not None:
        now = now.astimezone(timezone.utc).replace(tzinfo=None)
    elapsed = (now - base).total_seconds() / 86400.0
    if elapsed > 0:
        score = retention_pct(elapsed, strength)
    return DecaySnapshot(score, strength, elapsed, False)


async def _apply_decay(db, mem, now=None, *, policy=None) -> bool:
    """艾宾浩斯惰性结算。返回 True 表示已删除（到期倒计时结束）。

    结算不是强化：这里不刷新 last_reinforce_at。pct 从固定 base 计算天然幂等（重跑同值）；
    一旦在结算路径刷新基准，下一轮就只结算「距上次结算」的 6 小时（S=7 天时 pct≈115.8），
    全表 importance 被反复顶回近满值、遗忘曲线停摆，且失败重跑不再幂等。
    真实强化路径（service.reinforce / 手动复习 / ai_rating apply）才更新 last_reinforce_at。
    is_pinned 不参与。
    """
    from app.memory.service import delete_memory
    if mem.is_pinned or mem.is_locked or getattr(mem, "is_archived", False):
        return False
    now = now or _now_naive()
    policy = policy or DecayPolicy.current()
    if mem.delete_at is not None:
        if now >= mem.delete_at:
            # M1-S11：decay_deleted_count（kind=deleted，回答"事件 3 天是否删得过快"）
            from app.memory.observability import obs_event
            obs_event(getattr(mem, "character_id", None), "decay_deleted_count",
                      {"memory_type": mem.memory_type, "importance": float(mem.importance or 0)},
                      kind="deleted")
            await delete_memory(mem.id)
            return True
        return False
    view = decay_snapshot(mem, now, policy)
    if view.frozen:
        return False
    if view.elapsed_days is None:
        mem.last_reinforce_at = now
        await db.commit()
        return False
    if view.elapsed_days <= 0:
        return False
    pct = view.importance
    mem.importance = pct
    if pct < DECAY_THRESHOLD_PCT:
        if tiering.should_cold_archive(mem, tiered=policy.tiered):
            # 确认转冷归档不能吃掉原有的 3 天缓冲。按固定起点推算，不重置倒计时。
            previous = tiering.confirmation_grace_strength(mem)
            if previous is not None and retention_pct(
                view.elapsed_days - DECAY_COUNTDOWN_DAYS, previous
            ) >= DECAY_THRESHOLD_PCT:
                await db.commit()
                return False
            # M2-S2：高置信记忆不进删除倒计时——直接冷归档（可逆：is_archived=False 恢复）
            mem.is_archived = True
            await db.commit()
            from app.memory.observability import obs_event
            obs_event(getattr(mem, "character_id", None), "decay_deleted_count",
                      {"memory_type": mem.memory_type, "retention_pct": round(pct, 1)},
                      kind="cold_archived")
            return True
        mem.delete_at = now + timedelta(days=DECAY_COUNTDOWN_DAYS)
        # M1-S11：decay_deleted_count（kind=countdown_set，进入 3 天删除倒计时）
        try:
            from app.memory.observability import obs_event
            obs_event(getattr(mem, "character_id", None), "decay_deleted_count",
                      {"memory_type": mem.memory_type, "retention_pct": round(pct, 1)},
                      kind="countdown_set")
        except Exception:
            pass
    await db.commit()
    return False

async def run_memory_decay():
    """记忆衰减与到期删除（惰性结算 + 倒计时到期移除）"""
    deleted = 0
    # P1 性能（2026-08-16）：单 session 批量处理，消除 N+1（原逐条开 session + db.get）
    from app.memory.service import _active_status_clause  # #70-C：失效记忆不再衰减（flag 关=永真）
    async with async_session_factory() as db:
        result = await db.execute(
            select(Memory).where(Memory.is_archived == False, Memory.is_pinned == False, Memory.memory_type != "working_state", _active_status_clause())  # M3-a：工作记忆由滚动 supersede 管理，不参与遗忘
        )
        memories = result.scalars().all()
        policy = DecayPolicy.current()
        now = _now_naive()
        for m in memories:
            try:
                if await _apply_decay(db, m, now, policy=policy):
                    deleted += 1
            except Exception as e:
                _logger.warning("Decay mem %d failed: %s", m.id, e)
        await db.commit()
    if deleted:
        _logger.info("Memory decay removed %d expired memories", deleted)
    return deleted
