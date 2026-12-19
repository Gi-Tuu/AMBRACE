"""跨来源能力与实际请求的离线矩阵，不访问任何真实上游。"""
import asyncio
import json
from types import SimpleNamespace as NS
from unittest.mock import AsyncMock

import httpx
from openai import AsyncOpenAI
import pytest
from pydantic import ValidationError

from app.agent import llm_client as lc
from app.agent.llm_options import completion_options, retry_empty, EmptyCompletionError, strip_rejected_options
from app.providers.llm_capabilities import resolve_capabilities, validate_capabilities


@pytest.mark.parametrize("host,provider,model,extra", [
    ("api.deepseek.com", "openai", "alias", {"thinking": {"type": "enabled"}}),
    ("dashscope.aliyuncs.com", "openai", "alias", {"enable_thinking": True}),
    ("maas-api.cn-huabei-1.xf-yun.com", "openai", "xopqwen35397b", {"enable_thinking": True}),
    ("custom.invalid", "openai", "qwen3.5", None),
    ("custom.invalid", "openai", "glm-5.2", None),
    ("custom.invalid", "openai", "opaque-alias", None),
    ("api.deepseek.com.attacker.invalid", "openai", "alias", None),
    ("custom.invalid", "dashscope", "alias", {"enable_thinking": True}),
])
def test_gate_gateway_precedes_model_family(host, provider, model, extra):
    cfg = {"base_url": "https://" + host, "provider": provider}
    assert completion_options(model, cfg, .5, 900, True).get("extra_body") == extra
    assert "capabilities" not in completion_options(model, cfg, .5, 900, True)


@pytest.mark.parametrize("fmt,expected", [
    ("thinking", {"thinking": {"type": "disabled"}}),
    ("enable_thinking", {"enable_thinking": False}),
    ("reasoning_effort", {"reasoning_effort": "low"}),
    ("chat_template_kwargs", {"chat_template_kwargs": {"enable_thinking": False}}),
    ("none", None),
])
def test_gate_explicit_format_overrides_gateway(fmt, expected):
    cfg = {"base_url": "https://api.deepseek.com", "capabilities": {"thinking_format": fmt}}
    assert completion_options("opaque", cfg, .2, 400, False).get("extra_body") == expected


@pytest.mark.parametrize("value", [{"temperature": "false"}, {"reasoning_budget": -1},
                                   {"max_output_tokens": 0}, {"extra_body": {}},
                                   {"thinking_format": "auto_guess"}])
def test_gate_capability_validation(value):
    with pytest.raises(ValidationError):
        validate_capabilities(value)


def test_gate_forced_and_unsupported_status_and_budget_cap():
    cfg = {"capabilities": {"thinking_mode": "always", "thinking_format": "enable_thinking",
                            "temperature": False, "max_output_tokens": 1500}}
    assert resolve_capabilities("opaque", cfg).describe()["thinking_status"] == "always"
    assert completion_options("opaque", cfg, .2, 400, False) == {"max_tokens": 1500}
    cfg["capabilities"]["thinking_mode"] = "never"
    assert resolve_capabilities("opaque", cfg).describe(True)["thinking_status"] == "unsupported"
    assert completion_options("opaque", cfg, .2, 400, True) == {"max_tokens": 400}
    assert resolve_capabilities("opaque", {}).describe(True)["thinking_status"] == "unknown"


def test_gate_empty_unknown_alias_uses_length_evidence_and_configured_ceiling():
    kwargs = {"model": "opaque", "max_completion_tokens": 900}
    cfg = {"capabilities": {"max_output_tokens": 1200}}
    assert retry_empty(kwargs, finish="length", has_reasoning=False, retried=False, cfg=cfg)
    assert kwargs["max_completion_tokens"] == 1200
    with pytest.raises(EmptyCompletionError):
        retry_empty(kwargs, finish="length", has_reasoning=False, retried=True, cfg=cfg)
    assert not retry_empty({"model": "opaque", "max_tokens": 900}, finish="stop", has_reasoning=False, retried=False)


def test_gate_rejection_does_not_remove_unrelated_fields_or_guess():
    class Error(Exception):
        status_code = 422
    args = {"model": "opaque", "temperature": .5,
            "extra_body": {"enable_thinking": True, "unrelated": "keep"}}
    assert not strip_rejected_options(Error("thinking backend unavailable"), args)
    assert strip_rejected_options(Error("unsupported enable_thinking"), args)
    assert args["extra_body"] == {"unrelated": "keep"}
    for code in (401, 429, 500):
        err = Error("unsupported temperature")
        err.status_code = code
        assert not strip_rejected_options(err, args)


def test_gate_env_capabilities_do_not_leak_to_other_connections(monkeypatch):
    monkeypatch.setattr(lc.settings, "llm_capabilities", {"temperature": False})
    monkeypatch.setattr(lc, "get_server_llm_config", AsyncMock(return_value=None))
    assert asyncio.run(lc._resolve_llm_config())["capabilities"] == {"temperature": False}
    assert asyncio.run(lc._resolve_llm_config(api_key="fake", base_url="https://other.invalid"))["capabilities"] is None
    monkeypatch.setattr(lc, "get_server_llm_config", AsyncMock(return_value={"api_key": "fake", "base_url": "https://server.invalid"}))
    assert asyncio.run(lc._resolve_llm_config())["capabilities"] is None


@pytest.mark.parametrize("stream", [False, True])
def test_gate_real_sdk_custom_connection_and_response_blocks(monkeypatch, stream):
    requests, ledger = [], []
    cfg = {"base_url": "https://self-hosted.invalid/v1", "model": "unrelated-route-id", "api_key": "fake",
           "provider": "openai", "capabilities": {"thinking_format": "chat_template_kwargs",
           "temperature": False, "output_token_field": "max_completion_tokens", "reasoning_budget": 3000}}

    async def handler(request):
        requests.append(json.loads(request.content))
        first = len(requests) == 1
        msg = {"reasoning": "private"} if first else {"content": [{"type": "text", "text": "answer"}]}
        finish = "length" if first else "stop"
        choice = {"index": 0, "finish_reason": finish, "delta" if stream else "message": msg}
        data = {"id": "offline", "created": 1, "model": cfg["model"],
                "object": "chat.completion.chunk" if stream else "chat.completion", "choices": [choice]}
        if stream:
            return httpx.Response(200, text="data: " + json.dumps(data) + "\n\ndata: [DONE]\n\n",
                                  headers={"content-type": "text/event-stream"})
        return httpx.Response(200, json=data)

    async def run():
        monkeypatch.setattr(lc, "_resolve_llm_config", AsyncMock(return_value=cfg))
        monkeypatch.setattr(lc, "_record_usage_async", lambda *a, **kw: ledger.append((a, kw)))
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
            async with AsyncOpenAI(api_key="fake", base_url=cfg["base_url"], http_client=http) as client:
                monkeypatch.setattr(lc, "_client_via_registry", lambda *_: client)
                messages = [{"role": "user", "content": "synthetic"}]
                if stream:
                    return "".join([v async for v in lc.chat_completion_stream(messages, thinking=True)])
                return await lc.chat_completion(messages, thinking=True)
    assert asyncio.run(run()) == "answer"
    assert [r["max_completion_tokens"] for r in requests] == [3000, 6000]
    assert len(ledger) == 2 and all(row[1]["estimated"] for row in ledger)
    for request in requests:
        assert request["model"] == cfg["model"]
        assert request["chat_template_kwargs"] == {"enable_thinking": True}
        assert not {"temperature", "capabilities", "max_tokens", "extra_body"}.intersection(request)
