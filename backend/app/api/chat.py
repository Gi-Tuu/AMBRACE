"""聊天 API（HTTP + WebSocket + SSE 流式）"""
from datetime import date, datetime, time, timedelta, timezone
from fastapi import APIRouter, Depends, HTTPException, Query, WebSocket, WebSocketDisconnect, UploadFile, File, Form, Header
from fastapi.responses import StreamingResponse
from sqlalchemy import select, func
from sqlalchemy.ext.asyncio import AsyncSession

import asyncio
import json as _json
import os
import random
from app.db.database import get_db, async_session_factory
from app.models.chat import ChatSession
from app.models.chat import ChatMessage
# 3.10 事件流水（P1）：api 层散点用户消息埋点（image/file/voice/emoji/batch/delete）
from app.events.store import append_domain_event
from app.events.types import EventType as _ET
from app.schemas.chat import SendMessageRequest, ChatMessageResponse, ChatHistoryResponse, StreamMessageRequest
from app.application.chat_service import (
    send_and_receive, send_and_receive_chunked, send_and_receive_stream, continue_chat,
)
from app.application.chat_store import (
    create_session, get_owned_session, get_unread_counts as service_unread_counts,
    mark_session_read as service_mark_read,
)
from app.auth.deps import get_current_user_id
from app.agent.llm_options import EmptyCompletionError
from app.utils.errors import friendly_llm_error
# T6-M2 渠道归因：App 主链路（WS/SSE/HTTP 及各散点消息端点）在入口显式标 app。
# 每个 HTTP 请求 / 每条 WS 连接都是独立 asyncio Task（contextvars 按 Task 复制快照），
# 入口 set 只在本次请求内有效、不跨请求泄漏，故无需在响应返回处 reset；
# 真正需要成对清理的是服务层的复用型常驻 task（见 chat_service.send_and_receive）。
# 取值只在这里定，落库统一由 llm_client._record_usage_async 读取。
from app.utils.llm_channel import CHANNEL_APP, set_channel
from app.ws.connection_manager import connected_clients


def _turn_error(exc: Exception, lang: str) -> str:
    return exc.localized(lang) if isinstance(exc, EmptyCompletionError) else str(exc)


def _unregister_ws(session_id: int, websocket: WebSocket) -> None:
    """B-WS：身份守卫注销——只有字典里仍是自己时才移除，绝不允许旧连接误删新连接。"""
    if connected_clients.get(session_id) is websocket:
        connected_clients.pop(session_id, None)

router = APIRouter(prefix="/api/v1/chat", tags=["Chat"])

# ── 图片上传（统一走 services/upload_service，见 app/services/upload_service.py）──
from app.application.upload_service import save_image, save_file, save_voice, UPLOAD_DIR  # noqa: F401


async def save_upload_image(session_id: int, file: UploadFile, lang: str = "zh") -> str:
    """保存上传图片到 uploads/{session_id}/，返回 /uploads/ 相对路径"""
    return await save_image(file, str(session_id), lang)


async def _persist_batch_messages(
    db, session_id: int, messages_list: list[str],
    *, ws_user_id: int, character_id: int,
) -> list[dict]:
    """batch_messages 连发组逐条落库＋签来源（M9 补接，同事务、失败回滚）。"""
    from app.models.chat import ChatMessage as ChatMsg
    from app.memory import source_binding
    _sign_on = await source_binding.enabled_for(ws_user_id)
    batch_infos = []
    for msg_text in messages_list:
        um = ChatMsg(session_id=session_id, sender_type="user", content=msg_text)
        db.add(um)
        await db.flush()
        if _sign_on:
            await source_binding.sign_chat_message(
                db, um, user_id=ws_user_id, character_id=character_id)
        batch_infos.append({
            "id": um.id, "session_id": session_id, "sender_type": "user",
            "content": um.content, "created_at": um.created_at.isoformat(),
            "_source_event_uid": getattr(um, "source_event_uid", None),
        })
    return batch_infos


@router.websocket("/ws/{session_id}")
async def websocket_chat(websocket: WebSocket, session_id: int):
    """WebSocket 实时聊天（?token= 鉴权 + 会话归属校验）"""
    set_channel(CHANNEL_APP)  # T6-M2：App 主链路（WS，含 continue_chat 续写）
    from jose import jwt, JWTError
    from app.auth.config import auth_settings as _as
    from app.db.database import async_session_factory as _dbf

    token = websocket.query_params.get("token", "")
    try:
        payload = jwt.decode(token, _as.secret_key, algorithms=[_as.algorithm])
        ws_user_id = payload.get("user_id")
    except JWTError:
        ws_user_id = None
    if ws_user_id is None:
        await websocket.close(code=4401)
        return
    async with _dbf() as db:
        session = await get_owned_session(db, session_id, ws_user_id)
    if session is None:
        await websocket.close(code=4403)
        return

    await websocket.accept()
    # B-WS 修复（2026-09-01 审查）：同会话重连时主动关掉被替换的旧半开连接；
    # 配合 _unregister_ws 的身份守卫，避免晚死的旧连接把新活连接 pop 掉，
    # 导致服务端推送静默失效（弱网下"推送时有时无"的典型来源）。
    old_ws = connected_clients.get(session_id)
    if old_ws is not None and old_ws is not websocket:
        try:
            await old_ws.close(code=4000)
        except Exception:
            pass
    connected_clients[session_id] = websocket
    # P0-5 修复（2026-08-16）：客户端传的 character_id 必须与会话角色一致，防跨用户越权
    _sid_char = session.character_id
    lang = "zh"
    try:
        while True:
            try:
                data = await websocket.receive_json()
                msg_type = data.get("type", "chat_message")
                lang = str(data.get("lang", "zh"))

                if msg_type == "chat_message":
                    character_id = data.get("character_id")
                    if character_id is None or character_id != _sid_char:
                        await websocket.send_json({"type": "error", "message": "character mismatch"})
                        continue
                    content = str(data.get("content", ""))
                    if len(content) > 4000:
                        content = content[:4000]
                    # 完整引用消息 v2.0.0：WS 通道接收可选 quote（{message_id, sender, content}）
                    quote = data.get("quote")
                    if not isinstance(quote, dict):
                        quote = None

                    # 发送"正在输入"指示
                    await websocket.send_json({
                        "type": "typing",
                        "is_typing": True,
                    })

                    # Agent 处理 + 拆分回复
                    result = await send_and_receive_chunked(
                        session_id=session_id,
                        user_id=ws_user_id,
                        character_id=character_id,
                        content=content,
                        lang=lang,
                        quote=quote,
                    )

                    # 停止"正在输入"
                    await websocket.send_json({
                        "type": "typing",
                        "is_typing": False,
                    })

                    # 推送用户消息正式落库（前端替换本地临时 id，保证删除可用；2026-08-15）
                    _um = result.get("user_message")
                    if _um:
                        await websocket.send_json({"type": "user_message", "data": _um})

                    # 冷战拦截（v3）：角色生气冷战期不回复，向前端发提示事件
                    if result.get("cold_war"):
                        await websocket.send_json({
                            "type": "cold_war",
                            "message": "TA 还在生闷气，暂时没理你……说点软话哄哄 TA 吧",
                        })
                        continue

                    # 逐块发送 AI 回复（模拟人类打字间隔）
                    chunks = result["chunks"]
                    for i, chunk_data in enumerate(chunks):
                        is_last = (i == len(chunks) - 1)
                        await websocket.send_json({
                            "type": "ai_response",
                            "data": chunk_data,
                            "memories_updated": result["memories_updated"] and is_last,
                            "is_chunk": not is_last,
                        })
                        if not is_last and len(chunks) > 1:
                            await asyncio.sleep(random.uniform(0.5, 1.5))

                elif msg_type == "continue_chat":
                    character_id = data.get("character_id")
                    if character_id is None or character_id != _sid_char:
                        await websocket.send_json({"type": "error", "message": "character mismatch"})
                        continue
                    last_message_id = data.get("last_message_id", 0)
                    await websocket.send_json({"type": "typing", "is_typing": True})
                    cont_result = await continue_chat(
                        session_id=session_id, user_id=ws_user_id,
                        character_id=character_id, last_message_id=last_message_id,
                        lang=lang,
                    )
                    await websocket.send_json({"type": "typing", "is_typing": False})
                    if cont_result.get("cold_war"):
                        await websocket.send_json({
                            "type": "cold_war",
                            "message": "TA 还在生闷气，暂时没理你……说点软话哄哄 TA 吧",
                        })
                        continue
                    await websocket.send_json({
                        "type": "ai_response", "data": cont_result,
                        "memories_updated": False, "is_continue": True,
                    })

                elif msg_type == "batch_messages":
                    character_id = data.get("character_id")
                    if character_id is None or character_id != _sid_char:
                        await websocket.send_json({"type": "error", "message": "character mismatch"})
                        continue
                    messages_list = (data.get("messages") or [])[:50]
                    messages_list = [str(m)[:4000] for m in messages_list]

                    await websocket.send_json({"type": "typing", "is_typing": True})

                    async with async_session_factory() as db:
                        # M9 补接（签名在 helper 内）；热点棘轮 2026-11-08：抽 helper 缩本体
                        batch_infos = await _persist_batch_messages(
                            db, session_id, messages_list,
                            ws_user_id=ws_user_id, character_id=character_id)
                        await db.commit()
                    # 3.10 事件流水（P1）：批量用户消息逐条补 user 事件（route=batch；幂等键绑各自真实 id）
                    for _bi in batch_infos:
                        await append_domain_event(
                            _ET.CHAT_MESSAGE_SENT.value, "chat_session", session_id,
                            entity_type="chat_message", entity_id=_bi.get("id"),
                            actor_type="user", actor_id=ws_user_id,
                            payload={"sender_type": "user", "route": "batch",
                                     "content": _bi.get("content")},
                            idempotency_key=f"chat.message_sent:chat_message:{_bi.get('id')}",
                            origin="user_message",
                        )
                    # 批量用户消息正式 id 回传（前端替换本地临时 id，保证删除可用；2026-08-15）
                    for _bi in batch_infos:
                        await websocket.send_json({"type": "user_message", "data": _bi})

                    combined = "\n".join(messages_list)
                    result = await send_and_receive_chunked(
                        session_id=session_id, user_id=ws_user_id,
                        character_id=character_id, content=combined,
                        save_user_message=False, lang=lang,
                        route="batch",  # F-12（v3.4.6 审查）：批量入口 route 口径如实标注
                    )

                    await websocket.send_json({"type": "typing", "is_typing": False})
                    if result.get("cold_war"):
                        await websocket.send_json({
                            "type": "cold_war",
                            "message": "TA 还在生闷气，暂时没理你……说点软话哄哄 TA 吧",
                        })
                        continue
                    chunks = result["chunks"]
                    for i, chunk_data in enumerate(chunks):
                        is_last = (i == len(chunks) - 1)
                        await websocket.send_json({
                            "type": "ai_response", "data": chunk_data,
                            "memories_updated": result["memories_updated"] and is_last,
                            "is_chunk": not is_last,
                        })
                        if not is_last and len(chunks) > 1:
                            await asyncio.sleep(random.uniform(0.5, 1.5))

            except WebSocketDisconnect:
                _unregister_ws(session_id, websocket)
                break
            except Exception as e:
                _logger.warning("chat ws turn failed session=%s: %s", session_id, e, exc_info=True)
                # 无论哪一轮失败，都先把「正在输入」复位，避免前端转圈卡死
                try:
                    await websocket.send_json({"type": "typing", "is_typing": False})
                    await websocket.send_json({"type": "error", "detail": _turn_error(e, lang)})
                except Exception:
                    _unregister_ws(session_id, websocket)
                    break
                continue
    except WebSocketDisconnect:
        _unregister_ws(session_id, websocket)
    except Exception as e:
        _unregister_ws(session_id, websocket)
        try:
            await websocket.send_json({"type": "error", "detail": str(e)})
        except Exception:
            pass


# ── HTTP 端点 ──

@router.post("/sessions", status_code=201)
async def create_chat_session(
    character_id: int,
    force_new: bool = Query(False),
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """创建新聊天会话（归属当前登录用户）。

    ``force_new=false``（默认）保持既有「复用最新活跃会话」语义；
    ``force_new=true`` 跳过复用、真正新建（显式新建入口用），旧会话保持不变。
    """
    from app.models.character import AICharacter as _AC
    cresult = await db.execute(select(_AC).where(_AC.id == character_id, _AC.user_id == user_id))
    if cresult.scalar_one_or_none() is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    result = await create_session(user_id=user_id, character_id=character_id, force_new=force_new)
    return result


@router.get("/sessions")
async def list_sessions(
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    """获取当前用户的聊天会话列表"""
    result = await db.execute(
        select(ChatSession).where(
            ChatSession.user_id == user_id,
            ChatSession.is_active == True,
        )
    )
    sessions = result.scalars().all()
    return {"sessions": sessions, "total": len(sessions)}


import traceback
from app.i18n import tr_lang
from app.utils.logger import get_logger

_logger = get_logger("api.chat")


@router.post("/send")
async def send_message(
    data: SendMessageRequest,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
    natural_delay: bool = True,
    x_api_client: str | None = Header(default=None),
):
    """发送消息（HTTP 模式，返回 AI 回复）

    P3-5：外部 API/脚本调用会多等最多 8s 自然延迟。`?natural_delay=false` 或携带
    `X-API-Client` 头时跳过；App 主链路（WS/SSE）仍保持延迟。
    """
    # T6-M2：App 主链路（HTTP /send）。外部脚本/开放 API 也记 app——渠道词表本批只定
    # app/wechat_ilink/server 三值，"api" 细分待插件与开放 API 侧显式传参那批（勘察 §2 末）。
    set_channel(CHANNEL_APP)
    # 获取 session 信息（归属校验）
    session = await get_owned_session(db, data.session_id, user_id)
    if not session:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))

    # P3-5：支持跳过自然延迟（外部 API/脚本）；App 主链路保持默认延迟
    reply_delay = natural_delay and (x_api_client is None)

    try:
        result_data = await send_and_receive(
            session_id=data.session_id,
            user_id=session.user_id,
            character_id=session.character_id,
            content=data.content,
            lang=lang,
            quote=data.quote,
            reply_delay=reply_delay,
        )
        return result_data
    except Exception as e:
        if isinstance(e, EmptyCompletionError):
            raise HTTPException(status_code=502, detail=e.localized(lang)) from e
        _logger.error("send_message failed: %s\n%s", e, traceback.format_exc())
        # P1-4：未配置/无效 LLM API Key 返回 400 + 明确提示，而非笼统 500
        # 2026-08-24（新机部署报告 P1-1）：DeepSeek 返回 "api key: xxx is invalid"（小写），
        # 原大小写敏感匹配漏掉 → 改为 lower() 不敏感 + 兜底 authentication 关键字。
        msg = str(e)
        if "api key" in msg.lower() or "未配置" in msg or "authentication" in msg.lower() or "invalid" in msg.lower():
            raise HTTPException(status_code=400, detail=f"LLM API Key 无效或未配置：{msg}")
        raise HTTPException(status_code=500, detail="internal error")


@router.post("/sessions/{session_id}/messages/stream")
async def stream_message(
    session_id: int,
    data: StreamMessageRequest,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """发送消息（SSE 真流式，text/event-stream）。

    事件流（每行 `data: {...}`，空行分隔）：
    - `{type:user_message, data}`：用户消息落库回传；
    - `{type:delta, text}`：增量展示文本（打字机）；
    - `{type:block, id, session_id, sender_type, content, created_at, extra_meta}`：完整语义块（已落库）；
    - `{type:done, message, blocks, memories_updated}`：生成完成；
    - `{type:error, detail}`：流式异常（随后回退非流式 chunked 并继续推 block/done）；
    - `{type:cold_war, message}`：冷战拦截。
    """
    # T6-M2：App 主链路（SSE）。必须在下面 create_task(_run) 之前设——Task 创建时复制上下文
    # 快照，真流式生成跑在那个子 Task 里，晚设就赶不上（回退 chunked 也在同一子 Task 内）。
    set_channel(CHANNEL_APP)
    session = await get_owned_session(db, session_id, user_id)
    if session is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    character_id = session.character_id

    queue: asyncio.Queue = asyncio.Queue()

    async def sink(event: str, payload: dict) -> None:
        await queue.put((event, payload))

    async def _run() -> None:
        try:
            await send_and_receive_stream(
                session_id, session.user_id, character_id, data.content,
                lang=lang, quote=data.quote, sink=sink,
                tts=data.tts, save_user_message=data.save_user_message,
            )
        except Exception as e:
            _logger.warning("SSE stream failed: %s", e)
            try:
                await sink("error", {"detail": e.localized(lang) if isinstance(e, EmptyCompletionError) else friendly_llm_error(e)})
            except Exception:
                pass
        finally:
            await queue.put(("__eof__", None))

    task = asyncio.create_task(_run())

    async def _sse_gen():
        # B7 修复（2026-09-01 审查）：15s 心跳。长上下文构建期（首 delta 前数十秒无字节）
        # 移动 NAT/反向代理可能掐连接；只发 SSE 注释行 ": ping"（客户端 parseSseDataLine
        # 对非 "data: " 行返回 null，已核实），同时天然给客户端 B2 空闲看门狗喂狗。
        try:
            while True:
                try:
                    event, payload = await asyncio.wait_for(queue.get(), timeout=15)
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
                    continue
                if event == "__eof__":
                    break
                line = _json.dumps({"type": event, **payload}, ensure_ascii=False)
                yield f"data: {line}\n\n"
        finally:
            if not task.done():
                task.cancel()

    return StreamingResponse(
        _sse_gen(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
            "Connection": "keep-alive",
        },
    )


@router.get("/sessions/{session_id}/messages", response_model=ChatHistoryResponse)
async def get_chat_history(
    session_id: int,
    skip: int = Query(0, ge=0),
    limit: int = Query(50, ge=1, le=200),
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """获取聊天历史"""
    if await get_owned_session(db, session_id, user_id) is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    result = await db.execute(
        # 历史响应不使用来源事件标识、已读状态等内部字段，避免把整行实体装入 ORM。
        select(
            ChatMessage.id,
            ChatMessage.session_id,
            ChatMessage.sender_type,
            ChatMessage.content,
            ChatMessage.image_url,
            ChatMessage.extra_meta,
            ChatMessage.created_at,
        )
        .where(ChatMessage.session_id == session_id)
        .order_by(ChatMessage.created_at.desc(), ChatMessage.id.desc())
        .offset(skip)
        .limit(limit)
    )
    messages = list(reversed(result.mappings().all()))

    total_result = await db.execute(
        select(func.count()).where(ChatMessage.session_id == session_id)
    )
    total = total_result.scalar()

    return ChatHistoryResponse(
        session_id=session_id,
        messages=[ChatMessageResponse(**m) for m in messages],
        total=total,
    )


@router.post("/sessions/{session_id}/image")
async def upload_chat_image(
    session_id: int,
    file: UploadFile = File(...),
    caption: str = Form(""),
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """上传图片消息：保存图片 → 本地图片理解（OCR）→ 生成 AI 回复。
    硬约束：图片文件/二进制绝不传入 deepseek；理解结果以文本形式进上下文。
    content 存用户配文（用户可见），extra_meta 存图片描述（仅 AI 上下文使用）。"""
    set_channel(CHANNEL_APP)  # T6-M2：App 主链路（图片消息 → AI 回复）
    # 校验会话归属
    session = await get_owned_session(db, session_id, user_id)
    if session is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    character_id = session.character_id

    image_url = await save_upload_image(session_id, file, lang)

    # 本地图片理解（OCR）→ 文字描述
    from app.application.image_understanding_service import describe_image
    abs_path = str(UPLOAD_DIR / image_url.removeprefix("/uploads/"))
    desc = ""
    try:
        desc = await describe_image(abs_path, user_id=user_id)
    except Exception as e:
        _logger.warning("Image describe failed: %s", e)

    import json as _json
    caption = (caption or "").strip()[:500]
    image_desc = (desc or "").strip()[:500]
    # AI 上下文文本（图片内容 + 用户配文，仅注入 LLM，不写入用户可见消息）
    llm_parts = []
    if image_desc:
        llm_parts.append(f"用户发来一张图片，图片内容：{image_desc}")
    if caption:
        llm_parts.append(f"用户补充说明：{caption}")
    llm_content = "\n".join(llm_parts) or "[图片]"

    # 保存图片消息：content=配文（用户可见），extra_meta=图片描述（AI 用，兼容未来 VLM）
    async with async_session_factory() as db:
        img_msg = ChatMessage(
            session_id=session_id, sender_type="user",
            content=caption, image_url=image_url,
            extra_meta=_json.dumps({
                "image_desc": {"kind": "auto", "text": image_desc},
            }, ensure_ascii=False),
        )
        db.add(img_msg)
        await db.flush()
        await db.commit()
        await db.refresh(img_msg)
    # 3.10 事件流水（P1）：图片用户消息（route=image；散点绕过 _persist_user_message，须补发）
    await append_domain_event(
        _ET.CHAT_MESSAGE_SENT.value, "chat_session", session_id,
        entity_type="chat_message", entity_id=img_msg.id,
        actor_type="user", actor_id=user_id,
        payload={"sender_type": "user", "route": "image",
                 "image_url": getattr(img_msg, "image_url", None),
                 "has_caption": bool(caption)},
        idempotency_key=f"chat.message_sent:chat_message:{img_msg.id}",
        origin="user_message",
    )

    # 触发 agent 生成回复（user_message = 图片描述 + 配文文本，图片本体不进 LLM）
    result = await send_and_receive_chunked(
        session_id=session_id,
        user_id=user_id,
        character_id=character_id,
        content=llm_content,
        save_user_message=False, lang=lang,
        extra_capabilities=["识图"],
        route="image",  # F-12（v3.4.6 审查）：图片入口 route 口径如实标注
    )

    return {
        "image_message": {
            "id": img_msg.id, "session_id": session_id,
            "sender_type": "user", "content": img_msg.content,
            "image_url": img_msg.image_url,
            "created_at": img_msg.created_at.isoformat(),
        },
        "chunks": result["chunks"],
    }


@router.get("/sessions/{session_id}/archive")
async def get_chat_archive(
    session_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
    include_messages: bool = Query(default=True),
):
    """获取会话归档日期；默认保留旧版完整消息响应。"""
    if await get_owned_session(db, session_id, user_id) is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    query = (
        select(
            ChatMessage.id,
            ChatMessage.sender_type,
            ChatMessage.content,
            ChatMessage.image_url,
            ChatMessage.created_at,
        )
        if include_messages
        else select(ChatMessage.created_at)
    )
    result = await db.execute(
        query
        .where(ChatMessage.session_id == session_id)
        .order_by(ChatMessage.created_at.asc())
    )

    from collections import defaultdict
    # 归档摘要只读取时间戳，避免把展开前不会显示的消息正文和 ORM 对象载入内存。
    days = defaultdict(list if include_messages else int)
    rows = result.mappings().all() if include_messages else result.scalars().all()
    for row in rows:
        created_at = row["created_at"] if include_messages else row
        beijing_time = created_at.replace(tzinfo=timezone.utc).astimezone(
            timezone(timedelta(hours=8))
        )
        day_key = beijing_time.strftime("%Y-%m-%d")
        if include_messages:
            days[day_key].append({
                "id": row["id"],
                "sender_type": row["sender_type"],
                "content": row["content"],
                "image_url": row["image_url"],
                "created_at": row["created_at"].isoformat(),
            })
        else:
            days[day_key] += 1

    result_list = []
    for date_str in sorted(days.keys(), reverse=True):
        item = {
            "date": date_str,
            "count": len(days[date_str]) if include_messages else days[date_str],
        }
        if include_messages:
            item["messages"] = days[date_str]
        result_list.append(item)

    return {"session_id": session_id, "days": result_list, "total_days": len(result_list)}


@router.get("/sessions/{session_id}/archive/{archive_date}")
async def get_chat_archive_day(
    session_id: int,
    archive_date: str,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """按北京时间自然日读取单日消息，利用会话与时间复合索引定位。"""
    if await get_owned_session(db, session_id, user_id) is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    try:
        day = date.fromisoformat(archive_date)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail="invalid archive date") from exc
    if day.isoformat() != archive_date:
        raise HTTPException(status_code=422, detail="invalid archive date")

    beijing_tz = timezone(timedelta(hours=8))
    start_utc = datetime.combine(day, time.min, tzinfo=beijing_tz).astimezone(timezone.utc)
    end_utc = start_utc + timedelta(days=1)
    result = await db.execute(
        select(
            ChatMessage.id,
            ChatMessage.sender_type,
            ChatMessage.content,
            ChatMessage.image_url,
            ChatMessage.created_at,
        )
        .where(
            ChatMessage.session_id == session_id,
            ChatMessage.created_at >= start_utc.replace(tzinfo=None),
            ChatMessage.created_at < end_utc.replace(tzinfo=None),
        )
        .order_by(ChatMessage.created_at.asc(), ChatMessage.id.asc())
    )
    messages = [
        {
            "id": msg["id"],
            "sender_type": msg["sender_type"],
            "content": msg["content"],
            "image_url": msg["image_url"],
            "created_at": msg["created_at"].isoformat(),
        }
        for msg in result.mappings().all()
    ]
    return {"session_id": session_id, "date": archive_date, "messages": messages}


@router.get("/messages/{message_id}")
async def get_message(
    message_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """获取单条消息"""
    result = await db.execute(
        select(
            ChatMessage.id,
            ChatMessage.session_id,
            ChatMessage.sender_type,
            ChatMessage.content,
            ChatMessage.image_url,
            ChatMessage.created_at,
        ).where(ChatMessage.id == message_id)
    )
    msg = result.mappings().one_or_none()
    if msg is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "message_not_found"))
    if await get_owned_session(db, msg["session_id"], user_id) is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "message_not_found"))
    return {
        "id": msg["id"], "session_id": msg["session_id"],
        "sender_type": msg["sender_type"], "content": msg["content"],
        "image_url": msg["image_url"],
        "created_at": msg["created_at"].isoformat(),
    }


@router.delete("/messages/{message_id}")
async def delete_message(
    message_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """删除指定聊天消息（同步删除关联记忆）"""
    from app.models.chat import ChatMessage
    from app.models.memory import Memory, ProcessedExtraction
    from sqlalchemy import delete, select

    result = await db.execute(select(ChatMessage).where(ChatMessage.id == message_id))
    msg = result.scalar_one_or_none()
    if not msg:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "message_not_found"))
    if await get_owned_session(db, msg.session_id, user_id) is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "message_not_found"))

    # 删除前先取事件用字段（删除后对象失效；3.10 P1 删除清算）
    deleted_session_id = msg.session_id
    deleted_sender = msg.sender_type
    deleted_content = (msg.content or "")[:200]
    _n_mem = 0

    # 删除关联记忆（来自该消息触发的记忆）
    try:
        from app.application.tenant_service import tenant_scope_ids
        mem_result = await db.execute(
            select(Memory).where(
                Memory.source_id == message_id,
                # 账号独立 P1（09-19 审计修正）：source_id 在不同来源间不是同一 id 空间——
                # 游戏记忆用「对局 session.id」做 source_id，与消息 id 会撞号，旧写法
                # （只按 source_id 匹配）会跨账号硬删他人的游戏记忆。故①限本账号租户
                # ②排除 source="game" 的撞号行。
                Memory.user_id.in_(await tenant_scope_ids(db, user_id)),
                Memory.source != "game",
            )
        )
        for mem in mem_result.scalars().all():
            try:
                from app.db.vector_store import delete_memory_vector
                await delete_memory_vector(mem.id)
            except Exception:
                pass
            await db.delete(mem)
            _n_mem += 1
        _logger.info("Deleted %d memories linked to message %d", _n_mem, message_id)
    except Exception as e:
        _logger.warning("Failed to delete memories for msg %d: %s", message_id, e)

    from app.memory import source_binding as _source_binding
    if _source_binding.enabled() and getattr(msg, "source_event_uid", None):
        await _source_binding.revoke_chat_message(db, msg, user_id=user_id)
    await db.execute(delete(ProcessedExtraction).where(
        ProcessedExtraction.user_message_id == message_id))
    await db.delete(msg)
    await db.commit()
    # 3.10 事件流水（P1）：消息删除清算（幂等键绑被删 id，重复删除不产生第二条；
    # payload 保留被删实体关键字面量，实体从主表消失后流水仍可追溯「删了什么」）
    await append_domain_event(
        _ET.CHAT_MESSAGE_DELETED.value, "chat_session", deleted_session_id,
        entity_type="chat_message", entity_id=message_id,
        actor_type="user", actor_id=user_id,
        payload={"cascade_memory_count": _n_mem, "sender_type": deleted_sender,
                 "content": deleted_content},
        idempotency_key=f"chat.message_deleted:chat_message:{message_id}",
        origin="user_message",
    )
    return {"status": "ok", "message": "消息及关联记忆已删除"}


@router.get("/unread")
async def get_unread_counts(
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    """获取当前用户每个角色的未读消息数（聚合逻辑在 services/chat_service）"""
    return {"unread": await service_unread_counts(db, user_id)}


@router.post("/sessions/{session_id}/read")
async def mark_session_read(
    session_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """标记会话已读（联动同角色其他活跃会话，逻辑在 services/chat_service）"""
    if not await service_mark_read(db, session_id, user_id):
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    return {"status": "ok"}
# ── 文件上传（私聊文件：白名单 + 大小上限 + AI 摘要注入）──
@router.post("/sessions/{session_id}/file")
async def upload_chat_file(
    session_id: int,
    file: UploadFile = File(...),
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """上传文件消息：保存文件 → 文本类提取摘要（非文本仅元数据）→ 生成 AI 回复。
    文件二进制不进入 LLM；摘要/元数据以文本进上下文。content 存文件名（用户可见）。"""
    set_channel(CHANNEL_APP)  # T6-M2：App 主链路（文件消息 → AI 回复）
    session = await get_owned_session(db, session_id, user_id)
    if session is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    character_id = session.character_id
    fname = (file.filename or "文件").strip()[:120]
    file_url = await save_file(file, str(session_id), lang)

    # 文本类文件取前 N 字作摘要；二进制仅元数据
    import json as _json
    ext = os.path.splitext(fname)[1].lower()
    summary = ""
    try:
        if ext in (".txt", ".md", ".json", ".csv", ".log"):
            abs_path = str(UPLOAD_DIR / file_url.removeprefix("/uploads/"))
            with open(abs_path, "rb") as _f:
                raw = _f.read(8192)
            try:
                # 文档问答：保存全文（截断 6000 字符），注入上下文供上传后持续追问
                summary = raw.decode("utf-8", errors="ignore").strip()[:6000]
            except Exception:
                summary = ""
        fsize = os.path.getsize(str(UPLOAD_DIR / file_url.removeprefix("/uploads/")))
    except Exception:
        fsize = 0
    size_str = f"{fsize / 1024 / 1024:.1f}MB" if fsize >= 1024 * 1024 else f"{fsize / 1024:.0f}KB"

    llm_parts = [f"用户发来一个文件《{fname}》"]
    if summary:
        llm_parts.append(f"文件内容摘要：{summary}")
    else:
        llm_parts.append(f"（{ext.lstrip('.')} 文件，{size_str}）")
    llm_content = "\n".join(llm_parts)

    async with async_session_factory() as db:
        file_msg = ChatMessage(
            session_id=session_id, sender_type="user",
            content=fname, image_url=None,
            extra_meta=_json.dumps({
                "file": {
                    "name": fname, "url": file_url, "size": size_str,
                    "type": ext.lstrip(".") or "file", "summary": summary,
                },
            }, ensure_ascii=False),
        )
        db.add(file_msg)
        await db.commit()
        await db.refresh(file_msg)
    # 3.10 事件流水（P1）：文件用户消息（route=file；散点补发，payload 只放文件名/大小不存摘要全文）
    await append_domain_event(
        _ET.CHAT_MESSAGE_SENT.value, "chat_session", session_id,
        entity_type="chat_message", entity_id=file_msg.id,
        actor_type="user", actor_id=user_id,
        payload={"sender_type": "user", "route": "file",
                 "file_name": fname, "size": size_str,
                 "has_summary": bool(summary)},
        idempotency_key=f"chat.message_sent:chat_message:{file_msg.id}",
        origin="user_message",
    )

    result = await send_and_receive_chunked(
        session_id=session_id, user_id=user_id, character_id=character_id,
        content=llm_content, save_user_message=False, lang=lang,
        extra_capabilities=["文档问答"],
        route="file",  # F-12（v3.4.6 审查）：文件入口 route 口径如实标注
    )
    return {
        "file_message": {
            "id": file_msg.id, "session_id": session_id,
            "sender_type": "user", "content": file_msg.content,
            "file_url": file_url, "created_at": file_msg.created_at.isoformat(),
        },
        "chunks": result["chunks"],
    }


# ── 语音消息上传（本地 ASR 转写，转写文本进 AI 上下文与消息内容）──
@router.post("/sessions/{session_id}/voice")
async def upload_chat_voice(
    session_id: int,
    file: UploadFile = File(...),
    duration: float = Form(0),
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """上传语音消息：保存音频 → faster-whisper 本地转写 → 落库用户语音消息。
    音频不进 LLM；转写文本以消息内容与上下文注入。转写失败降级为"[语音消息]"。
    AI 逐句语音回复由前端随后走 SSE（streamMessage tts=True）生成，本端点不再生成（chunks 为空）。"""
    session = await get_owned_session(db, session_id, user_id)
    if session is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    voice_url = await save_voice(file, str(session_id), lang)

    # 本地 ASR 转写
    from app.application.speech_service import transcribe
    abs_path = str(UPLOAD_DIR / voice_url.removeprefix("/uploads/"))
    transcript = ""
    try:
        transcript = (await transcribe(abs_path, user_id=user_id) or "").strip()[:500]
    except Exception as e:
        _logger = __import__("app.utils.logger", fromlist=["get_logger"]).get_logger("api.chat")
        _logger.warning("Voice transcribe failed: %s", e)
        transcript = ""

    import json as _json
    dur = max(0, int(float(duration or 0)))
    content = transcript or "[语音消息]"
    llm_content = f"用户发来一条语音消息，用户说：{transcript}" if transcript else "用户发来一条语音消息（内容暂时无法转写）"

    async with async_session_factory() as db:
        voice_msg = ChatMessage(
            session_id=session_id, sender_type="user",
            content=content, image_url=None,
            extra_meta=_json.dumps({
                "voice": {"url": voice_url, "duration": dur, "transcript": transcript},
            }, ensure_ascii=False),
        )
        db.add(voice_msg)
        await db.commit()
        await db.refresh(voice_msg)
    # 3.10 事件流水（P1）：语音用户消息（route=voice；散点补发，只存时长与转写有无，不存音频）
    await append_domain_event(
        _ET.CHAT_MESSAGE_SENT.value, "chat_session", session_id,
        entity_type="chat_message", entity_id=voice_msg.id,
        actor_type="user", actor_id=user_id,
        payload={"sender_type": "user", "route": "voice",
                 "duration": dur, "transcribed": bool(transcript)},
        idempotency_key=f"chat.message_sent:chat_message:{voice_msg.id}",
        origin="user_message",
    )

    return {
        "voice_message": {
            "id": voice_msg.id, "session_id": session_id,
            "sender_type": "user", "content": voice_msg.content,
            "voice_url": voice_url, "duration": dur, "transcript": transcript,
            "extra_meta": _json.dumps({
                "voice": {"url": voice_url, "duration": dur, "transcript": transcript},
            }, ensure_ascii=False),
            "created_at": voice_msg.created_at.isoformat(),
        },
        # AI 逐句语音回复由前端随后走 SSE（streamMessage tts=True）生成；本端点只转写 + 落库语音消息
        "chunks": [],
        "transcript": transcript,
        "content": llm_content,
    }


# ── 表情消息（自定义表情：引用已上传图片，AI 经表情名描述理解，不做 OCR）──
@router.post("/sessions/{session_id}/emoji")
async def send_emoji_message(
    session_id: int,
    body: dict,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """发送表情消息（自定义/市场贴图）：image 消息 + extra_meta.image_desc（表情名+含义），AI 直接理解，零 OCR 成本"""
    set_channel(CHANNEL_APP)  # T6-M2：App 主链路（表情消息 → AI 回复）
    emoji_url = str(body.get("emoji_url") or "").strip()
    name = str(body.get("name") or "表情").strip()[:30]
    meaning = str(body.get("meaning") or "").strip()[:200]
    # 越权防护：仅允许引用本用户自己的自定义表情 / 市场已安装表情包贴图
    allowed_prefixes = (f"/uploads/emojis/user/{user_id}/", "/uploads/emojis/market/")
    if not any(emoji_url.startswith(p) for p in allowed_prefixes):
        raise HTTPException(status_code=403, detail=tr_lang(lang, "emoji_source_invalid"))
    session = await get_owned_session(db, session_id, user_id)
    if session is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "session_not_found"))
    character_id = session.character_id

    import json as _json
    desc = f"用户发送了一个表情：{name}"
    if meaning:
        desc += f"（{meaning}）"
    async with async_session_factory() as db:
        emoji_msg = ChatMessage(
            session_id=session_id, sender_type="user",
            content=name, image_url=emoji_url,
            extra_meta=_json.dumps({"image_desc": {"text": desc}}, ensure_ascii=False),
        )
        db.add(emoji_msg)
        await db.commit()
        await db.refresh(emoji_msg)
    # 3.10 事件流水（P1）：表情用户消息（route=emoji；散点补发）
    await append_domain_event(
        _ET.CHAT_MESSAGE_SENT.value, "chat_session", session_id,
        entity_type="chat_message", entity_id=emoji_msg.id,
        actor_type="user", actor_id=user_id,
        payload={"sender_type": "user", "route": "emoji",
                 "name": name, "image_url": emoji_url},
        idempotency_key=f"chat.message_sent:chat_message:{emoji_msg.id}",
        origin="user_message",
    )

    result = await send_and_receive_chunked(
        session_id=session_id, user_id=user_id, character_id=character_id,
        content=desc, save_user_message=False, lang=lang,
        route="emoji",  # F-12（v3.4.6 审查）：表情入口 route 口径如实标注
    )
    return {
        "emoji_message": {
            "id": emoji_msg.id, "session_id": session_id,
            "sender_type": "user", "content": emoji_msg.content,
            "image_url": emoji_msg.image_url, "created_at": emoji_msg.created_at.isoformat(),
        },
        "chunks": result["chunks"],
    }
