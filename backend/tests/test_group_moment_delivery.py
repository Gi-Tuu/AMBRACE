"""社交调度回归：真实临时库、固定时钟和抽签，模型与事件仅记录调用。"""
import asyncio
from datetime import datetime, timedelta
from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker

from _dbclone import clone_engine
from app.agent.llm_options import EmptyCompletionError
from app.application import chat_groups, moment_service as ms
from app.models.character import AICharacter, ProactiveMessageLog, ProactiveSettings
from app.models.chat import ChatGroup, ChatGroupMember, ChatGroupMessage
from app.models.game import GameSession
from app.models.life import AIMoment, MomentComment
from app.models.user import User
from app.scheduling import group_active as ga, moment_publisher as publisher
from app.scheduling.executors.social import run_group_active_exec
from app.scheduling.sources.group_active import GroupActiveSource

OWNER, OTHER, GROUP = 11, 12, 30


@pytest.fixture
def social_db(tmp_path, monkeypatch):
    engine = clone_engine((tmp_path / "social.db").as_posix(), pragmas=False)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    for module in (ga, ms, publisher):
        monkeypatch.setattr(module, "async_session_factory", factory)
    monkeypatch.setattr(ga, "random", SimpleNamespace(random=lambda: 0.0, choice=min))
    monkeypatch.setattr(ga, "_pre_land_conflict", AsyncMock(return_value=""))
    monkeypatch.setattr(ms, "build_moment_prompt", AsyncMock(return_value="写一条近况"))
    monkeypatch.setattr(ms, "build_user_profile_text", AsyncMock(return_value=""))
    monkeypatch.setattr(ms, "_identity_block", AsyncMock(return_value=""))
    monkeypatch.setattr(ms, "append_domain_event", AsyncMock())
    monkeypatch.setattr("app.events.publish", Mock())
    monkeypatch.setattr("app.memory.save_memory", AsyncMock())
    monkeypatch.setattr("app.memory.user_facts.get_authoritative_user_location", AsyncMock(return_value=""))
    monkeypatch.setattr("app.agent.llm_client.chat_completion", AsyncMock(return_value="大家今天过得怎么样"))
    monkeypatch.setattr(ms, "chat_completion", AsyncMock(return_value='{"publish":true,"content":"今天买到了新鲜草莓"}'))

    async def seed():
        async with factory() as db:
            db.add_all([
                User(id=OWNER, username="u11", nickname="小雨"),
                User(id=OTHER, username="u12", nickname="小雪"),
                AICharacter(id=1, user_id=OWNER, name="鹿"),
                ChatGroup(id=GROUP, user_id=OWNER),
                ChatGroupMember(group_id=GROUP, character_id=1),
            ])
            await db.commit()
    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


def test_moment_default_and_explicit_settings_route_each_author(social_db, monkeypatch):
    monkeypatch.setattr(publisher, "generate_comments_for_moment", AsyncMock())

    async def run():
        async with social_db() as db:
            db.add_all([
                AICharacter(id=2, user_id=OTHER, name="猫"),
                AICharacter(id=3, user_id=OWNER, name="狗"),
                AICharacter(id=4, user_id=OWNER, name="鸟", is_active=False),
                AICharacter(id=5, user_id=0, name="无主"),
                ProactiveSettings(character_id=2, moments_enabled=True, enable_proactive=False),
                ProactiveSettings(character_id=3, moments_enabled=False),
            ])
            await db.commit()
        await publisher.publish_pending_moments()
        await publisher.publish_pending_moments()  # 两小时内不得再次发
        assert await ms.publish_moment(3, skip_interval=True, extra_hint="状态触发") is None
        assert ms.chat_completion.await_count == 2
        assert {(c.kwargs["user_id"], c.kwargs["character_id"]) for c in ms.chat_completion.await_args_list} == {
            (OWNER, 1), (OTHER, 2),
        }
        async with social_db() as db:
            rows = (await db.scalars(select(AIMoment))).all()
            assert {(m.user_id, m.character_id) for m in rows} == {(OWNER, 1), (OTHER, 2)}
            assert await db.scalar(select(ProactiveSettings).where(ProactiveSettings.character_id == 1)) is None
        assert await ms.publish_moment(3, skip_interval=True, manual=True)
        assert await ms.publish_moment(3, skip_interval=True, manual=True)
        assert await ms.publish_moment(3, skip_interval=True, manual=True)
        assert await ms.publish_moment(3, skip_interval=True, manual=True) is None
    asyncio.run(run())


def test_moment_no_extra_request_after_budget_exhaustion(social_db):
    ms.chat_completion.side_effect = EmptyCompletionError("empty")
    assert asyncio.run(ms.publish_moment(1)) is None
    ms.chat_completion.assert_awaited_once()


@pytest.mark.parametrize("setting, expected", [(None, 1), ("moments_enabled", 0), ("moments_comment_enabled", 0)])
def test_moment_sole_author_replies_once_to_owner(social_db, setting, expected):
    async def run():
        async with social_db() as db:
            db.add_all([
                AICharacter(id=2, user_id=OTHER, name="外人"),
                AIMoment(id=20, user_id=OWNER, character_id=1, content="今天新买了草莓"),
                MomentComment(id=21, moment_id=20, sender_type="user", sender_id=OWNER,
                              sender_name="小雨", user_id=OWNER, content="好吃吗"),
                MomentComment(id=22, moment_id=20, sender_type="user", sender_id=OTHER,
                              sender_name="小雪", user_id=OTHER, content="错归属的评论"),
            ])
            if setting:
                db.add(ProactiveSettings(character_id=1, **{setting: False}))
            await db.commit()
        await ms.generate_comments_for_moment(20)
        await ms.generate_comments_for_moment(20)
        assert ms.chat_completion.await_count == expected
        if expected:
            request = ms.chat_completion.await_args.kwargs
            assert (request["user_id"], request["character_id"]) == (OWNER, 1)
        async with social_db() as db:
            replies = await db.scalars(select(MomentComment).where(MomentComment.sender_type == "ai"))
            assert [(r.sender_id, r.parent_id) for r in replies] == [(1, 21)] * expected
    asyncio.run(run())


def test_group_single_speaker_source_through_executor(social_db):
    from app.agent import llm_client

    async def run():
        items = list(await GroupActiveSource().collect(None))
        assert len(items) == 1
        item = items[0].to_dict()
        candidate = item["candidate"]
        assert candidate == {"character_id": 1, "group_id": GROUP, "user_id": OWNER, "with_id": None}
        assert await run_group_active_exec(item, candidate, 1, None)
        assert not await run_group_active_exec(item, candidate, 1, None)  # 已进入冷却
        assert await ga.collect_group_events() == []
        llm_client.chat_completion.assert_awaited_once()
        request = llm_client.chat_completion.await_args.kwargs
        assert (request["user_id"], request["character_id"]) == (OWNER, 1)
        async with social_db() as db:
            assert (await db.scalars(select(ChatGroupMessage.character_id))).all() == [1]
            assert (await db.scalars(select(ProactiveMessageLog.character_id))).all() == [1]
    asyncio.run(run())


def test_group_limits_partners_and_rechecks_pending_speaker(social_db, monkeypatch):
    from app.agent import llm_client
    now = datetime(2026, 12, 12, 9)
    monkeypatch.setattr(ga, "now_naive_utc", lambda: now)

    async def run():
        async with social_db() as db:
            for cid in range(2, 7):
                db.add(AICharacter(id=cid, user_id=OTHER if cid == 5 else OWNER,
                                   name=f"角色{cid}", is_active=cid != 4))
                db.add(ChatGroupMember(group_id=GROUP, character_id=cid, muted=cid == 2))
            db.add(ProactiveSettings(character_id=3, enable_proactive=False))
            db.add(ChatGroupMessage(group_id=GROUP, character_id=1, sender_type="ai",
                                    content="刚好六小时", created_at=now - timedelta(hours=6)))
            await db.commit()
            assert await ga.collect_group_events() == []
            monkeypatch.setattr(ga, "now_naive_utc", lambda: now + timedelta(seconds=1))
            game = GameSession(group_id=GROUP, user_id=OWNER, game_type="twenty_q", player_mode="multi")
            db.add(game)
            await db.commit()
            assert await ga.collect_group_events() == []
            game.status = "finished"
            await db.commit()
            monkeypatch.setattr(ga.random, "random", lambda: 0.99)
            assert await ga.collect_group_events() == []
            monkeypatch.setattr(ga.random, "random", lambda: 0.0)
            candidate = (await ga.collect_group_events())[0]["candidate"]
            assert candidate["character_id"] == 1 and candidate["with_id"] == 6
            db.add(ProactiveSettings(character_id=1, enable_proactive=False))
            await db.commit()
            assert not await ga.run_group_active(1, GROUP, OWNER, with_id=6)
            assert not await ga.run_group_active(6, GROUP, OTHER)
            llm_client.chat_completion.assert_not_awaited()
            candidate = (await ga.collect_group_events())[0]["candidate"]
            assert candidate["character_id"] == 6 and candidate["with_id"] is None
    asyncio.run(run())


@pytest.mark.parametrize("runtime", [True, False])
def test_group_send_includes_current_message_once(social_db, monkeypatch, runtime):
    current = "周末一起看萤火虫吧"
    call = AsyncMock(return_value={"status": "ok", "text": "好呀"})
    plain = AsyncMock(return_value='{"replies":[{"character_id":1,"content":"好呀"}]}')
    monkeypatch.setattr("app.agent.runtime.run_social_reply", call)
    monkeypatch.setattr("app.agent.llm_client.chat_completion", plain)
    monkeypatch.setattr("app.application.flag_service.resolve_flag", AsyncMock(return_value=runtime))
    monkeypatch.setattr("app.memory.group_memory.group_cognition_enabled_for", AsyncMock(return_value=False))
    monkeypatch.setattr(chat_groups, "_state_line", AsyncMock(return_value=""))
    monkeypatch.setattr(chat_groups, "_trace_group_reply", Mock())
    monkeypatch.setattr("app.utils.async_tasks.spawn_background", lambda coro: coro.close())

    async def run():
        async with social_db() as db:
            db.add(ChatGroupMessage(group_id=GROUP, sender_type="user", content="先说正事"))
            await db.commit()
            result = await chat_groups.send_message(db, GROUP, {"content": current}, OWNER, "zh")
            assert len(result["replies"]) == 1
        if runtime:
            call.assert_awaited_once()
            plain.assert_not_awaited()
            request = call.await_args.kwargs
            text = request["extra_system"][0]["content"] + request["user_message"]
        else:
            text = plain.await_args.kwargs["messages"][1]["content"]
        assert "先说正事" in text and text.count(current) == 1
    asyncio.run(run())
