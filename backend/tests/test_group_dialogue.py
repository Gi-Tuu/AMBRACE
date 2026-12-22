"""多角色同轮承接、跨轮复读、主动冒泡。真实临时群库，模型仅回放固定台词。"""
import asyncio
import json
from datetime import timedelta
from unittest.mock import AsyncMock, Mock

import pytest
from sqlalchemy import event, select
from sqlalchemy.ext.asyncio import async_sessionmaker

from _dbclone import clone_engine
from app.application import chat_groups as groups
from app.application.group_dialogue import GroupTurn
from app.models.character import AICharacter, ProactiveMessageLog
from app.models.chat import ChatGroup, ChatGroupMember, ChatGroupMessage
from app.models.user import User
from app.scheduling import group_active
from app.utils.timeutil import now_naive_utc

OWNER, GROUP = 41, 12
FIRST = "趁天还没黑，我们一起去河边散散步吧。"
ECHO = "嗯嗯，我也觉得趁天还没黑，我们一起去河边散散步吧！"
NEW = "我带上手电，回来的小路没有灯。"


def _ai(text, cid=1, gid=GROUP, kind="normal"):
    return ChatGroupMessage(group_id=gid, sender_type="ai", character_id=cid,
                            content=text, msg_type=kind,
                            created_at=now_naive_utc() - timedelta(hours=7))


def _batch(*pairs, key="replies"):
    return json.dumps({key: [{"character_id": cid, "content": text}
                             for cid, text in pairs]}, ensure_ascii=False)


@pytest.fixture
def rooms(tmp_path, monkeypatch):
    engine = clone_engine((tmp_path / "groups.db").as_posix(), pragmas=False)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(group_active, "async_session_factory", factory)
    monkeypatch.setattr(group_active, "_pre_land_conflict", AsyncMock(return_value=""))
    monkeypatch.setattr(groups, "_state_line", AsyncMock(return_value=""))
    monkeypatch.setattr(groups, "_trace_group_reply", Mock())
    monkeypatch.setattr(groups, "_select_speakers", lambda chars, *a, **kw: sorted(
        chars, key=lambda char: char.id))
    monkeypatch.setattr("app.memory.group_memory.group_cognition_enabled_for", AsyncMock(return_value=False))
    monkeypatch.setattr("app.utils.async_tasks.spawn_background", lambda coro: coro.close())

    async def seed():
        async with factory() as db:
            db.add(User(id=OWNER, username="group_owner", nickname="小雨"))
            db.add_all([ChatGroup(id=g, user_id=OWNER) for g in (GROUP, GROUP + 1)])
            for cid, name in enumerate(("小林", "小鹿", "阿禾"), 1):
                db.add(AICharacter(id=cid, name=name, user_id=OWNER, chat_style=f"{name}的专属语气"))
                db.add(ChatGroupMember(group_id=GROUP, character_id=cid))
            await db.commit()
    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


def test_group_message_reads_project_response_columns(rooms):
    from app.models.chat import ChatGroupMessage

    async def run():
        async with rooms() as db:
            ai = ChatGroupMessage(
                group_id=GROUP, sender_type="ai", character_id=1,
                content="群文件已发", file_url="/files/a.pdf", file_name="a.pdf",
                file_size=42, notify_user=1,
            )
            user = ChatGroupMessage(
                group_id=GROUP, sender_type="user", content="收到", notify_user=0,
            )
            db.add_all([ai, user])
            await db.commit()
            messages = await groups.list_messages(db, GROUP, OWNER, "zh")
            mentions = await groups.list_mentions(db, OWNER)
            return messages, mentions

    selects = []

    def capture(connection, cursor, statement, parameters, context, executemany):
        if "FROM chat_group_messages" in statement and statement.lstrip().upper().startswith("SELECT"):
            selects.append(statement)

    engine = rooms.kw["bind"].sync_engine
    event.listen(engine, "before_cursor_execute", capture)
    try:
        messages, mentions = asyncio.run(run())
    finally:
        event.remove(engine, "before_cursor_execute", capture)

    assert [item["content"] for item in messages["items"]] == ["群文件已发", "收到"]
    assert messages["items"][0]["file_url"] == "/files/a.pdf"
    assert messages["items"][0]["file_name"] == "a.pdf"
    assert messages["items"][0]["file_size"] == 42
    assert mentions["total"] == 1
    assert mentions["items"][0]["content"] == "群文件已发"
    assert len(selects) == 2

    list_sql = next(sql for sql in selects if "chat_group_messages.file_url" in sql)
    mention_sql = next(sql for sql in selects if "chat_group_messages.file_url" not in sql)
    assert all(column in list_sql for column in (
        "chat_group_messages.id", "chat_group_messages.sender_type",
        "chat_group_messages.character_id", "chat_group_messages.content",
        "chat_group_messages.file_url", "chat_group_messages.file_name",
        "chat_group_messages.file_size", "chat_group_messages.notify_user",
        "chat_group_messages.created_at",
    ))
    assert all(column not in list_sql for column in (
        "chat_group_messages.msg_type", "chat_group_messages.game_session_id",
    ))
    assert all(column in mention_sql for column in (
        "chat_group_messages.id", "chat_group_messages.group_id",
        "chat_group_messages.character_id", "chat_group_messages.content",
        "chat_group_messages.created_at",
    ))
    assert all(column not in mention_sql for column in (
        "chat_group_messages.file_url", "chat_group_messages.msg_type",
        "chat_group_messages.game_session_id",
    ))


def _models(monkeypatch, runtime, lines, batches):
    monkeypatch.setattr("app.application.flag_service.resolve_flag", AsyncMock(return_value=runtime))
    social = AsyncMock(side_effect=[{"status": "ok", "text": s} for s in lines])
    batch = AsyncMock(side_effect=batches)
    monkeypatch.setattr("app.agent.runtime.run_social_reply", social)
    monkeypatch.setattr("app.agent.llm_client.chat_completion", batch)
    return social, batch


async def _send(db, text="晚饭之后干什么？"):
    result = await groups.send_message(db, GROUP, {"content": text}, OWNER, "zh")
    return [(r["character_id"], r["content"]) for r in result["replies"]]


@pytest.mark.parametrize("runtime", [False, True])
def test_only_new_speech_is_sent_seen_and_saved(rooms, monkeypatch, runtime):
    social, batch = _models(monkeypatch, runtime,
        [FIRST, ECHO, FIRST + NEW],
        [_batch((1, FIRST), (2, ECHO), (1, "第二句不应重复占位"), (3, FIRST + NEW))])

    async def run():
        async with rooms() as db:
            assert await _send(db) == [(1, FIRST), (3, NEW)]
            rows = (await db.scalars(select(ChatGroupMessage).order_by(ChatGroupMessage.id))).all()
            assert [m.content for m in rows] == ["晚饭之后干什么？", FIRST, NEW]
    asyncio.run(run())
    if runtime:
        assert social.await_count == 3
        public = social.await_args_list[-1].kwargs["extra_system"][0]["content"]
        assert FIRST in public and ECHO not in public
        assert "小鹿的专属语气" not in public
    else:
        batch.assert_awaited_once()


@pytest.mark.parametrize("runtime", [False, True])
def test_history_is_local_and_old_lines_do_not_restart(rooms, monkeypatch, runtime):
    more = "刚看了预报，九点以后才下雨。"
    _models(monkeypatch, runtime, [ECHO, NEW, more], [_batch((1, ECHO), (2, NEW), (3, more))])

    async def run():
        async with rooms() as db:
            db.add_all([_ai(FIRST, cid=3), _ai(NEW, gid=GROUP + 1),
                        _ai(more, kind="game_say")])
            for i in range(8):
                db.add(_ai(f"之前的另一件事，约在星期{i}。"))
            await db.commit()
            assert await _send(db, "走夜路需要准备什么？") == [(2, NEW), (3, more)]
    asyncio.run(run())


@pytest.mark.parametrize("partner", [None, 2])
def test_proactive_echo_never_lands_or_counts(rooms, monkeypatch, partner):
    call = AsyncMock(return_value=ECHO if partner is None else _batch((1, ECHO), key="messages"))
    monkeypatch.setattr("app.agent.llm_client.chat_completion", call)

    async def run():
        async with rooms() as db:
            db.add(_ai(FIRST, cid=2))
            await db.commit()
        assert not await group_active.run_group_active(1, GROUP, OWNER, partner)
        async with rooms() as db:
            assert list(await db.scalars(select(ChatGroupMessage.content))) == [FIRST]
            assert not list(await db.scalars(select(ProactiveMessageLog)))
    asyncio.run(run())
    call.assert_awaited_once()


@pytest.mark.parametrize("runtime", [False, True])
def test_repair_once_only_for_missing_mention(rooms, monkeypatch, runtime):
    social, batch = _models(monkeypatch, runtime,
        [FIRST, ECHO, "", NEW],
        [_batch((1, FIRST), (2, ECHO)), _batch((3, "不属于补答范围"), (2, NEW))])

    async def run():
        async with rooms() as db:
            assert await _send(db, "@小鹿 你怎么看？") == [(1, FIRST), (2, NEW)]
            notified = (await db.scalars(select(ChatGroupMessage).where(ChatGroupMessage.notify_user == 1))).all()
            assert [(m.character_id, m.content) for m in notified] == [(2, NEW)]
    asyncio.run(run())
    if runtime:
        assert social.await_count == 4
        req = social.await_args.kwargs
        assert req["character_id"] == 2
        prompt = req["extra_system"][0]["content"]
    else:
        assert batch.await_count == 2
        prompt = batch.await_args.kwargs["messages"][-1]["content"]
    assert prompt.count(FIRST) == 1 and ECHO not in prompt


@pytest.mark.parametrize("runtime", [False, True])
def test_successive_turns_never_retry_indefinitely(rooms, monkeypatch, runtime):
    social, batch = _models(monkeypatch, runtime,
        [FIRST, "", "", ECHO, FIRST, ECHO, ECHO, NEW, FIRST, ""],
        [_batch((1, FIRST)), _batch((3, ECHO)), _batch((2, ECHO)), _batch((3, FIRST), (1, NEW))])

    async def run():
        async with rooms() as db:
            assert await _send(db) == [(1, FIRST)]
            assert await _send(db, "那边有什么？") == []
            assert await _send(db, "需要带什么？") == [(1, NEW)]
            rows = await db.scalars(select(ChatGroupMessage.content).where(
                ChatGroupMessage.sender_type == "ai").order_by(ChatGroupMessage.id))
            assert list(rows) == [FIRST, NEW]
    asyncio.run(run())
    assert (social.await_count, batch.await_count) == ((10, 0) if runtime else (0, 4))


def test_failed_repair_does_not_discard_other_speakers(rooms, monkeypatch):
    social, batch = _models(monkeypatch, True, [], [])
    social.side_effect = [{"status": "ok", "text": line} for line in (FIRST, ECHO, "")] + [TimeoutError()]

    async def run():
        async with rooms() as db:
            assert await _send(db, "@小鹿 你也说说看") == [(1, FIRST)]
    asyncio.run(run())
    assert social.await_count == 4
    batch.assert_not_awaited()


def test_explicit_requests_and_reactions_survive():
    turn = GroupTurn([_ai(FIRST)], "不要复述上一条。")
    assert not turn.accept(1, FIRST)
    assert turn.accept(1, "好呀！") and turn.accept(2, "好呀！")
    assert GroupTurn([_ai(FIRST)], "刚才没听清，再说一遍").accept(1, FIRST)
    assert GroupTurn([_ai(FIRST)]).accept(1, f"你说“{FIRST}”是指哪条河？")
    assert not GroupTurn([], FIRST).accept(1, ECHO)


def test_new_details_are_preserved_and_repeated_sentences_are_trimmed():
    turn = GroupTurn([_ai("我们约在下午三点半去东门。")])
    assert turn.accept(1, "我们约在下午四点半去东门。")
    assert turn.accept(2, "我们约在下午三点半去西门。")
    assert turn.accept(3, "我们不约在下午三点半去东门。")
    assert turn.accept(4, "我们约在下午三点半去东门？")
    assert turn.accept(5, NEW + NEW)
    assert turn.replies[-1]["content"] == NEW
    original = "Will you come with us? Bring a light. It is dark."
    assert turn.accept(6, original) and turn.replies[-1]["content"] == original


def test_distinct_speakers_and_uncovered_facts_stay_visible():
    turn = GroupTurn([_ai(FIRST), _ai(FIRST, cid=2), _ai(FIRST)])
    members = {1: Mock(), 2: Mock()}
    members[1].name, members[2].name = "小林", "小鹿"
    assert turn.history(members, "我") == f"[小鹿] {FIRST}\n[小林] {FIRST}"
    shared = f"[2026-12-11] 小林：{FIRST}；小鹿：{FIRST}"
    other = f"[2026-12-11] 阿禾：{FIRST}"
    assert turn.distinct_facts([shared, other, NEW], members) == [other, NEW]


def test_proactive_watermark_includes_game_but_prompt_does_not(rooms, monkeypatch):
    call = AsyncMock(return_value=NEW)
    monkeypatch.setattr("app.agent.llm_client.chat_completion", call)

    async def run():
        async with rooms() as db:
            game = ChatGroupMessage(group_id=GROUP, sender_type="user", content="游戏台词", msg_type="game_say")
            db.add_all([_ai(FIRST), game])
            await db.commit()
            assert await group_active.run_group_active(1, GROUP, OWNER, None)
            group_active._pre_land_conflict.assert_awaited_once_with(GROUP, 1, game.id)
    asyncio.run(run())
    prompt = str(call.await_args.kwargs["messages"])
    assert "游戏台词" not in prompt and FIRST in prompt


def test_repeated_lead_in_with_a_new_clause_keeps_the_new_point():
    turn = GroupTurn([_ai(FIRST)])
    assert turn.accept(1, ECHO[:-1] + "，" + NEW)
    assert turn.replies[-1]["content"] == NEW
    question = FIRST[:-1] + "，不是改成去电影院了吗？"
    assert turn.accept(2, question) and turn.replies[-1]["content"] == question
    quote = f"“{FIRST[:-1]}，如果没下雨的话。”"
    assert turn.accept(3, quote) and turn.replies[-1]["content"] == quote
