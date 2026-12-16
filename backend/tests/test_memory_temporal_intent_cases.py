import pytest
from app.memory.visibility import asks_history, _past_first
from app.agent.context.section_summaries import _fit_history


@pytest.mark.parametrize("topic", ["工作", "作息", "保单", "称呼"])
@pytest.mark.parametrize("question,history,first", [
    ("现在的{}呢", False, 1),
    ("以前换过，现在的{}呢", False, 1),
    ("以前的{}呢", True, 2),
    ("以前和现在的{}分别是什么", True, 1),
])
def test_intent(topic, question, history, first):
    query = question.format(topic)
    assert asks_history(query) is history
    rows = [dict(id=1, status="active", content=topic+"甲"),
            dict(id=3, status="stale", content="不同主题"),
            dict(id=2, status="stale", content=topic+"乙")]
    ordered = _past_first(rows, query) if history else rows
    assert [r["id"] for r in ordered] == [first, 3, 3-first]


def test_distinguish_questions():
    assert not asks_history("以前换过公司，我现在在哪上班？")
    assert not asks_history("I used to work abroad, where do I work now?")
    assert asks_history("我以前在哪里上班，现在呢？")
    assert asks_history("现在和之前有什么区别？")
    assert not asks_history("还记得吗？")


def test_keep_other_speakers_and_plugins():
    rows = [dict(id=1, status="active", content="工作甲", speaker_id=1),
            dict(id=2, status="stale", content="工作乙", speaker_id=2),
            dict(id=3, status="stale", content="工作丙", speaker_id=1, type="plugin")]
    assert [r["id"] for r in _past_first(rows, "以前的工作")] == [1, 2, 3]


def test_total_budget_preserves_tail_and_other_sections(monkeypatch):
    from app.agent import context_builder as cb
    history = "旧消息\n较早\n多行正文\n新消息"
    tail = "\n\n## 核心记忆\n重要事实"
    header = "开头\n## 最近的对话上下文（越往下越新）\n"
    for count in (1, 3, 10):
        chat = history + "\n最新" * count
        starts = (0, 4, 12, *(len(history)+1+i*3 for i in range(count)))
        content = header + chat + tail
        messages = [dict(role="system", content=content), dict(role="user", content="提问")]
        tokens = (len(content)-5)//2
        monkeypatch.setattr(cb, "_effective_system_budget_tokens", lambda **kw: tokens)
        cb._apply_system_total_quota(messages, history=(chat, starts))
        assert len(messages[0]["content"]) <= tokens*2
        assert messages[0]["content"] == header + "新消息" + "\n最新"*count + tail
        assert messages[1]["content"] == "提问"


def test_message_budget():
    recent = ["旧消息", "甲：多行\n正文", "乙：最新"]
    assert _fit_history(recent, "摘要", 12) == "\n".join(recent[1:])
    assert _fit_history(recent, "摘要", 100) == "摘要\n\n---\n\n" + "\n".join(recent)
    assert _fit_history(recent, "", 0) == ""
    assert _fit_history([], "摘要", 1) == "摘"
    assert _fit_history(["甲"*500]*20, "", 8000) == "\n".join(["甲"*500]*15)
