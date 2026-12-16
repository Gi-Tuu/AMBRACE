"""FastAPI 应用入口"""
from contextlib import asynccontextmanager
from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware

from app.api import (
    emojis_router,
    character_router, chat_router, memory_router, system_router,
    admin_router,
    scheduler_router, proactive_router, diary_router, moments_router, uploads_router, relationships_router,
    pets_router,
    phone_router,
    timeline_router,
    images_router,
    user_states_router,
    user_content_router,
    ai_chats_router,
    privacy_router,
    user_location_router,
    phone_desktop_router,
    plugins_router,
    plugin_bridge_router,
    marketplace_router,
    platform_profiles_router,
    chat_groups_router,
    channel_bindings_router,
    life_router,
    life_home_router,
    voice_router,
    weave_router,
    permissions_router,
    mcp_router,
    games_router,
    llm_configs_router,
    account_router,
    device_router,
)
from app.api.channel_login import router as channel_login_router  # 本地渠道登录页（P2，2026-09-12）
from app.api.device_actions import router as device_actions_router
from app.api.agent_tools import router as agent_tools_router  # YAI 接入 M1：设备工具 OpenAPI 契约  # X7-M4a 行动裁决 API（零真实执行）
from app.api.ai_api import router as ai_api_router
from app.api.openai_compat import router as openai_compat_router  # 批 8 块 A M1：角色级 OpenAI 兼容端点（flag 关=404）
from app.auth.router import router as auth_router
from app.db.database import init_db
from app.db.migrate import ensure_alembic_revision, is_migration_available
from app.utils.logger import setup_logging, get_logger
from app.utils.errors import register_exception_handlers
from app.utils import readiness
from app.scheduling import scheduler as scheduler_engine
from app.utils.version import get_project_version

# 单实例保护：防止多个 uvicorn 同时运行（Windows SO_REUSEADDR 下可共存，导致调度器双跑/重复消息）
import socket as _socket
import os as _os
import asyncio  # lifespan 内后台预热/重连任务与关闭时取消使用

# P2-2：单实例锁端口可配置（环境变量 INSTANCE_LOCK_PORT，默认 8766；端口冲突时可通过环境变量改端口）
INSTANCE_LOCK_PORT = int(_os.environ.get("INSTANCE_LOCK_PORT", "8766"))


def _acquire_server_lock() -> _socket.socket | None:
    try:
        s = _socket.socket(_socket.AF_INET, _socket.SOCK_STREAM)
        # 显式关闭 SO_REUSEADDR：Windows 上该选项允许"多个 socket 绑定同一端口"（语义与
        # Linux 不同），不加会绕过单实例锁，导致第二个 uvicorn 也能绑上锁端口、调度器双跑。
        s.setsockopt(_socket.SOL_SOCKET, _socket.SO_REUSEADDR, 0)
        s.bind(("127.0.0.1", INSTANCE_LOCK_PORT))
        s.listen(1)
        return s
    except OSError:
        return None


_server_lock_sock = _acquire_server_lock()
if _server_lock_sock is None:
    raise RuntimeError(
        f"Another AMBRACE server instance is already running (lock port {INSTANCE_LOCK_PORT}). Exiting."
    )
import sys as _sys
_sys.stderr.write(f"[AMBRACE] app single-instance lock held on 127.0.0.1:{INSTANCE_LOCK_PORT}\n")


def _register_device_agent_tools() -> None:
    """登记 A6 角色设备工具（observe/act；失败由调用方 readiness 记录）。"""
    from app.device.agent_tools import register_device_tools
    dev = register_device_tools(enabled=True, act_enabled=True)
    get_logger("app").info("Device tools registered: %s", [(s.name, s.enabled) for s in dev])


async def _probe_credentials(logger) -> None:
    """Report stored credential health without blocking application startup."""
    try:
        from app.utils.credential_crypto import probe_stored_credentials
        _cred = await probe_stored_credentials()
        if _cred.get("ok"):
            logger.info("Credential key probe ok: %s", _cred.get("detail"))
        else:
            logger.warning("Credential key probe FAILED: %s", _cred.get("detail"))
    except Exception as _cre:
        logger.warning("Credential key probe errored: %s", _cre)


@asynccontextmanager
async def lifespan(app: FastAPI):
    """应用生命周期管理"""
    # 启动时：初始化日志、数据库、调度器
    setup_logging()
    logger = get_logger("app")
    logger.info("AMBRACE Server starting...")

    # 启动期组件就绪登记（AMBRACE 3.5）：每次启动先清空旧登记，只反映本次启动。
    # 只治理「启动期组件」可见性，绝不扩大到业务链路——陪伴主回复链路异步任务仍保持
    # 「失败静默、不阻塞回复」铁律（见 docs/dev-changelog 2026-08-16 定调）。
    readiness.reset()
    # ── 启动步骤 1（可选路径）：渠道插件预加载（X5，须在 init_db 前）──────────────
    # 渠道自带 ORM 模型在加载期 import 注册进插件独立 plugin_metadata（T5），
    # 由 registry 加载后幂等建表（不再依赖主 create_all 顺带建）。
    # 分级：可选——失败仅降级登记（/ready 可见），不阻断启动（渠道插件缺失不影响核心）。
    try:
        from app.plugins.registry import preload_channels
        _pre_channels = preload_channels()
        readiness.mark("channel_plugins", _pre_channels is not None)
        if _pre_channels:
            logger.info("Channel plugins preloaded: %d", _pre_channels)
    except Exception as _che:
        readiness.mark("channel_plugins", False, msg=str(_che))
        logger.warning("Channel plugins preload failed: %s", _che)

    # ── 启动步骤 2（关键路径，fail-fast）：数据库初始化 init_db ──────────────────
    # 分级：关键 → fail-fast（直接抛出，令进程启动失败，由 watchdog/管理器拉起并暴露；
    # 不 mark 503——进程已起不来，/ready 无法返回）。数据库是根依赖，不可用则全站不可用。
    await init_db()
    readiness.mark("database", True, critical=True)
    logger.info("Database initialized")

    # ── 启动步骤 3（关键路径，mark critical）：Alembic 版本链对齐 ────────────────
    # 存量库 stamp head；落后于 head 时 upgrade；已在 head 则 no-op。
    # 分级：关键 → mark critical。迁移对齐保证 schema 正确性；失败不硬崩（保留 init_db
    # 幂等建表兜底），但标记 critical 使 /ready 返回 503，避免「启动成功但 schema 静默错位」。
    if is_migration_available():
        try:
            _mig = await ensure_alembic_revision()
            readiness.mark("alembic", True, critical=True)
            logger.info("Alembic revision aligned: %s", _mig)
        except Exception as _mie:
            readiness.mark("alembic", False, critical=True, msg=str(_mie))
            logger.warning("Alembic revision align failed: %s", _mie)
    else:
        readiness.mark("alembic", True, critical=True, msg="alembic not present")
        logger.info("Alembic not present; skip database migration versioning")

    # ── 启动步骤 3.1（可选路径，P3-7）：凭据主密钥健康探测 ───────────────────────
    # 必须在 Alembic 对齐之后：探测要读的就是迁移后的凭据列。
    # 分级：可选——密钥文件缺失时 load_or_create_master_key 会当场生成新密钥，启动不报错，
    # 但既有密文会全部静默判空（用户视角＝「Key 凭空丢了」）。这里把事故提前到启动期可见：
    # 结论固化在内存快照（/liveness 读出），失败只 WARNING + ERROR 一次，不阻断启动。
    await _probe_credentials(logger)

    # ── 启动步骤 3.5（可选路径，T5）：插件独立 metadata 幂等建表 ────────────────
    # 必须在 ensure_alembic_revision 之后：让主版本链先对齐（老库整链重放会建/改 douyin 表），
    # 插件 create_all 只补版本链不管的表（wechat_ilink_*）与兜底缺失（checkfirst 跳过已存在）。
    # 失败只告警、不阻断启动（渠道能力后续可自愈/重试）。
    try:
        from app.plugins import registry as _plugin_registry
        _plugin_tables = await _plugin_registry.ensure_plugin_tables()
        if _plugin_tables:
            logger.info("Plugin tables ensured: %s", _plugin_tables)
    except Exception as _pte:
        logger.warning("ensure_plugin_tables failed at startup: %s", _pte)

    # ── 启动步骤 4（可选路径）：运行时 Feature Flag ───────────────────────────────
    # DB 覆盖硬编码默认（2026-08-18，开关 API 热更新无需重启）。失败仅降级登记。
    try:
        from app.application.flag_service import load_runtime_flags
        _flag_overrides = await load_runtime_flags()
        readiness.mark("runtime_flags", True)
        logger.info('Runtime flags loaded: %d overrides', _flag_overrides)
    except Exception as _fe:
        readiness.mark("runtime_flags", False, msg=str(_fe))
        logger.warning('Runtime flags load failed: %s', _fe)

    # ── 启动步骤 5（可选路径）：插件扫描加载 + 挂载 + 工具登记 ────────────────────
    # registry 同步 plugins 表；单个插件异常不影响启动。失败仅降级登记（/ready 可见）。
    try:
        from app.plugins import registry
        await registry.sync_plugins_db()
        readiness.mark("plugins", True)
        logger.info("Plugins loaded: %d", len(registry._loaded))
        registry.mount_plugin_routers(app)
        # Phase C：插件 action 自动登记为 ToolSpec（渠道发布/评论回复等；幂等覆盖）
        try:
            from app.agent.tools import sync_plugin_tools
            _tool_count = sync_plugin_tools()
            logger.info("Plugin tools registered: %d", _tool_count)
        except Exception as _te:
            logger.warning("Plugin tools sync failed: %s", _te)
    except Exception as e:
        readiness.mark("plugins", False, msg=str(e))
        logger.warning("Plugins load failed: %s", e)

    # ── 启动步骤 6（可选路径）：内置工具注册 ──────────────────────────────────────
    # AMBRACE 重构步骤 8：把 4 个内置工具执行入口登记到 ToolRegistry（幂等可重入）。
    try:
        from app.tools import register_builtin_tools
        from app.agent.tools import list_tools as _list_tools
        _registered = register_builtin_tools()
        readiness.mark("builtin_tools", True)
        logger.info("Builtin tools registered: %d (total %d)", _registered, len(_list_tools()))
        _register_device_agent_tools()
    except Exception as _bte:
        readiness.mark("builtin_tools", False, msg=str(_bte))
        logger.warning("Builtin tools register failed: %s", _bte)
    # ── 启动步骤 7（可选路径）：内置事件订阅者注册 ────────────────────────────────
    # 演进规划 v2 Phase A：memory.written → 织库增量 / life.activity_completed → 朋友圈联动。
    try:
        from app.events import register_builtin_handlers
        register_builtin_handlers()
        readiness.mark("event_handlers", True)
        logger.info("Event bus builtin handlers registered")
    except Exception as e:
        readiness.mark("event_handlers", False, msg=str(e))
        logger.warning("Event bus handlers register failed: %s", e)

    # ── 启动步骤 8（可选路径）：远程市场启动预拉（后台任务，失败静默）───────────────
    # plans #42 Phase C：已配置 url 且无缓存时后台拉取一次。
    try:
        from app.api.marketplace import prefetch_remote_marketplace
        from app.utils.async_tasks import spawn_background
        spawn_background(prefetch_remote_marketplace(), name="warmup-marketplace-index")
        readiness.mark("marketplace_prefetch", True)
        logger.info("Remote marketplace prefetch scheduled")
    except Exception as e:
        readiness.mark("marketplace_prefetch", False, msg=str(e))
        logger.warning("Marketplace prefetch schedule failed: %s", e)

    # ── 启动步骤 9（可选路径）：browser_mcp Edge 预热（后台任务，失败静默）─────────
    # plans #39：browser_mcp 提供 warmup 时，启动后后台预热常驻浏览器上下文。
    try:
        _browser_mod = _sys.modules.get("ai_plugin_browser_mcp")
        if _browser_mod is not None and callable(getattr(_browser_mod, "warmup", None)):
            from app.utils.async_tasks import spawn_background
            spawn_background(_browser_mod.warmup(), name="warmup-browser")
            readiness.mark("edge_warmup", True)
            logger.info("browser_mcp Edge warmup scheduled")
        else:
            # 未加载 browser 插件属正常（可选组件），记就绪但不 critical。
            readiness.mark("edge_warmup", True, msg="browser_mcp not loaded")
    except Exception as e:
        readiness.mark("edge_warmup", False, msg=str(e))
        logger.warning("Edge warmup schedule failed: %s", e)

    # ── 启动步骤 10（可选路径）：bge-m3 向量模型预热（后台任务，失败静默）──────────
    # 记忆检索/写入首条延迟：后台线程加载，模型缺失/失败静默。
    try:
        from app.memory.embedding import warmup_embedding
        from app.utils.async_tasks import spawn_background
        spawn_background(warmup_embedding(), name="warmup-embedding")
        readiness.mark("embedding_warmup", True)
        logger.info("bge-m3 embedding warmup scheduled")
    except Exception as e:
        readiness.mark("embedding_warmup", False, msg=str(e))
        logger.warning("Embedding warmup schedule failed: %s", e)

    # ── 启动步骤 11（关键路径，fail-fast）：启动主动交流调度器 ──────────────────
    # 分级：关键 → fail-fast。主动交流引擎是核心交付能力，启动失败即进程失败（原实现
    # 无 try/except 即为 fail-fast，保持）；成功 mark critical 供 /ready 反映。
    scheduler_engine.start()
    readiness.mark("scheduler", True, critical=True)
    logger.info("Proactive scheduler started")

    # ── 启动步骤 11b（兜底观测）：心跳停滞自检 ────────────────────────────────
    # supervisor 的 _watch 巡检自身也可能没跑（09-27 21:48→00:48 整段静默连 stall 日志都没有），
    # 故再起一个**不进被监督列表**的独立自检循环：按各目标既有 stall_sec 阈值判停滞、补 ERROR
    # 现场日志，并复用 supervisor._tick 现成重建路径（不另写第二套 cancel/respawn）。
    from app.utils.supervisor import supervisor as _supervisor
    _hb_selfcheck_task = asyncio.create_task(_supervisor.selfcheck_loop())
    logger.info("Heartbeat self-check loop scheduled (15s)")

    # ── 启动步骤 12（可选路径）：MCP 接入（常驻维护循环）────────────────────────
    # 启动后台重连 auto_connect=True 的 MCP Server（失败不阻塞启动，仅降级登记）；关闭时清理。
    # P0-B（2026-09-06）：原「一次性 reconnect_all()」改「常驻维护循环」：
    #   - 启动先连一次（force=True，不等巡检），之后每 60s 巡检 auto_connect+enabled 但未连的 server
    #     幂等重连（reconnect_all 已跳过已连；连续失败方按 5min 降频，见 manager.py B7）；
    #   - 这样推送型/常驻型 MCP worker 崩了也无需等「下次 call_tool」才惰性重连。
    _mcp_task = None
    try:
        from app.mcp.manager import mcp_manager, preset_defaults
        # 部署级预置（可选）：读取 backend/data/mcp_servers.json，按 user_id=1 预置配置（存在同名跳过）
        try:
            _preset = await preset_defaults()
            if _preset:
                logger.info("MCP preset seeded: %d servers", _preset)
        except Exception as _pe:
            logger.warning("MCP preset failed: %s", _pe)

        async def _mcp_maintenance_loop():
            # 启动先连一次，之后每 60s 巡检（幂等跳过已连；连续失败方 5min 降频防刷日志）
            await mcp_manager.reconnect_all(force=True)
            interval = 60
            while True:
                await asyncio.sleep(interval)
                try:
                    await mcp_manager.reconnect_all()
                except Exception as _me:
                    logger.warning("MCP maintenance tick failed: %s", _me)

        _mcp_task = asyncio.create_task(_mcp_maintenance_loop())
        readiness.mark("mcp", True)
        logger.info("MCP maintenance loop scheduled (60s)")
    except Exception as e:
        readiness.mark("mcp", False, msg=str(e))
        logger.warning("MCP maintenance schedule failed: %s", e)

    # 至此 12 个启动步骤均已登记（关键路径失败已 fail-fast，走不到这里）；overall 为
    # 信息位，供探针确认「启动流程完整走完」。
    readiness.mark("overall", True, msg="startup steps complete")

    from app.application.weather_service import weather_lifespan
    async with weather_lifespan():
        yield

    # 关闭时：停止调度器（async lifespan 内直接 await stop_async，确保 supervisor 关停时序完整）
    await scheduler_engine.stop_async()
    logger.info("Proactive scheduler stopped")

    # 心跳自检循环收尾：targets 已 stopped，此处只是取消常驻 sleep 循环
    if not _hb_selfcheck_task.done():
        _hb_selfcheck_task.cancel()
        try:
            await _hb_selfcheck_task
        except (asyncio.CancelledError, Exception):
            pass

    # MCP 关闭：取消后台重连任务 + 断开所有连接（清理 stdio 子进程）
    if _mcp_task is not None and not _mcp_task.done():
        _mcp_task.cancel()
        try:
            await _mcp_task
        except (asyncio.CancelledError, Exception):
            pass
    try:
        from app.mcp.manager import mcp_manager
        await mcp_manager.shutdown()
        logger.info("MCP manager shutdown")
    except Exception as e:
        logger.warning("MCP shutdown failed: %s", e)

    # 2026-10-01（批 8 块 B 暴露）：关停前**有界排空**在途后台任务。
    # 新增的插件能力留痕走 spawn_background；TestClient 驱动的用例在 lifespan 收尾时 loop 立刻关闭，
    # 在途写库 Task 的 aiosqlite worker 线程回灌时报 Event loop is closed（同一文件从 0 warning → 4 warning）。
    # 口径：有界（默认 2s）——绝不让收尾被一个卡住的 Task 拖住；生产侧同样受益（优雅关停不丢留痕）。
    try:
        from app.utils.async_tasks import await_all
        await await_all(timeout=2.0)
        logger.info("Background tasks drained")
    except Exception as e:
        logger.warning("Background task drain failed: %s", e)


app = FastAPI(
    openapi_url=None,
    docs_url=None,
    redoc_url=None,
    title="AMBRACE Server",
    description="拥爱（AMBRACE）自托管后端服务",
    version=get_project_version(),
    lifespan=lifespan,
)

# 全局异常处理（3.3）：统一错误体 {ok,error{code,message,detail}} + 堆栈只进日志，不向客户端泄漏；
# detail 同时保留在顶层兼容位（旧前端/测试仍可读 detail 字段），不破坏 401/403/404/422 语义。
register_exception_handlers(app)

# CORS 配置（允许手机端跨域访问；P2-3：来源可用 CORS_ORIGINS 环境变量配置，逗号分隔，默认 * 全放行）
# P3-A 部署形态分流：未显式配置（或显式 '*'）→ 维持现状（'*' + allow_credentials=False + methods/headers '*'，
# 取值逐字不变）；显式配置具体 origin 列表（SaaS/公网）→ 严格白名单，收紧 methods/headers，此时才允许
# allow_credentials=True（浏览器本身也不允许 '*' 与凭据并用）。
_CORS_RAW = _os.environ.get("CORS_ORIGINS", "*").strip()
_CORS_ORIGINS = [o.strip() for o in _CORS_RAW.split(",") if o.strip()] or ["*"]
_CORS_WILDCARD = "*" in _CORS_ORIGINS
app.add_middleware(
    CORSMiddleware,
    allow_origins=_CORS_ORIGINS,
    allow_credentials=not _CORS_WILDCARD,
    allow_methods=["*"] if _CORS_WILDCARD else ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["*"] if _CORS_WILDCARD else [
        # P3-A 连带修正（2026-09-11）：严格白名单必须覆盖客户端/服务端实际使用的自定义头，否则浏览器
        # 预检（OPTIONS）会因这些头不在 Access-Control-Allow-Headers 而被拒。全仓扫描来源：
        #   后端 Header(...) 形参：lang（多处 i18n 错误文案）、x-api-client（api/chat.py:307）、
        #     x-ambrace-bridge-secret / x-ambrace-tenant-id（api/plugins.py:252-253,293-294）
        #   后端 request.headers.get：X-Lang（app/i18n.py:188）
        #   前端 Flutter headers：X-Lang（lib/services/api/chat_api.dart）、Authorization（api_client.dart）
        "Authorization", "Content-Type", "X-Requested-With",
        "lang", "X-Lang", "x-api-client",
        "x-ambrace-bridge-secret", "x-ambrace-tenant-id",
        # 批 0-3 M0-a（2026-09-27）服务器身份固定：nonce 请求头 + 响应签名头。
        # 严格白名单必须逐个列出，否则浏览器预检（OPTIONS）会被拒（PWA 场景）。
        "x-ambrace-challenge", "x-ambrace-proof",
        # 创建防重 M2（2026-10-19）：PWA 创建角色时带稳定幂等键，严格白名单必须放行该头，
        # 否则浏览器预检（OPTIONS）会被拒、重试就无法复用同一个键。仅加这一个头，不动其它头。
        "Idempotency-Key",
    ],
)

# 响应签名中间件（批 0-3 M0-a，方案 §4.2）：给 app/server_identity.py SIGN_PATHS 内的
# JSON 响应追加 X-Ambrace-Proof。三态默认 off ＝ 不挂任何头、既有响应逐字节不变。
# 位置口径：写在 CORS 之后；Starlette 的 add_middleware 是 insert(0)，故运行时它在最外层，
# 预检（OPTIONS）与非白名单路径都在函数首行直接放行，不影响 CORS 头装配。
from app import server_identity as _server_identity  # noqa: E402


@app.middleware("http")
async def _identity_proof_middleware(request: Request, call_next):
    return await _server_identity.sign_response(request, call_next)

# 图片上传静态目录（必须先创建目录，StaticFiles 要求存在）
from app.config import settings as _settings
from app.uploads_gate import TenantStaticFiles
_uploads_dir = str(_settings.PROJECT_ROOT / "data" / "uploads")
_os.makedirs(_uploads_dir, exist_ok=True)
# 账号独立 P1：改用带租户闸门的 StaticFiles（跨租户 404；匿名按 settings.uploads_require_auth）。
# 闸门与目录解析见 app/uploads_gate.py 的模块 docstring（含 App 兼容口径与残余风险）。
app.mount("/uploads", TenantStaticFiles(directory=_uploads_dir), name="uploads")

# PWA 同源静态入口（M1a-1，2026-10-16）：**默认关闭**——只有显式配置 `pwa_static_dir`
# 且必需构建入口齐备时才把该 build 目录挂到固定 `/pwa/`。诊断在 app/pwa_static.py；
# 此处只接线：不创建目录、不扫描仓库、不托管项目根，也不碰 /api/v1 与 /uploads 的既有语义。
from app.pwa_static import prepare_pwa_static  # noqa: E402
_pwa_static_app, _pwa_static_detail = prepare_pwa_static(
    _settings.pwa_static_dir, _settings.PROJECT_ROOT
)
if _pwa_static_app is not None:
    app.mount("/pwa", _pwa_static_app, name="pwa")
get_logger("app").info("PWA static entry: %s", _pwa_static_detail)

# 注册路由（单一清单循环注册；顺序即路由匹配优先级，调整前须确认无前缀遮蔽）
ROUTERS = [
    # 2026-11-23：memory_why / memory_lifecycle 的路由都挂在 memory_router 上（模块导入即注册），
    # 这里只注册一次；此前把 memory_why_router（同一对象）再列一遍，18 条路由被重复注册。
    character_router, chat_router, memory_router, system_router, admin_router,
    scheduler_router, proactive_router, diary_router, moments_router, uploads_router,
    auth_router, relationships_router, pets_router, phone_router, timeline_router,
    images_router, user_states_router, user_content_router, ai_chats_router, emojis_router,
    privacy_router, user_location_router, phone_desktop_router, plugins_router,
    plugin_bridge_router, marketplace_router, platform_profiles_router, chat_groups_router,
    life_router, life_home_router, voice_router, weave_router, permissions_router,
    ai_api_router, mcp_router, games_router, llm_configs_router,
    account_router, device_router, channel_bindings_router, device_actions_router, agent_tools_router,
    channel_login_router, openai_compat_router,
]
for _r in ROUTERS:
    app.include_router(_r)

# 根 /openapi.json 只暴露 YAI 设备工具最小文档（全量 API 走 /openapi.full.json）
from app.api.agent_tools import _minimal_spec as _agent_minimal_spec


@app.get("/openapi.json", include_in_schema=False)
async def _root_openapi() -> dict:
    return _agent_minimal_spec()



@app.middleware("http")
async def _http_access_log(request: Request, call_next):
    """轻量 HTTP 访问日志（方法/路径/状态/耗时）→ app.log，弥补 uvicorn access log 丢失"""
    import time as _t
    start = _t.perf_counter()
    try:
        resp = await call_next(request)
        get_logger("http.access").info(
            "%s %s -> %d (%.2fs)", request.method, request.url.path, resp.status_code, _t.perf_counter() - start,
        )
        return resp
    except Exception:
        get_logger("http.access").warning(
            "%s %s -> EXC (%.2fs)", request.method, request.url.path, _t.perf_counter() - start,
        )
        raise


@app.get("/")
async def root():
    get_logger("app").debug("Root endpoint called")
    return {"message": "AMBRACE Server is running"}
