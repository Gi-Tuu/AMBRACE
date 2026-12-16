"""固定 UTC 时钟，验证真实聊天来源写入、衰减结算、近期强化和重排的分界。"""
import asyncio
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, Mock

import pytest
from sqlalchemy import event, select

from _dbclone import clone_engine, make_session_factory
from app.db import database, session
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import core, decay, reliability, retrieve, service, source_binding, source_events
from app.memory import visibility, write
from app.memory.constants import REINFORCE_FACTOR_RETRIEVE
from app.models.character import AICharacter
from app.models.chat import ChatMessage, ChatSession
from app.models.memory import Memory, MemoryWriteReceipt
from app.models.user import User


START = datetime(2026, 9, 25, 4)  # UTC naive
DAY = timedelta(days=1)
SECOND = timedelta(seconds=1)


class Lifecycle:
    def __init__(self, factory):
        self.factory = factory
        self.now = START
        self.writes = 0

    async def seed(self):
        async with self.factory() as db:
            db.add(User(id=1, username="temporal_probe", nickname="合成用户"))
            await db.flush()
            db.add(AICharacter(id=10, user_id=1, name="合成角色"))
            await db.flush()
            db.add(ChatSession(id=20, user_id=1, character_id=10, created_at=self.now))
            await db.commit()

    async def save(self, kind, text, *, sub_type="extracted", reliability_score=0.5):
        # 模拟提取器产生的单条输入。用真实聊天行、来源事件和同事务权威回执核对写入。
        async with self.factory() as db:
            msg = ChatMessage(session_id=20, sender_type="user", created_at=self.now,
                              content=text.replace("用户", "我", 1))
            db.add(msg)
            await db.flush()
            uid = await source_binding.sign_chat_message(db, msg, user_id=1, character_id=10)
            await db.commit()
        record = await service.save_memory(
            user_id=1, character_id=10, source="chat", source_id=msg.id,
            speaker_type="user", speaker_id=1, memory_type=kind, sub_type=sub_type,
            content=text, importance=4, epistemic_status="FACT", reliability=reliability_score,
        )
        assert record is not None and uid and record.source_event_uid == uid
        assert record.created_at == record.last_reinforce_at == record.decay_base_at == self.now
        assert record.memory_type == kind and record.content == text
        async with self.factory() as db:
            receipt = await db.scalar(select(MemoryWriteReceipt).where(
                MemoryWriteReceipt.authoritative.is_(True), MemoryWriteReceipt.action == "create",
                MemoryWriteReceipt.memory_id == record.id, MemoryWriteReceipt.source_event_uid == uid,
            ))
            assert receipt is not None and receipt.owner_user_id == 1 and receipt.character_id == 10
        return record.id

    async def protect(self, mid, field):
        async with self.factory() as db:
            row = await db.get(Memory, mid)
            setattr(row, field, True)
            await db.commit()

    async def rows(self):
        # 查询全部持久列，避免 ORM 缓存掩盖另一个会话的写回。
        async with self.factory() as db:
            return {r.id: r for r in (await db.execute(select(Memory.__table__))).all()}

    async def rank(self, *ids):
        before = await self.rows()
        count = self.writes

        async def read():
            stale_index = [{"id": mid, "content": "残留旧文", "importance": 999} for mid in ids]
            hits, _ = await retrieve._rerank(stale_index, 10, return_debug=True, _keep_score=True)
            return hits

        hits = await read()
        assert hits == await read()
        assert self.writes == count
        assert await self.rows() == before
        for hit in hits:
            row = before[hit["id"]]
            assert hit["content"] == row.content
            assert hit["importance"] == row.importance
            assert hit["type"] == row.memory_type and hit["sub_type"] == row.sub_type
        return {hit["id"]: hit for hit in hits}


@pytest.fixture
def lifecycle(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "temporal_lifecycle.db")
    factory = make_session_factory(engine)
    case = Lifecycle(factory)

    # ORM 创建时间原本取 SQLite 的服务器时间。仅固定本用例引擎上的记忆时间戳。
    def stamp_insert(mapper, connection, row):
        if connection.engine is engine.sync_engine:
            row.created_at = row.updated_at = case.now

    def stamp_update(mapper, connection, row):
        if connection.engine is engine.sync_engine:
            row.updated_at = case.now

    @event.listens_for(engine.sync_engine, "before_cursor_execute")
    def count_writes(conn, cursor, statement, parameters, context, many):
        if statement.lstrip().split(None, 1)[0].upper() in {"INSERT", "UPDATE", "DELETE", "REPLACE"}:
            case.writes += 1

    class SourceClock(datetime):
        @classmethod
        def now(cls, tz=None):
            return case.now if tz is None else case.now.replace(tzinfo=timezone.utc).astimezone(tz)

    for module in (database, session, service, core, decay, reliability):
        monkeypatch.setattr(module, "async_session_factory", factory)
    for module in (service, write, decay, retrieve, reliability):
        monkeypatch.setattr(module, "_now_naive", lambda: case.now)
    monkeypatch.setattr(visibility, "now_naive_utc", lambda: case.now)
    monkeypatch.setattr(source_events, "datetime", SourceClock)
    for key, value in {
        "memory_source_proof_v1": True, "memory_admission_gate": True,
        "review_plan_validity_extract": True, "current_facts_active_only": True,
        "memory_supersede": True, "memory_tiered_decay": False,
        "recall_recency_bonus": False, "actor_semantics_shadow": False,
        "perception_source_tag": False, "memory_write_receipt": False,
    }.items():
        monkeypatch.setitem(AGENT_FLAGS, key, value)
    # 仅隔离向量、索引、副任务、插件及观测。签发、准入、落库、核心判定和强化走真实实现。
    monkeypatch.setattr(service, "text_embedding", AsyncMock(return_value=[0.1, 0.2]))
    monkeypatch.setattr(service, "add_memory", AsyncMock())
    monkeypatch.setattr(service, "delete_memory_vector", AsyncMock())
    monkeypatch.setattr(service, "bm25_invalidate", Mock())
    monkeypatch.setattr(write, "_run_created_memory_hooks", AsyncMock())
    monkeypatch.setattr("app.memory.observability.obs_event", Mock())
    event.listen(Memory, "before_insert", stamp_insert)
    event.listen(Memory, "before_update", stamp_update)
    try:
        asyncio.run(case.seed())
        yield case
    finally:
        event.remove(Memory, "before_insert", stamp_insert)
        event.remove(Memory, "before_update", stamp_update)
        asyncio.run(engine.dispose())


def test_regular_settlement_and_reinforcement_change_the_order(lifecycle):
    case = lifecycle

    async def run():
        visit = await case.save("event", "用户参观了市立美术馆。")
        taste = await case.save("preference", "用户偏爱水彩风景画。")
        initial = await case.rows()
        assert initial[visit].importance == initial[taste].importance
        assert initial[visit].strength_days < initial[taste].strength_days
        case.now += 4 * DAY
        assert await decay.run_memory_decay() == 0
        saved = await case.rows()
        assert saved[visit].importance < saved[taste].importance
        for mid in (visit, taste):
            assert saved[mid].last_reinforce_at == START and saved[mid].review_count == 0
            assert saved[mid].delete_at is None
        hits = await case.rank(visit, taste)
        assert list(hits) == [taste, visit]
        # 新近记录没有日龄折扣或其他加成。结算过的分数不要再乘一次遗忘率。
        for mid in (visit, taste):
            assert hits[mid]["_score"] == pytest.approx(saved[mid].importance)

        case.now += SECOND
        await service.reinforce_memories([visit], REINFORCE_FACTOR_RETRIEVE)
        reinforced = await case.rows()
        assert reinforced[taste] == saved[taste]
        assert reinforced[visit].last_reinforce_at == case.now
        assert reinforced[visit].review_count == 1
        assert reinforced[visit].strength_days > saved[visit].strength_days
        assert reinforced[visit].importance > reinforced[taste].importance
        assert list(await case.rank(taste, visit)) == [visit, taste]

    asyncio.run(run())


def test_old_records_keep_their_type_after_recent_reinforcement(lifecycle, monkeypatch):
    # 保留四条均可用的旧记录。高可靠事实的结算强度相同，消除各类型初始强度的差异。
    monkeypatch.setitem(AGENT_FLAGS, "memory_tiered_decay", True)
    case = lifecycle

    async def run():
        purchase = await case.save("event", "用户买了一盒彩铅。", reliability_score=0.9)
        one_off = await case.save("user_info", "用户买了一本素描簿。", reliability_score=0.9)
        taste = await case.save("preference", "用户一直喜欢画静物。", reliability_score=0.9)
        fact = await case.save("user_info", "用户用左手写字。", reliability_score=0.9)
        ids = [purchase, one_off, taste, fact]
        case.now += 72 * DAY
        assert await decay.run_memory_decay() == 0
        settled = await case.rows()
        assert len(settled) == 4 and all(r.sub_type == "extracted" for r in settled.values())
        assert all(r.delete_at is None and not r.is_archived for r in settled.values())
        assert len({r.importance for r in settled.values()}) == 1

        async def compare():
            hits = await case.rank(*ids)
            assert set(hits) == set(ids)
            assert set(list(hits)[:2]) == {taste, fact}
            assert hits[purchase]["_score"] == pytest.approx(hits[one_off]["_score"])
            assert hits[taste]["_score"] == pytest.approx(hits[fact]["_score"])
            assert hits[one_off]["_score"] < hits[fact]["_score"] <= hits[fact]["importance"]

        await compare()
        case.now += SECOND
        await service.reinforce_memories(ids, REINFORCE_FACTOR_RETRIEVE)
        reinforced_at = case.now
        case.now += DAY
        assert await decay.run_memory_decay() == 0
        after = await case.rows()
        for mid in ids:
            assert after[mid].created_at == START and after[mid].last_reinforce_at == reinforced_at
            assert after[mid].review_count == 1 and after[mid].importance > settled[mid].importance
        assert len({r.importance for r in after.values()}) == 1
        await compare()

    asyncio.run(run())


def test_countdown_expiry_keeps_only_protected_memories(lifecycle):
    case = lifecycle

    async def run():
        regular = await case.save("event", "用户参观了古桥。")
        locked = await case.save("event", "用户登上了小岛。")
        pinned = await case.save("event", "用户走过了石阶。")
        case.now += SECOND
        await case.protect(locked, "is_locked")
        await case.protect(pinned, "is_pinned")
        initial = await case.rows()
        case.now = START + 6 * DAY
        assert await decay.run_memory_decay() == 0
        pending = await case.rows()
        deadline = pending[regular].delete_at
        assert deadline is not None and deadline > case.now
        assert not pending[regular].is_archived
        case.now = deadline - SECOND
        assert list(await case.rank(regular, locked, pinned)) == [pinned, locked, regular]
        case.now = deadline
        assert list(await case.rank(regular, locked, pinned)) == [pinned, locked]
        await service.reinforce_memories([regular, locked, pinned], REINFORCE_FACTOR_RETRIEVE)
        assert await case.rows() == pending
        assert await decay.run_memory_decay() == 1
        case.now = START + 180 * DAY
        assert await decay.run_memory_decay() == 0
        assert list(await case.rank(regular, locked, pinned)) == [pinned, locked]
        after = await case.rows()
        assert after[regular].is_archived
        for mid in (locked, pinned):
            assert after[mid] == initial[mid]

    asyncio.run(run())


@pytest.mark.parametrize("kind,sub_type,guard", [
    ("event", "extracted", None),
    ("user_info", "extracted", "is_locked"),
    ("user_info", "plan", "is_pinned"),
])
def test_plan_deadline_and_archive_survive_late_reinforcement(lifecycle, kind, sub_type, guard):
    case = lifecycle

    async def run():
        plan = await case.save(kind, "用户明天打算去陶艺教室。", sub_type=sub_type)
        removed = await case.save("preference", "用户喜欢带木柄的泥塑刀。")
        active = await case.save("preference", "用户偏爱青色釉面。")
        case.now += SECOND
        if guard:
            await case.protect(plan, guard)
        stored = await case.rows()
        assert stored[plan].sub_type == "plan" and stored[plan].valid_to == START + DAY
        case.now = stored[plan].valid_to - SECOND
        hits = await case.rank(plan, removed, active)
        assert set(hits) == {plan, removed, active}
        assert await service.delete_memory(removed)
        case.now += SECOND
        before = await case.rows()
        assert before[removed].is_archived and not before[plan].is_archived
        assert list(await case.rank(plan, removed, active)) == [active]
        # 检索结果已经发出但尚未进入提示。即使追问过去，也不能恢复已撤销或到期内容。
        current = await visibility.recheck_prompt_hits(list(hits.values()), 10, 1, history=True)
        assert [row["id"] for row in current] == [active]
        await service.reinforce_memories([plan, removed, active], REINFORCE_FACTOR_RETRIEVE)
        after = await case.rows()
        assert after[plan] == before[plan] and after[removed] == before[removed]
        assert after[active].review_count == 1 and after[active].last_reinforce_at == case.now
        assert list(await case.rank(plan, removed, active)) == [active]

    asyncio.run(run())
