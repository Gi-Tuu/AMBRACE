"""Exercise expiry before scheduled maintenance and scope/metadata at the prompt boundary."""
import asyncio
from datetime import timedelta
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from _dbclone import clone_engine, make_session_factory
from app.agent import loop
from app.agent.context.section_memories import memories_section
from app.db import database, session
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import chain_builder, core, retrieve, service, story_assemble, summary
from app.models.character import AICharacter
from app.models.memory import Memory
from app.models.user import User
from app.utils.timeutil import now_naive_utc


@pytest.fixture
def store(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "lifetime.db")
    factory = make_session_factory(engine)
    for mod in (database, session, service, chain_builder, summary, core):
        monkeypatch.setattr(mod, "async_session_factory", factory)
    for key in ("memory_story_assemble", "memory_chain_builder", "memory_supersede",
                "memory_recall_second_hop"):
        monkeypatch.setitem(AGENT_FLAGS, key, True)
    monkeypatch.setattr("app.memory.flags.memory_v2_enabled", AsyncMock(return_value=True))
    monkeypatch.setattr(service, "text_embedding", AsyncMock(return_value=[0.1, 0.2]))
    monkeypatch.setattr(service, "vector_search", AsyncMock(return_value=[]))
    monkeypatch.setattr(service, "bm25_search", AsyncMock(return_value=[]))
    monkeypatch.setattr(retrieve, "_entity_route", AsyncMock(return_value=([], {})))
    monkeypatch.setattr("app.plugins.registry.run_hook_collect", AsyncMock(return_value=[]))

    async def seed():
        async with factory() as db:
            db.add_all([User(id=i, username=f"tester_{i}", nickname=f"用户{i}") for i in (1, 2)])
            await db.flush()
            db.add_all([AICharacter(id=i, user_id=uid, name=f"测试{i}")
                        for i, uid in ((11, 1), (12, 1), (21, 2))])
            await db.commit()

    asyncio.run(seed())
    yield factory
    asyncio.run(engine.dispose())


def row(mid, **fields):
    data = dict(user_id=1, character_id=11, memory_type="user_info",
                content=f"合成记录{mid}", importance=70.0, status="active",
                created_at=now_naive_utc() - timedelta(minutes=30-mid))
    return Memory(id=mid, **{**data, **fields})


async def seed(factory, *rows):
    async with factory() as db:
        db.add_all(rows)
        await db.commit()


def test_expiry_in_search_and_review_before_scheduler(store):
    async def check():
        now = now_naive_utc()
        past = now - timedelta(minutes=30)
        await seed(store, row(1, delete_at=now + timedelta(minutes=30)),
                   row(2, delete_at=past), row(3, delete_at=past, is_archived=True),
                   row(4, delete_at=past, is_locked=True), row(5, delete_at=past, is_pinned=True),
                   row(6, status="stale"), row(7, valid_to=past), row(8, user_id=2))
        hits = await retrieve.search_memories(11, "合成记录", user_id=1, limit=12)
        assert {m["id"] for m in hits} == {1, 4, 5}
        await service.reinforce_memories([1, 2, 3, 4, 5, 6, 7], 1.3)
        async with store() as db:
            rows = (await db.scalars(select(Memory).order_by(Memory.id))).all()
            assert [m.id for m in rows if m.review_count] == [1]
            assert rows[1].delete_at == past
            assert rows[0].delete_at is None
    asyncio.run(check())


def test_proactive_review_and_social_ignore_unavailable_sources(store, monkeypatch):
    from app.models.chat import ChatSession
    from app.scheduling import ai_social, memory_review

    for mod in (memory_review, ai_social):
        monkeypatch.setattr(mod, "async_session_factory", store)

    async def check():
        past = now_naive_utc() - timedelta(minutes=30)
        await seed(store, ChatSession(user_id=1, character_id=11, is_active=True),
                   row(1, next_review_at=past, delete_at=past),
                   row(2, next_review_at=past, valid_to=past),
                   row(3, next_review_at=past, status="stale"),
                   row(4, next_review_at=past, user_id=2),
                   row(5, next_review_at=past, source="summary", derived_from_ids="[2]"))
        assert not await memory_review.collect_review_events()
        assert await memory_review._pick_contextual_memory(11, 1, "最近怎么样") is None
        assert not await ai_social._user_recent_news(1)
        await seed(store, row(6, next_review_at=past))
        assert len(await memory_review.collect_review_events()) == 1
        assert await memory_review._pick_contextual_memory(11, 1, "最近怎么样") == 6
        assert await memory_review._pick_contextual_memory(11, 2, "最近怎么样") is None
        assert (await ai_social._user_recent_news(1)).endswith("合成记录6")
    asyncio.run(check())


def test_no_second_hop_or_resurrection_for_expired_row(store, monkeypatch):
    regenerate = AsyncMock()
    monkeypatch.setattr("app.agent.nodes.generate_response", regenerate)

    async def check():
        past = now_naive_utc() - timedelta(minutes=30)
        await seed(store, row(1, delete_at=past))
        state = {"ai_response": "好的[RECALL]合成记录[/RECALL]", "context_messages": []}
        result, steps = await loop.run_recall_loop(state, user_id=1, character_id=11)
        assert steps and steps[0]["n"] == 0 and not result["context_messages"]
        regenerate.assert_not_awaited()
        async with store() as db:
            m = await db.get(Memory, 1)
            assert not m.review_count and m.delete_at == past
    asyncio.run(check())


@pytest.mark.parametrize("identity", [False, True])
def test_pin_sources_rechecked_at_commit(store, monkeypatch, identity):
    async def llm(**kwargs):
        text = kwargs["messages"][0]["content"]
        assert "合成记录1" in text and "合成记录2" not in text and "合成记录3" not in text
        async with store() as db:
            (await db.get(Memory, 1)).delete_at = now_naive_utc() - timedelta(seconds=1)
            await db.commit()
        return "不应写入的过期材料"

    monkeypatch.setattr("app.agent.llm_client.chat_completion", llm)

    async def check():
        await seed(store, row(1), row(2, delete_at=now_naive_utc() - timedelta(minutes=30),
                                      why_it_matters="也不能从这里回来"), row(3, user_id=2))
        result = (await summary.summarize_identity(11, 1, force=True) if identity else
                  await summary.summarize_memories(11, "user_info", force=True))
        assert result["reason"] == "revision_changed"
        async with store() as db:
            assert (await db.scalars(select(Memory).where(Memory.is_pinned))).first() is None
    asyncio.run(check())


@pytest.mark.parametrize("story", [False, True])
def test_prompt_rejects_wrong_scope_and_keeps_annotations(store, monkeypatch, story):
    monkeypatch.setitem(AGENT_FLAGS, "memory_story_assemble", story)

    async def check():
        await seed(store, row(1, chain_id="shared", character_id=12),
                   row(2, chain_id="shared", parent_id=1, speaker_type="user", epistemic_status="INFERRED"),
                   row(3, chain_id="shared", parent_id=2, status="superseded"),
                   row(4, chain_id="shared", user_id=2), row(5, chain_id="shared", status="stale"),
                   row(6, chain_id="shared", delete_at=now_naive_utc() - timedelta(minutes=30)),
                   row(7, chain_id="shared", parent_id=2, speaker_type="character", contradiction_count=1),
                   row(8, chain_id="shared", parent_id=2, group_id=9))
        hits = await retrieve._rerank([{"id": 2}], 11)
        text = await memories_section({"character_id": 11, "user_id": 1,
                                       "retrieved_memories": hits}, {})
        assert "合成记录2" in text and "合成记录7" in text
        assert "[你说的]" in text and "[TA说的]" in text and "[INFERRED]" in text and "纠正过" in text
        for mid in (1, 3, 4, 5, 6, 8):
            assert f"合成记录{mid}" not in text
    asyncio.run(check())


def test_three_chains_share_eight_lines_without_losing_hits(store):
    async def check():
        await seed(store, *(row(i, chain_id=f"chain{i % 3}") for i in range(1, 13)))
        hit_ids = [10, 11, 12]
        idx = await story_assemble.get_chain_index_for_hits(hit_ids)
        assert sum(map(len, idx.values())) <= 8
        for mid in hit_ids:
            assert any(m["id"] == mid for m in idx[mid])
        text = await memories_section({"character_id": 11, "user_id": 1,
                                       "retrieved_memories": [{"id": i, "content": f"合成记录{i}"}
                                                              for i in hit_ids]}, {})
        assert text.count("合成记录") <= 8
        assert all(f"合成记录{i}" in text for i in hit_ids)
    asyncio.run(check())


def test_expired_source_cannot_return_through_automatic_pin(store):
    async def check():
        await seed(store, row(1, delete_at=now_naive_utc() - timedelta(minutes=30)),
                   row(2, is_pinned=True, source="summary", derived_from_ids="[1]", is_core=True))
        assert not await retrieve._rerank([{"id": 2}], 11)
        assert not await core.get_core_memories(11)
        async with store() as db:
            (await db.get(Memory, 2)).version = 1  # 人工确认过的摘要保留
            await db.commit()
        assert [r.id for r in await core.get_core_memories(11)] == [2]
    asyncio.run(check())


def test_stale_only_for_history_and_no_replay_after_change(store, monkeypatch):
    async def check():
        await seed(store, row(1, status="stale", speaker_type="character",
                              epistemic_status="INFERRED"), row(2))
        monkeypatch.setattr(service, "vector_search", AsyncMock(return_value=[
            {"id": 1, "distance": 0.01}, {"id": 2, "distance": 0.04}]))
        now = await retrieve.search_memories(11, "目前怎样", user_id=1)
        assert [h["id"] for h in now] == [2]
        old = await retrieve.search_memories(11, "以前呢", user_id=1)
        assert {h["id"] for h in old} == {1, 2}
        async with store() as db:
            (await db.get(Memory, 2)).status = "superseded"
            await db.commit()
        state = {"character_id": 11, "user_id": 1, "retrieved_memories": old, "user_message": "以前呢"}
        text = await memories_section(state, {})
        assert "合成记录1" in text and "合成记录2" not in text
        assert "已过时" in text and "[INFERRED]" in text and "[TA说的]" in text
        assert await memories_section({**state, "user_message": "目前怎样"}, {}) == "暂无"
    asyncio.run(check())


def test_automatic_summary_hides_after_edit_without_touching_unselected_rows(store):
    from app.memory.correction_evidence import record_change

    async def check():
        old = now_naive_utc() - timedelta(minutes=5)
        await seed(store, row(1), row(2, is_pinned=True, source="summary", derived_from_ids="[1]",
                                      updated_at=old), row(3, user_id=2),
                   row(4, source="summary", derived_from_ids="[3]"))
        assert [h["id"] for h in await retrieve._rerank([{"id": 2}, {"id": 4}], 11)] == [2]
        async with store() as db:
            original = await db.get(Memory, 1)
            record_change(db, original, 1, retired=False)
            original.content = "更正后的内容"
            original.version += 1
            await db.commit()
        assert not await retrieve._rerank([{"id": 2}], 11)
        async with store() as db:
            pin = await db.get(Memory, 2)
            assert pin.content == "合成记录2" and pin.is_pinned and not pin.is_archived
    asyncio.run(check())
