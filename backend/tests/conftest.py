# -*- coding: utf-8 -*-
# ─────────────────────────────────────────────────────────────────────────────
# 测试沙箱引导（必须在任何 import app.* 之前执行）
# 原因：app.config.settings / app.db.engine / vector_store 都是「import 时单例」，
#       fixture/hook 阶段再改环境变量已太晚（引擎已绑定生产库）。
# 策略：在进程最早期把 DATABASE_URL / CHROMA_PERSIST_DIR / AUTH_SECRET_KEY 指向
#       会话级临时【文件库】。不能用 :memory:：NullPool 下每连接是独立内存库会丢表，
#       且 engine.py 对 :memory: 不注册 WAL / foreign_keys=ON listener，测不到真实级联。
# ─────────────────────────────────────────────────────────────────────────────
import os
import gc
import shutil
import tempfile
import time
from pathlib import Path

# 逃生舱：AMBRACE_TEST_KEEP_PROD=1 时不劫持（仅本机刻意对真实库调试用，CI/日常默认隔离）
if os.environ.get("AMBRACE_TEST_KEEP_PROD") != "1":
    # 2026-09-10 pytest 测试卫生纪律的显式例外：会话级一次性目录，会话结束 rmtree + 兜底清理。
    # tempfile.mkdtemp 属模块级引导，早于任何 fixture，无法用 tmp_path；本目录生命周期在
    # 下方 _init_test_schema 会话 teardown 与 pytest_sessionfinish 兜底中闭环（防止 %TEMP% 积累）。
    _SESS_ROOT = Path(tempfile.mkdtemp(prefix="ambrace_pytest_"))
    _DB_DIR = _SESS_ROOT / "data" / "sqlite"
    _DB_DIR.mkdir(parents=True, exist_ok=True)
    _DB_FILE = (_DB_DIR / "test.db").as_posix()                 # 正斜杠绝对路径 C:/.../test.db
    (_SESS_ROOT / "vector_store").mkdir(parents=True, exist_ok=True)
    _CHROMA_DIR = (_SESS_ROOT / "vector_store").as_posix()

    # 允许 CI 显式指定库路径；否则用会话临时库
    os.environ["DATABASE_URL"] = os.environ.get("AMBRACE_TEST_DB_URL",
                                                f"sqlite+aiosqlite:///{_DB_FILE}")
    os.environ["CHROMA_PERSIST_DIR"] = _CHROMA_DIR
    # 2026-11-12 测试卫生：共享沙箱下 fire-and-forget 写库（回执等）偶发 sqlite locked；
    # 测试期把 busy 等待加到 30s（生产默认仍 10s，见 app/db/engine.py）。
    os.environ.setdefault("AMBRACE_SQLITE_BUSY_MS", "30000")
    # 固定测试 JWT 密钥：auth/config.py 优先读 AUTH_SECRET_KEY，彻底不读/不写 data/auth_secret.key
    os.environ.setdefault("AUTH_SECRET_KEY",
                          "pytest-only-secret-0123456789abcdef0123456789abcdef")
    # A8 方案 B（2026-09-26）：凭据主密钥同样指向会话沙箱，禁止任何测试在 backend/data/ 下
    # 生成/覆盖 secrets.key（app/utils/credential_crypto.py 首次加密时会自动建该文件）。
    os.environ.setdefault("AMBRACE_CREDENTIAL_KEY_FILE",
                          (_SESS_ROOT / "data" / "secrets.key").as_posix())
else:
    _SESS_ROOT = None

# ── 以下才是原有 import（pytest / app.*）──
import asyncio

import pytest

import app.memory.bm25_index as bm25
from app.events.bus import event_bus

pytest.register_assert_rewrite("_plan_completion_fixture_c9b")
from _plan_completion_fixture_c9b import c9b_world

# ── 待提取队列落盘路径重定向（A41 队列，2026-10-12）──
# `app/memory/extract_queue.py` 的 `_QUEUE_FILE` 是 import 期算出的模块级常量，默认指向
# `backend/data/extract_queue.json`（**生产目录**）。顶部引导只接管了 DB / 向量库 / 主密钥三项，
# 没接管队列文件 ⇒ 任何走真实提取路径（add / peek / take / release_source）又没自行 monkeypatch
# 的用例，都会把合成配对写进生产队列文件（2026-10-12 14:08:45 定向跑实测该文件被改动）。
# 处置与 `AMBRACE_CREDENTIAL_KEY_FILE` 同款：**只在测试进程**把它指向会话沙箱，落点取
# 「既有 app.memory 导入之后、任何用例 collection 与任何测试写入之前」。
# 生产默认路径不动（`app/memory/extract_queue.py` 一行未改），也未新增任何生产 env 配置。
if _SESS_ROOT is not None:
    from app.memory import extract_queue as _extract_queue

    _extract_queue._QUEUE_FILE = _SESS_ROOT / "data" / "extract_queue.json"


# ── P3-4：asyncio.run 收尾时序接管（2026-09-29，治理 aiosqlite「Event loop is closed」）──
# 现象：全量 pytest 收尾出现 8~16 条 PytestUnhandledThreadExceptionWarning，全部是
#       aiosqlite `_connection_worker_thread` 在 `future.get_loop().call_soon_threadsafe(...)`
#       上抛 RuntimeError('Event loop is closed')。
# 根因（不是「连接没释放」那么笼统，精确到时序）：
#   本仓库测试统一用 `asyncio.run(...)` 跑「一次性 loop」（未装 pytest-asyncio）。业务里
#   `app/utils/async_tasks.spawn_background` / `app/events/bus.py::publish` 是 fire-and-forget，
#   会在 loop 里留下**在途 Task**。`asyncio.run` 收尾时 `_cancel_all_tasks` 取消它们，
#   但「取消」只作用于 await 侧：那条 SQL 早已塞进 aiosqlite worker 线程的 SimpleQueue 并开始执行，
#   线程取消不掉。loop 一 close，线程执行完再回灌 future ⇒ 线程里未捕获异常 ⇒ pytest 记警告。
# 为什么这样算真修：aiosqlite 的 `set_result`/`set_exception` 都带 `if not fut.done()` 守卫，
#   所以**只要回灌发生在 loop 关闭之前**，落到已取消的 future 上就是一次无害 no-op。
#   故在关 loop 前：①取消并 await 净在途 Task；②在 loop 仍打开时给 worker 线程一个 settle 窗口，
#   把它们 `call_soon_threadsafe` 排入的回调真正泵掉一轮。连接/回调是被**放干净**，不是被静音
#   （禁止 filterwarnings 那类屏蔽手段）。
# 代价：只有「收尾时确实有在途 Task」的 loop 才付第 ② 步的 settle 时间，其余零开销。
_DRAIN_SETTLE_SECONDS = 0.05


async def _cancel_and_await_pending() -> bool:
    """取消并等净本 loop 的在途 Task；返回「是否曾有在途」（决定要不要额外 settle）。"""
    current = asyncio.current_task()
    pending = [t for t in asyncio.all_tasks() if t is not current and not t.done()]
    for t in pending:
        t.cancel()
    if pending:
        await asyncio.gather(*pending, return_exceptions=True)
    return bool(pending)


def _draining_run(coro):
    """`asyncio.run` 的等价替身：语义不变，只在「关 loop」前多一道排空。"""
    # 保留原语的一条硬约束：运行中的 loop 里不允许再 run（否则会退化成「嵌套跑 loop」，
    # 报错口径也与标准库不同；调用点靠这个异常判定「当前没有可用 loop」的路径不能被改变）。
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        pass
    else:
        raise RuntimeError("asyncio.run() cannot be called from a running event loop")
    # 注：不接 `debug=` —— 全仓库无一处使用，接了却忽略反而静默改变语义（真有人传会 TypeError 显式失败）。
    loop = asyncio.new_event_loop()
    try:
        asyncio.set_event_loop(loop)
        try:
            return loop.run_until_complete(coro)
        finally:
            had_pending = False
            try:
                had_pending = loop.run_until_complete(_cancel_and_await_pending())
            except Exception:  # 收尾排空不得掩盖用例本身的异常
                pass
            if had_pending:
                # 第 1 个 sleep：给 worker 线程跑完手上那条语句的时间
                # 第 2 个 sleep(0)：把它们刚排入的 call_soon_threadsafe 回调泵掉
                loop.run_until_complete(asyncio.sleep(_DRAIN_SETTLE_SECONDS))
                loop.run_until_complete(asyncio.sleep(0))
            try:
                loop.run_until_complete(loop.shutdown_asyncgens())
                loop.run_until_complete(loop.shutdown_default_executor())
            except Exception:  # 同上，收尾尽力而为
                pass
    finally:
        asyncio.set_event_loop(None)
        loop.close()


asyncio.run = _draining_run  # 安装点必须在任何用例/fixture 调用之前（conftest 导入期）


def _rmtree_retry(path: Path, attempts: int = 12, delay: float = 0.5) -> None:
    """Windows 下 aiosqlite/chroma 句柄可能稍有延迟才被真正释放，rmtree 首次常因句柄占用失败；
    这里带重试（幂等），最终仍以 ignore_errors 兜底，确保不向 pytest 抛错、也不留下积累源。
    先前置 gc.collect() 触发孤儿 aiosqlite 连接对象的析构（其 worker 线程持有 socket 句柄）。"""
    gc.collect()
    for _ in range(attempts):
        try:
            if path.exists():
                shutil.rmtree(path, ignore_errors=False)
            return
        except Exception:
            time.sleep(delay)
    if path.exists():
        shutil.rmtree(path, ignore_errors=True)


def pytest_configure(config):
    """注册自定义标记，避免「需要真实微信扫码联调」的 live 用例产生未注册标记告警。"""
    config.addinivalue_line("markers", "live: 需要真实微信扫码/真机联调，默认不运行（PR3 阻塞项）")


def pytest_sessionfinish(session, exitstatus):
    """会话结束兜底清理（幂等）：pytest 中途异常退出（KeyboardInterrupt/SIGKILL/未走 session
    teardown）时，_init_test_schema 的 rmtree 可能没跑，导致 %TEMP% 遗留本会话沙箱。
    此处先尽力释放引擎 / Chroma 句柄（Windows 下句柄占用会导致 rmtree 静默失败），
    再删除【本会话自己的】沙箱目录（_SESS_ROOT）。

    纪律（2026-09-10）：只允许清理本会话目录，禁止 glob 删除全部 ambrace_pytest_*——
    多个 pytest 会话并发时会互删沙箱（表现为大量 "unable to open database file"）。
    历史遗留目录由维护者手工清理，不在测试收尾里"顺手"做。
    """
    if os.environ.get("AMBRACE_TEST_KEEP_PROD") == "1":
        return
    try:
        from app.db import vector_store as _vs
        if getattr(_vs, "_client", None) is not None:
            _vs._client.close()
            _vs._client = None
    except Exception:
        pass
    try:
        from app.db.engine import engine
        asyncio.run(engine.dispose())
    except Exception:
        pass
    if _SESS_ROOT is not None:
        _rmtree_retry(_SESS_ROOT)


@pytest.fixture(scope="session", autouse=True)
def _init_test_schema():
    """会话开始时给全局库建表（幂等，兼容干净环境/CI 缺失生产库）。"""
    from sqlalchemy import text
    from app.db.database import init_db, engine
    from app.db.migrate import ensure_alembic_revision

    # 顶部引导已把 DATABASE_URL 指向会话沙箱库，init_db + 对齐 alembic 均作用其上
    asyncio.run(init_db())
    asyncio.run(ensure_alembic_revision())
    # T5（2026-09-10）：**渠道/第三方插件自带的业务表**（douyin_* / wechat_ilink_*，共 7 张）改由
    # 独立 plugin_metadata 管理，主 metadata 的 create_all 不再顺带建它们——test_plugin_isolated_metadata
    # 测的就是这一层（DOUYIN/WECHAT 集合与主 metadata 不相交、且只在 plugin_metadata）。
    # ⚠️ 内核自有的 plugin_stores（插件命名空间 KV，app/models/plugin/__init__.py）**不属于**该剥离范围：
    # 它一直在主 Base.metadata 里，主 create_all 照建（init_db 另有幂等 CREATE TABLE IF NOT EXISTS）。
    # 不要把「插件表已剥离」误读成「主 metadata 不含任何 plugin_* 表」（P3-10 注释口径更正，2026-09-17）。
    # 会话库统一兜底一次（已加载到的渠道插件幂等建表；各测试 load_plugin_dir 内也会内联建，
    # 此处为「未显式加载插件却用到插件表」路径的保险）。
    from app.plugins import registry as _plugin_registry
    asyncio.run(_plugin_registry.ensure_plugin_tables())

    # 防回归断言：当前引擎必须连到会话临时库，绝不允许悄悄连回生产库（问题 A 硬保证）
    if _SESS_ROOT is not None:
        async def _assert_db_path():
            async with engine.connect() as conn:
                rows = (await conn.execute(text("PRAGMA database_list"))).fetchall()
            path = rows[0][2]
            assert str(_SESS_ROOT.as_posix()) in path.replace("\\", "/"), \
                f"测试连接到了非沙箱库: {path}（沙箱={_SESS_ROOT}），请检查 env 注入时序"
        asyncio.run(_assert_db_path())

    yield

    # 结束：先释放引擎句柄（Windows 上 -wal/-shm 占用会导致 rmtree 失败），再删沙箱。
    # Chroma 单例客户端同样持有沙箱 vector_store 文件句柄（chroma.sqlite3 / data_level0.bin），
    # 会话末必须 close()，否则 rmtree(ignore_errors=True) 静默失败 → %TEMP% 残留。
    async def _shutdown():
        try:
            await engine.dispose()
        except Exception:
            pass
    asyncio.run(_shutdown())
    try:
        from app.db import vector_store as _vs
        if getattr(_vs, "_client", None) is not None:
            _vs._client.close()
            _vs._client = None
    except Exception:
        pass
    if _SESS_ROOT is not None:
        _rmtree_retry(_SESS_ROOT)


@pytest.fixture(autouse=True)
def _isolate_bm25_persist(tmp_path):
    """每个测试把 BM25 持久化根重定向到临时目录，测试间互不污染、不写生产缓存。"""
    bm25._persist_root = Path(tmp_path)
    yield
    bm25._persist_root = None


@pytest.fixture(autouse=True)
def _register_builtin_tools():
    """每个测试把 4 个内置工具注册到 ToolRegistry（幂等可重入）。

    AMBRACE 步骤 8：内置工具执行入口迁到 app/tools/builtin，由 register_builtin_tools() 显式注册。
    """
    from app.tools import register_builtin_tools

    register_builtin_tools()
    yield


@pytest.fixture(autouse=True)
def _reset_event_bus_after_test():
    """用例结束后清空全局事件总线订阅者，防止内置订阅者残留污染后续用例。"""
    yield
    event_bus._subscribers = {}


@pytest.fixture(autouse=True)
def _restore_agent_flags_after_test():
    """用例结束后把全局 AGENT_FLAGS 还原成本用例开始前的快照（2026-09-25 CI 修复护栏）。

    背景：test_flag_catalog_metadata 断言「flag_catalog ↔ AGENT_FLAGS 双向一致」。此前有 6 处用例用
    `AGENT_FLAGS[k] = x` + `finally: AGENT_FLAGS.pop(k, None)` 还原——`pop` 会把**键**整个删掉
    （不是还原成默认值），于是「谁先跑」决定该断言红不红：本地按文件顺序跑绿，CI 的 xdist 分片把
    污染用例排到前面就红（2026-09-25 第 43 棒 py3.13 档实测）。那 6 处已改成「读原值再写回」，
    这里再加一道快照护栏，让任何新增用例都不会再以「删键 / 改值不还原」的方式污染同进程后续用例。

    就地 clear + update：其他模块持有的是同一个 dict 对象，必须保身份。
    """
    from app.agent.loop import AGENT_FLAGS

    snapshot = dict(AGENT_FLAGS)
    yield
    AGENT_FLAGS.clear()
    AGENT_FLAGS.update(snapshot)


@pytest.fixture(autouse=True)
def _reset_admin_cache_between_tests():
    """每个用例前后清一次权限/门禁进程内缓存（2026-09-17 CI 修复护栏；P2 扩到账号门禁）。

    背景：permission_service.is_admin_user 读会话共享测试库的 users 表，并带 30s 进程内缓存。
    任一用例往共享库写入 id=1 的非主账号用户后，后续所有依赖主账号判定的用例
    （功能开关 / 活性明细 / 生活主页）都会拿到 is_admin=0 → 403 / 404，删该用户时还会被
    残留外键挡住。根因已按用例隔离修掉（私有 tmp_path 库），此处再加一道护栏，
    避免同类跨用例污染以「主账号判定」的形式扩散。

    账号独立 P2（2026-09-19）：server_admin 判定与账号门禁状态（disabled_at / llm_mode）
    同样是 30s 进程内缓存，跨用例残留会让「这个用例禁用某账号」泄漏到后续用例
    （表现为莫名的 403），故一并清除。
    """
    from app.application import permission_service as perm

    perm._admin_cache.clear()
    perm._server_admin_cache.clear()
    perm._account_state_cache.clear()
    yield
    perm._admin_cache.clear()
    perm._server_admin_cache.clear()
    perm._account_state_cache.clear()


@pytest.fixture(autouse=True)
def _reset_plugin_scope_caches():
    """每个用例前后清一次 M4 插件运行面缓存（2026-11-20 并行治理新护栏）。

    背景：可见名集合与 caller 家庭根都带 30s TTL 进程内缓存；11-14 起
    plugin_runtime_scope / plugin_user_scope 常驻默认 ON，hook 分发/桥/页面可见性全走缓存。
    前序文件在自己的调用时刻把缓存填成「当时 _loaded 的快照」，同 worker 30s 内跑到的用例
    （如 plugin_tenant_scope_m0 的 ai_diary 页面闸）命中过期名单 → 404
    （11-20 全量并行轮 2 例现行；串行全量因文件间隔 >30s 从不复现，故只有并行能暴露）。
    清缓存＝每用例按当下 _loaded/DB 现算，与 admin 缓存护栏同一逻辑。
    """
    from app.plugins import plugin_scope as _ps

    _ps.clear_runtime_scope_caches()
    yield
    _ps.clear_runtime_scope_caches()


@pytest.fixture()
def isolated_plugin_registry(monkeypatch):
    """Give tests that install synthetic plugins their own registry and scope caches."""
    from app.plugins import registry

    for name in ("_loaded", "_enabled", "_db_config", "_db_prov",
                 "_visible_names_cache", "_caller_tenant_cache"):
        monkeypatch.setattr(registry, name, {})
    monkeypatch.setattr(registry, "_warned_no_caller", set())
    return registry


# ---------------------------------------------------------------------------
# S3 会话工厂桥接（2026-11-09）：记忆链路有**两个**解析点
# ① `app.memory.service.async_session_factory` —— 既有 60+ 处测试打桩点（服务自身函数体在本模块解析）；
# ② `app.db.session.async_session_factory` —— S3 后 bm25_index/maintain/plan_projection/retrieve×3/write
#    这 10 个生产点在**函数内 import 时现取**（真定义处，不再经记忆服务的别名）。
# 只打一边会分裂成「服务内部走假库、检索/写入走真库」。本 fixture 把 ② 换成**转发代理**，
# 调用时再读 ① ⇒ 既有的 `setattr(memsvc, "async_session_factory", fake)` 自动对两侧同时生效，
# 不必改 44 个测试文件；显式 patch `app.db.session`/`app.db.database` 的用例仍按自身写法做事。
# ---------------------------------------------------------------------------
@pytest.fixture(autouse=True)
def _s3_factory_bridge(monkeypatch):
    import app.memory.service as _memsvc
    from app.db import session as _dbsession

    class _Bridge:
        """调用时转发到记忆服务当前持有的工厂（被测试打桩后即为假体）。

        ``__getattr__`` 同步转发属性：有的用例读 ``async_session_factory.class_``
        （``test_sqlite_busy_reclaim.py::test_sandbox_factory_wired`` 校验 BusyReclaimSession），
        桥必须像原对象一样可被属性访问。
        """

        def __call__(self, *a, **kw):
            return _memsvc.async_session_factory(*a, **kw)

        def __getattr__(self, item):
            return getattr(_memsvc.async_session_factory, item)

        def __repr__(self):  # 便于失败时看出是桥
            return "<s3-factory-bridge -> app.memory.service.async_session_factory>"

    monkeypatch.setattr(_dbsession, "async_session_factory", _Bridge())
    yield


# ---------------------------------------------------------------------------
# CI 无 bge-m3 模型时注入确定性假向量（消除「本地有模型跑向量路径、CI 静默退化成 None」的分叉）。
# - 触发条件：模型缺失（CI 无 backend/models/bge-m3）或显式 AMBRACE_FORCE_FAKE_EMBEDDING=1（本机验证用）。
# - 假向量 1024 维（与 bge-m3 一致）、L2 归一化、按文本 sha256 确定性播种：同文本恒等、不同文本近似正交，
#   足以走通「向量写入 / Chroma 检索 / RRF / 卡片生成」链路，但【不代表真实语义相似度】——
#   断言真实语义召回质量的用例应打 slow 标记、在有模型的环境跑。
# - 用 monkeypatch：用例内若自行 patch 某模块的 text_embedding（如故障注入 _boom_embed），
#   用例级 patch 后生效、teardown 自动恢复到本 fixture 版本，互不污染。
# ---------------------------------------------------------------------------
@pytest.fixture(autouse=True)
def _deterministic_fake_embedding_when_model_missing(monkeypatch):
    import hashlib
    import sys

    from app.memory import embedding as emb

    force = os.environ.get("AMBRACE_FORCE_FAKE_EMBEDDING") == "1"
    try:
        available = emb.check_model_available()
    except Exception:
        available = False
    if available and not force:
        return  # 本机有真实 bge-m3（且未强制），不替换

    import numpy as np

    DIM = 1024

    def _fake_vec(text: str):
        seed = int(hashlib.sha256(str(text).encode("utf-8")).hexdigest()[:16], 16)
        rng = np.random.default_rng(seed)
        v = rng.standard_normal(DIM).astype("float32")
        return (v / max(float(np.linalg.norm(v)), 1e-9)).tolist()

    async def _fake_text_embedding(text: str):
        return await asyncio.to_thread(_fake_vec, text)

    # ① 在替换源头【之前】收集所有模块级早绑定的 app.* 模块（否则替换后再比对会全部失配）
    original = emb.text_embedding
    bound_modules = []
    for name, mod in list(sys.modules.items()):
        if name != "app" and not name.startswith("app."):
            continue
        if getattr(mod, "text_embedding", None) is original:
            bound_modules.append(mod)

    # ② 替换源头 + 所有模块级早绑定（embedding_cache / service / card_generator 等）
    monkeypatch.setattr(emb, "text_embedding", _fake_text_embedding)
    for mod in bound_modules:
        monkeypatch.setattr(mod, "text_embedding", _fake_text_embedding, raising=False)


# ── 早绑定工厂防泄漏（2026-09-21，修 CI 随机红）───────────────────────────────
# 背景：93 个 app.* 模块在 import 期就 `from app.db.database import async_session_factory` 早绑定。
# 若某个模块**首次**被 import 时正好落在别的用例的 monkeypatch 窗口内（该用例把工厂换成自己的临时库），
# 它就会永久绑到那个临时工厂；此后这类用例的「按 `is original` 比对再替换」不再命中它，
# 它的读/写会落到已删除的旧临时库（异常被 fail-open 吞掉），表现为随机的「刚写的行查不到」
# （2026-09-21 实证：test_user_runtime_flags::test_user_facts_read_paths_per_account 在 -n 4 下约 1/2 概率红，
# 诊断显示 flag 解析正常、工厂已补，但 GlobalUserFact 0 行）。
# 修法：在任何 fixture 跑之前，先把 app.* 全量 import 一遍——保证早绑定拿到的是会话沙箱工厂，
# 后续同类替换的 `is` 比对才成立。单个模块导入失败（可选依赖/平台差异）只告警，不阻断收集。
def _preimport_app_modules() -> tuple[int, list[str]]:
    import importlib
    import pkgutil

    import app as _app_pkg

    ok = 0
    failed: list[str] = []
    for m in pkgutil.walk_packages(_app_pkg.__path__, prefix="app."):
        try:
            importlib.import_module(m.name)
            ok += 1
        except Exception as exc:  # noqa: BLE001 - 导入失败不应阻断测试收集
            failed.append(f"{m.name}: {type(exc).__name__}: {exc}")
    return ok, failed


_PREIMPORT_OK, _PREIMPORT_FAILED = _preimport_app_modules()
if _PREIMPORT_FAILED:
    print(f"[conftest] preimport 有 {len(_PREIMPORT_FAILED)} 个模块导入失败（不阻断）："
          + "; ".join(_PREIMPORT_FAILED[:5]))


# ── A21 锁族（2026-10-04）：把「BUSY ⇒ 先回收再有限重试」也覆盖会话沙箱库这一层 ──
# 探针现场（10-04 带探针的全量）抓到 ``test_ws_notify_disabled.py`` 两例红，报的正是
# ``sqlite3.OperationalError: database is locked``，而**失败库是会话共享沙箱库**
# （不是每例克隆库）：现场该库写锁 LOCKED 持续 300 ms 未解锁，受害者等满
# ``busy_timeout=10000`` 才抛。克隆库那一层的处置在 ``_dbclone.make_session_factory`` 里，
# 管不到这一层 ⇒ 同一处置按同一形态套上：改**工厂对象**的 ``class_``，93 个在 import 期
# 就早绑定 ``from app.db.database import async_session_factory`` 的 app.* 模块引用的
# 是同一个对象，因此一处生效、全覆盖（这也正是上面 preimport 防泄漏要先把模块过一遍的原因）。
# 语义仍不掩盖真抢写：重试上界 3 次（20/50/120 ms），到点原样抛，见
# ``tests/test_sqlite_busy_reclaim.py`` 的 :func:`test_live_writer_still_raises`。
from _dbclone import BusyReclaimSession as _BusyReclaimSession  # noqa: E402
from app.db.session import async_session_factory as _sess_factory  # noqa: E402

_sess_factory.class_ = _BusyReclaimSession
