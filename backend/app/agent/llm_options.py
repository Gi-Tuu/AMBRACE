"""Chat Completions 参数策略。按最终选中的型号与网关判定，不改变选模、密钥或用户设置。"""
import re
from urllib.parse import urlsplit


_QWEN = ("qwen3", "qwen4", "qwen-plus", "qwen-flash")
_REASONING = _QWEN + ("glm-", "kimi-k")


class EmptyCompletionError(RuntimeError):
    """无可显示的正文，调用方不应重新提交同一轮。"""

    def __init__(self, reason="empty_completion"):
        self.reason = reason
        super().__init__(self.localized("zh"))

    def localized(self, lang: str) -> str:
        from app.i18n import tr_lang
        from app.ui_catalogs import catalogs
        try:
            packs = catalogs()
            pack = packs.get(lang) or packs["zh"]
            detail = pack["messages"]["noResponseFallback"]
        except (OSError, KeyError, ValueError):
            detail = self.reason
        return tr_lang(lang, "ai_llm_failed", err=detail)


def _name(model: str) -> str:
    return model.lower().strip().rsplit("/", 1)[-1].split(":")[0]


def _other_switch(host: str, provider: str, aliyun: bool, thinking: bool, switch: dict):
    if "deepseek" in host or (thinking and "deepseek" in provider):
        return switch
    if thinking and (aliyun or "qwen" in provider):
        return {"enable_thinking": True}
    if thinking and ("zhipu" in provider or "glm" in provider or "bigmodel" in host):
        return switch
    return None


def completion_options(model: str, cfg: dict, temperature: float, max_tokens: int,
                       thinking: bool) -> dict:
    """流式和普通请求共用。第三方转发可用命名空间，不改实际发送的 model。"""
    name = _name(model)
    provider = (cfg.get("provider") or "").lower()
    host = urlsplit(cfg.get("base_url") or "").hostname or ""
    aliyun = host.endswith((".aliyuncs.com", ".aliyun.com")) or "dashscope" in provider
    kwargs = {"temperature": temperature, "max_tokens": max_tokens}
    switch = {"thinking": {"type": "enabled" if thinking else "disabled"}}
    hybrid = {"enable_thinking": thinking} if aliyun else switch
    body = None
    forced = False
    if name.startswith("kimi-k"):
        k3 = name.startswith("kimi-k3")
        forced = k3 or name.startswith(("kimi-k2.7", "kimi-k2-thinking"))
        if forced or name.startswith(("kimi-k2.5", "kimi-k2.6")):
            kwargs.pop("temperature")
        if k3 and not thinking and host.endswith((".moonshot.cn", ".moonshot.ai")):
            body = {"reasoning_effort": "low"}
        elif not forced and name.startswith(("kimi-k2.5", "kimi-k2.6")):
            body = hybrid
    elif name.startswith("glm-"):
        forced = bool(re.match(r"glm-5\.(?:[3-9]|\d{2,})(?:-|$)", name))
        if forced:
            if not thinking and host.endswith((".z.ai", ".bigmodel.cn")):
                body = {"reasoning_effort": "low"}
        elif re.match(r"glm-(?:4\.[5-9]|5\b)", name):
            body = hybrid
    elif name.startswith(_QWEN):
        forced = "thinking" in name or name.startswith((
            "qwen3.8-2.4t", "qwen3.7-max-preview", "qwen3.7-max-2026-05-17",
        ))
        if not forced and "instruct" not in name:
            body = {"enable_thinking": thinking}
    else:
        body = _other_switch(host, provider, aliyun, thinking, switch)

    if body:
        kwargs["extra_body"] = body
    if forced or (thinking and name.startswith(_REASONING)):
        # 这些模型的推理与正文可能共用输出额度。仅补短请求，长任务保留原上限。
        kwargs["max_tokens"] = max(max_tokens, 2048)
    return kwargs


def strip_rejected_options(exc: Exception, kwargs: dict) -> bool:
    """只有明确拒绝可选参数时才精简请求。网络、鉴权和上下文长度错误不重发。"""
    if getattr(exc, "status_code", None) not in (400, 422):
        return False
    detail = str(exc).lower().replace(kwargs["model"].lower(), "")
    if any(token in detail for token in ("data_inspection_failed", "datainspectionfailed",
                                         "content_policy", "contentfilter", "context_length")):
        return False
    removed = False
    if "temperature" in detail:
        removed = kwargs.pop("temperature", None) is not None
    if "thinking" in detail or "reasoning_effort" in detail:
        removed = kwargs.pop("extra_body", None) is not None or removed
    return removed


def retry_empty(kwargs: dict, *, finish: str | None, has_reasoning: bool,
                retried: bool) -> bool:
    """只在没有可见正文时调用，一次定向扩容。绝不把推理内容作为正文。"""
    name = _name(kwargs["model"])
    if finish not in (None, "stop", "length"):
        return False
    if finish != "length" and not has_reasoning:
        # 部分代理把推理字段及结束原因一并裁掉，无明确截断证据时不盲目扩容。
        if not retried and not name.startswith(_REASONING):
            return False
        raise EmptyCompletionError()
    budget = kwargs["max_tokens"]
    if not retried and budget < 8192 and (has_reasoning or name.startswith(_REASONING)):
        kwargs["max_tokens"] = min(8192, max(4096, budget * 2))
        return True
    raise EmptyCompletionError()
