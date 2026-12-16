"""Cross-check the sixteen memory evaluation profiles on a fixed UTC clock."""
import asyncio
import math
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from app.memory import decay, maintain, service, tiering
from app.models.memory import Memory

START = datetime(2026, 12, 12, 2, 25, 57)


@pytest.mark.parametrize("tiered", [False, True], ids=["ordinary", "tiered"])
@pytest.mark.parametrize("kind,status,rel,confirm,guard,base,derived,days,days_tier", [
    ("event", "FACT", .5, 0, "", 3, 3, 9, 9),
    ("preference", "FACT", .5, 0, "", 10, 10, 21, 21),
    ("insight", "INFERRED", .3, 0, "", 7, 5.6, 16, 14),
    ("user_info", "FACT", .5, 0, "", 14, 14, 29, 29),
    ("user_info", "FACT", .9, 0, "", 14, 60, 29, 108),
    ("user_info", "FACT", .9, 2, "", 14, 60, 29, 108),
    ("event", "FACT", .5, 0, "pin", 3, 3, None, None),
    ("event", "FACT", .5, 0, "lock", 3, 3, None, None),
])
def test_daily_scores_and_end_dates(monkeypatch, tiered, kind, status, rel, confirm,
                                     guard, base, derived, days, days_tier):
    monkeypatch.setattr(tiering, "tiered_decay_on", lambda: tiered)
    monkeypatch.setattr("app.memory.observability.obs_event", lambda *a, **kw: None)
    remove = AsyncMock()
    monkeypatch.setattr(service, "delete_memory", remove)
    db = SimpleNamespace(commit=AsyncMock())
    row = Memory(id=1, user_id=1, character_id=10, memory_type=kind, content="fixed",
                 strength_days=service._initial_strength(kind), importance=120,
                 is_pinned=guard == "pin", is_locked=guard == "lock", is_archived=False,
                 epistemic_status=status, reliability_score=rel, confirmation_count=confirm,
                 status="active", created_at=START)
    end = days_tier if tiered else days
    cold = tiered and rel == .9
    expected_s = derived if tiered else base

    async def track():
        for day in range(1, 122):
            at = START + timedelta(days=day)
            display = maintain.strength_fields(row, now=at)
            assert display["effective_strength_days"] == pytest.approx(expected_s)
            done = await decay._apply_decay(db, row, at)
            assert display["importance_pct"] == round(row.importance, 1)
            assert display["importance"] == service.star_from_pct(row.importance)
            assert done == (day == end)
            assert row.last_reinforce_at is None and row.strength_days == base
            if done:
                if cold:
                    assert row.is_archived and row.delete_at is None
                    assert not await decay._apply_decay(db, row, at)
                    remove.assert_not_awaited()
                else:
                    remove.assert_awaited_once_with(row.id)
                return
            countdown = end is not None and not cold and day >= end - 3
            elapsed = end - 3 if countdown else day
            expected = 120 if guard else 120 * math.exp(-elapsed / expected_s)
            assert row.importance == pytest.approx(expected)
            assert row.delete_at == (START + timedelta(days=end) if countdown else None)
            before = (row.importance, row.delete_at, row.last_reinforce_at)
            assert not await decay._apply_decay(db, row, at)
            assert before == (row.importance, row.delete_at, row.last_reinforce_at)
        assert guard
        db.commit.assert_not_awaited()

    asyncio.run(track())


@pytest.mark.parametrize("rel,status,base", [
    (.5, "FACT", 14), (.5, "FACT", 60), (.3, "INFERRED", 7), (.9, "FACT", 14),
])
def test_confirmations_never_lose_the_ordinary_grace_period(monkeypatch, rel, status, base):
    monkeypatch.setattr(tiering, "tiered_decay_on", lambda: True)
    monkeypatch.setattr("app.memory.observability.obs_event", lambda *a, **kw: None)
    monkeypatch.setattr(service, "delete_memory", AsyncMock())
    db = SimpleNamespace(commit=AsyncMock())

    async def end_day(count):
        row = Memory(id=1, memory_type="event", importance=120, created_at=START,
                     reliability_score=rel, epistemic_status=status, strength_days=base,
                     confirmation_count=count, status="active")
        for day in range(1, 122):
            if await decay._apply_decay(db, row, START + timedelta(days=day)):
                return day
        pytest.fail("record never settled")

    async def scenario():
        days = [await end_day(count) for count in (0, 1, 2, 3)]
        assert days == sorted(days), days

    asyncio.run(scenario())


@pytest.mark.parametrize("value", [dict(is_core=True), dict(confirmation_count=2),
                                   dict(why_it_matters="meaning"), dict(confirmation_count=3, is_core=True)])
def test_fact_floor_survives_all_positive_evidence(value):
    for raw, expected in [(7, 60), (60, 60), (120, 120), (240, 180)]:
        row = SimpleNamespace(strength_days=raw, reliability_score=.8, epistemic_status="FACT", **value)
        assert tiering.effective_strength_days(row) == expected


def test_midnight_offsets_frozen_rows_and_star_rounding():
    # Raw 49.99 is two stars even if the display rounds to 50.0.
    target = START - timedelta(days=-14 * math.log(49.99 / 120))
    local = target.replace(tzinfo=timezone.utc).astimezone(timezone(timedelta(hours=8)))
    row = Memory(importance=80, strength_days=14, last_reinforce_at=local,
                 status="active", memory_type="event")
    policy = decay.DecayPolicy(False, True)
    view = maintain.strength_fields(row, now=START, policy=policy)
    assert view["importance_pct"] == 50 and view["importance"] == 2
    assert not view["decay_frozen"]
    row.status = "stale"
    assert decay.decay_snapshot(row, START, policy).importance == 80
    assert not decay.decay_snapshot(row, START, decay.DecayPolicy(False, False)).frozen
    row.status = "active"
    row.memory_type = "working_state"
    assert decay.decay_snapshot(row, START, policy).frozen
    row.memory_type = "event"
    row.last_reinforce_at = START + timedelta(hours=1)
    assert decay.decay_snapshot(row, START, policy).importance == 80
    row.is_archived = True
    assert decay.decay_snapshot(row, START, policy).frozen


@pytest.fixture
def store(monkeypatch, tmp_path):
    from test_memory_evidence_writes import store as evidence_store
    yield from evidence_store.__wrapped__(monkeypatch, tmp_path)


@pytest.mark.parametrize("tiered", [False, True])
def test_list_detail_sort_and_settlement_share_a_clock(store, monkeypatch, tiered):
    from app.api import memories
    from app.memory import core
    from sqlalchemy import select

    factory = store[0]
    from app.db import database, session
    for module in (database, session, decay, core):
        monkeypatch.setattr(module, "async_session_factory", factory)
    monkeypatch.setattr(tiering, "tiered_decay_on", lambda: tiered)
    monkeypatch.setattr(core, "_emit_promote_audit", lambda *a, **kw: None)
    monkeypatch.setattr("app.memory.observability.obs_event", lambda *a, **kw: None)
    monkeypatch.setattr(maintain, "_now_naive", lambda: START)
    monkeypatch.setattr(decay, "_now_naive", lambda: START)
    day = timedelta(days=1)

    def memory(idx, **kwargs):
        data = dict(id=idx, character_id=10, user_id=1, content=f"entry {idx}",
                    memory_type="user_info", importance=80, strength_days=14,
                    created_at=START - 100 * day, epistemic_status="FACT",
                    decay_base_at=START - 30 * day, reliability_score=.9)
        return Memory(**{**data, **kwargs})

    async def saved():
        async with factory() as db:
            rows = (await db.execute(select(Memory))).scalars().all()
            return {m.id: (m.importance, m.strength_days, m.last_reinforce_at,
                           m.decay_base_at, m.next_review_at, m.updated_at, m.delete_at,
                           m.confirmation_count, m.is_core) for m in rows}

    async def scenario():
        async with factory() as db:
            db.add_all([
                memory(1, next_review_at=START + day),
                memory(2, strength_days=7, epistemic_status="INFERRED",
                       reliability_score=.3, last_reinforce_at=START - 10 * day),
                memory(3, is_locked=True, importance=45),
                memory(4, is_pinned=True, importance=12),
                memory(5, delete_at=START + day, importance=17),
                memory(6, reliability_score=.5, decay_base_at=None, created_at=START - 12 * day),
            ])
            await db.commit()
        for _ in range(2):
            await core.confirm_memory(1)
        before = await saved()
        assert before[1][7] == 2
        result = await memories.get_memories(character_id=10, user_id=1)
        entries = {m.id: m for m in result.memories}
        assert result.total == len(entries) == 6
        assert entries[1].strength_days == 14
        assert entries[1].effective_strength_days == (60 if tiered else 14)
        assert entries[1].importance_pct == (72.8 if tiered else 14.1)
        assert entries[2].importance_pct == (20.1 if tiered else 28.8)
        assert [entries[n].importance_pct for n in (3, 4, 5)] == [45, 12, 17]
        assert {m.id for m in result.memories if m.decay_frozen} == {3, 4, 5}
        page = await memories.get_memories(character_id=10, user_id=1, limit=2)
        assert [m.id for m in page.memories] == [4, 1 if tiered else 6]
        for idx, item in entries.items():
            detail = await memories.get_memory(idx, user_id=1)
            for key in ("importance", "importance_pct", "strength_days", "effective_strength_days", "decay_frozen"):
                assert getattr(detail, key) == getattr(item, key)
        assert before == await saved()
        assert await decay.run_memory_decay() == 0
        settled = await saved()
        for idx, item in entries.items():
            assert abs(settled[idx][0] - item.importance_pct) <= .050001
            assert service.star_from_pct(settled[idx][0]) == item.importance
            assert settled[idx][1:5] == before[idx][1:5]
        assert await decay.run_memory_decay() == 0
        assert settled == await saved()

    asyncio.run(scenario())
