"""游戏 API（群聊游戏 Phase 1）。

所有接口走 /api/v1/games 前缀；游戏业务、AI 回合调度与恢复由 application/game_service 统一实现，
本模块通过同名兼容出口接入业务服务。
"""
from __future__ import annotations

import json
from typing import Annotated

from app.i18n import SystemDetail
from fastapi import APIRouter, Depends, HTTPException, Header, Query, WebSocket, WebSocketDisconnect
from sqlalchemy import select

from app.auth.deps import get_current_user_id
from app.db.database import async_session_factory
from app.games import engine_for, list_games
from app.agent.loop import AGENT_FLAGS
from app.games.base import GameEngine
from app.games.ai_player import ai_decide as ai_decide
from app.games.guardrails import drop_guard
from app.models.game import GameSession, GamePlayer
from app.utils.logger import get_logger
from app.utils.timeutil import now_naive_utc

_logger = get_logger("api.games")

router = APIRouter(prefix="/api/v1/games", tags=["Games"])

# P2-3（2026-11-11）：进程内状态所有权下沉 app/games/runtime；此处保留同名别名
# （tests 有 `app.api.games._ai_turn_locks` / `_game_ws_clients` 路径引用，名字不能消失）。
from app.games.runtime import (  # noqa: F401
    AI_TURN_LOCKS as _ai_turn_locks,
    GAME_WS_CLIENTS as _game_ws_clients,
)

# 强引用后台任务，防止 asyncio.ensure_future 创建的 Task 被 GC 提前回收（Python 官方警告）
from app.utils.async_tasks import spawn_background as _spawn_background

# HTTP 路由调用统一游戏服务；旧函数名继续具名重导出。
from app.application.game_service import (  # noqa: F401
    _abort_game, _apply_fail_abort, _apply_fail_force_push, _as_decision_dict,
    _build_state, _build_user_view, _check_char_owned, _create_session_in_db,
    _emergency_stop_after_crash, _guard_stop_visible, _lazy_lock, _load_char_map,
    _mirror_to_group, _run_surrender, _settle_game,
    _broadcast_game_event, _guard_stop, _resume_ai_turns, resume_stuck_games,
)


# ── 游戏目录 ──
@router.get("/catalog")
async def catalog(user_id: int = Depends(get_current_user_id)):
    if not AGENT_FLAGS.get("group_chat_games", False):
        return {"games": []}
    games = [g for g in list_games() if AGENT_FLAGS.get(f"game_{g['game_type']}", True)]
    return {"games": games}


# ── 创建会话 ──
@router.post("/sessions")
async def create_session(data: dict, user_id: int = Depends(get_current_user_id),
                         lang: Annotated[str | None, Header(alias="X-Lang")] = None):
    game_type = (data.get("game_type") or "").strip()
    try:
        engine_cls = engine_for(game_type)
    except ValueError:
        raise HTTPException(400, SystemDetail("game_unknown", game_type=game_type))
    if not AGENT_FLAGS.get("group_chat_games", False):
        raise HTTPException(400, SystemDetail("games_disabled"))
    if not AGENT_FLAGS.get(f"game_{game_type}", True):
        raise HTTPException(400, SystemDetail("game_disabled"))
    meta = engine_cls(None).meta()
    player_ids = [int(x) for x in (data.get("player_ids") or []) if str(x).strip()]
    spectator_ids = [int(x) for x in (data.get("spectator_ids") or []) if str(x).strip()]
    user_as_player = bool(data.get("user_as_player", False))
    group_id = data.get("group_id")
    if group_id is not None:
        group_id = int(group_id)
        # 账号独立 P1（09-19 审计修正）：群归属校验——旧写法不校验 group_id 归属，
        # 可把对局挂到别家群，事件经 _mirror_to_group 写进他人群并被其 LLM prompt 读到。
        from app.models.chat import ChatGroup
        from app.application.tenant_service import tenant_scope_ids
        async with async_session_factory() as _gdb:
            _owned_group = (await _gdb.execute(
                select(ChatGroup.id).where(
                    ChatGroup.id == group_id,
                    ChatGroup.user_id.in_(await tenant_scope_ids(_gdb, user_id)),
                )
            )).scalar_one_or_none()
        if _owned_group is None:
            raise HTTPException(404, SystemDetail("group_not_found"))

    # 拉取 AI 角色信息（人名/人设/关系）
    all_char_ids = list(dict.fromkeys(player_ids + spectator_ids))
    char_map = await _load_char_map(all_char_ids, user_id)

    async with async_session_factory() as db:
        try:
            session, engine = await _create_session_in_db(
                db, user_id=user_id, game_type=game_type,
                player_ids=player_ids, spectator_ids=spectator_ids,
                user_as_player=user_as_player, group_id=group_id,
                trigger=data.get("trigger", "user_initiated"),
                _char_map=char_map, ui_language=lang,
            )
        except ValueError as e:
            raise HTTPException(400, e.args[0] if e.args and isinstance(e.args[0], SystemDetail) else str(e))

        # 若第一个行动者是 AI，启动续跑
        ts = engine.current_turn_seat()
        if ts is not None and engine.is_ai(ts):
            _spawn_background(_resume_ai_turns(session.id))

        return {
            "ok": True,
            "session_id": session.id,
            "game_type": game_type,
            "player_mode": meta["player_mode"],
            "game": meta,
            "state": _build_state(engine, user_seat=input_seat(engine, user_id)),
        }


def input_seat(engine: GameEngine, user_id: int) -> int:
    """返回用户的座次；无则 -1。"""
    for p in engine.players:
        if p.player_type == "user" and p.user_id == user_id:
            return p.seat
    return -1


# ── 玩家动作 ──
@router.post("/sessions/{sid}/action")
async def player_action(sid: int, data: dict, user_id: int = Depends(get_current_user_id)):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None or session.user_id != user_id:
            raise HTTPException(404, SystemDetail("game_owned"))
        if session.status != "playing":
            raise HTTPException(400, SystemDetail("game_finished"))
        engine = engine_for(session.game_type)(session)
        await engine.load(db)

        seat = int(data.get("seat", -1))
        action = (data.get("action") or "").strip()
        payload = data.get("payload") or {}
        player = engine.player_at(seat)
        if player is None or player.player_type != "user" or player.user_id != user_id or player.is_spectator:
            raise HTTPException(403, SystemDetail("game_seat_access"))

        result = await engine.apply_action(seat, action, payload)
        if not result.ok:
            raise HTTPException(400, result.error or SystemDetail("gm_error_invalid"))

        broadcast = []
        if result.event:
            await engine.persist_event(db, result.event)
            await _mirror_to_group(db, engine, session, result.event)
            broadcast.append(result.event)
        # 故障注入专项（2026-09-19）：玩家路径的 engine.advance() 异常同样必须止血——
        # 旧代码是裸调用，引擎抛错时请求直接 500、对局停在 playing（前端无限等待）。
        # 对齐 AI 回合路径口径：log/obs → _guard_stop_visible 落用户可见结束事件并终局。
        try:
            adv_events = await engine.advance()
        except Exception as e:
            _logger.error("game guard: player advance raised session=%d seat=%d action=%s: %s",
                          sid, seat, action, e, exc_info=True)
            from app.memory.observability import obs_event
            obs_event(None, "game_guard_player_advance_error", {
                "session_id": sid, "seat": seat, "action": action, "error": str(e)[:200],
            })
            draws = getattr(engine, "has_draw_semantics", True)
            try:
                await _guard_stop_visible(
                    db, session, engine, sid,
                    reason=f"player_advance_error@{seat}",
                    reason_tag="player_advance_error",
                    payload={"seat": seat, "action": action, "error": str(e)[:200]},
                    content=("⚠️ 对局推进异常，已自动结束并按平局结算。"
                             if draws else "⚠️ 对局推进异常，已自动终止。"),
                )
            except Exception as ge:
                # 止血自身失败不吞：先留痕再原样冒泡（显式 500 好过假装成功）。
                _logger.error("game guard: player advance stop failed session=%d: %s",
                              sid, ge, exc_info=True)
                raise
            return {"ok": True, "finished": True, "aborted": True, "winner_side": None}
        for ev in adv_events:
            await engine.persist_event(db, ev)
            await _mirror_to_group(db, engine, session, ev)
            broadcast.append(ev)

        winner = await engine.check_winner()
        if winner:
            await _settle_game(db, session, engine, winner)
            await db.commit()
            for ev in broadcast:
                await _broadcast_game_event(sid, ev, session.phase)
            return {"ok": True, "finished": True, "winner_side": winner}

        await engine.persist_state(db)
        await db.commit()
        for ev in broadcast:
            await _broadcast_game_event(sid, ev, session.phase)
        # 触发 AI 续跑（幂等；先响应，再异步推 AI 回合）
        _spawn_background(_resume_ai_turns(sid))
        return {"ok": True, "finished": False}


# ── 投降（仅在场玩家；单人直接输 / 双人投降方输 / 多人 3+ 转观战）──
@router.post("/sessions/{sid}/surrender")
async def surrender_session(sid: int, data: dict, user_id: int = Depends(get_current_user_id)):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None or session.user_id != user_id:
            raise HTTPException(404, SystemDetail("game_owned"))
        if session.status != "playing":
            raise HTTPException(400, SystemDetail("game_finished"))
        engine = engine_for(session.game_type)(session)
        await engine.load(db)

        seat = int(data.get("seat", -1))
        player = engine.player_at(seat)
        # 与 player_action 同样的鉴权：必须是本人、且是在场玩家（观战者不能投降）
        if (player is None or player.player_type != "user"
                or player.user_id != user_id or player.is_spectator or not player.alive):
            raise HTTPException(403, SystemDetail("game_resign_access"))

        broadcast: list = []
        async with _lazy_lock(sid):  # 与 _resume_ai_turns 互斥，避免投降与 AI 续跑并发
            out = await _run_surrender(db, session, engine, seat, broadcast)
            if not out.get("ok"):
                raise HTTPException(400, out.get("error") or SystemDetail("game_resign_failed"))
            await db.commit()

        for ev in broadcast:
            await _broadcast_game_event(sid, ev, session.phase)

        if out.get("ended"):
            return {"ok": True, "finished": True, "winner_side": out.get("winner")}
        # 多人转观战后，若下一位是 AI，继续推进
        _spawn_background(_resume_ai_turns(sid))
        return {"ok": True, "finished": False}


# ── 游戏状态（GET 亦触发 AI 续跑）──
@router.get("/sessions/{sid}/state")
async def get_state(
    sid: int, seat: int = Query(-1), user_id: int = Depends(get_current_user_id)
):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None or session.user_id != user_id:
            raise HTTPException(404, SystemDetail("game_owned"))
        engine = engine_for(session.game_type)(session)
        await engine.load(db)
        my_seat = input_seat(engine, user_id)
        if seat >= 0:
            if seat != my_seat:
                raise HTTPException(403, SystemDetail("game_view_access"))
            view_seat = my_seat
        else:
            view_seat = -1  # 观战视角（只公开事件）
        if session.status == "playing":
            # P3-9：轮询频繁，只在「确有 AI 待行动 + 无续跑协程在跑」时才 spawn，
            # 等待玩家动作 / 无需推进的局直接返回，避免反复创建立即退出的空转协程。
            pending_seat = engine.current_turn_seat()
            if pending_seat is not None and engine.is_ai(pending_seat) and not _lazy_lock(sid).locked():
                _spawn_background(_resume_ai_turns(sid))
        return _build_state(engine, user_seat=view_seat)


# ── WebSocket 实时推送 ──
@router.websocket("/ws/{session_id}")
async def games_ws(websocket: WebSocket, session_id: int):
    """游戏实时事件推送（?token= 鉴权 + session.user_id 校验）。

    客户端连上后，_resume_ai_turns / 玩家动作 / 结算等事件以
    {"type":"game_event","event":...,"phase":...} 推送给在线连接。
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
    async with async_session_factory() as db:
        session = await db.get(GameSession, session_id)
    if session is None or session.user_id != ws_user_id:
        await websocket.close(code=4403)
        return

    await websocket.accept()
    _game_ws_clients.setdefault(session_id, set()).add(websocket)
    try:
        # 保活：客户端可发心跳；忽略内容，只保证连接存活以检测断开
        while True:
            await websocket.receive_text()
    except WebSocketDisconnect:
        pass
    except Exception:
        pass
    finally:
        _game_ws_clients.get(session_id, set()).discard(websocket)


# ── 中途加入观战 ──
@router.post("/sessions/{sid}/join")
async def join_session(sid: int, data: dict, user_id: int = Depends(get_current_user_id)):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None or session.user_id != user_id:
            raise HTTPException(404, SystemDetail("game_owned"))
        if session.status != "playing":
            raise HTTPException(400, SystemDetail("game_finished"))
        char_id = data.get("character_id")
        if char_id:
            from app.models.character import AICharacter
            c = await db.get(AICharacter, int(char_id))
            if c is None or c.user_id != user_id:
                raise HTTPException(400, SystemDetail("character_owned"))
            exists = (await db.execute(
                select(GamePlayer).where(GamePlayer.session_id == sid, GamePlayer.character_id == int(char_id))
            )).scalar_one_or_none()
            if exists is None:
                max_seat = (await db.execute(
                    select(GamePlayer.seat).where(GamePlayer.session_id == sid).order_by(GamePlayer.seat.desc()).limit(1)
                )).scalar_one_or_none()
                db.add(GamePlayer(
                    session_id=sid, player_type="ai", character_id=int(char_id),
                    seat=(max_seat + 1) if max_seat is not None else 0, is_spectator=True,
                    alive=True, score=0, private_json="{}",
                ))
                await db.commit()
        engine = engine_for(session.game_type)(session)
        await engine.load(db)
        return _build_state(engine, user_seat=input_seat(engine, user_id))


# ── 解散（仅创建者，不写胜负/记忆）──
@router.post("/sessions/{sid}/abort")
async def abort_session(sid: int, user_id: int = Depends(get_current_user_id)):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None:
            raise HTTPException(404, SystemDetail("game_missing"))
        if session.user_id != user_id:
            raise HTTPException(403, SystemDetail("game_creator"))
        was_playing = session.status == "playing"
        session.status = "aborted"
        session.finished_at = now_naive_utc()
        # #62 Phase 3：用户主动解散也走同一统计口径（aborted 单列，不计胜场）。
        if was_playing:
            try:
                from app.games.achievements import record_game_result
                engine = engine_for(session.game_type)(session)
                await engine.load(db)
                await record_game_result(db, session, engine, aborted=True)
            except Exception as e:  # 统计失败静默，绝不阻塞解散
                _logger.warning("abort stats record failed sid=%s: %s", sid, e)
        await db.commit()
        _ai_turn_locks.pop(sid, None)  # v3.3.5 审查修复：解散后清理进程内锁
        _game_ws_clients.pop(sid, None)  # #65 审查修复：解散后清理 WS 集合，防内存缓慢增长
        drop_guard(sid)  # 🛡️ 2026-09-04：解散后清理护栏进程内状态
        return {"ok": True, "status": "aborted"}


# ── 游乐手札 ──
@router.get("/sessions/{sid}/archive")
async def get_archive(sid: int, user_id: int = Depends(get_current_user_id)):
    async with async_session_factory() as db:
        session = await db.get(GameSession, sid)
        if session is None or session.user_id != user_id:
            raise HTTPException(404, SystemDetail("game_owned"))
        if session.status != "finished":
            raise HTTPException(400, SystemDetail("game_unfinished"))
        try:
            return {"archive": json.loads(session.archive_json or "{}")}
        except Exception:
            return {"archive": {}}


@router.get("/history")
async def history(
    limit: int = Query(20), game_type: str | None = Query(None),
    user_id: int = Depends(get_current_user_id),
):
    async with async_session_factory() as db:
        q = select(GameSession).where(GameSession.user_id == user_id)
        if game_type:
            q = q.where(GameSession.game_type == game_type)
        q = q.order_by(GameSession.id.desc()).limit(max(1, min(limit, 100)))
        rows = (await db.execute(q)).scalars().all()
        items = []
        for r in rows:
            ar = {}
            if r.archive_json:
                try:
                    ar = json.loads(r.archive_json)
                except Exception:
                    ar = {}
            items.append({
                "session_id": r.id,
                "game_type": r.game_type,
                "status": r.status,
                "winner_side": r.winner_side,
                "rounds": r.round,
                "created_at": r.created_at.isoformat() if r.created_at else None,
                "archive": ar,
            })
        return {"items": items}


# ── 内容源（#62 Phase 3：自定义词库/题库；用户自定义 > 插件内容包 > 内置常量）──
@router.get("/content")
async def get_content(game_type: str = Query(...), user_id: int = Depends(get_current_user_id)):
    """列出某游戏当前生效的内容（按 key，标注 source=user/plugin/builtin）。"""
    game_type = (game_type or "").strip()
    try:
        engine_for(game_type)
    except ValueError:
        raise HTTPException(400, SystemDetail("game_unknown", game_type=game_type))
    from app.games import content_store
    async with async_session_factory() as db:
        items = await content_store.list_effective(db, user_id=user_id, game_type=game_type)
    return {"game_type": game_type, "items": items}


@router.put("/content")
async def put_content(data: dict, user_id: int = Depends(get_current_user_id)):
    """写入/覆盖某游戏某 key 的用户自定义内容（整段替换该 key 的生效内容）。"""
    game_type = (data.get("game_type") or "").strip()
    key = (data.get("key") or "").strip()
    values = data.get("values")
    try:
        engine_for(game_type)
    except ValueError:
        raise HTTPException(400, SystemDetail("game_unknown", game_type=game_type))
    from app.games import content_store
    err = content_store.validate_write(game_type, key, values)
    if err:
        raise HTTPException(400, err)
    async with async_session_factory() as db:
        await content_store.upsert_user_override(
            db, user_id=user_id, game_type=game_type, key=key, values=values
        )
        await db.commit()
    return {"ok": True, "game_type": game_type, "key": key, "count": len(values)}


@router.delete("/content/{game_type}/{key}")
async def delete_content(game_type: str, key: str, user_id: int = Depends(get_current_user_id)):
    """删除用户自定义内容（回落插件内容包 / 内置常量）。"""
    game_type = (game_type or "").strip()
    key = (key or "").strip()
    from app.games import content_store
    if not content_store.game_type_re.match(game_type) or not content_store.content_key_re.match(key):
        raise HTTPException(400, SystemDetail("game_key"))
    async with async_session_factory() as db:
        removed = await content_store.delete_user_override(
            db, user_id=user_id, game_type=game_type, key=key
        )
        await db.commit()
    return {"ok": True, "removed": removed}


# ── 成就与统计（#62 Phase 3，纯数据只读查询）──
@router.get("/stats")
async def game_stats(
    character_id: int | None = Query(None), game_type: str | None = Query(None),
    user_id: int = Depends(get_current_user_id),
):
    """查询某用户（或某角色）的游戏统计累计。"""
    from app.games import achievements
    async with async_session_factory() as db:
        if character_id is not None:
            await _check_char_owned(db, character_id, user_id)
        items = await achievements.list_stats(
            db, user_id=user_id, character_id=character_id, game_type=game_type
        )
    return {"items": items}


@router.get("/achievements")
async def game_achievements(
    character_id: int | None = Query(None), user_id: int = Depends(get_current_user_id)
):
    """查询某用户（或某角色）的成就（含未达成进度与解锁时间）。"""
    from app.games import achievements
    async with async_session_factory() as db:
        if character_id is not None:
            await _check_char_owned(db, character_id, user_id)
        items = await achievements.list_achievements(db, user_id=user_id, character_id=character_id)
    return {"items": items}
