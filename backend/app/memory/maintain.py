"""memory.maintain（F4 拆分，2026-08-31 自 service.py 迁入）。

接缝已摘除（2026-09-02）：改为顶部/函数顶显式 import（async_session_factory/
delete_memory_vector/bm25_invalidate 等可被 monkeypatch(service, ...) 的名字于函数顶延迟
import 自 app.memory.service，调用时解析；其余稳定名字模块级 import）。
不再经 _sync_seams 把 service 命名空间同步进 globals。
"""
from sqlalchemy import select

from app.models.memory import Memory
from app.memory.decay import DecayPolicy, decay_snapshot
from app.memory.service import (
    S_DEFAULT,
    _logger,
    _now_naive,
    _retrievable_status_clause,
    star_from_pct,
)


def strength_fields(mem, *, now=None, policy=None) -> dict:
    """原始强度留给旧客户端。列表和详情的星级、分数、预测曲线取同一份快照。"""
    view = decay_snapshot(mem, now or _now_naive(), policy or DecayPolicy.current())
    return {
        "importance": star_from_pct(view.importance),
        "importance_pct": round(view.importance, 1),
        "strength_days": float(mem.strength_days or S_DEFAULT),
        "effective_strength_days": view.strength_days,
        "decay_frozen": view.frozen,
    }


async def list_memories(
    user_id: int | None = None,
    character_id: int | None = None,
    memory_type: str | None = None,
    skip: int = 0,
    limit: int = 800,
    user_ids: list[int] | None = None,
    read_only: bool = True,
    search: str | None = None,
) -> tuple[list[dict], int]:
    """Pure memory listing with computed retention for display.

    Expired rows are hidden, never deleted by reading. The read_only parameter is
    retained for old callers; both values are pure reads. Scheduled decay owns
    expiration through the shared delete_memory mutation path.
    """
    from app.db.session import async_session_factory  # S3：真定义处（不再经 memory.service 别名）

    now = _now_naive()
    async with async_session_factory() as db:
        # 2026-09-17 批次一（任务2）：记忆列表是**管理/怀旧面**（用户要能看到旧记忆并按状态管理），
        # 故维持 active+stale（不复用现状面「恒 active」新口径，避免旧记忆在列表里凭空消失）。
        query = select(Memory).where(Memory.is_archived == False, _retrievable_status_clause())
        # M3-a（2026-09-01）：工作记忆行不进常规记忆列表（注入走 M1-c 预留分区，M3-b 另行灰度）
        if memory_type != "working_state":
            query = query.where(Memory.memory_type != "working_state")
        if user_ids:
            # 账号独立 P1：按租户账号白名单过滤（family 口径=家庭成员 / user 口径=仅自己）
            query = query.where(Memory.user_id.in_(user_ids))
        elif user_id is not None:
            # 严格按用户隔离（置顶摘要写入时 user_id 已为角色拥有者）
            query = query.where(Memory.user_id == user_id)
        if character_id:
            query = query.where(Memory.character_id == character_id)
        if memory_type:
            query = query.where(Memory.memory_type == memory_type)
        if search and search.strip():
            from sqlalchemy import or_
            term = f"%{search.strip()}%"
            query = query.where(or_(Memory.content.ilike(term), Memory.title.ilike(term)))

        result = await db.execute(query)
        memories = result.scalars().all()

        # 只读投影，不刷新起点。仍在倒计时中的记忆按保存分数展示。
        policy = DecayPolicy.current()
        alive = []
        for m in memories:
            if not (m.is_pinned or m.is_locked) and m.delete_at is not None and now >= m.delete_at:
                continue
            alive.append((m, strength_fields(m, now=now, policy=policy)))
        alive.sort(key=lambda pair: (bool(pair[0].is_pinned), pair[1]["importance"],
                                     pair[0].created_at or now), reverse=True)
        total = len(alive)
        page = alive[skip:skip + limit] if limit else alive[skip:]
        items = [
            {
                "id": m.id, "user_id": m.user_id, "character_id": m.character_id,
                "memory_type": m.memory_type, "sub_type": m.sub_type,
                "source": m.source, "source_id": m.source_id,
                "title": m.title, "content": m.content,
                **fields,
                "last_reinforce_at": m.last_reinforce_at.isoformat() if m.last_reinforce_at else None,
                "next_review_at": m.next_review_at.isoformat() if m.next_review_at else None,
                "review_count": int(m.review_count or 0),
                "delete_at": m.delete_at.isoformat() if m.delete_at else None,
                "why_it_matters": m.why_it_matters,
                "is_archived": bool(m.is_archived),
                "is_pinned": bool(m.is_pinned), "is_locked": bool(m.is_locked),
                "created_at": m.created_at, "updated_at": m.updated_at,
            }
            for m, fields in page
        ]
    _logger.debug("List memories: char=%s type=%s count=%d total=%d", character_id, memory_type, len(items), total)
    return items, total


async def delete_memory(memory_id: int) -> bool:
    """删除记忆（软删除 + 删除向量）"""
    from app.db.session import async_session_factory  # S3：真定义处（不再经 memory.service 别名）
    from app.memory.service import bm25_invalidate, delete_memory_vector
    async with async_session_factory() as db:
        result = await db.execute(select(Memory).where(Memory.id == memory_id))
        memory = result.scalar_one_or_none()
        if memory:
            memory.is_archived = True
            # 织库（2026-08-12）：参与记忆被删 → 关联卡片置脏，generate 时懒重建
            try:
                from app.models.memory import WeaveCard, WeaveCardMemory
                from sqlalchemy import update
                await db.execute(
                    update(WeaveCard)
                    .where(
                        WeaveCard.id.in_(
                            select(WeaveCardMemory.card_id).where(WeaveCardMemory.memory_id == memory_id)
                        )
                    )
                    .values(is_stale=True)
                )
            except Exception:
                pass
            await db.flush()
            await db.commit()
            try:
                await delete_memory_vector(memory_id)
            except Exception:
                pass
            # 检索增强（2026-08-23）：记忆已从角色软删 → 使 BM25 索引失效（下次检索懒重建）
            bm25_invalidate(memory.character_id)
            return True
        return False
