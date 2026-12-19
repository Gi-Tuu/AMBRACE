"""Setting suggestions are opt-in, distinct from ordinary memories and accepted rules."""

import asyncio
from pathlib import Path
from unittest.mock import AsyncMock

from alembic import command
from alembic.config import Config
import pytest
from sqlalchemy import create_engine, inspect, select

from _dbclone import clone_engine, make_session_factory
from app.config import settings
from app.db import database, migrate
from app.events import facts
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import extractor
from app.memory.setting_preferences import get_setting_preferences, set_setting_preferences
from app.models import AICharacter, User, WorldFact


PREFERENCE = "用户一直喜欢薄荷茶"
OUTPUT = f"PREFERENCES: {PREFERENCE} | 4\nCURATED: {PREFERENCE} | preference_profile | 4"


@pytest.fixture
def sessions(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "preferences.db")
    factory = make_session_factory(engine)
    for module in (extractor, database, facts):
        monkeypatch.setattr(module, "async_session_factory", factory)
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", True)
    monkeypatch.setitem(AGENT_FLAGS, "prospective_intent_enabled", False)
    monkeypatch.setattr("app.memory.user_facts.enabled_user_fact_slots_for", AsyncMock(return_value=[]))
    monkeypatch.setattr(extractor, "_mark_processed", AsyncMock())
    monkeypatch.setattr(extractor, "llm_call", AsyncMock(return_value=OUTPUT))
    monkeypatch.setattr("app.memory.save_memory", AsyncMock())

    async def seed():
        async with factory() as db:
            db.add_all([User(id=1, username="owner", nickname="甲"),
                        User(id=2, username="other", nickname="乙")])
            await db.commit()
            db.add_all([AICharacter(id=10, user_id=1, name="林"),
                        AICharacter(id=11, user_id=1, name="鹿"),
                        AICharacter(id=12, user_id=2, name="月")])
            await db.commit()
    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


async def _switch(sessions, enabled):
    async with sessions() as db:
        assert await set_setting_preferences(db, 10, 1, enabled) == {"enabled": enabled, "available": True}
        await db.commit()


async def _extract(cid):
    await extractor._extract_single(1, cid, 1, "我一直喜欢薄荷茶", "好呀")
    return extractor.llm_call.await_args.kwargs["messages"][0]["content"]


def test_suggestions_scoped_opt_in(sessions, monkeypatch):
    from app.memory import save_memory

    async def run():
        async with sessions() as db:
            assert await get_setting_preferences(db, 10, 1) == {"enabled": False, "available": True}
            assert await get_setting_preferences(db, 10, 2) is None
            assert await set_setting_preferences(db, 12, 1, True) is None
            assert await set_setting_preferences(db, 77, 1, True) is None
            assert not (await get_setting_preferences(db, 12, 2))["enabled"]
        # Even unsolicited CURATED output cannot swallow an ordinary preference.
        prompt = await _extract(10)
        assert "CURATED" not in prompt and "PREFERENCES:" in prompt and "INTENT:" in prompt
        save_memory.assert_awaited_once()
        assert save_memory.await_args.kwargs["content"] == PREFERENCE
        await _switch(sessions, True)
        assert "CURATED" not in await _extract(11)
        async with sessions() as db:
            assert (await db.scalars(select(WorldFact))).all() == []
            assert not (await get_setting_preferences(db, 11, 1))["enabled"]
        assert "CURATED:" in await _extract(10)
        assert save_memory.await_count == 2
        async with sessions() as db:
            proposed = (await db.scalars(select(WorldFact))).one()
            assert proposed.character_id == 10 and proposed.verify_state == facts.VERIFY_UNVERIFIED
        monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", False)
        assert "CURATED" not in await _extract(10)
        assert save_memory.await_count == 3
        async with sessions() as db:
            assert await get_setting_preferences(db, 10, 1) == {"enabled": True, "available": False}
        monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", True)
        await _switch(sessions, False)
        async with sessions() as db:
            assert (await db.scalars(select(WorldFact))).one().object_value == PREFERENCE
        assert extractor.llm_call.await_count == 4

    asyncio.run(run())


def test_opt_out_keeps_accepted_and_archived_rows(sessions):
    async def run():
        await _switch(sessions, True)
        async with sessions() as db:
            for value, state in [("已采纳的折纸约定", "active"), ("旧版折纸约定", "expired")]:
                db.add(WorldFact(user_id=1, character_id=10, subject_id=10, subject_type="character",
                                 predicate="curated", kind=facts.KIND_FACT, audience='["char:10"]',
                                 object_value=value, verify_state=facts.VERIFY_HUMAN, author="user",
                                 source="user_setting", status=state))
            await db.commit()
        await _switch(sessions, False)
        known = await facts.get_curated_facts(user_id=1, character_id=10)
        assert [r.object_value for r in known[facts.KIND_FACT]] == ["已采纳的折纸约定"]
        async with sessions() as db:
            assert (await db.scalars(select(WorldFact).where(
                WorldFact.status == "expired"))).one().object_value == "旧版折纸约定"
    asyncio.run(run())


def test_opt_out_while_waiting_for_model(sessions):
    from app.memory import save_memory

    async def delayed(**kwargs):
        await _switch(sessions, False)
        return OUTPUT

    async def run():
        await _switch(sessions, True)
        extractor.llm_call.side_effect = delayed
        assert "CURATED:" in await _extract(10)
        save_memory.assert_awaited_once()
        assert save_memory.await_args.kwargs["content"] == PREFERENCE
        async with sessions() as db:
            assert (await db.scalars(select(WorldFact))).all() == []
    asyncio.run(run())


@pytest.mark.slow
def test_opt_in_migration_keeps_existing_character_data(tmp_path, monkeypatch):
    path = tmp_path / "upgrade.db"
    monkeypatch.setattr(settings, "database_url", f"sqlite+aiosqlite:///{path}")
    cfg = Config()
    cfg.set_main_option("script_location", str(Path(__file__).resolve().parents[1] / "alembic"))
    cfg.set_main_option("path_separator", "os")
    parent, child = "f12b3c4d5e6a", "a13c5f7b9d02"
    command.upgrade(cfg, parent)
    engine = create_engine(f"sqlite:///{path}")
    try:
        with engine.begin() as conn:
            key = "setting_suggestions_enabled"
            # Some early bootstrap paths create from the latest ORM metadata.
            if key in {c["name"] for c in inspect(conn).get_columns("ai_characters")}:
                conn.exec_driver_sql("ALTER TABLE ai_characters DROP COLUMN setting_suggestions_enabled")
            conn.exec_driver_sql("INSERT INTO users(id,username,nickname,password_hash,created_at) "
                                 "VALUES (1,'u','n','x','2026-01-01 00:00:00')")
            conn.exec_driver_sql("INSERT INTO ai_characters(id,user_id,name,is_partner,talkativeness_locked,"
                                 "is_active,cognitive_loop_enabled,memory_v2_enabled,created_at) "
                                 "VALUES (11,1,'c',0,0,1,0,0,'2026-01-01 00:00:00')")
        assert not migrate._schema_is_current(migrate._sync_url())
        for step, revision in enumerate((child, parent, child)):
            if step == 2:
                # Missing version + otherwise current schema must not be stamped past the column.
                with engine.begin() as conn:
                    conn.exec_driver_sql("DELETE FROM alembic_version")
                assert migrate._ensure_alembic_revision_sync().startswith("upgraded:")
            elif revision == child:
                command.upgrade(cfg, child)
            else:
                command.downgrade(cfg, parent)
            with engine.connect() as conn:
                cols = {c["name"]: c for c in inspect(conn).get_columns("ai_characters")}
                assert conn.exec_driver_sql("SELECT id,user_id,name FROM ai_characters").all() == [(11, 1, "c")]
                assert (key in cols) == (revision == child)
                if revision == child:
                    assert not cols[key]["nullable"]
                    assert conn.exec_driver_sql("SELECT setting_suggestions_enabled FROM ai_characters").scalar_one() == 0
    finally:
        engine.dispose()
