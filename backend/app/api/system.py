"""系统状态 API + API 自主配置——F5 瘦身后只留 FastAPI 壳：收参 → 调 application 服务 → 返回。

业务体在 app/application/system.py（F5-c，2026-08-31 迁入）；本文件保留路由与参数依赖
注入 + health/WebSocket 两个纯传输端点（门面重导出已随 F8 删旧移除，历史 import 路径
请改指 app.application.system）。
"""
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request, WebSocket
from fastapi.responses import JSONResponse

from app import server_identity, ui_catalogs
from app.application import system as _svc
from app.auth import ratelimit
from app.auth.deps import get_current_user_id
from app.db.database import get_db
from app.i18n import tr
from app.utils.logger import get_logger
from app.utils import readiness
from sqlalchemy.ext.asyncio import AsyncSession

router = APIRouter(prefix="/api/v1/system", tags=["System"])
_logger = get_logger("api.system")


@router.get("/languages")
def ui_languages():
    return ui_catalogs.language_index()


@router.get("/languages/{code}")
def ui_language_pack(code: str):
    pack = ui_catalogs.catalogs().get(code)
    if pack is None:
        raise HTTPException(404, "Unknown language")
    return pack


@router.get("/health")
async def health_check():
    """健康检查（App 匿名校时也走这里）。

    批 0-3 M0-a：非 ``off`` 档位追加 ``identity`` 节（服务器名 + 指纹提示 + 灰度档位）。
    **该字段只作已配对设备自查/展示，不是信任根**——明文 http 下它本身可被替换，信任根
    只有配对时带外确认过的那份密钥（方案 §3.1）。``off``（默认）时响应与改动前逐字节一致。
    """
    payload = {"status": "ok", "timestamp": datetime.now(timezone.utc).isoformat()}
    ident = await server_identity.health_identity_block()
    if ident:
        payload["identity"] = ident
    return payload


@router.post("/identity/pair-start")
async def identity_pair_start(request: Request):
    """配对第 ③ 步（上）：领一次性 challenge。**配对码从不出网**。"""
    client_ip = request.client.host if request.client else "unknown"
    key = "pair:%s" % client_ip
    if ratelimit.is_locked(key):
        raise HTTPException(status_code=429, detail=tr(request, "too_many_attempts", minutes=1))
    try:
        return server_identity.pair_start()
    except server_identity.PairError as e:
        raise HTTPException(status_code=e.status_code, detail=e.message) from e


@router.post("/identity/pair")
async def identity_pair(request: Request, body: dict):
    """配对第 ③ 步（下）：App 用 ``HKDF(配对码)`` 算出的 mac 换服务器指纹。

    返回的 ``fp`` 供 App 与控制台屏幕（带外显示的那个）比对，不等即拒绝（首连指纹确认）。
    """
    client_ip = request.client.host if request.client else "unknown"
    key = "pair:%s" % client_ip
    if ratelimit.is_locked(key):
        raise HTTPException(status_code=429, detail=tr(request, "too_many_attempts", minutes=1))
    data = body or {}
    try:
        result = server_identity.pair_finish(
            str(data.get("challenge") or ""), str(data.get("mac") or ""))
    except server_identity.PairError as e:
        if ratelimit.record_failure(key):
            _logger.warning("pairing rate-limited ip=%s", client_ip)
        raise HTTPException(status_code=e.status_code, detail=e.message) from e
    ratelimit.record_success(key)
    return result


@router.get("/identity/info")
async def identity_info():
    """已配对设备自查：返回 ``server_name`` + ``fp`` 短码。

    **不是信任根**（方案 §3.1）：明文信道下这个响应本身就能被伪造者替换，所以它只用于
    「设备侧拿本地密钥算出的指纹来对照」，绝不允许拿它当首次连接的信任依据——首连的信任依据
    是控制台屏幕带外显示、用户亲手确认的那个指纹。匿名可达、不在响应签名白名单内（§7-Q3 最小集）。
    """
    return server_identity.identity_info()


@router.get("/ready")
async def ready_check():
    """就绪检查（AMBRACE 3.5）：启动期组件就绪登记快照，据此 200/503。

    关键组件（database / alembic / scheduler）任一未就绪 → 503；可选组件降级仅登记可见。
    只反映启动期组件可见性（readiness registry），不扩大到业务链路——运行期依赖掉线
    请走 /health 或功能链路反馈（本端点由 main.py lifespan 播种；独立挂载/未播种时无
    critical 组件即视为就绪，返回 200）。
    """
    snap = readiness.snapshot()
    return JSONResponse(snap, status_code=200 if snap["ready"] else 503)


async def _liveness_detail() -> dict:
    """运行期活性明细（P3-B：自原公开 /liveness 原样抽出，逻辑逐字节不变）。

    - 全段 try 隔离：任一子系统异常只落到对应字段的 _error，绝不使端点 500。
    - 总体 stalled=True 表示存在「进程活着但关键循环停摆/卡死」，供控制台告警与 watchdog 二级判断。
    - channels 读 wechat_ilink_bindings 的 last_inbound_at/last_outbound_at（只读绑定表）；
      插件 self-poll 已关、不再有内存轮询心跳，网关进程自身存活性由 watchdog 的 18789 TCP probe 覆盖。
    """
    info: dict = {"loops": {}, "heartbeats": {}, "mcp": {}, "channels": {}, "stalled": False}

    # 1) supervisor 监督的常驻循环（scheduler / storyline）
    try:
        from app.utils.supervisor import supervisor
        info["loops"] = supervisor.liveness()
        # HB-1（2026-09-28）：单拆一节「目标名 → 最后心跳 ISO8601」只读快照，便于运维/对账直接读
        info["heartbeats"] = supervisor.snapshot()
        if any(v.get("stalled") or not v.get("alive") for v in info["loops"].values()):
            info["stalled"] = True
    except Exception as e:
        info["loops"] = {"_error": repr(e)}

    # 2) MCP：应连（auto_connect+enabled）数 / 实连数 / 断连明细
    try:
        from sqlalchemy import select
        from app.db.database import async_session_factory
        from app.mcp.manager import mcp_manager
        from app.models.mcp import MCPServer
        async with async_session_factory() as db:
            rows = (await db.execute(
                select(MCPServer).where(MCPServer.auto_connect.is_(True),
                                        MCPServer.enabled.is_(True))
            )).scalars().all()
            expected = [r.id for r in rows]
        connected, down = [], []
        for sid in expected:
            (connected if mcp_manager.is_connected(sid) else down).append(sid)
        info["mcp"] = {"expected": len(expected), "connected": len(connected),
                       "down_ids": down}
        if down:  # MCP 断连不直接判整体 stalled（维护循环会自愈），只暴露；避免抖动误报
            info["mcp"]["note"] = "down servers are auto-recovered by maintenance loop"
    except Exception as e:
        info["mcp"] = {"_error": repr(e)}

    # 3) 渠道活跃度：读 wechat_ilink_bindings 最近 in/out 时间（只读绑定表；插件未加载时为空）。
    #    经 DB 反射读取，不依赖渠道模型是否注册进 Base.metadata，也便于测试用临时库驱动。
    try:
        from sqlalchemy import inspect, select, Table, MetaData
        from app.db.database import async_session_factory

        async with async_session_factory() as db:
            conn = await db.connection()

            def _reflect_table(sync_conn):
                insp = inspect(sync_conn)
                if "wechat_ilink_bindings" not in insp.get_table_names():
                    return None
                return Table("wechat_ilink_bindings", MetaData(), autoload_with=sync_conn)

            table = await conn.run_sync(_reflect_table)
            if table is None:
                info["channels"]["wechat_ilink"] = {"note": "plugin not loaded"}
            else:
                rows = (await conn.execute(
                    select(table.c.id, table.c.character_id, table.c.enabled,
                           table.c.last_inbound_at, table.c.last_outbound_at)
                )).all()
                now = datetime.now(timezone.utc).replace(tzinfo=None)
                bindings = []
                for r in rows:
                    last_in = r.last_inbound_at
                    last_out = r.last_outbound_at
                    bindings.append({
                        "id": r.id,
                        "character_id": r.character_id,
                        "enabled": bool(r.enabled),
                        "last_inbound_at": last_in.isoformat() if last_in else None,
                        "last_outbound_at": last_out.isoformat() if last_out else None,
                        "seconds_since_inbound": int((now - last_in).total_seconds()) if last_in else None,
                        "seconds_since_outbound": int((now - last_out).total_seconds()) if last_out else None,
                    })
                info["channels"]["wechat_ilink"] = {"binding_count": len(bindings), "bindings": bindings}
    except Exception as e:
        info["channels"]["_error"] = repr(e)

    # 4) 凭据主密钥健康（P3-7）：只读启动/巡检留下的内存快照，零 DB 查询。
    #    **刻意不参与 stalled 判定**：stalled=True 会驱动 watchdog 的二级判断/自动重启，而
    #    「密文解不开」是数据事故不是进程故障——重启既修不好密钥，也会掩盖真实原因。
    try:
        from app.utils.credential_crypto import last_probe
        info["credentials"] = last_probe()
    except Exception as e:
        info["credentials"] = {"_error": repr(e)}

    return info


@router.get("/liveness")
async def liveness_check():
    """运行期活性探针（公开最小集）：K8s livenessProbe 只需「活着 + 是否停摆」布尔。

    明细（loops / mcp / channels）已挪到鉴权端点 GET /liveness/detail（登录且仅主账号），
    公开面不再暴露内部循环心跳、MCP 断连清单与渠道绑定细节。
    """
    detail = await _liveness_detail()
    return JSONResponse({"status": "alive", "stalled": bool(detail.get("stalled"))}, status_code=200)


@router.get("/liveness/detail")
async def liveness_detail(user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """运行期活性明细（登录 + 仅主账号）：loops / heartbeats / mcp / channels / credentials 全量（运维信息）。

    heartbeats（HB-1）＝ 各被监督循环最后一次心跳的 ISO8601(UTC, naive)，与 loops 同源只读。
    credentials 为主密钥健康快照（P3-7）：只反映「已有密文能否解开」，不参与 stalled 判定。
    """
    from app.application.permission_service import is_admin_user
    from app.i18n import tr_lang
    if not await is_admin_user(user_id):
        raise HTTPException(status_code=403, detail=tr_lang(lang, "main_account_manage_only"))
    return JSONResponse(await _liveness_detail(), status_code=200)


@router.get("/status")
async def system_status():
    """服务器运行状态（公开最小集）：server / version / status / timestamp。

    不含 lan_ip / vlm 等内部信息；部署者填手机端服务器地址所需的明细见鉴权端点
    GET /status/detail（需登录）。
    """
    return await _svc.system_status_public()


@router.get("/status/detail")
async def system_status_detail(user_id: int = Depends(get_current_user_id)):
    """服务器运行状态明细（需登录）：局域网 IP + 识图配置状态，供部署者填手机端服务器地址。"""
    return await _svc.system_status()


# ── API 自主配置（BYOK：通用 LLM 用户级覆盖，OpenAI 兼容端点）──

@router.get("/api-config")
async def get_api_config(db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id)):
    """读取用户级 API 配置（api_key 不回传明文）"""
    return await _svc.get_api_config(db, user_id)


@router.put("/api-config")
async def update_api_config(data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id)):
    """写入用户级 API 配置（BYOK：聊天主链路启用后优先于服务器默认）"""
    return await _svc.update_api_config(db, data, user_id)


# ── 服务器级全局 API 配置（开源部署：填一次全局 key，代码/.env 零密钥；仅主账号 user_id=1 可读写）──

@router.get("/api-config/server")
async def get_server_api_config(db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """读取服务器级全局 API 配置（api_key 不回传明文）"""
    return await _svc.get_server_api_config(db, user_id, lang)


@router.put("/api-config/server")
async def update_server_api_config(data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """写入服务器级全局 API 配置（影响所有未配 BYOK 的调用；仅主账号）"""
    return await _svc.update_server_api_config(db, data, user_id, lang)


# ── 任务专用 LLM 配置（按用途指定模型 + 密钥池 + 连接测试；P1②，2026-08-12）──

@router.get("/api-config/tasks")
async def get_task_llm_catalog(user_id: int = Depends(get_current_user_id)):
    """任务目录（供前端渲染任务选择）"""
    return await _svc.get_task_llm_catalog(user_id)


@router.get("/api-config/task/{task}")
async def get_task_api_config(task: str, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id)):
    """读取用户级任务 LLM 配置（api_key 不回传明文）"""
    return await _svc.get_task_api_config(db, task, user_id)


@router.put("/api-config/task/{task}")
async def update_task_api_config(task: str, data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id)):
    """写入用户级任务 LLM 配置（upsert）"""
    return await _svc.update_task_api_config(db, task, data, user_id)


@router.get("/api-config/task/server/{task}")
async def get_server_task_api_config(task: str, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """读取服务器级任务 LLM 配置（仅主账号）"""
    return await _svc.get_server_task_api_config(db, task, user_id, lang)


@router.put("/api-config/task/server/{task}")
async def update_server_task_api_config(task: str, data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """写入服务器级任务 LLM 配置（仅主账号；影响所有用户的该任务调用）"""
    return await _svc.update_server_task_api_config(db, task, data, user_id, lang)


@router.post("/api-config/test")
async def test_api_connection(body: dict, user_id: int = Depends(get_current_user_id)):
    """连接测试：最小请求校验 {base_url, api_key, model}；api_key 为空则用服务器级全局配置"""
    return await _svc.test_api_connection(body, user_id)


# ── 生图服务器级全局配置（开源部署：填一次，key 不进 .env；仅主账号 user_id=1 可读写）──

@router.get("/image-gen-config/server")
async def get_image_gen_server_config(db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """读取服务器级生图配置（api_key 不回传明文）"""
    return await _svc.get_image_gen_server_config(db, user_id, lang)


@router.put("/image-gen-config/server")
async def update_image_gen_server_config(data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """写入服务器级生图配置（影响聊天内 AI 发图与 /images 接口；仅主账号）"""
    return await _svc.update_image_gen_server_config(db, data, user_id, lang)


# ── 识图（图片理解）服务器级全局配置（开源部署：填一次，key 不进 .env；仅主账号 user_id=1 可读写）──

@router.get("/vlm-config/server")
async def get_vlm_server_config(db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """读取服务器级识图配置（api_key 不回传明文）"""
    return await _svc.get_vlm_server_config(db, user_id, lang)


@router.put("/vlm-config/server")
async def update_vlm_server_config(data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """写入服务器级识图配置（影响聊天/手机感知等图片理解；仅主账号）"""
    return await _svc.update_vlm_server_config(db, data, user_id, lang)


# ── 语音大模型服务器级全局配置（开源部署：填一次，key 不进 .env；仅主账号 user_id=1 可读写）──

@router.get("/speech-config/server")
async def get_speech_server_config(db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """读取服务器级语音大模型配置（api_key 不回传明文）"""
    return await _svc.get_speech_server_config(db, user_id, lang)


@router.put("/speech-config/server")
async def update_speech_server_config(data: dict, db: AsyncSession = Depends(get_db), user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """写入服务器级语音大模型配置（仅主账号）"""
    return await _svc.update_speech_server_config(db, data, user_id, lang)


@router.post("/speech-preview")
async def speech_preview(data: dict, user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """音色试听：用固定基础文案合成当前音色/语速/语调，返回音频 URL（角色编辑页试听用）"""
    return await _svc.speech_preview(data, user_id, lang)


@router.get("/tts-voices")
async def get_tts_voices(user_id: int = Depends(get_current_user_id)):
    """S3 云端音色清单（只读）：角色「音色」下拉的数据源。

    返回默认集（本部署实测可用的云端音色）+ 服务端 data/tts_voices.json 的扩充项；
    与 ai_characters.voice 的值域对应（该列可存既有预设 key 或此处的 id）。
    """
    from app.application.tts_service import list_cloud_voices
    return {"voices": list_cloud_voices()}


@router.get("/updates")
async def get_updates():
    """更新公告：解析 docs/changelog.md，按天折叠（最新在前），供 app 内「更新公告」页展示"""
    return await _svc.get_updates()


# ── LLM token 用量与免费额度（2026-08-11：用量落库展示；总量仅主账号可设）──
@router.get("/llm-usage")
async def get_llm_usage(user_id: int = Depends(get_current_user_id)):
    """token 用量统计：今日/近7天/本月/累计 + 按模型汇总 + 剩余额度（#68 P6 组聚合）"""
    return await _svc.get_llm_usage(user_id)


@router.put("/llm-usage/limit")
async def update_llm_usage_limit(body: dict, user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """设置免费额度总量（tokens，仅主账号；0=清除总额设置）"""
    return await _svc.update_llm_usage_limit(body, user_id, lang)


# ── 运行时 Feature Flag 开关（2026-08-18：DB 覆盖 + API 热更新，无需重启）──

@router.get('/feature-flags')
async def get_feature_flags(user_id: int = Depends(get_current_user_id), lang: str = Header(default='zh')):
    '''读取全部运行时 Feature Flag（主账号）；source: db=DB 覆盖 / default=硬编码默认

    A5（2026-09-19）：每条附 scope（'user'=按账号生效 / 'server'=服务器级）与 user_enabled
    （本账号覆盖值，无覆盖 = null）。'''
    return await _svc.get_feature_flags(user_id, lang)


@router.put('/feature-flags/{key}')
async def update_feature_flag(key: str, data: dict, user_id: int = Depends(get_current_user_id), lang: str = Header(default='zh')):
    '''切换 Feature Flag（本账号）：写 DB + 热更新内存立即生效；未知 key 返回 404

    A5（2026-09-19）：用户语义键写本账号覆盖行（返回 scope='user'、全局不变）；其余键保持现状
    写全局（返回 scope='server'）；锁定/自助关策略仍 403。'''
    return await _svc.update_feature_flag(key, data, user_id, lang)


# ── 上下文预算读数（P2b，2026-09-24：App「导出诊断信息」的预算节；登录用户只读自己的数据）──

@router.get("/context-budget")
async def get_context_budget(
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    breakdown_samples: int = Query(
        default=_svc.BREAKDOWN_DEFAULT_SAMPLES,
        description="每层体量聚合的样本轮数（越界由服务端夹到 [1, %d]）" % _svc.BREAKDOWN_MAX_SAMPLES),
):
    """上下文预算快照（纯读）：S2 账号档位 + P2a 预留口径 + 本账号最近一轮实际占用/最近一次被裁的埋点
    + 每层注入体量聚合 + 一轮输入侧费用区间估算。"""
    return await _svc.get_context_budget(user_id, db, breakdown_samples=breakdown_samples)


# ── S2 上下文预算档位（M0，2026-09-27：账号级「上下文注入长度」偏好，只写本账号）──

@router.put("/context-budget/tier")
async def set_context_budget_tier(
    body: dict,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """设置本账号上下文预算档位（standard / extended / max）。

    越界与脏值不报错：服务端一律夹到最近的合法档（详见 application.system.set_context_budget_tier）；
    下一轮对话装配即生效（装配入口每轮读库，无缓存）。"""
    return await _svc.set_context_budget_tier(user_id, db, body, lang)


# ── 备份一键导出（#54，2026-08-23：仅主账号；复用 scripts/backup.do_backup）──

@router.post("/backup")
async def trigger_backup(user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """触发一次备份（数据库 + 配置 + 源码快照），仅主账号"""
    return await _svc.trigger_backup(user_id, lang)


@router.get("/backup/download")
async def download_backup(user_id: int = Depends(get_current_user_id), lang: str = Header(default="zh")):
    """下载当天 / 最近一份备份 zip（仅主账号）；文件名用 ascii 安全名。"""
    return await _svc.download_backup(user_id, lang)


# ── 用户级通知 WebSocket（#55 Android 前台服务保活：后台 isolate 维持长连接实时收推送）──
# 与 chat.py 的会话级 WS 不同：以 user_id 为粒度广播「新 AI 消息 / 主动消息」事件。
# 纯传输端点（连接生命周期+鉴权），业务在 app/ws/notify_manager——F5-c 不迁，留壳。

@router.websocket("/notifications/ws")
async def notifications_ws(websocket: WebSocket):
    """用户级通知长连接（?token= 鉴权）。

    服务端把主动消息 / 新 AI 消息事件实时推给该用户的所有连接（主 isolate + 后台 isolate），
    客户端可发 {"type": "ping"} 维持连接，服务端回 {"type": "pong"}。
    """
    from jose import jwt, JWTError
    from app.auth.config import auth_settings as _as

    token = websocket.query_params.get("token", "")
    try:
        payload = jwt.decode(token, _as.secret_key, algorithms=[_as.algorithm])
        ws_user_id = payload.get("user_id")
    except JWTError:
        ws_user_id = None
    if ws_user_id is None:
        await websocket.close(code=4401)
        return

    # P2-7（2026-09-28 修复）：禁用 / 已删（回收站）账号不得建立通知长连接。
    # HTTP 侧在 get_current_user_id 阶段已拒绝，但本 WS 此前只验 JWT ⇒ 被禁用账号仍能持续收推送。
    try:
        from sqlalchemy import select as _select

        from app.db.database import async_session_factory
        from app.models.user import User
        async with async_session_factory() as _db:
            _row = (await _db.execute(
                _select(User.disabled_at).where(User.id == int(ws_user_id))
            )).first()
        # _row is None = 账号不存在；_row[0] 非空 = 已禁用（含进回收站的标记删除）
        if _row is None or _row[0] is not None:
            await websocket.close(code=4403)
            return
    except Exception:
        # 查库失败不打断既有行为（与 HTTP 侧 fail-open 口径一致）：按原样放行
        pass

    await websocket.accept()
    from app.ws.notify_manager import register, unregister
    _uid = int(ws_user_id)
    await register(_uid, websocket)
    try:
        # 连接建立即上报一次，客户端可用它确认在线状态
        await websocket.send_json({"type": "connected"})
        while True:
            data = await websocket.receive_json()
            if isinstance(data, dict) and data.get("type") == "ping":
                await websocket.send_json({"type": "pong"})
    except Exception:
        pass
    finally:
        await unregister(_uid, websocket)
