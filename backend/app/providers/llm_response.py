"""OpenAI 兼容响应的文本字段归一；仅提取明确的文本块。"""


def text_content(value) -> str:
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return "".join(text_content(item.get("text")) for item in value
                       if isinstance(item, dict) and item.get("type") in ("text", "output_text"))
    return ""


def reasoning_content(message) -> str:
    return text_content(getattr(message, "reasoning_content", None)) or text_content(getattr(message, "reasoning", None))


def reasoning_tokens(usage) -> int:
    details = getattr(usage, "completion_tokens_details", None)
    return getattr(details, "reasoning_tokens", 0) or 0


def completion_parts(response):
    choice = response.choices[0]
    return choice.message, text_content(choice.message.content), choice.finish_reason, getattr(response, "usage", None)
