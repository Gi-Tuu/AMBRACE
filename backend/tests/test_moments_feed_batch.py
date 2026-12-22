# -*- coding: utf-8 -*-
"""T6 朋友圈首页 feed 批量化回归（v3.4.6 第三轮 §5.2，2026-09-10）。

原 list_moments 主循环 N+1（每条 AI 动态查角色 2 次 + 逐条查用户/点赞/点赞人）；本次循环前
一次性 IN 预取。断言与原行为逐字段等价：赞数 / likers 顺序 / liked_by_me / 停用角色过滤。
"""
import asyncio
import os
from datetime import datetime, timedelta

import pytest
from sqlalchemy import delete, event

from _dbclone import clone_engine, make_session_factory

from app.api import moments as moments_api
from app.models.character import AICharacter
from app.models.life import AIMoment, MomentAILike, MomentLike
from app.models.user import User

pytestmark = pytest.mark.slow

NOW = datetime(2026, 9, 10, 12, 0, 0)


@pytest.fixture()
def env(monkeypatch, tmp_path):
    tmp = str(tmp_path)
    engine = clone_engine(os.path.join(tmp, 't.db'))
    factory = make_session_factory(engine)

    async def _init():
        import app.models  # noqa: F401

        # 克隆库默认开 FK（生产同款 PRAGMA）：父行先落库并 commit，子行再一批提交。
        async with factory() as db:
            db.add_all([
                User(id=1, username="u1", nickname="小明", password_hash="x"),
                User(id=2, username="u2", nickname="小红", password_hash="x"),
                # 小鹿/小狼 active；阿呆停用（其动态应被过滤）
                AICharacter(id=11, user_id=1, name="小鹿", is_active=True, timezone_offset=8),
                AICharacter(id=12, user_id=1, name="小狼", is_active=True, timezone_offset=0),
                AICharacter(id=13, user_id=1, name="阿呆", is_active=False),
            ])
            await db.commit()
        async with factory() as db:
            db.add_all([
                AIMoment(id=101, character_id=11, user_id=1, sender_type="ai",
                         content="小鹿发的动态", likes_count=2, is_active=True, created_at=NOW),
                AIMoment(id=102, character_id=None, user_id=1, sender_type="user",
                         content="用户自己发的动态", likes_count=0, is_active=True,
                         created_at=NOW - timedelta(days=1)),
                AIMoment(id=103, character_id=13, user_id=1, sender_type="ai",
                         content="停用角色的动态", likes_count=0, is_active=True,
                         created_at=NOW - timedelta(days=2)),
                AIMoment(id=104, character_id=12, user_id=1, sender_type="ai",
                         content="小狼发的动态", likes_count=1, is_active=True,
                         created_at=NOW - timedelta(days=3)),
                MomentLike(id=1, moment_id=101, user_id=1),
                MomentLike(id=2, moment_id=101, user_id=2),
                MomentLike(id=3, moment_id=102, user_id=2),
                MomentAILike(id=1, moment_id=101, character_id=12),
                MomentAILike(id=2, moment_id=104, character_id=11),
            ])
            await db.commit()

    asyncio.run(_init())
    monkeypatch.setattr(moments_api, "append_domain_event", lambda *a, **k: None)
    yield engine, factory
    engine.sync_engine.dispose()


def _feed(env, user_id=1):
    engine, factory = env
    async def _go():
        async with factory() as db:
            return await moments_api.list_moments(skip=0, limit=50, db=db, user_id=user_id)
    return asyncio.run(_go())


def test_feed_批量化_赞数字段等价(env):
    res = _feed(env)
    by_id = {m.id: m for m in res.moments}
    # 停用角色（阿呆）动态被过滤
    assert 103 not in by_id
    # 101：likes_count 2 + AI 赞 1 = 3；likers 顺序 = 用户赞(created_at asc)+AI 赞(created_at asc)
    m101 = by_id[101]
    assert m101.likes_count == 3
    assert m101.likers == ["小明", "小红", "小狼"]   # 用户赞的昵称 + AI 赞的角色名
    assert m101.liked_by_me is True                  # 用户1 赞过 101
    # 102：用户自己动态，likes_count 0，likers=[小红]（用户2 赞），liked_by_me False
    m102 = by_id[102]
    assert m102.likes_count == 0
    assert m102.likers == ["小红"]
    assert m102.liked_by_me is False
    # 104：likes_count 1 + AI 赞 1 = 2；likers=[小鹿]
    m104 = by_id[104]
    assert m104.likes_count == 2
    assert m104.likers == ["小鹿"]
    assert m104.liked_by_me is False
    # 作者时区：AI 取角色 timezone_offset（小狼=0），用户默认 8
    assert by_id[101].author_tz_offset == 8
    assert by_id[102].author_tz_offset == 8
    assert by_id[104].author_tz_offset == 0


@pytest.mark.parametrize("extra_likers", [False, True])
def test_feed_reuses_authors_and_only_queries_missing_likers(env, extra_likers):
    engine, factory = env

    async def prepare():
        async with factory() as db:
            if extra_likers:
                existing_like = await db.get(MomentAILike, 1)
                existing_like.created_at = NOW
                db.add(AICharacter(id=14, user_id=1, name="无动态角色", is_active=True))
                await db.commit()
                db.add_all([
                    MomentAILike(moment_id=101, character_id=13, created_at=NOW + timedelta(seconds=1)),
                    MomentAILike(moment_id=101, character_id=14, created_at=NOW + timedelta(seconds=2)),
                ])
                user = await db.get(User, 2)
                user.nickname = ""
            else:
                await db.execute(delete(MomentLike).where(MomentLike.user_id == 2))
            await db.commit()

    asyncio.run(prepare())
    reads = {"users": [], "ai_characters": []}

    def capture(connection, cursor, statement, parameters, context, executemany):
        for table in reads:
            if statement.startswith(f"SELECT {table}.id,") and f"{table}.name" in statement:
                reads[table].append(tuple(parameters))
            elif table == "users" and statement.startswith("SELECT users.id,") and "users.nickname" in statement:
                reads[table].append(tuple(parameters))

    event.listen(engine.sync_engine, "before_cursor_execute", capture)
    try:
        res = _feed(env)
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", capture)

    by_id = {m.id: m for m in res.moments}
    assert 103 not in by_id  # 停用角色不能因点赞人补查而重新进入动态列表
    assert by_id[101].liked_by_me is True
    if extra_likers:
        assert by_id[101].likers == ["小明", "u2", "小狼", "阿呆", "无动态角色"]
        assert by_id[101].likes_count == 5
        assert reads["users"] == [(1,), (2,)]
        assert len(reads["ai_characters"]) == 2
        assert set(reads["ai_characters"][0]) == {11, 12, 13}
        assert set(reads["ai_characters"][1]) == {13, 14}
    else:
        assert by_id[101].likers == ["小明", "小狼"]
        assert by_id[101].likes_count == 3
        assert reads["users"] == [(1,)]
        assert len(reads["ai_characters"]) == 1
        assert set(reads["ai_characters"][0]) == {11, 12, 13}


def test_feed_without_likes_keeps_stored_counts(env):
    _, factory = env

    async def prepare():
        async with factory() as db:
            await db.execute(delete(MomentLike))
            await db.execute(delete(MomentAILike))
            await db.commit()

    asyncio.run(prepare())
    by_id = {m.id: m for m in _feed(env).moments}
    assert by_id[101].likes_count == 2
    assert all(m.likers == [] and not m.liked_by_me for m in by_id.values())


def test_feed_liker_does_not_gain_access_to_other_accounts_moments(env):
    # 用户 2 赞过动态不代表其获得用户 1 的动态可见权限。
    res = _feed(env, user_id=2)
    assert res.moments == []
    assert res.total == 0
