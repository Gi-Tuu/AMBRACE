"""通用 OpenAI 兼容 LLM 客户端封装（服务器级全局配置 + 用户级 BYOK + .env 兜底）"""
import asyncio
from app.utils.async_tasks import spawn_background
from app.agent.llm_options import completion_options, retry_empty, strip_rejected_options
from app.providers.llm_capabilities import resolve_capabilities
from app.providers.llm_response import text_content, reasoning_content, reasoning_tokens, completion_parts

from openai import AsyncOpenAI

from app.config import settings
import contextvars as _contextvars
import hashlib as _hashlib
import os as _os

# ── 花园只读链路：最终模型输入固定枚举观测（默认关）──
_GARDEN_OBS_CTX = _contextvars.ContextVar("garden_obs", default=None)


def set_garden_obs(corr: str) -> None:
    """请求内短期关联：仅 corr + 固定状态；不进入 messages。"""
    _GARDEN_OBS_CTX.set({"corr": corr, "request": 1, "business": "unknown", "injected": "unknown"})


def update_garden_obs(**fields) -> None:
    cur = _GARDEN_OBS_CTX.get()
    if cur is None:
        return
    cur = dict(cur)
    cur.update({k: v for k, v in fields.items() if k in ("business", "injected", "expected_text_hash")})
    _GARDEN_OBS_CTX.set(cur)


def clear_garden_obs() -> None:
    _GARDEN_OBS_CTX.set(None)


def obs_final_messages(messages: list[dict], *, stream: bool) -> None:
    """在真正调用模型前记录固定枚举；不读/写消息内容。禁用时零日志。"""
    if _os.environ.get("GARDEN_OBS_V1") != "1":
        return
    ctx = _GARDEN_OBS_CTX.get()
    if not ctx:
        return
    try:
        total = sum(len(str(m.get("content") or "")) for m in (messages or []))
        expected = str(ctx.get("expected_text_hash") or "")
        retained = "unknown"
        if expected:
            retained = "0"
            for m in messages or []:
                if _hashlib.sha256(str(m.get("content") or "").encode("utf-8")).hexdigest() == expected:
                    retained = "1"
                    break
        _logger.info("garden_obs stage=final_input corr=%s request=%s business=%s "
                     "injected=%s retained=%s stream=%s message_count=%d total_chars=%d",
                     ctx.get("corr"), ctx.get("request"), ctx.get("business"),
                     ctx.get("injected"), retained, bool(stream), len(messages or []), total)
    except Exception:
        pass
from app.utils.llm_channel import CHANNEL_MAX_LEN, get_channel
from app.utils.logger import get_logger

_logger = get_logger("agent.llm")

# 任务常量：按用途指定模型（P1②，2026-08-12）；chat=聊天主链路（沿用 api_configs 表）
TASK_CHAT = "chat"
TASK_MEMORY = "memory"
TASK_CARD = "card"
TASK_EMOTION = "emotion"
TASK_STATUS = "status"
TASK_REVIEW = "review"
TASK_MESSAGE = "message"
TASK_DIARY = "diary"
TASK_TIMELINE = "timeline"
TASK_PLUGIN_AI = "plugin_ai"  # 48b：角色开放成 API（chat_completion task 记账归因；48c 插件 chat 同字符串）

# 任务目录（供 API 配置页渲染；chat 主链路走现有 api_configs，不在此列）
TASK_LLM_CATALOG: list[dict] = [
    {"task": TASK_MEMORY, "name": "记忆处理", "desc": "记忆提取/摘要/意义/去重/对话摘要"},
    {"task": TASK_CARD, "name": "织库卡片", "desc": "全景记忆卡片编排"},
    {"task": TASK_EMOTION, "name": "情绪关怀", "desc": "主动情绪关心"},
    {"task": TASK_STATUS, "name": "状态评估", "desc": "角色状态更新/状态触发消息"},
    {"task": TASK_REVIEW, "name": "记忆复习", "desc": "情境记忆复习"},
    {"task": TASK_MESSAGE, "name": "主动消息", "desc": "问候/生日/纪念日/节日消息"},
    {"task": TASK_DIARY, "name": "日记生成", "desc": "角色每日日记"},
    {"task": TASK_TIMELINE, "name": "时光轴", "desc": "时光里程碑生成"},
]

# 密钥池轮换状态：raw key 串 -> 下一轮下标（单进程，GIL 保护足够）
_key_pool_index: dict[str, int] = {}


def _split_api_keys(raw: str | None) -> list[str]:
    """解析密钥池：支持逗号/分号/换行/竖线分隔，或 JSON 数组字符串"""
    if not raw:
        return []
    s = raw.strip()
    if s.startswith("["):
        import json as _json
        try:
            arr = _json.loads(s)
            if isinstance(arr, list):
                return [str(x).strip() for x in arr if str(x).strip()]
        except Exception:
            pass
    parts = [p.strip() for p in s.replace("\n", ",").replace("|", ",").split(",") if p.strip()]
    return parts


def _pick_api_key(raw: str | None) -> str | None:
    """密钥池轮换取一个 Key；单 Key 直接返回"""
    keys = _split_api_keys(raw)
    if not keys:
        return None
    if len(keys) == 1:
        return keys[0]
    idx = _key_pool_index.get(raw, 0)
    _key_pool_index[raw] = idx + 1
    return keys[idx % len(keys)]

# api_configs 表中 user_id=0 表示"服务器级全局配置"（开源部署：填一次，代码/.env 零密钥）
SERVER_CONFIG_UID = 0
# user_id=-1 表示"服务器级降级备用配置"（如 DeepSeek 兜底）：仅 LLM 审核/主端点失败时自动切换，不显示在 API 配置页
SERVER_FALLBACK_UID = -1

# 客户端缓存：按 (base_url, api_key) 键缓存，支持多端点切换
_clients: dict[tuple[str, str], AsyncOpenAI] = {}


def _client_key(base_url: str, api_key: str) -> tuple[str, str]:
    return (base_url, api_key)


def get_llm_client(api_key: str | None = None, base_url: str | None = None) -> AsyncOpenAI:
    """获取 LLM 客户端（首次调用时初始化，绕过系统代理）"""
    key = api_key or (settings.llm_api_key or settings.deepseek_api_key)
    url = base_url or (settings.llm_base_url or settings.deepseek_base_url)
    ck = _client_key(url, key)
    if ck not in _clients:
        import httpx
        # 显式超时（读取 90s / 连接 15s）：防止 VPN 切换等场景连接被静默丢弃后无限挂起
        # 不复用 keepalive 连接：每次请求新建连接，规避僵尸连接复用导致的 LLM 调用卡死
        _http_client = httpx.AsyncClient(
            proxy=None,
            timeout=httpx.Timeout(90.0, connect=15.0),
            limits=httpx.Limits(max_keepalive_connections=0, max_connections=8),
            transport=httpx.AsyncHTTPTransport(retries=1),
        )
        _clients[ck] = AsyncOpenAI(
            api_key=key,
            base_url=url,
            http_client=_http_client,
            timeout=httpx.Timeout(90.0, connect=15.0),
        )
    return _clients[ck]


def _client_via_registry(cfg: dict, picked_key: str) -> AsyncOpenAI:
    """X3（2026-08-31）：经 provider 注册表取 LLM 客户端（flag provider_registry，默认开）。

    - 开：resolve_provider("llm") → 工厂收运行时 {api_key, base_url}（密钥不进注册表）；
      cfg["provider"] 与注册名精确匹配可选中插件 provider，未匹配走内置 openai_compatible；
    - 注册表无命中/工厂异常/工厂返回 None → 回退内置直连 get_llm_client（fail-open，
      与旧链路逐字节一致；工厂体晚绑定本模块，monkeypatch 接缝不变）。
    """
    try:
        from app.agent.loop import AGENT_FLAGS as _af
        flag_on = bool(_af.get("provider_registry", True))
    except Exception:
        flag_on = True
    if not flag_on:
        return get_llm_client(api_key=picked_key, base_url=cfg.get("base_url"))
    try:
        from app.providers.registry import resolve_provider
        hit = resolve_provider("llm", {"provider": cfg.get("provider")})
        if hit is not None:
            _name, factory = hit
            client = factory({"api_key": picked_key, "base_url": cfg.get("base_url")})
            if client is not None:
                return client
    except Exception as e:
        _logger.warning("provider registry llm resolve failed, fallback to builtin: %s", e)
    return get_llm_client(api_key=picked_key, base_url=cfg.get("base_url"))


async def get_user_llm_config(user_id: int | None) -> dict | None:
    """读取用户级 BYOK 配置（api_configs 表，enabled=True 时生效）；无则 None"""
    if not user_id:
        return None
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.config import ApiConfig
        async with async_session_factory() as db:
            result = await db.execute(
                select(ApiConfig).where(ApiConfig.user_id == user_id)
            )
            cfg = result.scalar_one_or_none()
            if cfg and cfg.enabled and (cfg.base_url or cfg.api_key):
                return {
                    "base_url": cfg.base_url,
                    "api_key": cfg.api_key,
                    "model": cfg.model,
                    "provider": getattr(cfg, "provider", None),
                    "capabilities": getattr(cfg, "capabilities", None),
                }
    except Exception as e:
        _logger.warning("get_user_llm_config failed user=%s: %s", user_id, e)
    return None


async def get_server_llm_config() -> dict | None:
    """读取服务器级全局 LLM 配置（api_configs user_id=0，enabled=True）；无则 None"""
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.config import ApiConfig
        async with async_session_factory() as db:
            result = await db.execute(
                select(ApiConfig).where(ApiConfig.user_id == SERVER_CONFIG_UID)
            )
            cfg = result.scalar_one_or_none()
            if cfg and cfg.enabled and (cfg.base_url or cfg.api_key):
                return {
                    "base_url": cfg.base_url,
                    "api_key": cfg.api_key,
                    "model": cfg.model,
                    "provider": getattr(cfg, "provider", None),
                    "capabilities": getattr(cfg, "capabilities", None),
                }
    except Exception as e:
        _logger.warning("get_server_llm_config failed: %s", e)
    return None


async def get_task_llm_config(user_id: int | None, task: str, character_id: int | None = None) -> dict | None:
    """任务专用 LLM 配置：用户级(task) → 服务器级(task) → None（调用方回退 chat 配置）。

    character_id：角色绑定的「我的 LLM」配置（#68），解析优先级见 resolve_character_llm_config。
    """
    if not task or task == TASK_CHAT:
        return None
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.agent import TaskLlmConfig
        async with async_session_factory() as db:
            cfg = None
            if user_id:
                result = await db.execute(
                    select(TaskLlmConfig).where(
                        TaskLlmConfig.user_id == user_id, TaskLlmConfig.task == task,
                    )
                )
                cfg = result.scalar_one_or_none()
            if cfg is None or not (cfg.enabled and (cfg.base_url or cfg.api_key)):
                result = await db.execute(
                    select(TaskLlmConfig).where(
                        TaskLlmConfig.user_id == SERVER_CONFIG_UID, TaskLlmConfig.task == task,
                    )
                )
                cfg = result.scalar_one_or_none()
            if cfg and cfg.enabled and (cfg.base_url or cfg.api_key):
                return {
                    "base_url": cfg.base_url,
                    "api_key": cfg.api_key,
                    "model": cfg.model,
                    "provider": getattr(cfg, "provider", None),
                    "capabilities": getattr(cfg, "capabilities", None),
                }
    except Exception as e:
        _logger.warning("get_task_llm_config failed task=%s user=%s: %s", task, user_id, e)
    return None


async def get_fallback_llm_config() -> dict | None:
    """读取服务器级降级备用 LLM 配置（api_configs user_id=-1，enabled=True）；无则 None"""
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.config import ApiConfig
        async with async_session_factory() as db:
            result = await db.execute(
                select(ApiConfig).where(ApiConfig.user_id == SERVER_FALLBACK_UID)
            )
            cfg = result.scalar_one_or_none()
            if cfg and cfg.enabled and (cfg.base_url or cfg.api_key):
                return {
                    "base_url": cfg.base_url,
                    "api_key": cfg.api_key,
                    "model": cfg.model,
                    "provider": getattr(cfg, "provider", None),
                    "capabilities": getattr(cfg, "capabilities", None),
                }
    except Exception as e:
        _logger.warning("get_fallback_llm_config failed: %s", e)
    return None


async def _resolve_llm_config(api_key: str | None = None, base_url: str | None = None,
                              model: str | None = None,
                              provider: str | None = None,
                              user_id: int | None = None,
                              task: str | None = None,
                              character_id: int | None = None,
                              capabilities: dict | None = None) -> dict:
    """解析生效配置：任务专用(用户级→服务器级) > 显式传入(用户BYOK) > 服务器级DB配置 > .env 兜底

    character_id：角色绑定的「我的 LLM」配置（#68），解析优先级见 resolve_character_llm_config。
    """
    # BYOK 安全（2026-08-16 审计）：base_url 与 api_key 必须成对，单独 base_url 时丢弃（防服务器 key 发往任意端点）
    if base_url and not api_key:
        base_url = None
    explicit = bool(api_key or base_url)
    config_id: int | None = None
    selected = explicit

    # 1. 任务专用（非 chat）：用户级→服务器级（保持「无显式 BYOK 时生效」的既有语义）
    task_found = False
    if not explicit and task and task != TASK_CHAT:
        tcfg = await get_task_llm_config(user_id, task, character_id=character_id)
        if tcfg:
            api_key = tcfg.get("api_key") or api_key
            base_url = tcfg.get("base_url") or base_url
            model = tcfg.get("model") or model
            provider = tcfg.get("provider") or provider
            capabilities = tcfg.get("capabilities")
            explicit = bool(api_key or base_url)
            task_found = True
            selected = True

    # 2-4. 新 user_llm_configs 链（#68 P0）：角色绑定 > 用户默认 > 主账号共享默认（仅子账号）。
    #      优先级高于显式 api_configs BYOK；未命中任何新配置时回退原链路（兼容既有 BYOK 行为）。
    if user_id and not task_found:
        from app.application.llm_config_service import (
            resolve_character_llm_config,
            resolve_user_default_config,
            resolve_family_default_config,
        )
        cfg_dict = await resolve_character_llm_config(character_id, user_id)
        if cfg_dict is None:
            cfg_dict = await resolve_user_default_config(user_id)
        if cfg_dict is None:
            cfg_dict = await resolve_family_default_config(user_id)
        if cfg_dict:
            api_key = cfg_dict.get("api_key") or api_key
            base_url = cfg_dict.get("base_url") or base_url
            model = cfg_dict.get("model") or model
            provider = cfg_dict.get("provider") or provider
            capabilities = cfg_dict.get("capabilities")
            config_id = cfg_dict.get("config_id") or config_id
            explicit = bool(api_key or base_url)
            selected = True

    if not explicit:
        srv = await get_server_llm_config()
        if srv:
            api_key, base_url, model = srv.get("api_key"), srv.get("base_url"), srv.get("model")
            provider = srv.get("provider")
            capabilities = srv.get("capabilities")
            selected = True
    if not selected and capabilities is None:
        capabilities = settings.llm_capabilities
    api_key = api_key or (settings.llm_api_key or settings.deepseek_api_key)
    base_url = base_url or (settings.llm_base_url or settings.deepseek_base_url)
    return {"api_key": api_key, "base_url": base_url, "model": model, "provider": provider, "config_id": config_id, "capabilities": capabilities}


async def load_character_reasoning_level(character_id: int | None) -> int:
    """读取角色「思考过程」挡位：0=关闭 / 1=简单思考 / 2=深度思考。

    与聊天主链路（chat_service._load_reasoning_level）同源；主动通道统一用它，
    保证主动消息与私聊的思考设置一致。无记录/失败返回 0。"""
    if not character_id:
        return 0
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.models.character import ProactiveSettings
        async with async_session_factory() as db:
            row = (await db.execute(
                select(ProactiveSettings.reasoning_level)
                .where(ProactiveSettings.character_id == character_id)
            )).scalar_one_or_none()
        return int(row or 0)
    except Exception:
        return 0


def _log_compatibility(cfg: dict, model: str, thinking: bool):
    state = resolve_capabilities(model, cfg).describe(thinking)
    _logger.info("LLM compatibility: source=%s thinking=%s format=%s output=%s",
                 state["source"], state["thinking_status"], state["thinking_format"], state["output_token_field"])
    if thinking and state["thinking_status"] in ("unknown", "unsupported"):
        _logger.warning("LLM requested thinking is %s; capability override may be required", state["thinking_status"])


async def _create_completion(client, kwargs: dict):
    """普通请求等完整结果，SSE 等响应头。参数被拒时只对同一网关精简一次。"""
    for attempt in range(2):
        try:
            return await asyncio.wait_for(client.chat.completions.create(**kwargs), timeout=100.0)
        except asyncio.TimeoutError as exc:
            raise TimeoutError("LLM request timeout") from exc
        except Exception as exc:
            if attempt or not strip_rejected_options(exc, kwargs):
                raise
            _logger.warning("LLM optional parameter rejected model=%s stream=%s",
                            kwargs["model"], bool(kwargs.get("stream")))


async def _track_usage(cfg, model, task, user_id, usage, *, stream=False,
                       messages=None, text="", reasoning_chars=0):
    """按每次真正生成分别记账，包括耗尽预算的第一次。记录 token，不记录正文或思考。"""
    try:
        if usage is not None:
            reasoning = getattr(getattr(usage, "completion_tokens_details", None), "reasoning_tokens", None)
            _logger.info(
                "LLM %susage: prompt=%s completion=%s total=%s reasoning=%s cache=%s",
                "stream " if stream else "", usage.prompt_tokens, usage.completion_tokens,
                usage.total_tokens, reasoning, _usage_cache_text(usage),
            )
            _record_usage_async(cfg.get("provider"), model, usage.prompt_tokens or 0,
                                usage.completion_tokens or 0, reasoning or 0, task=task,
                                user_id=user_id, config_id=cfg.get("config_id"),
                                group_owner_id=await _resolve_group_owner_id(user_id))
        else:
            prompt = _estimate_prompt_tokens(messages)
            reasoning = max(1, reasoning_chars // _EST_CHARS_PER_TOKEN) if reasoning_chars else 0
            completion = _estimate_completion_tokens(text) + reasoning
            _logger.warning(
                "LLM stream usage: NO usage in stream, estimated=true prompt=%d completion=%d (chars/%d, approx)",
                prompt, completion, _EST_CHARS_PER_TOKEN,
            )
            _record_usage_async(cfg.get("provider"), model, prompt, completion, reasoning, task=task,
                                user_id=user_id, config_id=cfg.get("config_id"),
                                group_owner_id=await _resolve_group_owner_id(user_id), estimated=True)
    except Exception as e:
        _logger.warning("LLM usage log failed: %s", e)


async def chat_completion(
    messages: list[dict],
    model: str | None = None,
    temperature: float = 0.7,
    max_tokens: int = 1024,
    thinking: bool = False,
    include_reasoning: bool = False,
    api_key: str | None = None,
    base_url: str | None = None,
    provider: str | None = None,
    task: str | None = None,
    user_id: int | None = None,
    character_id: int | None = None,
    capabilities: dict | None = None,
) -> str | tuple[str, str]:
    """调用 LLM 获取聊天回复（通用 OpenAI 兼容，三级配置回退）

    Args:
        messages: OpenAI 格式的消息列表 [{"role": ..., "content": ...}]
        model: 模型名称（None = 用户BYOK/服务器级DB/服务器 .env 依次取）
        temperature: 温度参数 (0.0-2.0)
        max_tokens: 最大输出 token 数
        include_reasoning: True 时开启深度思考，返回 (content, reasoning_content) 元组；
            False（默认）行为不变返回纯文本字符串
        api_key/base_url: 显式覆盖（如用户级 BYOK；None = 服务器级DB -> .env）
        character_id: 角色 id（角色绑定的「我的 LLM」配置，#68，解析优先级见 resolve_character_llm_config）
    """
    cfg = await _resolve_llm_config(
        api_key=api_key, base_url=base_url, model=model, provider=provider,
        user_id=user_id, task=task, character_id=character_id,
        **({"capabilities": capabilities} if capabilities is not None else {}),
    )
    picked_key = _pick_api_key(cfg["api_key"])  # 密钥池轮换（多 Key 按请求切换）
    if not picked_key:
        raise RuntimeError(
            "未配置 LLM API Key：请在管理端配置服务器级 API（PUT /api/v1/system/api-config/server）"
            "或在 .env 设置 LLM_API_KEY/DEEPSEEK_API_KEY"
        )
    client = _client_via_registry(cfg, picked_key)
    model_name = cfg["model"] or (settings.llm_model_name or settings.llm_model)
    kwargs = dict(model=model_name, messages=messages, **completion_options(
        model_name, cfg, temperature, max_tokens, thinking or include_reasoning,
    ))
    _log_compatibility(cfg, model_name, thinking or include_reasoning)

    def _is_content_blocked(exc: BaseException) -> bool:
        """识别网关内容安全审核拒绝（如百炼 DataInspectionFailed / inappropriate content）"""
        s = str(exc)
        return any(k in s for k in (
            "data_inspection_failed", "DataInspectionFailed", "inappropriate content",
            "content_policy", "ContentFilter", "sensitive content",
        ))

    async def _fallback_create():
        """内容审核拒绝/主端点确定性失败时：优先 DB 备用配置（user_id=-1），其次 .env deepseek 兜底"""
        try:
            from app.memory.observability import obs_event
            obs_event(None, "fb_llm_fallback_create", {"model": str(model_name)[:40]})
        except Exception:
            pass
        fb_cfg = await get_fallback_llm_config()
        if fb_cfg and fb_cfg.get("api_key"):
            _fkey, _furl, _fmodel = fb_cfg["api_key"], fb_cfg["base_url"], fb_cfg["model"]
        else:
            _fkey, _furl = settings.deepseek_api_key, settings.deepseek_base_url
            _fmodel = settings.llm_model_name or settings.llm_model or "deepseek-chat"
        if not _fkey:
            raise RuntimeError(
                "内容触发了模型服务商的安全审核（400 DataInspectionFailed），"
                "且未配置降级备用模型；建议换个说法，或在 API 配置中切换其他模型后重试"
            )
        if "deepseek" in (cfg["base_url"] or "").lower():
            raise RuntimeError(
                "内容触发了模型服务商的安全审核（400 DataInspectionFailed），"
                "建议换个说法后再试"
            ) from None
        fb = get_llm_client(api_key=_fkey, base_url=_furl or settings.deepseek_base_url)
        _logger.warning("LLM content blocked by %s, fallback to model=%s", model_name, _fmodel)
        fallback_cfg = fb_cfg or {"base_url": _furl, "provider": "deepseek"}
        options = completion_options(_fmodel, fallback_cfg, temperature, max_tokens, False)
        return fb, fallback_cfg, dict(model=_fmodel, messages=messages, **options)

    fallback = False
    retried = False
    while True:
        _logger.info("LLM call: model=%s provider=%s max_tokens=%s stream=False retry=%s",
                     kwargs["model"], cfg.get("provider"), kwargs.get("max_completion_tokens", kwargs.get("max_tokens")), retried)
        try:
            response = await _create_completion(client, kwargs)
        except Exception as exc:
            if fallback or not _is_content_blocked(exc):
                raise
            client, cfg, kwargs = await _fallback_create()
            fallback = True
            continue
        message, content, finish_reason, usage = completion_parts(response)
        await _track_usage(cfg, kwargs["model"], task, user_id, usage,
                           messages=messages, text=content, reasoning_chars=len(reasoning_content(message)))
        if finish_reason == "length":
            _logger.warning("LLM response TRUNCATED: %d chars, finish_reason=length (max_tokens=%d)",
                            len(content), kwargs.get("max_completion_tokens", kwargs.get("max_tokens")))
        reasoning_used = reasoning_tokens(usage)
        if content.strip() or not retry_empty(
            kwargs, finish=finish_reason, retried=retried, cfg=cfg,
            has_reasoning=bool(reasoning_used or reasoning_content(message)),
        ):
            break
        retried = True

    if not include_reasoning:
        return content
    reasoning = reasoning_content(message).strip()
    if reasoning:
        _logger.info("LLM reasoning captured: %d chars", len(reasoning))
    return content, reasoning


async def _resolve_group_owner_id(user_id: int | None) -> int | None:
    """解析用量归组的家庭根账号：子账号=根账号，独立主账号=自己；失败/无 user_id 回退 user_id。"""
    if not user_id:
        return None
    try:
        from app.db.database import async_session_factory
        from app.application.family_service import get_family_root_id
        async with async_session_factory() as db:
            root = await get_family_root_id(db, user_id)
        return int(root) if root else int(user_id)
    except Exception:
        return int(user_id)


def _record_usage_async(provider: str | None, model: str | None,
                        prompt_tokens: int, completion_tokens: int,
                        reasoning_tokens: int, task: str | None = None,
                        user_id: int | None = None,
                        config_id: int | None = None,
                        group_owner_id: int | None = None,
                        estimated: bool = False,
                        *, channel: str | None = None) -> None:
    """异步落库单次 LLM 用量（后台任务，失败仅告警不影响主流程）

    T6-M0 项 2(b)（2026-09-27）：``estimated=True`` 表示 prompt/completion 是**估算值**
    （流式上游不回 usage）。llm_usage 表没有估算标记列、本单禁止改表，所以标记落在两处观测：
    调用处日志 + 既有 obs 通道（agent_task_logs.steps_json，route=usage_estimated，
    明细里 estimated=true），使估算行可追溯、不与实测行混读。obs 写入 fire-and-forget、
    失败静默，不影响记账主路径。

    T6-M2 渠道归因（2026-09-27）：``channel`` 是**全仓唯一的渠道读取点**。
    ① 读取必须发生在 spawn 之前、且把值闭包进 ``_do``：落库本身走 ``spawn_background``，
      子任务会先把上下文切成 ``server``（勘察 §3 防护 1；若把读取推迟到 ``_do`` 内，
      前台行会被派生边界的清空逻辑一起抹掉——这是最容易写错的一处）。
    ② 显式 ``channel=`` 优先于上下文：渠道名已在调用方手里的（插件/开放 API 入口）走显式传参。
    ③ fail-open：取值异常只记 WARNING，渠道留 NULL（读端归 (unknown)），绝不影响记账。
    """
    try:
        _channel = ((channel or get_channel() or "")[:CHANNEL_MAX_LEN]) or None
    except Exception as e:  # 归因失败不得影响记账
        _logger.warning("usage channel resolve failed: %s", e)
        _channel = None

    async def _do() -> None:
        try:
            from app.db.database import async_session_factory
            from app.models.agent import LlmUsage
            async with async_session_factory() as db:
                db.add(LlmUsage(
                    provider=(provider or "")[:30] or None,
                    model=(model or "")[:50] or None,
                    prompt_tokens=prompt_tokens,
                    completion_tokens=completion_tokens,
                    total_tokens=prompt_tokens + completion_tokens,
                    reasoning_tokens=reasoning_tokens,
                    task=(task or "")[:30] or None,
                    channel=_channel,  # T6-M2：值在 spawn 前同步取自上下文/显式参数（见上方注）
                    user_id=user_id,
                    config_id=config_id,
                    group_owner_id=group_owner_id,
                ))
                await db.commit()
        except Exception as e:  # 用量统计失败不影响回复
            _logger.warning("usage record failed: %s", e)

    if estimated:
        try:
            from app.memory.observability import obs_event
            obs_event(None, "usage_estimated", {
                "estimated": True,
                "model": model,
                "task": task,
                "prompt_tokens_est": prompt_tokens,
                "completion_tokens_est": completion_tokens,
            })
        except Exception:
            pass  # 观测失败不影响记账

    try:
        spawn_background(_do())
    except Exception as e:
        _logger.warning("usage task spawn failed: %s", e)


# SSE 流式无 usage 时的估算口径：与 context_builder 保持一致（2 字符 ≈ 1 token，中文保守值）
_EST_CHARS_PER_TOKEN = 2


def _estimate_completion_tokens(text: str) -> int:
    """估算 completion token 数（近似值）：按 2 字符 ≈ 1 token 折算；空文本返回 0。"""
    if not text:
        return 0
    return max(1, len(text) // _EST_CHARS_PER_TOKEN)


def _estimate_prompt_tokens(messages: list | None) -> int:
    """估算 prompt token 数（T6-M0 项 2(b)）：把进上下文的文本按同口径折算。

    只用于「上游不回 usage」时的记账观测，调用处必须带 estimated=True（绝不冒充实测值）。
    多模态消息只取 text 段——图片二进制/URL 不参与折算（本仓硬约束：图片不进 deepseek）。
    失败返回 0（fail-open，观测不得让调用失败）。
    """
    try:
        parts: list[str] = []
        for m in messages or []:
            content = m.get("content") if isinstance(m, dict) else None
            if isinstance(content, str):
                parts.append(content)
            elif isinstance(content, list):
                for seg in content:
                    if isinstance(seg, dict) and isinstance(seg.get("text"), str):
                        parts.append(seg["text"])
        return _estimate_completion_tokens("".join(parts))
    except Exception as e:
        _logger.warning("prompt token estimate failed: %s", e)
        return 0


# 上游 usage 里与「缓存命中」相关的既有字段（本仓上游 = openai 兼容客户端，extra=allow 透传厂商字段）：
# - prompt_cache_hit_tokens / prompt_cache_miss_tokens：DeepSeek 兼容端点在 usage 顶层返回
# - prompt_tokens_details.cached_tokens：OpenAI / 百炼兼容口径
# 只解析这三处**真实存在**的字段，不猜别的名（缺失即不打，见 _usage_cache_text）。
_USAGE_CACHE_TOP_KEYS = ("prompt_cache_hit_tokens", "prompt_cache_miss_tokens")


def _usage_cache_fields(usage) -> dict:
    """从上游 usage 提取缓存相关字段（T6-M0 项 2(a)，纯观测）。

    返回 {字段名: 值}；上游没返回的字段**不出现**在结果里（不凭空补 0）。整体 fail-open：
    任何异常都只回已取到的部分，不影响记账主路径。
    """
    out: dict = {}
    try:
        if usage is None:
            return out
        extra = getattr(usage, "model_extra", None)
        if not isinstance(extra, dict):
            extra = {}
        for key in _USAGE_CACHE_TOP_KEYS:
            val = getattr(usage, key, None)
            if val is None:
                val = extra.get(key)
            if val is not None:
                out[key] = val
        details = getattr(usage, "prompt_tokens_details", None)
        if details is None:
            details = extra.get("prompt_tokens_details")
        cached = None
        if isinstance(details, dict):
            cached = details.get("cached_tokens")
        elif details is not None:
            cached = getattr(details, "cached_tokens", None)
        if cached is not None:
            out["cached_tokens"] = cached
    except Exception as e:
        _logger.warning("usage cache fields parse failed: %s", e)
    return out


def _usage_cache_text(usage) -> str:
    """把缓存字段渲染成日志片段（cache=k=v,...）；上游未返回则 '-'（表示无此维度，非 0 命中）。"""
    fields = _usage_cache_fields(usage)
    if not fields:
        return "-"
    return ",".join(f"{k}={fields[k]}" for k in sorted(fields))


async def chat_completion_stream(
    messages: list[dict],
    model: str | None = None,
    temperature: float = 0.7,
    max_tokens: int = 1024,
    thinking: bool = False,
    api_key: str | None = None,
    base_url: str | None = None,
    provider: str | None = None,
    task: str | None = None,
    user_id: int | None = None,
    character_id: int | None = None,
    capabilities: dict | None = None,
):
    """流式调用 LLM（OpenAI 兼容，stream=True），逐 delta 产出文本增量。

    配置解析/深度思考开关与 chat_completion 一致；供语音实时链路等「边生成边处理」场景使用。
    网络/模型异常直接抛出，由调用方降级（语音链路降级纯文字）。
    """
    cfg = await _resolve_llm_config(
        api_key=api_key, base_url=base_url, model=model, provider=provider,
        user_id=user_id, task=task, character_id=character_id,
        **({"capabilities": capabilities} if capabilities is not None else {}),
    )
    picked_key = _pick_api_key(cfg["api_key"])
    if not picked_key:
        raise RuntimeError(
            "未配置 LLM API Key：请在管理端配置服务器级 API（PUT /api/v1/system/api-config/server）"
            "或在 .env 设置 LLM_API_KEY/DEEPSEEK_API_KEY"
        )
    client = _client_via_registry(cfg, picked_key)
    model_name = cfg["model"] or (settings.llm_model_name or settings.llm_model)
    kwargs = dict(model=model_name, messages=messages, stream=True, **completion_options(
        model_name, cfg, temperature, max_tokens, thinking,
    ))
    _log_compatibility(cfg, model_name, thinking)
    for attempt in range(2):
        _logger.info("LLM stream call: model=%s provider=%s max_tokens=%d retry=%s",
                     model_name, cfg.get("provider"), kwargs.get("max_completion_tokens", kwargs.get("max_tokens")), bool(attempt))
        stream = await _create_completion(client, kwargs)
        usage = finish = None
        parts: list[str] = []
        reasoning_chars = 0
        visible = False
        async for chunk in stream:
            usage = getattr(chunk, "usage", None) or usage
            if not chunk.choices:
                continue
            choice = chunk.choices[0]
            finish = getattr(choice, "finish_reason", None) or finish
            reasoning_chars += len(reasoning_content(choice.delta))
            piece = text_content(getattr(choice.delta, "content", None))
            if piece:
                parts.append(piece)
                if visible:
                    yield piece
                elif piece.strip():
                    # 仅先缓冲空白，首个可见字到达即发送；截断重试不带出上一轮空行。
                    visible = True
                    yield "".join(parts)
        await _track_usage(cfg, model_name, task, user_id, usage, stream=True,
                           messages=messages, text="".join(parts), reasoning_chars=reasoning_chars)
        reasoning_used = reasoning_tokens(usage)
        if visible or not retry_empty(kwargs, finish=finish, retried=bool(attempt), cfg=cfg,
                                      has_reasoning=bool(reasoning_chars or reasoning_used)):
            return
