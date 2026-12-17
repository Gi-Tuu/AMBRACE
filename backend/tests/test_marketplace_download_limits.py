"""Both markets retain bounded reads, caller identity and redirect rejection."""
import importlib
import io
from types import SimpleNamespace
import urllib.error
import urllib.request

import pytest

from app.utils import net_guard


@pytest.mark.parametrize("module_name,user_agent", [
    ("app.api.marketplace", "AICompanion-Marketplace/1.0"),
    ("app.application.emoji_market", "AICompanion-EmojiMarket/1.0"),
])
@pytest.mark.parametrize("payload,limit,too_large", [
    (b"", 0, False), (b"a", 0, True), (b"1234", 4, False), (b"12345", 4, True),
])
def test_gate_market_download_limits_and_identity(monkeypatch, module_name, user_agent, payload, limit, too_large):
    module = importlib.import_module(module_name)
    seen = {}

    class Response(io.BytesIO):
        def read(self, size=-1):
            seen["read_size"] = size
            return super().read(size)

    response = Response(payload)

    def open_response(request, *, timeout):
        seen.update(url=request.full_url, user_agent=request.get_header("User-agent"), timeout=timeout)
        return response

    monkeypatch.setattr(net_guard, "build_no_redirect_opener", lambda url: SimpleNamespace(open=open_response))
    if too_large:
        with pytest.raises(ValueError, match="^too large$"):
            module._fetch_bytes("https://market.example/package.zip", 7.5, limit)
    else:
        assert module._fetch_bytes("https://market.example/package.zip", 7.5, limit) == payload
    assert seen == {"url": "https://market.example/package.zip", "user_agent": user_agent,
                    "timeout": 7.5, "read_size": limit + 1}
    assert response.closed


@pytest.mark.parametrize("code", [301, 302, 303, 307, 308])
def test_gate_market_redirect_never_follows_another_target(code):
    url = "https://market.example/package.zip"
    opener = net_guard.build_no_redirect_opener(url)
    redirect_handler = next(handler for handler in opener.handlers
                            if isinstance(handler, urllib.request.HTTPRedirectHandler))
    with pytest.raises(urllib.error.HTTPError) as caught:
        redirect_handler.redirect_request(urllib.request.Request(url), None, code, "redirect", {},
                                          "http://127.0.0.1/private")
    assert caught.value.filename == url
    assert caught.value.code == 302


def test_gate_market_transport_failure_propagates(monkeypatch):
    def fail(request, *, timeout):
        raise TimeoutError("download timed out")

    monkeypatch.setattr(net_guard, "build_no_redirect_opener", lambda url: SimpleNamespace(open=fail))
    with pytest.raises(TimeoutError, match="download timed out"):
        net_guard.fetch_limited_bytes("https://market.example/package.zip", 1, 100, user_agent="lab")
