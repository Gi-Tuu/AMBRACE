"""第一批世界设定的写入、可见性与实际系统消息。使用隔离数据库。"""
import asyncio
from datetime import timedelta

import pytest
from sqlalchemy import select

from _dbclone import clone_engine, make_session_factory
from app.agent.context import assembly, section_curated, section_world
from app.agent.context_builder import _trim_limits
from app.application import characters
from app.db import database
from app.events import facts
from app.flags.agent_flags import AGENT_FLAGS
from app.models.character import AICharacter
from app.models.memory import WorldFact
from app.models.user import User
from app.scheduling.state_trace import build_state_trace
from app.utils.timeutil import now_naive_utc


@pytest.fixture
def factory(monkeypatch, tmp_path):
    engine = clone_engine(str(tmp_path / "settings.db"))
    sessions = make_session_factory(engine)
    for mod in (facts, characters, database, assembly):
        monkeypatch.setattr(mod, "async_session_factory", sessions)

    async def setup():
        async with sessions() as db:
            db.add(User(id=1, username="testworld", nickname="甲"))
            db.add(AICharacter(id=13, user_id=1, name="星星", personality="安静",
                               chat_style="口语化", relation_type="朋友", is_active=True))
            await db.commit()

    asyncio.run(setup())
    yield sessions
    asyncio.run(engine.dispose())


def _row(text, **kwargs):
    data = dict(character_id=13, user_id=1, subject_type="character", subject_id=13,
                predicate="curated", kind=facts.KIND_FACT, object_value=text,
                audience='["char:13"]', source="extractor", confidence=1.0)
    return WorldFact(**{**data, **kwargs})


def _write(factory, *rows):
    async def seed():
        async with factory() as db:
            db.add_all(rows)
            await db.commit()
    asyncio.run(seed())


async def _system(group):
    state = dict(user_id=1, character_id=13, session_id=1, user_message="今天怎么样",
                 retrieved_memories=[], context_messages=[], character_info={}, intent="",
                 ai_response="", should_update_memory=False, new_memories=[], lang="zh")
    if group:
        state["group_id"] = 8
    ctx = {}
    values = {
        "world_facts": await section_world.world_facts_section(state, ctx),
        "curated_knowledge": await section_curated.curated_knowledge_section(state, ctx),
        "relationship": "",
    }
    assembled = await assembly.assemble_context(state, _section_values=values, _trim=_trim_limits(True))
    return "\n".join(m["content"] for m in assembled["context_messages"] if m["role"] == "system")


@pytest.mark.parametrize("gate", [True, False])
def test_manual_entries_independent_and_original_can_be_confirmed(factory, monkeypatch, gate):
    monkeypatch.setitem(AGENT_FLAGS, "memory_admission_gate", gate)

    async def go():
        async with factory() as db:
            ids = []
            for content in ("图书馆开门时间是星期一上午九点", "图书馆开门时间是星期二上午九点", "周末去游泳"):
                result = await characters.create_world_fact(db, 13, characters._WorldFactCreate(content=content), 1, "zh")
                ids.append(result["id"])
            await characters.update_world_fact(db, 13, ids[1], characters._WorldFactCreate(content="周二下午开馆"), 1, "zh")
            await characters.delete_world_fact(db, 13, ids[2], 1, "zh")
            rows = (await characters.list_world_facts(db, 13, 1, "zh"))["items"]
            assert {r["id"] for r in rows} == set(ids[:2])
            assert all(not r["pending_review"] and not r["is_transient"] for r in rows)
            history = await characters.get_world_fact_history(db, 13, ids[0], 1, "zh")
            assert history["current"]["id"] == ids[0]
            assert [v["id"] for v in history["versions"]] == [ids[0]]
            text = "草稿原文" * 60
            row = _row(text)
            db.add(row)
            await db.commit()
            fid = row.id
            assert next(r["pending_review"] for r in (await characters.list_world_facts(db, 13, 1, "zh"))["items"] if r["id"] == fid)
            await characters.update_world_fact(db, 13, fid, characters._WorldFactCreate(content=text, previous_value=text), 1, "zh")
            await db.refresh(row)
            assert row.object_value == text and row.verify_state == facts.VERIFY_HUMAN
            with pytest.raises(characters.HTTPException) as conflict:
                await characters.update_world_fact(db, 13, fid, characters._WorldFactCreate(content="旧版本", previous_value="已过期的原文"), 1, "zh")
            assert conflict.value.status_code == 409
            await db.refresh(row)
            assert row.object_value == text

    asyncio.run(go())


@pytest.mark.parametrize("enabled,group", [(True, True), (True, False), (False, False)])
def test_world_and_curated_end_to_end(factory, monkeypatch, enabled, group):
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", enabled)
    now = now_naive_utc()
    _write(factory,
           _row("待确认哨兵", is_authoritative=True),
           _row("历史抽取", verify_state=facts.VERIFY_MACHINE),
           _row("账号不同", user_id=2, verify_state=facts.VERIFY_HUMAN),
           _row("过期哨兵", expires_at=now - timedelta(seconds=1), verify_state=facts.VERIFY_HUMAN),
           _row("无权哨兵", audience='["char:14"]', verify_state=facts.VERIFY_HUMAN),
           _row("已确认的折纸约定", verify_state=facts.VERIFY_HUMAN, source="user_setting", author="user"),
           _row("正在晾画", kind="status", predicate="activity", source="life_activity",
                asserted_at=now - timedelta(minutes=45)),
           *[_row(f"人工哨兵{i}", predicate="setting", author="user", source="user_setting",
                  kind=facts.KIND_PREFERENCE, is_authoritative=True) for i in range(6)])

    async def run():
        async with factory() as db:
            return (await _system(group), await facts.get_character_view(13, 1, 3),
                    await build_state_trace(db, character_id=13, user_id=1))
    messages = asyncio.run(run())
    for message in messages:
        for forbidden in ("待确认哨兵", "历史抽取", "账号不同", "过期哨兵", "无权哨兵"):
            assert forbidden not in message
        assert "正在晾画" in message
    assert messages[0].count("已确认的折纸约定") == 1
    assert messages[0].count("人工哨兵") == 6


def test_machine_review_scoped_and_no_cross_owner_merge(factory, monkeypatch):
    monkeypatch.setitem(AGENT_FLAGS, "memory_admission_gate", True)
    _write(factory, _row("机器核验的花期", source="verified", verify_state=facts.VERIFY_MACHINE),
           _row("用户腰不好", source="verified", verify_state=facts.VERIFY_MACHINE),
           _row("另一个账号的条目", user_id=2))

    async def go():
        async with factory() as db:
            r = await facts.assert_curated(db, character_id=13, user_id=1, kind=facts.KIND_FACT,
                                           object_value="另一个账号的条目", source="extractor")
            assert r.user_id == 1
            await db.commit()
            rows = (await db.execute(select(WorldFact).where(WorldFact.object_value == r.object_value))).scalars().all()
            assert {s.user_id for s in rows} == {1, 2}
        grouped = await facts.get_curated_facts(character_id=13, user_id=1)
        assert [r.object_value for r in grouped[facts.KIND_FACT]] == ["机器核验的花期"]

    asyncio.run(go())


def test_live_slots_replace_only_themselves_and_check_audience(factory):
    from app.memory.current_state import _char_world_user_facts

    async def go():
        await facts.fold_status_update(13, 1, "先前状态")
        await facts.fold_status_update(13, 1, "当前状态")
        await facts.fold_activity(13, 1, "独立活动")
        async with factory() as db:
            old = (await db.execute(select(WorldFact).where(WorldFact.object_value == "先前状态"))).scalar_one()
            assert old.status == "superseded" and old.superseded_by
            for audience, value, predicate in (('["user:1"]', "仅用户可见", "mood"),
                                               ('["char:13"]', "可见位置", "location")):
                db.add(_row(value, subject_type="user", subject_id=1, kind="status", predicate=predicate,
                            source="chat_status", audience=audience))
            await db.commit()
            trace = await build_state_trace(db, character_id=13, user_id=1)
        assert await _char_world_user_facts(13, 1) == {"location": "可见位置"}
        for view in (trace, await facts.get_character_view(13, 1)):
            assert "仅用户可见" not in view and "先前状态" not in view
            assert "当前状态" in view and "独立活动" in view and "可见位置" in view

    asyncio.run(go())
