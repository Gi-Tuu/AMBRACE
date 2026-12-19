"""供应商请求形状与无正文恢复，全部使用离线假上游。"""
import asyncio
from types import SimpleNamespace as NS
from unittest.mock import AsyncMock

import pytest

from app.agent import llm_client as lc
from app.agent.llm_options import EmptyCompletionError, completion_options


@pytest.mark.parametrize("model,host,thinking,extra,has_temp,limit", [
    ("Qwen/Qwen3-32B", "dashscope.aliyuncs.com", False, {"enable_thinking": False}, True, 400),
    ("qwen4-max", "dashscope.aliyuncs.com", False, {"enable_thinking": False}, True, 400),
    ("qwen-plus-latest", "dashscope.aliyuncs.com", False, {"enable_thinking": False}, True, 400),
    ("qwen3.7-max-preview", "proxy.local", False, None, True, 2048),
    ("qwen3.5-plus", "proxy.local", True, None, True, 400),
    ("qwen3-235b-a22b-thinking-2507", "proxy.local", False, None, True, 2048),
    ("qwen3-30b-a3b-instruct-2507", "proxy.local", False, None, True, 400),
    ("zai-org/GLM-4.7", "proxy.local", False, None, True, 400),
    ("glm-5.2", "api.z.ai", True, {"thinking": {"type": "enabled"}}, True, 2048),
    ("glm-5.2", "dashscope.aliyuncs.com", False, {"enable_thinking": False}, True, 400),
    ("glm-5.3", "api.z.ai", False, {"reasoning_effort": "low"}, True, 2048),
    ("glm-5.4", "proxy.local", False, None, True, 2048),
    ("kimi-k2.6", "api.moonshot.cn", False, {"thinking": {"type": "disabled"}}, False, 400),
    ("kimi-k2.5", "dashscope.aliyuncs.com", False, {"enable_thinking": False}, False, 400),
    ("kimi-k2.7-code", "api.moonshot.ai", False, None, False, 2048),
    ("moonshotai/Kimi-K3.1-Pro", "api.moonshot.cn", False, {"reasoning_effort": "low"}, False, 2048),
    ("kimi-k3", "proxy.local", True, None, False, 2048),
    ("deepseek-v4-flash", "api.deepseek.com", False, {"thinking": {"type": "disabled"}}, True, 400),
    ("custom", "proxy.local", False, None, True, 400),
])
def test_effective_options(model, host, thinking, extra, has_temp, limit):
    options = completion_options(model, {"base_url": "https://" + host}, 0.2, 400, thinking)
    assert options.get("extra_body") == extra
    assert ("temperature" in options) == has_temp
    assert options["max_tokens"] == limit


def _install(monkeypatch, outputs, model="qwen3-plus", capabilities=None):
    async def create(**kwargs):
        requests.append(dict(kwargs))
        item = outputs.pop(0)
        if isinstance(item, Exception):
            raise item
        text, reasoning, finish = item
        usage = NS(prompt_tokens=12, completion_tokens=8, total_tokens=20,
                   completion_tokens_details=NS(reasoning_tokens=7 if reasoning else 0))
        if not kwargs.get("stream"):
            message = NS(content=text, reasoning_content=reasoning)
            return NS(choices=[NS(message=message, finish_reason=finish)], usage=usage)

        async def chunks():
            for delta, why in [(NS(reasoning_content=reasoning), None),
                               (NS(content=text), None), (NS(), finish)]:
                yield NS(choices=[NS(delta=delta, finish_reason=why)])
            yield NS(choices=[], usage=usage)
        return chunks()

    requests, ledger = [], []
    cfg = dict(api_key="fake", base_url="https://proxy.local", model=model, provider="test")
    if capabilities is not None:
        cfg["capabilities"] = capabilities
    elif model == "qwen3-plus":
        cfg["capabilities"] = {"thinking_format": "enable_thinking"}
    elif model == "kimi-k2.6":
        cfg["capabilities"] = {"thinking_format": "thinking"}
    monkeypatch.setattr(lc, "_resolve_llm_config", AsyncMock(return_value=cfg))
    monkeypatch.setattr(lc, "_client_via_registry", lambda *_: NS(chat=NS(completions=NS(create=create))))
    monkeypatch.setattr(lc, "_record_usage_async", lambda *a, **kw: ledger.append(a))
    return requests, ledger


def _run(stream, **kwargs):
    async def call():
        messages = [{"role": "user", "content": "hello"}]
        if stream:
            return "".join([piece async for piece in lc.chat_completion_stream(messages, **kwargs)])
        return await lc.chat_completion(messages, **kwargs)
    return asyncio.run(call())


@pytest.mark.parametrize("stream", [True, False])
def test_retry_only_before_visible_text(monkeypatch, stream):
    req, ledger = _install(monkeypatch, [(" \n", "internal", "length"), ("answer", "", "stop")])
    assert _run(stream, max_tokens=400) == "answer"
    assert [r["max_tokens"] for r in req] == [400, 4096]
    assert [r[4] for r in ledger] == [7, 0]
    req, _ = _install(monkeypatch, [("partial", "internal", "length")])
    assert _run(stream) == "partial"
    assert len(req) == 1


@pytest.mark.parametrize("stream", [True, False])
def test_empty_after_retry_and_no_repeat_at_cap(monkeypatch, stream):
    req, ledger = _install(monkeypatch, [(None, "internal", "stop")] * 2, "kimi-k3")
    with pytest.raises(EmptyCompletionError):
        _run(stream)
    assert len(ledger) == len(req) == 2
    assert all("extra_body" not in r and "temperature" not in r for r in req)
    req, _ = _install(monkeypatch, [(None, "", "length")], "glm-5.3")
    with pytest.raises(EmptyCompletionError):
        _run(stream, max_tokens=8192)
    assert len(req) == 1


class _Rejected(Exception):
    status_code = 400


@pytest.mark.parametrize("stream", [True, False])
def test_strip_only_rejected_field_and_never_replay_timeout(monkeypatch, stream):
    req, _ = _install(monkeypatch, [_Rejected("unsupported enable_thinking"), ("yes", "", "stop")])
    assert _run(stream) == "yes"
    assert "extra_body" in req[0] and "extra_body" not in req[1]
    assert req[0]["temperature"] == req[1]["temperature"]
    req, _ = _install(monkeypatch, [_Rejected("unsupported temperature"), ("yes", "", "stop")])
    assert _run(stream) == "yes"
    assert "temperature" not in req[1] and req[0]["extra_body"] == req[1]["extra_body"]
    for error in (TimeoutError(), _Rejected("context length exceeded")):
        req, _ = _install(monkeypatch, [error])
        with pytest.raises(type(error)):
            _run(stream)
        assert len(req) == 1


def test_deep_thinking_returns_separate_content(monkeypatch):
    req, _ = _install(monkeypatch, [("answer", "analysis", "stop")], "kimi-k2.6")
    assert _run(False, include_reasoning=True) == ("answer", "analysis")
    assert req[0]["extra_body"] == {"thinking": {"type": "enabled"}}
    assert "temperature" not in req[0]


def test_sse_budget_exhaustion_skips_chunked_replay(monkeypatch):
    from app.application import chat_service as cs
    monkeypatch.setattr(cs, "_persist_user_message", AsyncMock(return_value=(1, {"id": 1})))
    monkeypatch.setattr(cs, "_run_agent_core", AsyncMock(side_effect=EmptyCompletionError()))
    fallback = AsyncMock()
    monkeypatch.setattr(cs, "send_and_receive_chunked", fallback)
    with pytest.raises(EmptyCompletionError):
        asyncio.run(cs.send_and_receive_stream(1, 1, 2, "hi", lang="zh", sink=AsyncMock()))
    fallback.assert_not_awaited()


@pytest.mark.parametrize("stream", [True, False])
def test_proxy_removed_reasoning_without_length_signal_does_not_replay(monkeypatch, stream):
    req, _ = _install(monkeypatch, [(None, "", "stop")], "glm-5.3")
    with pytest.raises(EmptyCompletionError) as exc:
        _run(stream)
    assert len(req) == 1
    assert exc.value.localized("en") != exc.value.localized("zh")
    assert "empty_completion" not in exc.value.localized("en")


def test_real_sdk_sends_native_json_and_parses_reasoning_delta(monkeypatch):
    import httpx
    import json
    from openai import AsyncOpenAI

    requests = []

    async def handler(request):
        requests.append(json.loads(request.content))
        delta = {"reasoning_content": "private"} if len(requests) == 1 else {"content": "ok"}
        finish = "length" if len(requests) == 1 else "stop"
        event = {"id": "offline", "model": "kimi-k3", "created": 1, "object": "chat.completion.chunk",
                 "choices": [{"index": 0, "finish_reason": finish, "delta": delta}]}
        data = "data: " + json.dumps(event) + "\n\ndata: [DONE]\n\n"
        return httpx.Response(200, text=data, headers={"content-type": "text/event-stream"})

    async def run():
        cfg = dict(api_key="fake", base_url="https://api.moonshot.cn/v1", model="kimi-k3", provider="kimi")
        monkeypatch.setattr(lc, "_resolve_llm_config", AsyncMock(return_value=cfg))
        monkeypatch.setattr(lc, "_record_usage_async", lambda *args, **kw: None)
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
            client = AsyncOpenAI(api_key="fake", base_url=cfg["base_url"], http_client=http)
            monkeypatch.setattr(lc, "_client_via_registry", lambda *_: client)
            pieces = [v async for v in lc.chat_completion_stream([{"role": "user", "content": "hello"}])]
            assert pieces == ["ok"]
    asyncio.run(run())
    assert [req["max_tokens"] for req in requests] == [2048, 4096]
    for req in requests:
        assert req["reasoning_effort"] == "low"
        assert not {"thinking", "temperature", "extra_body"}.intersection(req)
