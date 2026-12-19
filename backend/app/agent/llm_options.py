"""Chat Completions 参数策略。按最终选中的型号与网关判定，不改变选模、密钥或用户设置。"""
from app.providers.llm_capabilities import model_name, resolve_capabilities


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
    return model_name(model)


def completion_options(model: str, cfg: dict, temperature: float, max_tokens: int,
                       thinking: bool) -> dict:
    """普通/流式共用能力策略；未知网关不猜私有开关。"""
    caps = resolve_capabilities(model, cfg)
    kwargs = {"temperature": temperature, "max_tokens": max_tokens}
    if not caps.temperature:
        kwargs.pop("temperature")
    if caps.thinking_mode == "always" or (thinking and caps.thinking_mode == "toggle"):
        kwargs["max_tokens"] = max(max_tokens, caps.reasoning_budget)
    if caps.max_output_tokens is not None:
        kwargs["max_tokens"] = min(kwargs["max_tokens"], caps.max_output_tokens)
    if caps.output_token_field != "max_tokens":
        kwargs[caps.output_token_field] = kwargs.pop("max_tokens")
    if caps.thinking_mode in ("always", "toggle"):
        body = {"thinking": {"thinking": {"type": "enabled" if thinking else "disabled"}},
                "enable_thinking": {"enable_thinking": thinking},
                "reasoning_effort": {"reasoning_effort": "high" if thinking else "low"},
                "chat_template_kwargs": {"chat_template_kwargs": {"enable_thinking": thinking}}}
        # 强制推理型号不能靠布尔开关关闭；只允许用推理强度控制成本。
        if caps.thinking_mode == "toggle" or caps.thinking_format == "reasoning_effort":
            if caps.thinking_format in body:
                kwargs["extra_body"] = body[caps.thinking_format]
    return kwargs


def strip_rejected_options(exc: Exception, kwargs: dict) -> bool:
    """只有明确拒绝可选参数时才精简请求。网络、鉴权和上下文长度错误不重发。"""
    if getattr(exc, "status_code", None) not in (400, 422):
        return False
    detail = str(exc).lower().replace(kwargs["model"].lower(), "")
    if any(token in detail for token in ("data_inspection_failed", "datainspectionfailed",
                                         "content_policy", "contentfilter", "context_length", "context length")):
        return False
    if not any(token in detail for token in ("unsupported", "not support", "not allowed", "unknown parameter",
                                             "unrecognized", "extra inputs", "must be", "only supported")):
        return False
    removed = False
    if "temperature" in detail:
        removed = kwargs.pop("temperature", None) is not None
    for key in ("thinking", "enable_thinking", "reasoning_effort", "chat_template_kwargs"):
        if key in detail and key in kwargs.get("extra_body", {}):
            kwargs["extra_body"] = {k: v for k, v in kwargs["extra_body"].items() if k != key}
            removed = True
    if kwargs.get("extra_body") == {}:
        kwargs.pop("extra_body")
    return removed


def retry_empty(kwargs: dict, *, finish: str | None, has_reasoning: bool,
                 retried: bool, cfg: dict | None = None) -> bool:
    """只在没有可见正文时调用，一次定向扩容。绝不把推理内容作为正文。"""
    name = _name(kwargs["model"])
    caps = resolve_capabilities(kwargs["model"], cfg or {})
    reasoning_model = caps.thinking_mode == "always" or name.startswith(_REASONING)
    if finish not in (None, "stop", "length"):
        return False
    if finish != "length" and not has_reasoning:
        # 部分代理把推理字段及结束原因一并裁掉，无明确截断证据时不盲目扩容。
        if not retried and not reasoning_model:
            return False
        raise EmptyCompletionError()
    field = "max_completion_tokens" if "max_completion_tokens" in kwargs else "max_tokens"
    budget = kwargs[field]
    ceiling = min(8192, caps.max_output_tokens or 8192)
    # length 是明确耗尽证据，不依赖网关是否保留推理字段或原始型号名。
    if not retried and budget < ceiling and (has_reasoning or finish == "length"):
        kwargs[field] = min(ceiling, max(4096, budget * 2))
        return True
    raise EmptyCompletionError()
