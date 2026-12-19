"""连接能力：显式覆盖 > 网关规则 > 型号线索；只作本地判定，不探测上游。"""
import re
from dataclasses import asdict, dataclass
from typing import Literal
from urllib.parse import urlsplit

from pydantic import BaseModel, ConfigDict, Field


class LlmCapabilities(BaseModel):
    """每份连接及其型号的可选覆盖；空对象恢复自动判定。"""

    model_config = ConfigDict(extra="forbid", strict=True)
    model_hint: str | None = Field(default=None, max_length=120)
    thinking_format: Literal["none", "thinking", "enable_thinking", "reasoning_effort", "chat_template_kwargs"] | None = None
    thinking_mode: Literal["toggle", "always", "never", "unknown"] | None = None
    temperature: bool | None = None
    output_token_field: Literal["max_tokens", "max_completion_tokens"] | None = None
    reasoning_budget: int | None = Field(default=None, ge=0, le=131072)
    max_output_tokens: int | None = Field(default=None, ge=1, le=131072)


def validate_capabilities(value) -> dict:
    return LlmCapabilities.model_validate(value if value is not None else {}).model_dump(exclude_none=True)


def model_name(model: str) -> str:
    return model.lower().strip().rsplit("/", 1)[-1].split(":")[0]


def _domain(host: str, domain: str) -> bool:
    return host == domain or host.endswith("." + domain)


@dataclass(frozen=True)
class ResolvedCapabilities:
    thinking_format: str = "none"
    thinking_mode: str = "unknown"
    temperature: bool = True
    output_token_field: str = "max_tokens"
    reasoning_budget: int = 2048
    max_output_tokens: int | None = None
    source: str = "generic"

    def describe(self, thinking: bool = False) -> dict:
        result = asdict(self)
        if self.thinking_mode == "always":
            state = "always"
        elif self.thinking_mode == "never":
            state = "unsupported" if thinking else "disabled"
        elif self.thinking_format == "none" or self.thinking_mode == "unknown":
            state = "unknown"
        else:
            state = "enabled" if thinking else "disabled"
        result["thinking_status"] = state
        return result


def resolve_capabilities(model: str, cfg: dict) -> ResolvedCapabilities:
    overrides = validate_capabilities(cfg.get("capabilities"))
    name = model_name(overrides.get("model_hint") or model)
    host = (urlsplit(cfg.get("base_url") or "").hostname or "").lower()
    provider = (cfg.get("provider") or "").lower()
    values = asdict(ResolvedCapabilities())
    # provider 的通用协议名不表示模型厂商。已填写的厂商标签仍可显式选择其协议。
    gateway = ""
    for domain, tag in (("aliyuncs.com", "dashscope"), ("aliyun.com", "dashscope"),
                        ("deepseek.com", "deepseek"), ("moonshot.cn", "kimi"),
                        ("moonshot.ai", "kimi"), ("bigmodel.cn", "glm"),
                        ("z.ai", "glm"), ("xf-yun.com", "maas"),
                        ("openai.com", "openai")):
        if _domain(host, domain):
            gateway = tag
            break
    if not gateway:
        gateway = {"dashscope": "dashscope", "deepseek": "deepseek", "qwen": "qwen",
                   "zhipu": "glm", "glm": "glm", "kimi": "kimi"}.get(provider, "")
    if gateway:
        values["source"] = "gateway"
    if gateway == "maas":
        # 平台的别名只在该网关解释，不修改实际发送的 model，也不按字符串猜官方版本。
        name = {"xopdeepseekv4flash0731": "deepseek-v4-flash",
                "xopqwen35397b": "qwen3.5", "xopkimik26": "kimi-k2.6",
                "xopglm52": "glm-5.2", "xop3qwen235b2507": "qwen3-instruct"}.get(name, name)
        values.update(thinking_format="enable_thinking", thinking_mode="toggle")
    elif gateway == "dashscope":
        values.update(thinking_format="enable_thinking", thinking_mode="toggle")
    elif gateway in ("deepseek", "kimi", "glm"):
        values.update(thinking_format="thinking", thinking_mode="toggle")
    elif gateway == "qwen":
        values.update(thinking_format="enable_thinking", thinking_mode="toggle")

    if name.startswith("kimi-k"):
        forced = name.startswith(("kimi-k3", "kimi-k2.7", "kimi-k2-thinking"))
        if forced or name.startswith(("kimi-k2.5", "kimi-k2.6")):
            values["temperature"] = gateway == "maas"
        if forced:
            values.update(thinking_mode="always", thinking_format="none")
            if gateway == "kimi" and name.startswith("kimi-k3"):
                values["thinking_format"] = "reasoning_effort"
    elif name.startswith("glm-") and re.match(r"glm-5\.(?:[3-9]|\d{2,})(?:-|$)", name):
        values.update(thinking_mode="always", thinking_format="reasoning_effort" if gateway == "glm" else "none")
    elif name.startswith(("qwen3", "qwen4", "qwen-plus", "qwen-flash")):
        if "thinking" in name or name.startswith(("qwen3.8-2.4t", "qwen3.7-max-preview", "qwen3.7-max-2026-05-17")):
            values.update(thinking_mode="always", thinking_format="none")
        elif "instruct" in name:
            values.update(thinking_mode="never", thinking_format="none")
    elif gateway == "openai" and name.startswith(("o1", "o3", "o4", "gpt-5")):
        values.update(thinking_mode="always", thinking_format="reasoning_effort",
                      output_token_field="max_completion_tokens", temperature=False)
    elif name.startswith(("qwen2", "moonshot-v1", "glm-4-flash")):
        values.update(thinking_mode="never", thinking_format="none")

    if "thinking_format" in overrides and "thinking_mode" not in overrides:
        values["thinking_mode"] = "unknown" if overrides["thinking_format"] == "none" else "toggle"
    values.update({key: value for key, value in overrides.items() if key != "model_hint"})
    if overrides:
        values["source"] = "explicit"
    return ResolvedCapabilities(**values)


def compatibility_payload(cfg) -> dict:
    """配置读取端只返回能力与判定状态，不包含凭据。"""
    config = {key: getattr(cfg, key, None) if cfg else None
              for key in ("base_url", "model", "provider", "capabilities")}
    return {"capabilities": config["capabilities"] or {},
            "compatibility": resolve_capabilities(config["model"] or "", config).describe()}
