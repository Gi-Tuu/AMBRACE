"""Real isolated publication paths; model decisions are synthetic and never sent online."""
import asyncio
import json
from datetime import timedelta
from unittest.mock import AsyncMock, Mock

import pytest
from sqlalchemy import func, select

from _dbclone import clone_engine, make_session_factory
from app.agent import actions, nodes
from app.agent.moment_decision import decided_moment, chat_moment_hint
from app.agent.response_parser import IncrementalResponseChunker
from app.application import moment_service as ms, moment_chat_service as chat_ms
from app.models.character import AICharacter, ProactiveSettings
from app.models.chat import ChatMessage, ChatSession
from app.models.life import AIMoment, LifeActivityLog
from app.models.user import User

CONTENT = "刚整理完自己的画稿，想把这一页留下来。"


@pytest.fixture
def world(tmp_path, monkeypatch, isolated_plugin_registry):
    engine = clone_engine(tmp_path / "moments.db")
    factory = make_session_factory(engine)
    from app.db import database
    for module in (ms, chat_ms, database):
        monkeypatch.setattr(module, "async_session_factory", factory)
    monkeypatch.setattr(ms, "_publish_locks", {})
    monkeypatch.setattr(ms, "chat_completion", AsyncMock(return_value=json.dumps({"publish": True, "content": CONTENT})))
    monkeypatch.setattr(ms, "append_domain_event", AsyncMock())
    monkeypatch.setattr("app.events.publish", Mock())
    monkeypatch.setattr("app.memory.save_memory", AsyncMock())
    monkeypatch.setattr("app.memory.user_facts.get_authoritative_user_location", AsyncMock(return_value=""))
    monkeypatch.setattr("app.application.weather_service.get_user_weather_line", AsyncMock(return_value=""))
    monkeypatch.setattr("app.agent.llm_client.get_user_llm_config", AsyncMock(return_value=None))
    monkeypatch.setattr(ms, "generate_comments_for_moment", AsyncMock())

    async def seed():
        async with factory() as db:
            db.add_all([User(id=101, username="lab_owner", nickname="Lab Owner", password_hash="x"),
                        User(id=102, username="lab_other", nickname="Lab Other", password_hash="x")])
            await db.flush()
            db.add_all([AICharacter(id=201, user_id=101, name="Lab A", personality="安静但愿意分享创作"),
                        AICharacter(id=202, user_id=102, name="Lab B")])
            await db.flush()
            db.add_all([ChatSession(id=301, user_id=101, character_id=201),
                        ChatSession(id=302, user_id=102, character_id=202)])
            await db.commit()
    asyncio.run(seed())
    try:
        yield factory
    finally:
        asyncio.run(engine.dispose())


async def _count(factory):
    async with factory() as db:
        return await db.scalar(select(func.count()).select_from(AIMoment))


async def _drain(*, ignore_errors=False):
    from app.utils.async_tasks import _BG_TASKS
    loop = asyncio.get_running_loop()
    while pending := [task for task in _BG_TASKS if task.get_loop() is loop and not task.done()]:
        await asyncio.wait_for(asyncio.gather(*pending, return_exceptions=ignore_errors), timeout=10)


@pytest.mark.parametrize("raw,expected", [
    ('{"publish":false}', ""), ('{"publish":true,"content":"刚写完一页画稿。"}', "刚写完一页画稿。"),
    ('```json\n{"publish":false}\n```', ""),
])
def test_decision_requires_explicit_choice(raw, expected):
    assert decided_moment(raw) == expected


@pytest.mark.parametrize("raw", ["我现在不想发朋友圈。", '{"publish":"false"}', '[]',
                                 '{"publish":true}', '{"publish":true,"content":[]}',
                                 '{"publish":true,"content":""}'])
def test_decision_invalid_output_never_becomes_a_post(raw):
    with pytest.raises((ValueError, TypeError)):
        decided_moment(raw)


def test_autonomous_skip_is_final_without_memory_events_or_retry(world, monkeypatch):
    ms.chat_completion.return_value = '{"publish":false,"reason":"想留给自己"}'

    async def run():
        from app.scheduling.moment_publisher import publish_pending_moments
        monkeypatch.setattr("app.scheduling.moment_publisher.async_session_factory", world)
        async with world() as db:
            other = await db.get(AICharacter, 202)
            other.is_active = False
            await db.commit()
        await publish_pending_moments()
        assert await _count(world) == 0
        assert ms.chat_completion.await_count == 1
        ms.append_domain_event.assert_not_awaited()
        ms.generate_comments_for_moment.assert_not_awaited()
        from app.memory import save_memory
        save_memory.assert_not_awaited()
    asyncio.run(run())


def test_autonomous_publish_reads_own_experience_and_real_identity(world):
    async def run():
        async with world() as db:
            db.add_all([
                LifeActivityLog(character_id=201, activity_type="create", status="completed",
                                completed_at=ms.now_naive_utc(), output_json=json.dumps({"summary": "画稿已完成"})),
                LifeActivityLog(character_id=202, activity_type="create", status="completed",
                                completed_at=ms.now_naive_utc(), output_json=json.dumps({"summary": "OTHER_PRIVATE"})),
                LifeActivityLog(character_id=201, activity_type="create", status="started",
                                output_json=json.dumps({"summary": "NOT_COMPLETED"})),
            ])
            await db.commit()
        result = await ms.publish_moment(201)
        assert result["content"] == CONTENT
        assert await _count(world) == 1
        request = ms.chat_completion.await_args.kwargs
        assert (request["user_id"], request["character_id"]) == (101, 201)
        prompt = request["messages"][-1]["content"]
        assert "画稿已完成" in prompt
        assert "OTHER_PRIVATE" not in prompt and "NOT_COMPLETED" not in prompt
        assert '"publish":false' in prompt
        assert ms.append_domain_event.await_count == 1
        from app.memory import save_memory
        save_memory.assert_awaited_once()
    asyncio.run(run())


def test_gate_moment_prompt_labels_fact_sources(world):
    async def run():
        async with world() as db:
            char = await db.get(AICharacter, 201)
        prompt = await ms.build_moment_prompt(char)
        assert "【身份与语气参考（不能作为经历证据）】" in prompt
        assert "【可引用的当前事实与经历】" in prompt
        assert "【仅用于避免重复，不是新的经历证据】" in prompt
        assert "不能证明某件经历发生" in prompt
        assert "细节粒度保持与来源一致" in prompt
        assert "有趣的事、感慨、吐槽" not in prompt
        assert "20-80字左右" not in prompt

    asyncio.run(run())


@pytest.mark.parametrize("stream", [False, True])
@pytest.mark.parametrize("user_message", ["这页画稿朋友们看见会很开心吧", "要不要发一条朋友圈", "请把这页画稿发到朋友圈"])
def test_chat_user_intent_can_lead_to_character_publish(world, monkeypatch, stream, user_message):
    raw = "我也想把这页画稿留下来。\n[MOMENT]" + CONTENT + "[/MOMENT]"
    completion = AsyncMock(return_value=raw)
    monkeypatch.setattr(nodes, "chat_completion", completion)

    async def chunks(**kwargs):
        for char in raw:
            yield char
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)
    sink = AsyncMock()

    async def run():
        from app.agent.runtime import _build_initial_state
        state = _build_initial_state(character_id=201, user_id=101, session_id=301,
                                     user_message=user_message, lang="en", reasoning_level=0,
                                     stream_sink=sink if stream else None, moment_publish_allowed=True)
        state["context_messages"] = [{"role": "user", "content": user_message}]
        state = await nodes.generate_response(state)
        await _drain()
        assert await _count(world) == 1
        assert state["moment_publish_result"]["ok"] is True
        assert "MOMENT" not in state["ai_response"]
        assert CONTENT in state["ai_response"]
        assert "朋友圈已发布" not in state["ai_response"]  # English receipt.
        assert state["moment_publish_handled"] is True
        if stream:
            visible = "".join(c.args[1]["text"] for c in sink.await_args_list if c.args[0] == "delta")
            assert CONTENT in visible and "MOMENT" not in visible
            assert "".join(state["stream_blocks"]).replace("\n", "") == state["ai_response"].replace("\n", "")
        else:
            completion.assert_awaited_once()
        ms.chat_completion.assert_not_awaited()  # Chat already chose the content.
        ms.generate_comments_for_moment.assert_awaited_once()
    asyncio.run(run())


@pytest.mark.parametrize("message", ["这页画稿朋友们看见会很开心吧", "要不要发一条朋友圈", "现在就发朋友圈"])
def test_user_request_never_forces_a_publication(world, monkeypatch, message):
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value="这次我想先留给自己。"))

    async def run():
        state = {"user_id": 101, "character_id": 201, "session_id": 301, "user_message": message,
                 "context_messages": [{"role": "user", "content": message}], "moment_publish_allowed": True}
        result = await nodes.generate_response(state)
        assert result["ai_response"] == "这次我想先留给自己。"
        assert await _count(world) == 0
        assert "moment_publish_result" not in result
    asyncio.run(run())


@pytest.mark.parametrize("case", ["disabled", "interval", "limit", "foreign", "missing", "wrong-character"])
def test_chat_publication_keeps_existing_limits_and_ownership(world, case):
    async def run():
        user, char, session = 101, 201, 301
        async with world() as db:
            if case == "disabled":
                db.add(ProactiveSettings(character_id=201, moments_enabled=False))
            elif case in {"interval", "limit"}:
                for index in range(3 if case == "limit" else 1):
                    db.add(AIMoment(character_id=201, user_id=101, content="已有动态", sender_type="ai",
                                    created_at=ms.now_naive_utc() - timedelta(minutes=index)))
            elif case == "foreign":
                user = 102
            elif case == "missing":
                session = 999
            elif case == "wrong-character":
                char = 202
            await db.commit()
        before = await _count(world)
        result = await chat_ms.publish_chat_moment(CONTENT, user_id=user, character_id=char, session_id=session)
        assert result == {"ok": False}
        assert await _count(world) == before
        ms.chat_completion.assert_not_awaited()
    asyncio.run(run())


def test_concurrent_triggers_share_interval_instead_of_double_posting(world):
    async def run():
        results = await asyncio.gather(ms.publish_moment(201), ms.publish_moment(201))
        assert sum(result is not None for result in results) == 1
        assert await _count(world) == 1
        ms.chat_completion.assert_awaited_once()
    asyncio.run(run())


def test_truncated_decision_is_hidden_and_not_executed():
    raw = "想法先放这里。[MOMENT]" + CONTENT
    assert actions.extract_moment(raw) is None
    chunker = IncrementalResponseChunker()
    text = ""
    for char in raw:
        chunker.feed(char)
        text += chunker.disp_delta
    text += "".join(chunker.flush())
    assert CONTENT not in text and "MOMENT" not in text
    assert actions.strip_actions(raw) == "想法先放这里。"


def test_action_hint_and_private_lane_are_explicit():
    assert chat_moment_hint({}) == ""
    assert chat_moment_hint({"moment_publish_allowed": True, "group_id": 1}) == ""
    hint = chat_moment_hint({"moment_publish_allowed": True})
    assert "暗示、明示或要求" in hint and "不强制" in hint
    assert actions.parse_actions(f"[MOMENT]{CONTENT}[/MOMENT]")[0].payload == {"text": CONTENT}


def test_chat_can_publish_without_any_user_request(world, monkeypatch):
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=f"我想留下这页画。[MOMENT]{CONTENT}[/MOMENT]"))

    async def run():
        result = await nodes.generate_response({"user_id": 101, "character_id": 201, "session_id": 301,
                                                "context_messages": [], "user_message": "吃过饭了吗",
                                                "moment_publish_allowed": True})
        await _drain()
        assert result["moment_publish_result"]["ok"] is True
        assert await _count(world) == 1
    asyncio.run(run())


def test_invalid_autonomous_decision_retries_within_original_bound(world):
    ms.chat_completion.side_effect = ["这句不是发布决定。", '{"publish":false}']

    async def run():
        assert await ms.publish_moment(201) is None
        assert await _count(world) == 0
        assert ms.chat_completion.await_count == 2
    asyncio.run(run())


@pytest.mark.parametrize("entry, expected_calls", [("chat", 0), ("background", 2)])
def test_location_conflict_does_not_publish_wrong_current_state(world, monkeypatch, entry, expected_calls):
    content = "和用户在北京的公园坐了一会儿。"
    monkeypatch.setattr("app.memory.user_facts.get_authoritative_user_location", AsyncMock(return_value="上海"))
    monkeypatch.setattr("app.memory.location_guard.location_conflict", lambda text, location: "北京")
    ms.chat_completion.return_value = json.dumps({"publish": True, "content": content})

    async def run():
        if entry == "chat":
            assert await chat_ms.publish_chat_moment(content, user_id=101, character_id=201, session_id=301) == {"ok": False}
        else:
            assert await ms.publish_moment(201) is None
        assert ms.chat_completion.await_count == expected_calls
        assert await _count(world) == 0
    asyncio.run(run())


def test_tool_block_is_reported_without_publishing(world, monkeypatch):
    from dataclasses import replace
    from app.agent import tools
    monkeypatch.setitem(tools._REGISTRY, "moment_publish", replace(tools.get_tool("moment_publish"), enabled=False))
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=f"想分享这一页。[MOMENT]{CONTENT}[/MOMENT]"))

    async def run():
        result = await nodes.generate_response({"user_id": 101, "character_id": 201, "session_id": 301,
                                                "context_messages": [], "moment_publish_allowed": True})
        assert result["moment_publish_result"] == {"ok": False}
        assert "发布失败" in result["ai_response"] and await _count(world) == 0
    asyncio.run(run())


def test_tool_redecision_sees_committed_moment_and_keeps_receipt(world, monkeypatch):
    from app.agent.loop import run_search_loop
    first = f"这页我想分享，再查一下画具。[MOMENT]{CONTENT}[/MOMENT][SEARCH]画具[/SEARCH]"
    completion = AsyncMock(side_effect=[first, "画具资料也找到了。"])
    monkeypatch.setattr(nodes, "chat_completion", completion)

    async def run():
        state = {"user_id": 101, "character_id": 201, "session_id": 301,
                 "user_message": "聊聊画画", "context_messages": [{"role": "user", "content": "聊聊画画"}],
                 "moment_publish_allowed": True}
        state = await nodes.generate_response(state)
        state, steps = await run_search_loop(state, user_id=101, character_id=201,
                                             run_search=AsyncMock(return_value="画具资料"),
                                             throttle=lambda _: True, inject_enabled=lambda: True,
                                             save_history=AsyncMock())
        await _drain()
        assert len(steps) == 1 and completion.await_count == 2
        assert "画具资料也找到了" in state["ai_response"]
        assert state["ai_response"].count("朋友圈已发布") == 1
        assert any("【朋友圈执行结果】" in item["content"] for item in completion.await_args.kwargs["messages"])
        assert await _count(world) == 1
        ms.generate_comments_for_moment.assert_awaited_once()
    asyncio.run(run())


@pytest.mark.parametrize("stream", [False, True])
def test_publish_failure_never_gets_success_receipt(world, monkeypatch, stream):
    raw = f"我想发这一页。[MOMENT]{CONTENT}[/MOMENT]"
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=raw))

    async def chunks(**kwargs):
        yield raw
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)

    async def run():
        async with world() as db:
            db.add(ProactiveSettings(character_id=201, moments_enabled=False))
            await db.commit()
        state = {"user_id": 101, "character_id": 201, "session_id": 301, "user_message": "发一下吧",
                 "context_messages": [], "lang": "zh", "moment_publish_allowed": True,
                 "stream_sink": AsyncMock() if stream else None}
        result = await nodes.generate_response(state)
        assert result["moment_publish_result"] == {"ok": False}
        assert "发布失败" in result["ai_response"]
        assert "已发布" not in result["ai_response"] and "MOMENT" not in result["ai_response"]
        assert await _count(world) == 0
        ms.generate_comments_for_moment.assert_not_awaited()
    asyncio.run(run())


def test_one_turn_does_not_republish_during_tool_redecision(world, monkeypatch):
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=f"我想留个纪念。[MOMENT]{CONTENT}[/MOMENT]"))

    async def run():
        state = {"user_id": 101, "character_id": 201, "session_id": 301, "user_message": "发吧",
                 "context_messages": [], "moment_publish_allowed": True}
        state = await nodes.generate_response(state)
        first = state["moment_publish_result"]
        state = await nodes.generate_response(state)
        await _drain()
        assert state["moment_publish_result"] == first
        assert state["ai_response"].count("朋友圈已发布") == 1
        assert "MOMENT" not in state["ai_response"]
        assert await _count(world) == 1
        ms.generate_comments_for_moment.assert_awaited_once()
    asyncio.run(run())


@pytest.mark.parametrize("nested", ["[IMG_TEXT]配文", "[CAL_DONE]旧备注", "[MEMO_DONE]旧备忘",
                                    '[DEVICE_ACT]{"verb":"tap"}', "【自述更新：不要保存】",
                                    "[mcp.lab.run]{}", "[timer:2m]"])
def test_nested_moment_actions_stay_inside_the_hidden_draft(nested):
    raw = f"先留给自己。[MOMENT]{CONTENT}{nested}[/MOMENT]继续聊天。"
    assert actions.extract_moment(raw) is None
    assert actions.parse_actions(raw) == []
    assert actions.strip_actions(raw) == "先留给自己。继续聊天。"


@pytest.mark.parametrize("side_effect", ["event", "memory", "comments"])
def test_post_commit_side_effect_failure_keeps_success(world, monkeypatch, side_effect):
    if side_effect == "event":
        ms.append_domain_event.side_effect = RuntimeError("event unavailable")
    elif side_effect == "memory":
        monkeypatch.setattr("app.memory.save_memory", AsyncMock(side_effect=RuntimeError("memory unavailable")))
    else:
        ms.generate_comments_for_moment.side_effect = RuntimeError("comment unavailable")

    async def run():
        result = await chat_ms.publish_chat_moment(CONTENT, user_id=101, character_id=201, session_id=301)
        await _drain(ignore_errors=side_effect == "comments")
        assert result["ok"] is True and result["moment_id"] > 0
        assert await _count(world) == 1
    asyncio.run(run())


@pytest.mark.parametrize("change", ["owner", "disabled", "inactive"])
def test_publication_rechecks_eligibility_after_model_decides(world, monkeypatch, change):
    async def decide(**kwargs):
        async with world() as db:
            char = await db.get(AICharacter, 201)
            if change == "owner":
                char.user_id = 102
            elif change == "inactive":
                char.is_active = False
            else:
                db.add(ProactiveSettings(character_id=201, moments_enabled=False))
            await db.commit()
        return json.dumps({"publish": True, "content": CONTENT})

    monkeypatch.setattr(ms, "chat_completion", AsyncMock(side_effect=decide))

    async def run():
        assert await ms.publish_moment(201) is None
        assert await _count(world) == 0
        ms.append_domain_event.assert_not_awaited()
    asyncio.run(run())


def test_chat_owner_change_while_waiting_for_publisher_is_rejected(world, monkeypatch):
    original = ms.publish_moment

    async def changed_owner(character_id, **kwargs):
        async with world() as db:
            char = await db.get(AICharacter, character_id)
            char.user_id = 102
            await db.commit()
        return await original(character_id, **kwargs)

    monkeypatch.setattr(ms, "publish_moment", changed_owner)

    async def run():
        assert await chat_ms.publish_chat_moment(CONTENT, user_id=101, character_id=201, session_id=301) == {"ok": False}
        assert await _count(world) == 0
    asyncio.run(run())


@pytest.mark.parametrize("lane", [{}, {"moment_publish_allowed": True, "group_id": 2}])
def test_unsupported_lane_cleans_decision_without_publishing(world, monkeypatch, lane):
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=f"先聊这页画。[MOMENT]{CONTENT}[/MOMENT]"))

    async def run():
        state = {"user_id": 101, "character_id": 201, "session_id": 301,
                 "user_message": "发一下", "context_messages": [], **lane}
        result = await nodes.generate_response(state)
        assert result["ai_response"] == "先聊这页画。"
        assert "moment_publish_result" not in result
        assert await _count(world) == 0
    asyncio.run(run())


def _install_real_chat_core(world, monkeypatch):
    from langgraph.graph import StateGraph, END
    from app.agent.state import AgentState
    from app.agent import context_builder, persona
    from app.agent.context import assembly
    from app.application import chat_service as cs
    for module in (cs, context_builder, assembly, persona):
        monkeypatch.setattr(module, "async_session_factory", world)
    monkeypatch.setattr(cs, "_cold_war_block", AsyncMock(return_value=False))
    monkeypatch.setattr(cs, "_run_user_turn_signals", AsyncMock())
    monkeypatch.setattr(cs, "_load_reasoning_level", AsyncMock(return_value=0))
    monkeypatch.setattr(cs, "_resolve_emotional_state", AsyncMock(return_value=""))
    monkeypatch.setattr(cs, "_save_phone_desktop_notes", AsyncMock())
    workflow = StateGraph(AgentState)
    workflow.add_node("context", nodes.build_context)
    workflow.add_node("generate", nodes.generate_response)
    workflow.set_entry_point("context")
    workflow.add_edge("context", "generate")
    workflow.add_edge("generate", END)
    monkeypatch.setattr(cs, "agent", workflow.compile())
    return cs


@pytest.mark.parametrize("stream", [False, True])
def test_real_chat_core_injects_capability_and_keeps_other_notes(world, monkeypatch, stream):
    cs = _install_real_chat_core(world, monkeypatch)
    raw = f"我想留下一页。[MOMENT]{CONTENT}[/MOMENT][MEMO]下回继续画[/MEMO]"
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=raw))

    async def chunks(**kwargs):
        for char in raw:
            yield char
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)

    async def run():
        core = await cs._run_agent_core(301, 101, 201, "要不要发到朋友圈", "zh", None,
                                        stream_sink=AsyncMock() if stream else None)
        await _drain()
        messages = core["final_state"]["context_messages"]
        assert any("是否发、发什么由你决定" in item["content"] for item in messages if item["role"] == "system")
        assert messages[-1] == {"role": "user", "content": "要不要发到朋友圈"}
        assert core["memo_text"] == "下回继续画"
        assert core["final_text"].count("朋友圈已发布") == 1
        assert "MOMENT" not in core["final_text"] and "MEMO" not in core["final_text"]
        assert await _count(world) == 1
    asyncio.run(run())


@pytest.mark.parametrize("tts", [False, True])
def test_complete_stream_saves_receipt_once_in_real_chat_history(world, monkeypatch, tts):
    from app.application.chat import streaming
    from app.voice import voice_mode
    from app.events import store
    cs = _install_real_chat_core(world, monkeypatch)
    monkeypatch.setattr(streaming, "async_session_factory", world)
    monkeypatch.setattr(streaming, "_push_user_notify", AsyncMock())
    monkeypatch.setattr(cs, "_run_post_processing", AsyncMock())
    monkeypatch.setattr(cs, "_persist_user_message", AsyncMock(return_value=(None, None)))
    monkeypatch.setattr(store, "append_domain_event", AsyncMock())
    monkeypatch.setattr(voice_mode, "load_character_voice_params", AsyncMock(return_value={}))
    monkeypatch.setattr(nodes, "_synth_stream_block", AsyncMock(return_value="/tts/synthetic.mp3"))
    raw = f"这一页我想留个纪念。[MOMENT]{CONTENT}[/MOMENT]"

    async def chunks(**kwargs):
        for char in raw:
            yield char
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)
    events = []

    async def sink(event, payload):
        events.append((event, payload))

    async def run():
        await streaming.send_and_receive_stream(301, 101, 201, "留个纪念吧", sink=sink, tts=tts)
        await _drain()
        done = [payload for event, payload in events if event == "done"]
        assert len(done) == 1 and len(done[0]["blocks"]) == 2
        assert done[0]["message"]["content"].count("朋友圈已发布") == 1
        assert not any(event in {"error", "reset_blocks"} for event, _ in events)
        async with world() as db:
            rows = (await db.scalars(select(ChatMessage).where(ChatMessage.session_id == 301)
                                     .order_by(ChatMessage.id))).all()
            assert [row.content for row in rows] == [item["content"] for item in done[0]["blocks"]]
            assert sum("朋友圈已发布" in row.content for row in rows) == 1
            assert all("MOMENT" not in row.content for row in rows)
        assert await _count(world) == 1
    asyncio.run(run())


def test_receipt_delivery_failure_does_not_repeat_model_or_publication(world, monkeypatch):
    raw = f"我也想分享这一页。[MOMENT]{CONTENT}[/MOMENT]"

    async def chunks(**kwargs):
        yield raw
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)
    monkeypatch.setattr(nodes, "_synth_stream_block", AsyncMock(return_value=None))
    calls = []

    async def save(index, text, url):
        calls.append(text)
        if "朋友圈已发布" in text:
            raise RuntimeError("save unavailable")
        return {"id": index + 1, "content": text}

    async def run():
        result = await nodes.generate_response({"user_id": 101, "character_id": 201, "session_id": 301,
                                                "context_messages": [], "moment_publish_allowed": True,
                                                "stream_sink": AsyncMock(), "tts": True, "block_sink": save})
        await _drain()
        assert result["moment_publish_result"]["ok"] is True
        assert len(result["stream_blocks"]) == 2 and len(result["stream_saved"]) == 1
        assert "朋友圈已发布" in result["ai_response"]
        assert len(calls) == 2 and await _count(world) == 1
        ms.chat_completion.assert_not_awaited()
    asyncio.run(run())


def test_chat_action_survives_real_graph_and_returns_committed_result(world, monkeypatch):
    from langgraph.graph import StateGraph, END
    from app.agent.state import AgentState
    from app.agent.runtime import _build_initial_state
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=f"这一页我想分享。[MOMENT]{CONTENT}[/MOMENT]"))
    workflow = StateGraph(AgentState)
    workflow.add_node("generate", nodes.generate_response)
    workflow.set_entry_point("generate")
    workflow.add_edge("generate", END)

    async def run():
        initial = _build_initial_state(character_id=201, user_id=101, session_id=301,
                                       user_message="也想让朋友看看", lang="zh", reasoning_level=0,
                                       moment_publish_allowed=True)
        result = await workflow.compile().ainvoke(initial)
        await _drain()
        assert result["moment_publish_handled"] is True
        assert result["moment_publish_result"]["moment_id"] > 0
        assert await _count(world) == 1
        assert "朋友圈已发布" in result["ai_response"]
    asyncio.run(run())


def test_stream_tts_receipt_is_one_additional_saved_block(world, monkeypatch):
    raw = f"这一页我也想留下来。[MOMENT]{CONTENT}[/MOMENT]"

    async def chunks(**kwargs):
        yield raw
    monkeypatch.setattr(nodes, "chat_completion_stream", chunks)
    monkeypatch.setattr(nodes, "_synth_stream_block", AsyncMock(return_value="/tts/fake.mp3"))
    saved = []

    async def save(index, text, url):
        item = {"id": index + 1, "content": text, "tts_url": url}
        saved.append(item)
        return item

    async def run():
        state = {"user_id": 101, "character_id": 201, "session_id": 301, "user_message": "好呀",
                 "context_messages": [], "moment_publish_allowed": True, "stream_sink": AsyncMock(),
                 "tts": True, "block_sink": save}
        result = await nodes.generate_response(state)
        await _drain()
        assert len(result["stream_blocks"]) == len(result["stream_saved"]) == len(saved) == 2
        assert "朋友圈已发布" in saved[-1]["content"]
        assert all("MOMENT" not in item["content"] for item in saved)
        assert await _count(world) == 1
    asyncio.run(run())


def test_embedded_actions_in_a_moment_are_not_executed_or_remembered(world, monkeypatch):
    raw = f"先不发了。[MOMENT]{CONTENT}[MEMO]不要执行[/MEMO]【记忆：不要入库】[/MOMENT]"
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value=raw))

    async def run():
        result = await nodes.generate_response({"user_id": 101, "character_id": 201, "session_id": 301,
                                                "user_message": "在吗", "context_messages": [],
                                                "moment_publish_allowed": True})
        assert result["ai_response"] == "先不发了。"
        assert result["new_memories"] == []
        assert actions.parse_actions(raw) == []
        assert await _count(world) == 0
    asyncio.run(run())
