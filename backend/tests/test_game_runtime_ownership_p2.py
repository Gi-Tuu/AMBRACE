# -*- coding: utf-8 -*-
"""P2-3 合同：game 进程内状态下沉 `app/games/runtime.py`（API 保留同名别名）。

判据：
- `app.api.games` 的 `_ai_turn_locks` / `_game_ws_clients` 与运行时**同一对象**；
- `_lazy_lock`（API 重导出 game_service 的实现）写入的是运行时锁表；`cleanup_session` 两表一起清；
- `_broadcast_game_event` 由 service 实现，API 只兼容重导出；
- game_service 不再反向依赖 API。
"""
import asyncio
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "app"


def test_state_objects_shared_with_api():
    from app.api import games as games_api
    from app.games import runtime

    assert games_api._ai_turn_locks is runtime.AI_TURN_LOCKS
    assert games_api._game_ws_clients is runtime.GAME_WS_CLIENTS


def test_lazy_lock_and_cleanup_use_runtime():
    from app.api import games as games_api
    from app.games import runtime

    locks = games_api._lazy_lock(424242)
    assert locks is runtime.AI_TURN_LOCKS[424242]
    assert games_api._lazy_lock(424242) is locks, "同一对局必须复用同一把锁"
    runtime.GAME_WS_CLIENTS.setdefault(424242, set()).add("ws")
    runtime.cleanup_session(424242)
    assert 424242 not in runtime.AI_TURN_LOCKS
    assert 424242 not in runtime.GAME_WS_CLIENTS


def test_api_reexports_service_broadcast():
    from app.api import games
    from app.application import game_service
    src = (APP / "api" / "games.py").read_text(encoding="utf-8")
    assert "async def _broadcast_game_event(" not in src
    assert games._broadcast_game_event is game_service._broadcast_game_event
    assert "_ai_turn_locks: dict[int, asyncio.Lock] = {}" not in src, "锁表定义应已下沉运行时"
    assert "_game_ws_clients: dict[int, set[WebSocket]] = {}" not in src, "WS 表定义应已下沉运行时"


def test_service_has_no_api_backrefs():
    import re

    src = (APP / "application" / "game_service.py").read_text(encoding="utf-8")
    found = {m.group(0) for m in re.finditer(r"_g\.[A-Za-z_]+", src)}
    assert found == set(), f"game_service 不应回指 API：{sorted(found)}"
    assert "from app.api" not in src


def test_runtime_is_single_home_of_state():
    runtime_src = (APP / "games" / "runtime.py").read_text(encoding="utf-8")
    assert "AI_TURN_LOCKS: dict[int, asyncio.Lock] = {}" in runtime_src
    assert "GAME_WS_CLIENTS: dict[int, set] = {}" in runtime_src
    assert "def lazy_lock(" in runtime_src and "def cleanup_session(" in runtime_src


def test_api_module_imports():
    # 纯导入冒烟：确保 api/games 在别名导入后仍可加载（无循环/无未定义）
    import importlib

    mod = importlib.import_module("app.api.games")
    assert hasattr(mod, "router") and hasattr(mod, "_lazy_lock")
    assert asyncio is not None
