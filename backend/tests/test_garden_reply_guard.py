import asyncio
from unittest.mock import AsyncMock

import pytest
from app.agent.garden_reply import HEADER, checked_reply, feed_snapshot


@pytest.mark.parametrize("answer,ok", [
    ("第一篇《春天》作者：小雨", True),
    ("《未知标题》", False),
    ("作者：虚构作者", False),
    ("第2篇《春天》", False),
    ("第3篇很有意思", False),
    ("《春天》作者：别的人", False),
    ("《春天》作者：小雨。", True),
])
def test_citations(answer, ok):
    text = HEADER + "【花园只读数据】\n1. 《春天》作者：小雨｜板块：春\n内容\n2. 《秋天》作者：秋｜板块：秋"
    messages = [{"role": "user", "content": text}]
    assert feed_snapshot(messages) == text
    assert (checked_reply(answer, text, messages) == answer) == ok
    assert checked_reply(answer, text, []) != answer


def test_guard_before_stream_and_action_parser(monkeypatch):
    from app.agent import nodes
    feed = HEADER + "【花园只读数据】\n1. 《春天》作者：小雨｜板块：春\n内容"
    state = dict(context_messages=[dict(role="user", content=feed), dict(role="user", content="看花园")],
                 _garden_snapshot=feed, stream_sink=AsyncMock(), skip_memory_save=True,
                 user_id=1, character_id=2, session_id=1, new_memories=[], user_message="看花园")
    monkeypatch.setattr("app.agent.llm_client.get_user_llm_config", AsyncMock(return_value=None))
    monkeypatch.setattr(nodes, "_has_after_generate_hook", lambda: False)
    monkeypatch.setattr(nodes, "chat_completion", AsyncMock(return_value="《虚构标题》[MEMO]编造[/MEMO]"))
    monkeypatch.setattr(nodes, "chat_completion_stream", AsyncMock(side_effect=AssertionError))
    out = asyncio.run(nodes.generate_response(state))
    assert not out["streamed"] and "核对" in out["ai_response"]
    assert "编造" not in out["ai_response"] and not out["new_memories"]
    state["stream_sink"].assert_not_called()


def test_no_result_and_normal_chat():
    reply = "我刚看过《回忆》"
    assert checked_reply(reply, None, []) == reply
    for tag in ("【花园只读失败】", "【花园只读结果】"):
        text = HEADER + tag
        assert "回忆" not in checked_reply(reply, text, [{"role": "user", "content": text}])
