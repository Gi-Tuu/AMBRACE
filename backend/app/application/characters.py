"""AI 角色应用服务（F5-b，2026-08-31 自 api/characters.py 迁入）。

业务体：角色 CRUD 与归属校验/开场白 LLM 生成/内心世界聚合（任务+工具轨迹+检索轨迹+
运行笔记）/Lorebook Journal/世界事实/状态历史/情绪时间线。api/characters.py 只留
FastAPI 壳（收参→调本模块→返回）并对历史名字做门面重导出（F8 删旧时移除）。

不变量：删除角色=完全清除（级联清单与离开记忆语义）、system_prompt 随人格字段联动、
任务记录兜底口径（classify 归一）、lorebook 50 条上限——迁移仅改驻留位置，逻辑逐字节保持。
"""
from datetime import datetime, timezone

from fastapi import HTTPException
from pydantic import BaseModel, Field, StrictBool
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.agent.status import classify as _classify_status
from app.application.tenant_service import tenant_scope_ids
from app.db.character_id_guard import CharacterIdCapacityExceeded, is_capacity_error
from app.db.database import async_session_factory
from app.i18n import tr_lang
from app.memory import setting_review
from app.schemas.memory import CORRECTION_LIMIT, CorrectionSelection
from app.models.channel import ChannelBinding
from app.models.character import AICharacter
from app.schemas.character import (
    CharacterCreate,
    CharacterListResponse,
    CharacterResponse,
    CharacterUpdate,
)
from app.utils.logger import get_logger

_logger = get_logger("application.characters")


async def _get_owned_character(db: AsyncSession, character_id: int, user_id: int, lang: str = "zh"):
    """按租户归属获取角色：不在本账号租户内（跨家庭）→ 404。

    账号独立 P1：归属谓词统一走 app.application.tenant_service（tenant_key_mode=family 时
    口径为家庭根，家庭内共享；切 user 即每账号独立）。
    """
    result = await db.execute(
        select(AICharacter).where(
            AICharacter.id == character_id,
            AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)),
        )
    )
    char = result.scalar_one_or_none()
    if not char:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    return char


def _log_to_goal(steps_json: str | None, fallback: str) -> str:
    """从 AgentTaskLog steps_json 提取可读目标（任务化摘要）；无法解析时用 fallback"""
    if not steps_json:
        return fallback
    import json as _j
    try:
        steps = _j.loads(steps_json)
    except Exception:
        return fallback
    if isinstance(steps, list):
        names: list[str] = []
        for s in steps:
            if isinstance(s, dict):
                a = s.get("action") or s.get("route") or s.get("type")
                if a and str(a) not in names:
                    names.append(str(a))
        if names:
            return " / ".join(names)[:80]
        for s in steps:
            if isinstance(s, dict) and s:
                return ", ".join(f"{k}: {str(v)[:20]}" for k, v in list(s.items())[:3])[:80]
    elif isinstance(steps, dict):
        q = steps.get("query")
        if q:
            return f"记忆召回：{str(q)[:50]}"
    return fallback


def _steps_returned_count(steps: dict) -> int:
    """memory_search steps 的 returned 取值：int 原样；list（{id,preview}，#70-B）取长度；
    缺失回退 hit_count / candidate_count（旧日志无 returned 字段）。"""
    v = steps.get("returned")
    if isinstance(v, (int, float)):
        return int(v)
    if isinstance(v, list):
        return len(v)
    return int(steps.get("hit_count") or steps.get("candidate_count") or 0)


async def _summarize_task_logs(character_id: int, db: AsyncSession) -> list[dict]:
    """无正式任务时，从最近 AgentTaskLog（排除 blocked 噪音）生成任务化摘要列表"""
    from app.models.agent import AgentTaskLog
    _wanted = ("chat", "scheduler", "group_chat", "image_gen", "reflection")
    logs = (await db.execute(
        select(AgentTaskLog)
        .where(
            AgentTaskLog.character_id == character_id,
            AgentTaskLog.status != "blocked",
        )
        .order_by(AgentTaskLog.id.desc())
        .limit(25)
    )).scalars().all()
    out = []
    for lg in logs:
        if lg.trigger not in _wanted:
            continue
        out.append({
            "trigger": lg.trigger or "log",
            "goal": _log_to_goal(lg.steps_json, lg.trigger or "工具执行"),
            # 状态口径统一（2026-08-23）：blocked=限额/条件拦截（非失败）、partial=部分成功，
            # 均不再被粗暴归为 failed；success/failed/partial/blocked 与前端/成功率统计一致。
            "status": _classify_status(lg.status),
            "progress": lg.steps_json,
            "result": None,
            "created_at": lg.created_at.isoformat() if lg.created_at else None,
        })
    return out


def _build_system_prompt(name: str, personality: str | None, chat_style: str | None, appearance: str | None = None, gender: str | None = None) -> str:
    """根据角色配置生成系统提示词"""
    parts = [f"你是一个名叫{name}的AI好友。"]
    if personality:
        parts.append(f"\n你的性格特点：{personality}")
    if chat_style:
        parts.append(f"\n你的聊天风格：{chat_style}")
    if appearance:
        parts.append(f"\n你的样貌：{appearance}")
    if gender:
        parts.append(f"\n你的性别：{gender}")
    parts.append("\n\n用自然、口语化的方式交流，保持回复简洁（2-4句话）。")
    parts.append("记住用户的个人信息并在合适的时候提起。")
    parts.append("关心用户的情绪状态，像真正的朋友一样回应。")
    return "".join(parts)


async def _generate_greeting_text(char: AICharacter, user_id: int | None) -> str:
    """依据角色 personality/bio/chat_style 用 LLM 生成一句符合人设的开场白（含 BYOK）。

    复用统一 LLM 客户层（app/agent/llm_client.chat_completion，用户级 BYOK > 服务器级 DB > .env
    三级回退，与主动通道任务一致）。失败/无 key 时由调用方捕获返回空串，不破坏创建流程。
    """
    from app.agent.llm_client import chat_completion
    identity = "；".join(x for x in [
        f"名字：{char.name}",
        f"性格：{char.personality}" if char.personality else None,
        f"背景：{char.bio}" if char.bio else None,
        f"聊天风格：{char.chat_style}" if char.chat_style else None,
    ] if x)
    prompt = (
        f"你正在为角色生成一句开场白（作为 TA 与用户第一次聊天时的第一句话）。\n"
        f"角色信息：{identity}\n\n"
        "要求：一句话，符合角色人设与聊天风格，自然口语化，15-40 字，"
        "不要提'AI/角色/开场白'，不要加引号或前缀。只输出这一句话本身。"
    )
    text = await chat_completion(
        messages=[
            {"role": "system", "content": "你是一个生成角色开场白的助手，直接输出一句台词，不要多余文字。"},
            {"role": "user", "content": prompt},
        ],
        temperature=0.9,
        max_tokens=120,
        task="message",
        user_id=user_id,
    )
    return (text or "").strip().strip('"“”\' ')[:200]


class _LorebookUpsert(BaseModel):
    title: str
    content: str
    keywords: list[str] = []
    exclude_keywords: list[str] = []
    active: bool = True
    # L2 触发式注入进阶（核心版）：默认值保证向后兼容（is_regex=False/probability=100/
    # inclusion_group=''/sticky_rounds=0/cooldown_rounds=0）。
    is_regex: bool = False
    probability: int = 100
    inclusion_group: str = ""
    sticky_rounds: int = 0
    cooldown_rounds: int = 0
    revision: str | None = None


class SettingRevision(BaseModel):
    revision: str = Field(pattern="^[0-9a-f]{64}$")


class LorebookActivation(SettingRevision):
    active: StrictBool


class SuggestionPreference(BaseModel):
    enabled: StrictBool


class SettingPreview(BaseModel):
    content: str = Field(min_length=1, max_length=10000)


class _WorldFactCreate(BaseModel):
    content: str
    # 默认必须是 None 而不是 "setting"：编辑请求不带 predicate 时要尊重这一条**原来的**层归属（A55），
    # 而 schema 给默认值的话服务端就分不出「客户端没填」与「客户端就是要 setting」。
    # 创建路径自己兜底 `(data.predicate or "setting")`，行为逐字不变。
    predicate: str | None = None
    # 新客户端提交打开编辑页时的原值。旧客户端可省略，仍校验读取到写入之间的变化。
    previous_value: str | None = None
    revision: str | None = None
    retire_memories: list[CorrectionSelection] = Field(default_factory=list, max_length=CORRECTION_LIMIT)


async def create_character(
    db: AsyncSession,
    data: CharacterCreate,
    user_id: int,
):
    """创建新 AI 角色"""
    from app.application.llm_config_service import ensure_bindable
    await ensure_bindable(db, user_id, data.user_llm_config_id)
    character = AICharacter(
        user_id=user_id,
        name=data.name,
        personality=data.personality,
        chat_style=data.chat_style,
        greeting_message=data.greeting_message,
        avatar_url=data.avatar_url,
        height=data.height,
        weight=data.weight,
        gender=data.gender,
        voice=data.voice,
        voice_rate=data.voice_rate,
        voice_pitch=data.voice_pitch,
        timezone_offset=data.timezone_offset,
        nationality=data.nationality,
        appearance=data.appearance,
        bio=data.bio,
        talkativeness=data.talkativeness,
        talkativeness_locked=data.talkativeness_locked,
        system_prompt=_build_system_prompt(
            name=data.name,
            personality=data.personality,
            chat_style=data.chat_style,
            appearance=data.appearance,
            gender=data.gender,
        ),
        user_llm_config_id=data.user_llm_config_id,
    )
    db.add(character)
    try:
        await db.flush()
        await db.refresh(character)
    except IntegrityError as exc:
        # 只映射本守卫的明确容量错误；其它完整性错误原样抛出。
        if is_capacity_error(exc):
            raise CharacterIdCapacityExceeded("character_id_capacity_exhausted") from exc
        raise
    _logger.info("Created character: id=%d name=%s", character.id, character.name)
    return character


async def generate_greeting(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
):
    """为角色生成一句符合人设的开场白（LLM），写回 greeting_message（主账号/本人）。

    一次性调用（仅创建后可触发，编辑已有角色只需保留字段）；依赖 persona/personality/bio/chat_style。
    失败/未配置 LLM / 无结果 → 静默返回空串，不落库不报错（前端可稍后手触发）。
    """
    char = await _get_owned_character(db, character_id, user_id, lang)
    greeting = ""
    try:
        greeting = await _generate_greeting_text(char, user_id)
    except Exception as e:
        _logger.warning("generate_greeting failed char=%d: %s", character_id, e)
    if greeting:
        char.greeting_message = greeting
        await db.flush()
        await db.refresh(char)
        await db.commit()
    return {
        "character_id": character_id,
        "greeting_message": char.greeting_message or greeting,
    }


async def list_characters(
    db: AsyncSession,
    user_id: int,
):
    """获取当前用户租户的 AI 角色列表（账号独立 P1：家庭内共享、跨家庭隔离）"""
    result = await db.execute(
        select(AICharacter).where(
            AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)),
            AICharacter.is_active == True,
        )
    )
    characters = result.scalars().all()
    _logger.info("List characters: count=%d", len(characters))
    return CharacterListResponse(
        characters=[CharacterResponse.model_validate(c) for c in characters],
        total=len(characters),
    )


async def get_character_states(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
):
    """获取角色八维可视化状态（心情/体温/性欲/占有欲/疲惫感/敏感度/舒适感/怒气值，0-100）"""
    await _get_owned_character(db, character_id, user_id, lang)
    from app.application.character_state_service import get_character_states as _get_states
    return await _get_states(character_id)


async def get_character(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
):
    """获取单个 AI 角色详情（账号独立 P1：租户归属过滤）"""
    result = await db.execute(
        select(AICharacter).where(
            AICharacter.id == character_id,
            AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)),
        )
    )
    character = result.scalar_one_or_none()
    if not character:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    return character


async def update_character(
    db: AsyncSession,
    character_id: int,
    data: CharacterUpdate,
    user_id: int,
    lang: str,
):
    """修改 AI 角色信息"""
    await _get_owned_character(db, character_id, user_id, lang)
    result = await db.execute(
        select(AICharacter).where(AICharacter.id == character_id)
    )
    character = result.scalar_one_or_none()
    if not character:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))

    update_data = data.model_dump(exclude_unset=True)
    if "user_llm_config_id" in update_data:
        from app.application.llm_config_service import ensure_bindable
        await ensure_bindable(db, user_id, update_data["user_llm_config_id"])
    for field, value in update_data.items():
        setattr(character, field, value)

    # 如果名称/人格/风格变了，自动更新 system_prompt
    if any(f in update_data for f in ("name", "personality", "chat_style", "appearance", "gender")):
        character.system_prompt = _build_system_prompt(
            name=update_data.get("name", character.name),
            personality=update_data.get("personality", character.personality),
            chat_style=update_data.get("chat_style", character.chat_style),
            appearance=update_data.get("appearance", character.appearance),
            gender=update_data.get("gender", character.gender),
        )

    await db.flush()
    await db.refresh(character)
    # P2-1：角色性格/说话风格编辑成功后，使人格基线缓存失效，下次读取立即用新人格重算
    try:
        from app.application.character_state_service import _persona_baseline as _persona_baseline_cache
        _persona_baseline_cache.pop(character_id, None)
    except Exception:
        pass
    _logger.info("Created character: id=%d name=%s", character.id, character.name)
    return character


async def delete_character(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
):
    """删除 AI 角色（硬删除：清空全部关联数据 + 删除角色行，用户要求"删除角色=完全清除"）"""
    await _get_owned_character(db, character_id, user_id, lang)
    # 2026-09-26 修复（审查 P2-2）：外部渠道绑定不随角色删除清理（抖音名额全局唯一），
    # 直接删会让名额被孤儿绑定占死 ⇒ 显式拦截，要求先解绑。
    _bindings = (await db.execute(
        select(ChannelBinding).where(ChannelBinding.character_id == character_id)
    )).scalars().all()
    if _bindings:
        raise HTTPException(status_code=409, detail=tr_lang(lang, "character_has_channel_binding"))
    from sqlalchemy import delete as sa_delete
    from app.models.memory import Memory

    result = await db.execute(
        select(AICharacter).where(AICharacter.id == character_id)
    )
    character = result.scalar_one_or_none()
    if not character:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    # 2026-08-13：其他角色对被删角色的记忆保留，标记"离开" + 生成【xxx离开了】记忆（避免割裂感，随遗忘机制自然淡去）
    char_name = (character.name or "").strip()
    hit_char_ids: list = []
    if char_name:
        try:
            # 重名处理：其他同名角色（id 不同）的记忆不参与匹配，避免误判为提到被删角色
            same_name_ids = set((await db.execute(
                select(AICharacter.id).where(
                    AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)),
                    AICharacter.id != character_id,
                    AICharacter.name == char_name,
                )
            )).scalars().all())
            # #70-C OBS-4：跨角色重名查询属维护性查询，**故意包含历史**（含 superseded/stale，
            # 便于重名先后离开也能分别记录/去重），故不加 _active_status_clause()。
            stmt = select(Memory).where(
                Memory.user_id.in_(await tenant_scope_ids(db, user_id)),
                Memory.character_id != character_id,
                Memory.is_archived == False,
            )
            if same_name_ids:
                stmt = stmt.where(Memory.character_id.notin_(same_name_ids))
            other_memories = (await db.execute(stmt)).scalars().all()
            hit_memories = [m for m in other_memories if char_name in (m.content or "")]
            hit_char_ids = sorted({m.character_id for m in hit_memories})
            # 标记携带角色 id（名字#id）：重名先后离开也能分别记录/去重
            mark = f"{char_name}#{character_id}" if character_id else char_name
            for m in hit_memories:
                names = [n.strip() for n in (m.departed_names or "").split(",") if n.strip()]
                if not any(n == mark or n == char_name for n in names):
                    names.append(mark)
                m.departed_names = ",".join(names)[:255]
        except Exception as _e:
            _logger.warning("Departure marking failed char=%d: %s", character_id, _e)
    # 级联清理（全部关联数据；聊天记录等一律清除）
    # v3.4.6（2026-09-09）：原先散落的手写 sa_delete 收敛为统一清单
    # app/application/character_cascade.py——覆盖此前漏清的 character_state_history /
    # life_*（8 张）/ weave_* / 虚拟手机 / 群聊 / 游戏 / 关系·情绪·剧情 / 隐私权限等，
    # 并保持原有已清表不重不漏。向量库删除与「离开标记」逻辑保持原样。
    from app.application.character_cascade import cascade_delete_character
    from app.db.vector_store import delete_memory_vectors_by_character

    await delete_memory_vectors_by_character(character_id)
    cascade_stats = await cascade_delete_character(db, character_id)
    _logger.info("Cascade delete character=%d stats=%s", character_id, cascade_stats)

    # 硬删除角色行本身（删除角色 = 完全清除，前端不再需要 is_active 过滤）
    await db.execute(sa_delete(AICharacter).where(AICharacter.id == character_id))

    await db.flush()
    _logger.info("Deleted character: id=%d name=%s", character.id, character.name)

    # 2026-09-26 批 E：转调各渠道 on_character_deleted，清理插件自有数据（内核不读写插件表）。
    # 必须在上方「渠道绑定 409 拦截」之后：拦截防新漏（有内核绑定先解绑），这里兜存量与绕过路径。
    from app.providers.channel import notify_character_deleted

    await notify_character_deleted(db, character_id, user_id=user_id)

    # 2026-08-13：删除提交后，为相关角色生成【xxx离开了】记忆（须提交后再写，避免 SQLite 锁冲突）
    if char_name and hit_char_ids:
        try:
            await db.commit()
        except Exception as _e:
            _logger.warning("Delete commit failed char=%d: %s", character_id, _e)
        from app.memory import save_memory as _save_departure
        for oid in hit_char_ids:
            try:
                await _save_departure(
                    user_id=user_id, character_id=oid,
                    memory_type="event", sub_type="departure",
                    content=f"【{char_name}离开了】{char_name}已经离开了，不再与你互动。",
                    title=f"{char_name}离开了",
                    importance=4, source="system", skip_dedup=True,
                )
            except Exception as _e:
                _logger.warning("Departure memory failed char=%d: %s", oid, _e)


async def get_emotion_timeline(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
    days: int = 7,
    dimension: str | None = None,
):
    """状态情绪记忆时间线（只读，零 LLM）：情绪记忆 + 状态触发日志 + 剧情线事件三源合并，按时间倒序"""
    await _get_owned_character(db, character_id, user_id, lang)
    from app.application.emotion_timeline_ports import production_emotion_timeline_ports
    from app.domain.emotion.timeline import get_emotion_timeline as _get_timeline
    return await _get_timeline(character_id, days=days, dimension=dimension,
                               ports=production_emotion_timeline_ports)


# R2（2026-09-09，工具轨迹治理 §4.2.2）：「工具轨迹」取数窗口（取大后内存分区，
# 前端仍只展示最近 25 条；调度「未触发」噪音单独计数）。
_TOOL_LOG_WINDOW = 200


async def get_agent_mind(
    db: AsyncSession,
    character_id: int,
    user_id: int,
):
    """AI 内心世界（Phase J/P1，2026-08-16）：最近复盘 + 任务记录 + 工具使用轨迹"""
    await _get_owned_character(db, character_id, user_id, "zh")
    out = {
        "reflection": None, "tasks": [], "tool_logs": [],
        # R2（2026-09-09）：工具轨迹分区——账号级真实 MCP 调用 + 被折叠的调度「未触发」计数
        "mcp_calls": [], "scheduler_trace": {"skipped_recent": 0, "window": _TOOL_LOG_WINDOW},
    }
    try:
        from app.models.memory import Memory
        _mr = (await db.execute(
            select(Memory)
            .where(Memory.character_id == character_id, Memory.memory_type == "ai_reflection")
            .order_by(Memory.id.desc())
            .limit(1)
        )).scalar_one_or_none()
        if _mr and _mr.content:
            out["reflection"] = {
                "content": _mr.content,
                "created_at": _mr.created_at.isoformat() if _mr.created_at else None,
            }
    except Exception:
        pass
    try:
        from app.models.agent import AgentTask
        rows = (await db.execute(
            select(AgentTask)
            .where(AgentTask.character_id == character_id)
            .order_by(AgentTask.id.desc())
            .limit(25)
        )).scalars().all()
        out["tasks"] = [{
            "trigger": r.trigger, "goal": r.goal, "status": r.status,
            "progress": r.progress_json, "result": r.result_json,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        } for r in rows]
        # 任务记录兜底（2026-08-23）：无正式任务时展示 AgentTaskLog 任务化摘要（只读，不改行为）
        if not out["tasks"]:
            try:
                out["tasks"] = await _summarize_task_logs(character_id, db)
            except Exception:
                pass
    except Exception:
        pass
    try:
        from app.models.agent import AgentTaskLog
        # R2（工具轨迹治理 §4.2.2）：窗口取大（200）后内存分区——调度器「未触发」噪音
        # （trigger=scheduler 且 blocked/skipped 且没有真实 LLM/工具调用）单独计数，不再刷屏时间线。
        logs = (await db.execute(
            select(AgentTaskLog)
            .where(AgentTaskLog.character_id == character_id)
            .order_by(AgentTaskLog.id.desc())
            .limit(_TOOL_LOG_WINDOW)
        )).scalars().all()

        def _is_untriggered_scheduler(r) -> bool:
            return (
                r.trigger == "scheduler"
                and (r.status in ("blocked", "skipped"))
                and int(r.tool_calls or 0) == 0
                and int(r.llm_calls or 0) == 0
            )

        _tool_rows = [r for r in logs if not _is_untriggered_scheduler(r)]
        out["scheduler_trace"] = {
            "skipped_recent": sum(1 for r in logs if _is_untriggered_scheduler(r)),
            "window": _TOOL_LOG_WINDOW,
        }
        out["tool_logs"] = [{
            "trigger": r.trigger, "route": r.route,
            # 状态口径统一（2026-08-23）：展示侧归一为 success/failed/partial/skipped/blocked；
            # status_raw 保留原始库值（ok/error/blocked/degraded...）供排查。blocked≠失败、skipped≠失败。
            "status": _classify_status(r.status),
            "status_raw": r.status,
            "steps": r.steps_json, "latency_ms": r.latency_ms,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        } for r in _tool_rows[:25]]
    except Exception:
        pass
    # R2（§4.2.2）：账号级真实 MCP 调用（mcp_call_logs 是 user 级、无 character_id，
    # 与角色级 agent_task_logs 口径不同，只在读侧分区，不物理合并）。
    try:
        from app.models.mcp import McpCallLog
        _mcp_rows = (await db.execute(
            select(McpCallLog)
            .where(McpCallLog.user_id == user_id)
            .order_by(McpCallLog.id.desc())
            .limit(25)
        )).scalars().all()
        out["mcp_calls"] = [{
            "server_name": r.server_name, "tool": r.tool,
            "status": _classify_status(r.status),
            "status_raw": r.status,
            "error": r.error, "latency_ms": r.latency_ms,
            "created_at": r.created_at.isoformat() if r.created_at else None,
        } for r in _mcp_rows]
    except Exception:
        out["mcp_calls"] = []
    # P2-4 记忆召回可观测（2026-08-16）：最近 memory_search trace 汇总 + 明细（数据源 P0-2，只读）
    try:
        from app.models.agent import AgentTaskLog
        import json as _ms_json
        _ms_rows = (await db.execute(
            select(AgentTaskLog)
            .where(AgentTaskLog.character_id == character_id, AgentTaskLog.trigger == "memory_search")
            .order_by(AgentTaskLog.id.desc())
            .limit(50)
        )).scalars().all()
        _ms_list = []
        for _r in _ms_rows:
            _steps = {}
            try:
                _steps = _ms_json.loads(_r.steps_json or "{}")
            except Exception:
                pass
            _ms_list.append({
                "route": _r.route,
                "query": str(_steps.get("query") or "")[:60],
                # P2-4 语义修正：hit_count=召回候选命中数，returned=实际返回条数（旧日志无 returned 回退 hit_count）。
                # #70-B：debug 模式 steps 含 candidate_count（=hit_count）且 returned 为 {id,preview} 列表——
                # 兼容 int 与 list 两种形态，避免新 schema 把既有读端打挂。
                "hit_count": int(_steps.get("hit_count") or _steps.get("candidate_count") or 0),
                "returned": _steps_returned_count(_steps),
                "latency_ms": _r.latency_ms,
                "created_at": _r.created_at.isoformat() if _r.created_at else None,
            })
        _ms_hit = sum(1 for s in _ms_list if s["hit_count"] > 0)
        out["memory_search"] = {
            "total": len(_ms_list),
            "hit": _ms_hit,
            "miss": len(_ms_list) - _ms_hit,
            "avg_latency_ms": int(sum(s["latency_ms"] or 0 for s in _ms_list) / len(_ms_list)) if _ms_list else 0,
            "recent": _ms_list[:25],
        }
    except Exception:
        pass
    # P0-4 运行笔记（2026-08-16）：身份画像 + 置顶摘要只读聚合（零 LLM，失败静默）
    notes = {"identity": None, "pinned": []}
    try:
        from sqlalchemy import or_ as _or_
        from app.memory.service import _active_status_clause  # #70-C OBS-4：展示聚合仅取 active
        _id_row = (await db.execute(
            select(Memory)
            .where(
                Memory.character_id == character_id,
                Memory.memory_type == "user_info",
                Memory.sub_type == "identity",
                Memory.is_pinned == True,
                Memory.is_archived == False,
                _active_status_clause(),
            )
            .order_by(Memory.id.desc())
            .limit(1)
        )).scalar_one_or_none()
        if _id_row and _id_row.content:
            notes["identity"] = {
                "content": _id_row.content,
                "updated_at": (_id_row.updated_at or _id_row.created_at).isoformat()
                if (_id_row.updated_at or _id_row.created_at) else None,
            }
        from app.memory.constants import _TYPE_CN as _TCN
        _pin_rows = (await db.execute(
            select(Memory)
            .where(
                Memory.character_id == character_id,
                Memory.is_pinned == True,
                Memory.is_archived == False,
                Memory.memory_type != "ai_reflection",
                _or_(Memory.sub_type.is_(None), Memory.sub_type != "identity"),
                _active_status_clause(),   # #70-C OBS-4：被 supersede 的置顶记忆不进入展示聚合
            )
            .order_by(Memory.updated_at.desc(), Memory.id.desc())
            .limit(25)
        )).scalars().all()
        for r in _pin_rows:
            if not r.content:
                continue
            notes["pinned"].append({
                "memory_type": r.memory_type,
                "label": _TCN.get(r.memory_type, r.memory_type),
                "content": r.content[:200],
                "updated_at": (r.updated_at or r.created_at).isoformat()
                if (r.updated_at or r.created_at) else None,
            })
    except Exception:
        pass
    out["running_notes"] = notes
    return out


async def list_lorebook(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
):
    """Lorebook 条目列表（P1-2）：角色拥有的关键词触发设定"""
    await _get_owned_character(db, character_id, user_id, lang)
    rows = await _lore_rows(db, character_id, user_id)
    return {"items": [setting_review.lore_item(r) for r in rows]}


async def _lore_rows(db, character_id, user_id):
    from app.models.memory import LorebookEntry
    scope = await tenant_scope_ids(db, user_id)
    return (await db.scalars(select(LorebookEntry).where(
        LorebookEntry.character_id == character_id, LorebookEntry.user_id.in_(scope)
    ).order_by(LorebookEntry.updated_at.desc(), LorebookEntry.id.desc()))).all()


def _check_revision(row, revision, lang):
    if revision is not None and setting_review.revision(row) != revision:
        raise HTTPException(status_code=409, detail=tr_lang(lang, "memory_revision_conflict"))


async def set_lorebook_active(db, character_id, entry_id, data, user_id, lang):
    from app.memory.lorebook import clear_trigger_state
    from app.models.memory import LorebookEntry
    from sqlalchemy import text
    async with async_session_factory() as session:
        await session.execute(text("BEGIN IMMEDIATE"))
        await _get_owned_character(session, character_id, user_id, lang)
        row = await session.get(LorebookEntry, entry_id)
        if row is None or row.character_id != character_id or row.user_id not in await tenant_scope_ids(session, user_id):
            raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
        _check_revision(row, data.revision, lang)
        row.active = data.active
        await session.commit()
    clear_trigger_state(character_id, entry_id)
    return {"ok": True}


async def create_lorebook(
    db: AsyncSession,
    character_id: int,
    data: _LorebookUpsert,
    user_id: int,
    lang: str,
):
    """新建 Lorebook 条目（P1-2；P2-5 Journal 化：每角色条目上限防失控）"""
    await _get_owned_character(db, character_id, user_id, lang)
    from app.models.memory import LorebookEntry
    from sqlalchemy import func as _func
    async with async_session_factory() as _cnt_db:
        _cnt = (await _cnt_db.execute(
            select(_func.count()).select_from(LorebookEntry).where(LorebookEntry.character_id == character_id)
        )).scalar() or 0
    if int(_cnt) >= 50:
        raise HTTPException(status_code=400, detail="lorebook limit 50 reached")
    entry = LorebookEntry(
        user_id=user_id, character_id=character_id,
        title=data.title.strip()[:50], content=data.content.strip(),
        keywords=setting_review.encode_keywords(data.keywords),
        exclude_keywords=setting_review.encode_keywords(data.exclude_keywords),
        active=data.active,
        is_regex=bool(data.is_regex),
        probability=max(0, min(100, int(data.probability if data.probability is not None else 100))),
        inclusion_group=(data.inclusion_group or "").strip()[:50],
        sticky_rounds=max(0, min(100, int(data.sticky_rounds or 0))),
        cooldown_rounds=max(0, min(100, int(data.cooldown_rounds or 0))),
    )
    async with async_session_factory() as db2:
        db2.add(entry)
        await db2.commit()
        await db2.refresh(entry)
    return {"ok": True, "id": entry.id}


async def update_lorebook(
    db: AsyncSession,
    character_id: int,
    entry_id: int,
    data: _LorebookUpsert,
    user_id: int,
    lang: str,
):
    """更新 Lorebook 条目（P1-2）"""
    await _get_owned_character(db, character_id, user_id, lang)
    from app.models.memory import LorebookEntry
    from sqlalchemy import text
    async with async_session_factory() as db2:
        await db2.execute(text("BEGIN IMMEDIATE"))
        entry = await db2.get(LorebookEntry, entry_id)
        if entry is None or entry.character_id != character_id or entry.user_id not in await tenant_scope_ids(db2, user_id):
            raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
        _check_revision(entry, data.revision, lang)
        entry.title = data.title.strip()[:50]
        entry.content = data.content.strip()
        entry.keywords = setting_review.encode_keywords(
            data.keywords, legacy_original=entry.keywords if data.revision is None else None)
        entry.exclude_keywords = setting_review.encode_keywords(
            data.exclude_keywords, legacy_original=entry.exclude_keywords if data.revision is None else None)
        entry.active = data.active
        entry.is_regex = bool(data.is_regex)
        entry.probability = max(0, min(100, int(data.probability if data.probability is not None else 100)))
        entry.inclusion_group = (data.inclusion_group or "").strip()[:50]
        entry.sticky_rounds = max(0, min(100, int(data.sticky_rounds or 0)))
        entry.cooldown_rounds = max(0, min(100, int(data.cooldown_rounds or 0)))
        await db2.commit()
    from app.memory.lorebook import clear_trigger_state
    clear_trigger_state(character_id, entry_id)
    return {"ok": True, "id": entry_id}


async def delete_lorebook(
    db: AsyncSession,
    character_id: int,
    entry_id: int,
    user_id: int,
    lang: str,
    *,
    revision: str | None = None,
):
    """删除 Lorebook 条目（P1-2）"""
    from sqlalchemy import text
    from app.models.memory import LorebookEntry
    async with async_session_factory() as db2:
        await db2.execute(text("BEGIN IMMEDIATE"))
        await _get_owned_character(db2, character_id, user_id, lang)
        entry = await db2.get(LorebookEntry, entry_id)
        if entry is None or entry.character_id != character_id or entry.user_id not in await tenant_scope_ids(db2, user_id):
            raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
        _check_revision(entry, revision, lang)
        await db2.delete(entry)
        await db2.commit()
    from app.memory.lorebook import clear_trigger_state
    clear_trigger_state(character_id, entry_id)
    return {"ok": True}


async def list_world_facts(db, character_id, user_id, lang, *, settings=False):
    """Return the legacy active list or the full settings sheet without moving records."""
    from app.models.memory import WorldFact
    from app.utils.timeutil import now_naive_utc
    character = await _get_owned_character(db, character_id, user_id, lang)
    async with async_session_factory() as read:
        scope = await tenant_scope_ids(read, user_id)
        status = WorldFact.status == "active"
        if settings:
            status |= ((WorldFact.status == "expired") & WorldFact.superseded_by.is_(None)
                       & WorldFact.expires_at.is_(None))
        rows = (await read.scalars(select(WorldFact).where(
            WorldFact.character_id == character_id, WorldFact.user_id.in_(scope), status,
            WorldFact.expires_at.is_(None) | (WorldFact.expires_at > now_naive_utc())
        ).order_by(WorldFact.is_authoritative.desc(), WorldFact.asserted_at.desc(), WorldFact.id.desc()))).all()
        items = [setting_review.fact_item(r) for r in rows if r.status == "active"]
        if not settings:
            return {"items": items}
        from app.memory.setting_preferences import get_setting_preferences
        from app.memory.setting_usage import last_omissions
        prefs = await get_setting_preferences(read, character_id, character.user_id)
        entries = [setting_review.lore_item(r) for r in await _lore_rows(read, character_id, user_id)]
        omitted = last_omissions(user_id, character_id)
        return dict(items=items, lorebook=entries,
                    inactive=[setting_review.fact_item(r) for r in rows if setting_review.restorable(r)],
                    suggestions_enabled=bool(prefs and prefs["enabled"]),
                    suggestions_available=bool(prefs and prefs["available"] and character.user_id == user_id),
                    omitted_world_ids=[r["id"] for r in items if r["id"] in omitted["world"]],
                    omitted_lorebook_ids=[r["id"] for r in entries if r["active"] and r["id"] in omitted["lorebook"]])


async def change_suggestions(db, character_id, user_id, data, lang):
    from app.memory.setting_preferences import set_setting_preferences
    character = await _get_owned_character(db, character_id, user_id, lang)
    if character.user_id != user_id:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    result = await set_setting_preferences(db, character_id, user_id, data.enabled)
    if result is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    await db.commit()
    return result


async def _owned_fact(db, character_id, fact_id, user_id, lang, *, restore=False):
    from app.models.memory import WorldFact
    from app.utils.timeutil import now_naive_utc
    await _get_owned_character(db, character_id, user_id, lang)
    row = await db.get(WorldFact, fact_id)
    if (not row or row.character_id != character_id or row.user_id not in await tenant_scope_ids(db, user_id)
            or (restore and not setting_review.restorable(row))
            or (not restore and (row.status != "active" or
                                 (row.expires_at is not None and row.expires_at <= now_naive_utc())))):
        raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
    return row


async def preview_setting_conflicts(db, character_id, fact_id, user_id, data, lang):
    row = await _owned_fact(db, character_id, fact_id, user_id, lang)
    return {"items": await setting_review.preview(db, row, data.content, user_id)}


async def restore_world_fact(db, character_id, fact_id, user_id, data, lang):
    from sqlalchemy import text
    from app.utils.timeutil import now_naive_utc
    async with async_session_factory() as session:
        await session.execute(text("BEGIN IMMEDIATE"))
        row = await _owned_fact(session, character_id, fact_id, user_id, lang, restore=True)
        _check_revision(row, data.revision, lang)
        row.status = "active"
        row.asserted_at = now_naive_utc()
        await session.commit()
    return {"ok": True, "id": fact_id}


async def create_world_fact(
    db: AsyncSession,
    character_id: int,
    data: _WorldFactCreate,
    user_id: int,
    lang: str,
):
    """独立新建一条人工设定。相似文字不能证明用户要覆盖已有条目。"""
    await _get_owned_character(db, character_id, user_id, lang)
    from app.events.facts import assert_fact
    text = (data.content or "").strip()
    if not text:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "character_not_found"))
    if data.retire_memories or len(text) > 200:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "memory_revision_invalid"))
    predicate = (data.predicate or "setting").strip()[:20] or "setting"
    fid = await assert_fact(
        subject_type="character", subject_id=character_id, predicate=predicate,
        object_value=text, user_id=user_id, character_id=character_id,
        audience=[("user", user_id), ("char", character_id)],
        epistemic_status="FACT", confidence=1.0,
        source="user_setting", author="user", is_authoritative=True,
        ttl_minutes=None,
    )
    if fid is None:
        raise HTTPException(status_code=500, detail=tr_lang(lang, "character_not_found"))
    return {"ok": True, "id": fid}


async def update_world_fact(
    db: AsyncSession,
    character_id: int,
    fact_id: int,
    data: _WorldFactCreate,
    user_id: int,
    lang: str,
):
    """编辑世界事实（2026-09-15）：本角色本用户的活跃事实均可改（含策展层写入的 system 事实）。

    - 改完把该行 author 置 user / is_authoritative=1 / epistemic_status=FACT / verify_state=human-reviewed
      （用户改动即权威，同时视为人工复核通过——高风险域条目的「采纳」入口），并清掉 stale_after
      （人已经确认过＝不再让复核窗把它自动停用，否则采纳会在几天后被悄悄撤回）；
    - **分类归属（A55 方案①，2026-10-11 用户拍板）**：编辑只改内容，**不改这一条属于哪一层**；
      curated 行一律钉住 `predicate='curated'`（调用方显式传别的值也不接受），其余行尊重自己的原谓词
      （`data.predicate or f.predicate`，不再无脑落到 setting）；
    - 只写被选中的条目，保留其它独立设定、同层候选及其它账号数据。
    - 目标行不存在 / 非本角色 / 非本人 / 非活跃 → 404。
    """
    from sqlalchemy import text as sql_text
    from app.events.facts import CURATED_PREDICATE, VERIFY_HUMAN
    from app.memory import corrections
    from app.utils.timeutil import now_naive_utc

    text = data.content.strip()
    if not text:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "memory_revision_invalid"))
    async with async_session_factory() as session:
        await session.execute(sql_text("BEGIN IMMEDIATE"))
        f = await _owned_fact(session, character_id, fact_id, user_id, lang)
        _check_revision(f, data.revision, lang)
        if data.previous_value is not None and data.previous_value != f.object_value:
            raise HTTPException(status_code=409, detail=tr_lang(lang, "memory_revision_conflict"))
        if len(text) > 200 and text != f.object_value.strip():
            raise HTTPException(status_code=400, detail=tr_lang(lang, "memory_revision_invalid"))
        try:
            retired = await setting_review.archive_checked(
                session, f, data, user_id, await tenant_scope_ids(session, user_id))
        except corrections.CorrectionError as exc:
            raise HTTPException(status_code=exc.status, detail=tr_lang(lang, exc.key)) from exc
        now = now_naive_utc()
        if text != f.object_value.strip() or setting_review.pending_review(f):
            setting_review.snapshot_before_edit(session, f, now)
        if f.predicate == CURATED_PREDICATE:
            predicate = CURATED_PREDICATE
        else:
            predicate = (data.predicate or f.predicate or "setting").strip()[:20] or "setting"
        f.predicate = predicate
        if text != f.object_value.strip():
            f.object_value = text
        f.author, f.source, f.is_authoritative = "user", "user_setting", True
        f.epistemic_status, f.confidence = "FACT", 1.0
        f.verify_state, f.stale_after, f.asserted_at = VERIFY_HUMAN, None, now
        await session.commit()
    if retired:
        await corrections._refresh_indexes(f, False, retired)
    response = {"ok": True, "id": fact_id}
    if retired:
        response["retired_ids"] = retired
    return response


async def delete_world_fact(db, character_id, fact_id, user_id, lang, *, revision=None):
    """Soft-delete. Only permanent human settings can be explicitly re-enabled."""
    from sqlalchemy import text
    async with async_session_factory() as session:
        await session.execute(text("BEGIN IMMEDIATE"))
        row = await _owned_fact(session, character_id, fact_id, user_id, lang)
        _check_revision(row, revision, lang)
        row.status = "expired"
        await session.commit()
    return {"ok": True}


async def get_world_fact_history(
    db: AsyncSession,
    character_id: int,
    fact_id: int,
    user_id: int,
    lang: str,
):
    """事实「修正历史」只读接口（小增量 2026-09-16）：给定一条事实 id，返回其 (subject,predicate)
    槽的当前值 + 历史版本链（倒序；超上限只回最近 N 版并带 truncated 标记）。零新表、零写、
    与既有世界事实接口同口径（用户隔离 / 角色归属）。

    事实不存在 / 非本角色 / 非本人 → 404；其余按 (character_id, user_id) 隔离查历史。
    本期只读：不提供写历史 / 回滚。
    """
    await _get_owned_character(db, character_id, user_id, lang)
    from app.models.memory import WorldFact
    from app.events.facts import get_fact_history
    async with async_session_factory() as db2:
        f = await db2.get(WorldFact, fact_id)
        if f is None or f.character_id != character_id or f.user_id not in await tenant_scope_ids(db2, user_id):
            raise HTTPException(status_code=404, detail=tr_lang(lang, "character_not_found"))
        return await get_fact_history(
            character_id=character_id, user_id=f.user_id, fact_id=f.id,
            subject_type=f.subject_type, subject_id=f.subject_id, predicate=f.predicate,
        )


async def get_state_history(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
    days: int = 30,
):
    """八维状态历史快照（Phase 2）：每次聊天评估后的状态，按时间倒序，供情绪曲线/蛛网对比"""
    await _get_owned_character(db, character_id, user_id, lang)
    from datetime import timedelta
    from app.models.character import CharacterStateHistory
    from sqlalchemy import select
    days = max(1, min(int(days or 30), 180))
    start = datetime.now(timezone.utc).replace(tzinfo=None) - timedelta(days=days)
    async with async_session_factory() as db:
        rows = (await db.execute(
            select(CharacterStateHistory)
            .where(CharacterStateHistory.character_id == character_id, CharacterStateHistory.created_at >= start)
            .order_by(CharacterStateHistory.created_at.desc())
            .limit(20)  # 只保留最近 20 次快照（趋势图/蛛网对比）
        )).scalars().all()
    keys = ("mood", "body_temp", "desire", "possessiveness", "fatigue", "sensitivity", "comfort", "anger")
    return {
        "character_id": character_id,
        "days": days,
        "points": [
            {
                "id": r.id, "source": r.source,
                "values": {k: getattr(r, k) for k in keys},
                "created_at": r.created_at.isoformat(),
            }
            for r in rows
        ],
    }


async def get_memory_trace(
    db: AsyncSession,
    character_id: int,
    user_id: int,
    lang: str,
    limit: int = 20,
):
    """#70-B：最近的记忆检索轨迹（只读），供调试面板查看「AI 这一轮想起了什么、为什么」。

    与 state-history 同风格：_get_owned_character 归属校验、limit 钳制 1-50、
    按 AgentTaskLog(character_id, trigger=memory_search) id desc 取最近 N 条；
    steps 解析失败降级 {}（异常隔离，不阻塞主链路）。
    """
    import json as _json
    from sqlalchemy import select as _select
    from app.models.agent import AgentTaskLog
    await _get_owned_character(db, character_id, user_id, lang)
    limit = max(1, min(int(limit or 20), 50))
    async with async_session_factory() as s:
        rows = (await s.execute(
            _select(AgentTaskLog)
            .where(
                AgentTaskLog.character_id == character_id,
                AgentTaskLog.trigger == "memory_search",
            )
            .order_by(AgentTaskLog.id.desc())
            .limit(limit)
        )).scalars().all()
    traces = []
    for r in rows:
        try:
            steps = _json.loads(r.steps_json) if r.steps_json else {}
        except Exception:
            steps = {}
        traces.append({
            "id": r.id,
            "route": r.route,
            "latency_ms": r.latency_ms,
            "status": r.status,
            "created_at": r.created_at.isoformat() if r.created_at else None,
            "steps": steps,
        })
    return {"character_id": character_id, "traces": traces}

