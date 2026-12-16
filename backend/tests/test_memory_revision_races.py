"""用户修订与异步提炼相遇时，只写入仍有效的结果。"""
import asyncio
import json
from datetime import timedelta
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from _dbclone import clone_engine, make_session_factory
from app.memory import meaning, summary
from app.models.character import AICharacter, RelationshipEvent
from app.models.memory import Memory
from app.models.user import User
from app.utils.timeutil import now_naive_utc


@pytest.fixture
def store(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "correction.db")
    factory = make_session_factory(engine)
    monkeypatch.setattr(meaning, "async_session_factory", factory)
    monkeypatch.setattr(summary, "async_session_factory", factory)
    monkeypatch.setattr("app.memory.flags.memory_v2_enabled", AsyncMock(return_value=True))
    monkeypatch.setattr(meaning, "_meaning_last_run", {})

    async def seed():
        async with factory() as db:
            db.add(User(id=1, username="test_author", nickname="账号1"))
            db.add(AICharacter(id=2, user_id=1, name="小鹿", memory_v2_enabled=True))
            await db.commit()

    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


def _memory(mid, kind="user_info", **kw):
    return Memory(id=mid, user_id=1, character_id=2, memory_type=kind,
                  source="summary" if kw.get("is_pinned") else "chat",
                  importance=100 - mid, content=f"材料 {mid} 号", **kw)


async def _summarize(bucket, force=True):
    if bucket == "identity":
        return await summary.summarize_identity(2, 1, force=force)
    return await summary.summarize_memories(2, "user_info", force=force)


@pytest.mark.parametrize("bucket", ["summary", "identity"])
def test_pin_records_only_the_prompt_sources_on_create_and_update(store, monkeypatch, bucket):
    llm = AsyncMock(return_value="本次生成的新摘要")
    monkeypatch.setattr("app.agent.llm_client.chat_completion", llm)

    async def run():
        async with store() as db:
            db.add_all([_memory(i, why_it_matters="双路" if i == 1 else None) for i in range(1, 22)])
            db.add_all([_memory(i, "event", why_it_matters="其他素材") for i in range(22, 28)])
            await db.commit()
        first = await _summarize(bucket)
        async with store() as db:
            pin = await db.get(Memory, first["memory_id"])
            # 普通类最多 20，身份画像再取 4，其中一条已被前面的普通原料引用。
            extra = [22, 23, 24] if bucket == "identity" else []
            assert json.loads(pin.derived_from_ids) == [*range(1, 21), *extra]
            pin.why_it_matters = "不能把自己当成依据"
            (await db.get(Memory, 1)).is_archived = True
            await db.commit()
        second = await _summarize(bucket)
        assert second["generated"] and second["memory_id"] == first["memory_id"]
        prompt = llm.await_args.kwargs["messages"][0]["content"]
        assert "不能把自己当成依据" not in prompt and "材料 1 号" not in prompt
        async with store() as db:
            pin = await db.get(Memory, first["memory_id"])
            extra = [22, 23, 24, 25] if bucket == "identity" else []
            assert json.loads(pin.derived_from_ids) == [*range(2, 22), *extra]
            assert pin.why_it_matters is None
    asyncio.run(run())


@pytest.mark.parametrize("bucket", ["summary", "identity"])
@pytest.mark.parametrize("mid,archived", [(1, True), (1, False), (2, True), (2, False)])
def test_pin_discards_late_response_on_revision_or_archive(store, monkeypatch, bucket, mid, archived):
    async def generate(**kwargs):
        async with store() as db:
            row = await db.get(Memory, mid)
            if archived:
                row.is_archived = True
            else:
                row.content = "事后修订"
                row.version += 1
            await db.commit()
        return "过时的旧结果"

    monkeypatch.setattr("app.agent.llm_client.chat_completion", generate)

    async def run():
        async with store() as db:
            db.add_all([_memory(1), _memory(2, is_pinned=True, sub_type=bucket)])
            await db.commit()
        result = await _summarize(bucket)
        assert not result["generated"] and result["reason"] == "revision_changed"
        async with store() as db:
            rows = (await db.scalars(select(Memory).order_by(Memory.id))).all()
            assert len(rows) == 2 and all(r.content != "过时的旧结果" for r in rows)
            assert rows[mid - 1].is_archived if archived else rows[mid - 1].content == "事后修订"
    asyncio.run(run())


@pytest.mark.parametrize("bucket", ["summary", "identity"])
def test_edited_pin_needs_explicit_regeneration(store, monkeypatch, bucket):
    llm = AsyncMock(return_value="手动重新生成的内容")
    monkeypatch.setattr("app.agent.llm_client.chat_completion", llm)

    async def run():
        async with store() as db:
            db.add_all([_memory(1), _memory(2, is_pinned=True, sub_type=bucket, version=1,
                                            updated_at=now_naive_utc() - timedelta(days=7))])
            await db.commit()
        assert not (await _summarize(bucket, force=False))["generated"]
        llm.assert_not_awaited()
        assert (await _summarize(bucket, force=True))["generated"]
        llm.assert_awaited_once()
    asyncio.run(run())


def test_meaning_filters_individual_items_before_writing_and_after_embedding(store, monkeypatch):
    async def generate(**kwargs):
        async with store() as db:
            stale = await db.get(Memory, 1)
            stale.content = "已经更正"
            stale.version += 1
            await db.commit()
        return json.dumps([{"id": i, "why": f"意义{i}", "change_type": "closer"} for i in range(1, 4)])

    async def embed(text):
        assert "意义1" not in text
        if "意义2" in text:
            async with store() as db:
                row = await db.get(Memory, 2)
                row.is_archived = True
                await db.commit()
        return [0.1, 0.2]

    upsert = AsyncMock()
    monkeypatch.setattr("app.agent.llm_client.chat_completion", generate)
    monkeypatch.setattr("app.memory.embedding.text_embedding", embed)
    monkeypatch.setattr("app.db.vector_store.upsert_memory_vector", upsert)

    async def run():
        async with store() as db:
            db.add_all([_memory(1, "insight", sub_type="relationship"), _memory(2, "event"), _memory(3, "event")])
            await db.commit()
        assert await meaning.run_meaning_extraction(2, 1) == 2
        async with store() as db:
            assert (await db.get(Memory, 1)).why_it_matters is None
            assert (await db.get(Memory, 3)).why_it_matters == "意义3"
            assert not (await db.scalars(select(RelationshipEvent))).all()
        upsert.assert_awaited_once()
        assert upsert.await_args.args[0] == 3
    asyncio.run(run())
