"""家庭群聊应用服务（F5-a，2026-08-31 自 api/chat_groups.py 迁入）。

业务体：群 CRUD/成员管理与静音/@提及列表/消息列表/发言回应生成（旧单次 JSON 链路 +
统一 Runtime 链路）//play 群游戏命令/群记忆按发言者沉淀/群聊 trace。api/chat_groups.py
只留 FastAPI 壳（收参→调本模块→返回）并对历史名字做门面重导出（F8 删旧时移除）。

不变量：回应者三层漏斗（@必回/talkativeness 概率激活/随机兜底）、静音语义（被 @ 仍回）、
知识边界 prompt、记忆按发言者拆分归属——迁移仅改驻留位置，逻辑逐字节保持。
"""
import json
import os
import random
import re
import time
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException
from sqlalchemy import delete, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.i18n import tr_lang
from app.application.group_dialogue import GroupTurn, load_group_turn
from app.application.tenant_service import tenant_scope_ids
from app.db.database import async_session_factory
from app.models.chat import ChatGroup, ChatGroupMember, ChatGroupMessage, GroupMemory
from app.models.character import AICharacter
from app.models.game import GameSession
from app.models.memory import Memory
from app.utils.logger import get_logger
from app.application.upload_service import UPLOAD_DIR, save_file

_logger = get_logger("application.chat_groups")


MIN_MEMBERS = 2


MAX_MEMBERS = 8


MAX_GROUP_SPEAKERS = 3  # F1（2026-08-18）：群聊单轮回应角色数上限（被 @ 角色强制回应，可超限不裁）


_TALK_HIGH = (
    "外向", "活泼", "话多", "热情", "开朗", "健谈", "活跃", "自来熟", "元气",
    "爱笑", "话痨", "爱说话", "喜欢分享", "滔滔不绝", "爱聊天", "主动", "积极",
    "热闹", "人来疯", "社牛", "阳光",
)


_TALK_LOW = (
    "内向", "安静", "高冷", "寡言", "沉默", "少言", "害羞", "腼腆", "内敛",
    "冷淡", "文静", "慢热", "低调", "不爱说话", "不爱聊", "惜字如金", "安静寡言",
    "清冷", "社恐", "不爱主动",
)


def _heuristic_talkativeness(personality: str | None, chat_style: str | None) -> int:
    """从 personality/chat_style 文本启发式推断话痨度 0-100（NULL=未设置时用，不落库）。

    规则：外向/活泼/话多/热情 → 高；内向/安静/高冷/寡言 → 低；中性/无信息 → 50（保守）。
    """
    text = " ".join(x for x in [personality or "", chat_style or ""] if x)
    if not text.strip():
        return 50
    high = sum(1 for k in _TALK_HIGH if k in text)
    low = sum(1 for k in _TALK_LOW if k in text)
    delta = high - low
    if delta > 0:
        return min(100, 60 + delta * 20)  # 1 股外向信号→80；2 股→100（强外向=必活跃）
    if delta < 0:
        return max(0, 40 + delta * 20)  # 1 股内向→20；2 股→0
    return 50


def _talkativeness_score(char) -> int:
    """角色有效话痨度：显式 talkativeness 非空用显式（钳到 0-100）；否则按性格/聊天风格启发式推断。"""
    t = getattr(char, "talkativeness", None)
    if t is not None:
        try:
            t = int(t)
        except (TypeError, ValueError):
            t = None
    if t is not None:
        return max(0, min(100, t))
    return _heuristic_talkativeness(getattr(char, "personality", None), getattr(char, "chat_style", None))


def _select_speakers(chars, at_chars, muted_ids=frozenset(), max_speakers: int = MAX_GROUP_SPEAKERS, rng=None) -> list:
    """三层漏斗选回应者（纯函数可测，L1，2026-08-25）：

    ① @ 目标必回（确定性，含静音者被 @ 也强制回，可超限不裁）；
    ② 未 @ 角色按 talkativeness 概率激活（=0 除非被@否则不激活；=100 必激活；之间按概率）；
    ③ 候选为空 → 随机兜底选 1 人（防冷场；静音者不参与自动选择）。
    最终从候选集随机选 ≤max_speakers 人（@ 已占位则用剩余名额填充）。

    返回与旧链路同形态的 [char,...]（顺序即候选顺序；rng 可注入以做确定性单测）。
    """
    rng = rng or random
    at_ids = {c.id for c in at_chars}
    speakers = list(at_chars)  # ① @ 必回（保留旧语义）
    activated: list = []  # ② 未@ 按概率激活
    for c in chars:
        if c.id in at_ids or c.id in muted_ids:
            continue
        score = _talkativeness_score(c)
        if score <= 0:
            continue  # 除非被 @ 否则不激活
        if score >= 100:
            activated.append(c)
        elif rng.random() < score / 100.0:
            activated.append(c)
    remaining = max_speakers - len(speakers)
    if remaining > 0 and activated:
        rng.shuffle(activated)
        speakers.extend(activated[:remaining])
    # ③ 兜底：候选为空（无 @ 且无激活）→ 随机选 1 人防冷场；静音者不参与自动选择
    if not speakers and chars:
        auto = [c for c in chars if c.id not in muted_ids]
        if auto:
            speakers.append(rng.choice(auto))
    return speakers


async def _owned_group(db: AsyncSession, group_id: int, user_id: int, lang: str = "zh") -> ChatGroup:
    """群归属闸门（账号独立 P1）：群属主须在本账号租户内，否则 404。

    chat_group_messages 无 user_id/租户列，**所有**群消息读写的唯一鉴权就是本函数，
    故新端点查 ChatGroupMessage 前必须先过这里。
    """
    g = (
        await db.execute(
            select(ChatGroup).where(
                ChatGroup.id == group_id,
                ChatGroup.user_id.in_(await tenant_scope_ids(db, user_id)),
            )
        )
    ).scalar_one_or_none()
    if g is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "group_not_found"))
    return g


async def _member_names(db: AsyncSession, group_id: int) -> dict[int, str]:
    rows = (
        await db.execute(
            select(ChatGroupMember.character_id)
            .where(ChatGroupMember.group_id == group_id)
        )
    ).scalars().all()
    if not rows:
        return {}
    cr = await db.execute(select(AICharacter.id, AICharacter.name).where(AICharacter.id.in_(rows)))
    return {cid: cname for cid, cname in cr.all()}


_AT_RE = re.compile(r"@([^\s@，。！？!?、]+)")


def _parse_at_names(content: str) -> list[str]:
    """提取 @ 目标；排除邮箱/网址类英文片段（a@b.com、@example.com）避免误报"""
    names = []
    for m in _AT_RE.finditer(content):
        n = m.group(1).strip()
        if not n:
            continue
        if "." in n:  # 邮箱/域名特征
            continue
        names.append(n)
    return names


async def _state_line(char) -> str:
    """角色当前八维状态的人话描述（Phase 3：状态联动——心情低时群聊也蔫蔫的）"""
    try:
        from app.application.character_state_service import get_character_states
        st = await get_character_states(char.id)
        parts = []
        mood = st.get("mood", 50) or 50
        if mood <= 40:
            parts.append("心情低落")
        elif mood >= 70:
            parts.append("心情很好")
        if (st.get("fatigue", 50) or 50) >= 65:
            parts.append("很疲惫")
        if (st.get("anger", 50) or 50) >= 60:
            parts.append("在生气")
        if (st.get("comfort", 50) or 50) <= 40:
            parts.append("不太舒服")
        if not parts:
            return ""
        return f"{char.name}当前状态：{'、'.join(parts)}（回应要符合 TA 现在的状态）"
    except Exception:
        return ""


def build_group_memory_entries(user_content: str, replies: list[dict], name_map: dict) -> list[dict]:
    """纯函数：把一轮群聊按发言者拆成记忆条目（speaker 归属正确，2026-08-18 修复）。

    原实现把整轮群聊合并成一条记忆且 speaker 只标第一个回应角色（无回应时把用户
    发言标成某个角色），导致群聊事件归属错乱（角色把别人的话/事当成自己的）。
    修复：用户发言一条（speaker=user，speaker_id=0 占位由调用方替换为 user_id），
    每个角色回应各一条（speaker=该角色本人），内容为单发言者陈述。
    """
    entries: list[dict] = []
    user_text = str(user_content or "").strip()[:100]
    if user_text:
        entries.append({
            "speaker_type": "user", "speaker_id": 0,
            "content": f"用户在群里说：{user_text}",
        })
    for r in replies or []:
        cid = r.get("character_id")
        if not cid:
            continue
        text = str(r.get("content") or "").strip()[:80]
        if not text:
            continue
        who = name_map.get(cid, "角色")
        entries.append({
            "speaker_type": "character", "speaker_id": cid,
            "content": f"{who}在群里说：{text}",
        })
    return entries


async def _save_group_memory(group_id: int, user_id: int, user_content: str, replies: list[dict]) -> None:
    """群聊记忆（Phase 3，2026-08-18 修复）：按发言者拆分存储，speaker 归属正确。

    - 每轮群聊：用户发言 + 每个角色回应各存一条记忆（speaker=发言者本人）；
    - 群聊是公开的 → 存给每个群成员（原实现只存第一个回应角色名下）；
    - 每群 30 分钟节流 + skip_dedup（事件类，防字符相似合并串扰 speaker）。
    """
    try:
        from app.models.memory import Memory
        now_naive = datetime.now(timezone.utc).replace(tzinfo=None)
        async with async_session_factory() as db:
            # 群聊游戏 Phase 1：游戏消息不进群聊记忆——群内有进行中的对局时跳过本轮沉淀。
            from app.models.game import GameSession as _GS
            _active_game = (await db.execute(
                select(_GS.id).where(
                    _GS.group_id == group_id, _GS.status.in_(("created", "playing"))
                ).limit(1)
            )).scalar_one_or_none()
            if _active_game is not None:
                return
            members = (
                await db.execute(
                    select(ChatGroupMember.character_id).where(ChatGroupMember.group_id == group_id)
                )
            ).scalars().all()
            if not members:
                return
            recent = (
                await db.execute(
                    select(Memory.id).where(
                        Memory.user_id == user_id,
                        Memory.character_id.in_(members),
                        Memory.source == "group",
                        Memory.created_at >= now_naive - timedelta(minutes=30),
                        # P3-3（2026-08-25）：按群节流——只被同一群的 30 分钟内群记忆抑制；
                        # 旧数据 group_id IS NULL 时按旧行为（不区分群，任意群记忆都抑制）。
                        or_(Memory.group_id == group_id, Memory.group_id.is_(None)),
                    ).limit(1)
                )
            ).scalar_one_or_none()
            if recent:
                return
            name_map = {}
            cids = [r.get("character_id") for r in (replies or []) if r.get("character_id")]
            if cids:
                _cr = await db.execute(select(AICharacter.id, AICharacter.name).where(AICharacter.id.in_(cids)))
                name_map = {row[0]: row[1] for row in _cr.all()}
        entries = build_group_memory_entries(user_content, replies, name_map)
        if not entries:
            return
        from app.memory.service import save_memory
        for member_id in members:
            for e in entries:
                sp_id = user_id if e["speaker_type"] == "user" else e["speaker_id"]
                await save_memory(
                    user_id=user_id, character_id=member_id,
                    memory_type="event", content=e["content"][:300],
                    title="家庭群聊", importance=40.0,
                    sub_type="group", source="group", group_id=group_id,
                    speaker_type=e["speaker_type"], speaker_id=sp_id,
                    epistemic_status="FACT",
                    skip_dedup=True,
                )
        # #72 PR-C P2（2026-09-15）：群共享记忆双轨接线——本轮落库后把一轮群聊聚合为 1 条
        # 群共享事件（append_group_event 自带 group_cognition_on() 总闸 + 失败静默；关 flag 时零行为变化）。
        try:
            from app.memory.group_memory import append_group_event
            await append_group_event(
                group_id=group_id, user_id=user_id, round_id=None,
                user_content=user_content, replies=replies, name_map=name_map,
            )
        except Exception:
            pass
        # #72 PR-C P3（2026-09-15）：逐角色认知生成调度（两级闸内才触发，不阻塞主回复）。
        # 以「发射后不管」后台协程异步生成（spawn_background 持强引用防 GC、异常静默）；
        # 关 flag / 群未开 cognition_enabled → group_cognition_enabled_for 直接短路，零 DB 查询、零行为变化。
        try:
            from app.memory.group_memory import group_cognition_enabled_for, generate_char_cognitions
            from app.utils.async_tasks import spawn_background
            if await group_cognition_enabled_for(group_id):
                topic_key = f"g{group_id}:u{user_id}:{(user_content or '').strip()[:60]}"
                spawn_background(generate_char_cognitions(
                    group_id=group_id, user_id=user_id, user_content=user_content,
                    replies=replies, name_map=name_map, round_id=None, topic_key=topic_key,
                ))
        except Exception:
            pass
        _logger.info("Group memory saved: group=%d members=%d entries=%d", group_id, len(members), len(entries))
    except Exception as e:
        _logger.warning("Group memory save failed: %s", e)


def _trace_group_reply(group_id: int, user_id: int, replies: list, ok: bool, latency_ms: int) -> None:
    """群聊角色回应 → AgentTask trace（Phase I：可观测群聊 AI 行为；只写不读，失败静默）。

    （2026-11-12 常驻化退役 flag `agent_trace_group`：恒记录，不再提供回退开关。）
    """
    try:
        from app.agent import trace as _trace
        _trace.enqueue_task_log(
            task_id=_trace.new_task_id(),
            character_id=None,
            user_id=user_id,
            session_id=None,
            trigger="group_chat",
            route="group_chat",
            steps_json=json.dumps([
                {"action": "group_reply", "group_id": group_id,
                 "replies": [r.get("character_id") for r in replies if r.get("character_id")],
                 "ok": ok},
            ], ensure_ascii=False),
            llm_calls=1 if ok else 0,
            tool_calls=0,
            latency_ms=latency_ms,
            status="ok" if ok else "error",
            error=None if ok else "群聊回应生成失败",
        )
    except Exception:
        pass


def _accept_group_batch(turn: GroupTurn, raw: str, speaker_ids: set[int]) -> None:
    """只接收本轮候选人的首条有效发言。缺一项不丢掉整批其他角色的回复。"""
    raw = raw.strip()
    if raw.startswith("```"):
        raw = raw.strip("`").removeprefix("json")
    data = json.loads(raw)
    for reply in data.get("replies") or []:
        if not isinstance(reply, dict) or not isinstance(reply.get("content"), str):
            continue
        try:
            cid = int(reply.get("character_id"))
        except (ValueError, TypeError):
            continue
        text = reply["content"].strip()
        if cid in speaker_ids and len(text) <= 200:
            turn.accept(cid, text)


def _spoken_lines(turn: GroupTurn, char_map: dict) -> str:
    return "\n".join(f"[{char_map[r['character_id']].name}] {r['content']}" for r in turn.replies)


async def _generate_replies(db: AsyncSession, group_id: int, user_content: str, user_name: str,
                            user_id: int | None = None, *, current_message_id: int | None = None) -> list[dict]:
    """选择发言者，再按开关逐人生成或批量生成回复。

    Phase 3（2026-08-14）：@名字 → 被 @ 角色必须回应；角色八维状态注入（状态联动）
    """
    member_rows = (
        await db.execute(
            select(ChatGroupMember).where(ChatGroupMember.group_id == group_id)
        )
    ).scalars().all()
    if not member_rows:
        return []
    # 真实 DB 返回 ChatGroupMember 对象；测试假库可能返回裸 id → 用 getattr 兼容（muted 缺省 False）
    members = [getattr(m, "character_id", m) for m in member_rows]
    muted_ids = {getattr(m, "character_id", m) for m in member_rows if getattr(m, "muted", False)}
    cr = await db.execute(select(AICharacter).where(AICharacter.id.in_(members), AICharacter.is_active.is_(True)))
    chars = cr.scalars().all()
    if not chars:
        return []
    char_map = {c.id: c for c in chars}

    # Phase 3：用户 @ 的目标必须回应
    at_chars = []
    for n in _parse_at_names(user_content):
        hit = next(
            (c for c in chars if c.name == n or (len(n) >= 2 and (c.name.startswith(n) or n in c.name))),
            None,
        )
        if hit is not None and hit not in at_chars:
            at_chars.append(hit)

    # F1（2026-08-18）：用户 @ 角色数超上限时告警但不裁减（被 @ 必须回应合规优先；当前群成员 2-3 人实际不会触发）
    if len(at_chars) > MAX_GROUP_SPEAKERS:
        _logger.warning("group at exceeds MAX_GROUP_SPEAKERS: %d (max=%d)", len(at_chars), MAX_GROUP_SPEAKERS)

    # L1（2026-08-25）：三层漏斗选回应者——①@ 必回 + ②talkativeness 概率激活 + ③随机兜底，≤MAX_GROUP_SPEAKERS。
    # 静音角色不参与自动选择（被 @ 仍强制回）。
    speakers = _select_speakers(chars, at_chars, muted_ids=muted_ids)
    if not speakers:
        return []
    speaker_ids = {c.id for c in speakers}

    # 两条生成路径共享群聊判重规则，按账号的开关选路。
    # 开=逐角色 build_context 注入世界认知（知识不串线：角色只知道自己记忆+群里公开信息），
    # 经 app/agent/runtime.py 薄封装生成；异常回退旧链路兜底。
    try:
        from app.application.flag_service import resolve_flag
        if await resolve_flag("agent_loop_group_chat", user_id):
            return await _generate_replies_runtime(
                db, group_id, user_content, user_name, user_id,
                chars=chars, char_map=char_map,
                speakers=speakers, at_chars=at_chars, current_message_id=current_message_id,
            )
    except Exception as e:
        _logger.warning("Group replies runtime failed, fallback to legacy: %s", type(e).__name__)

    char_lines = []
    for c in chars:
        desc = "；".join(x for x in [c.name, c.personality, c.chat_style] if x)
        char_lines.append(f"- {c.id}：{desc}")
    # 成员描述列全体（LLM 才知道谁在群里），回应约束在 speakers
    members_text = "\n".join(char_lines)
    turn = await load_group_turn(db, group_id, user_message=user_content, before_id=current_message_id)
    context = turn.history(char_map, user_name)

    # Phase 3：状态联动（只注入本轮回应者）
    state_lines = []
    for c in speakers:
        _sl = await _state_line(c)
        if _sl:
            state_lines.append(_sl)
    state_text = "\n".join(state_lines) or "（状态正常）"
    at_hint = ""
    if at_chars:
        at_hint = f"用户 @ 了：{'、'.join(c.name for c in at_chars)}——这些角色必须回应。\n"

    prompt = (
        f"这是一个家庭群聊，成员包括：\n{members_text}\n\n"
        f"最近群聊记录：\n{context}\n\n"
        f"用户{user_name}现在说：{user_content}\n\n"
        f"{at_hint}"
        f"角色当前状态：\n{state_text}\n\n"
        f"请从以上成员中选择 1-{max(MAX_GROUP_SPEAKERS, len(at_chars))} 个最可能回应的角色。"
        f"只允许以下编号开口：{[c.id for c in speakers]}，被 @ 的角色优先且必须回应，每人最多一条。\n"
        f"{turn.guidance}按各自性格与状态口语化回应，长短自然，不要提及'AI/群聊'，不要互相@。\n"
        "重要——多人回应时按真实对话顺序排列（数组顺序即发言顺序）：\n"
        "1. 第一个回应的人针对用户的话说；\n"
        "2. 之后每个回应的人要自然承接上一位说的话（可以同意、追问、打趣、岔开，但要接得上，不能自说自话）；\n"
        "3. 回应之间不能互相矛盾（例如不要两个人同时说'我来做饭'；也不要 A 邀约 B 答应后 C 又说 B 不答应）。\n"
        "知识边界（必须遵守）：\n"
        "每个角色只能知道上面'最近群聊记录'里公开出现的信息；\n"
        "用户私下只跟某个角色说过的事、或某角色私下的记忆，其他角色并不知道——\n"
        "不要替任何角色说出它不可能知道的私事，除非该信息已经在群里被公开提起过。\n"
        "认知状态规则：提到推测/猜测要用“可能、我觉得、也许”等不确定语气；提到计划（如“打算去、准备做”）不能说成已经做完。\n"
        "指代规则：每个角色只能用“我”自称，提到其他角色必须直接用名字（如“小丽”），禁止用“他/她”等模糊指代。\n"
        '只输出 JSON：{"replies": [{"character_id": 1, "content": "..."}]}'
    )
    from app.agent.llm_client import chat_completion
    from app.agent.llm_options import EmptyCompletionError
    required = {c.id for c in at_chars}
    allowed = speaker_ids
    for attempt in range(2):
        try:
            text = await chat_completion(
                messages=[
                    {"role": "system", "content": "你是一个输出 JSON 的助手，直接输出 JSON，不要多余文字。"},
                    {"role": "user", "content": prompt},
                ],
                temperature=0.85,
                max_tokens=400,
                task="message",
                user_id=user_id,
            )
            _accept_group_batch(turn, text or "", allowed)
        except EmptyCompletionError:
            _logger.warning("Group replies: empty completion group=%d", group_id)
            break
        except Exception as e:
            _logger.warning("Group replies generation failed attempt=%d type=%s", attempt + 1, type(e).__name__)
        missing = required - turn.spoken
        if turn.replies and not missing:
            break
        # 沿用原有的一次重试额度。已有发言保留，补答时不重做整轮。
        allowed = missing or speaker_ids
        prompt += (f"\n已有人先说了：{_spoken_lines(turn, char_map) or '暂无'}。"
                   f"仅补充编号 {sorted(allowed)} 的有效发言，换一个具体角度，不能复述已有的话。")
    return turn.replies


async def _run_group_speaker(request: dict, public: str) -> str:
    """单人失败不重跑其他角色，也不丢弃已通过的发言。"""
    from app.agent.runtime import run_social_reply

    try:
        result = await run_social_reply(
            **request, extra_system=[{"role": "system", "content": public}],
        )
        if result.get("status") == "ok":
            return (result.get("text") or "").strip()[:200]
        _logger.info("Group speaker skipped char=%d status=%s", request["character_id"], result.get("status"))
    except Exception as e:
        _logger.warning("Group speaker failed char=%d type=%s", request["character_id"], type(e).__name__)
    return ""


async def _generate_replies_runtime(
    db: AsyncSession, group_id: int, user_content: str, user_name: str,
    user_id: int | None, *, chars, char_map, speakers, at_chars, current_message_id: int | None = None,
) -> list[dict]:
    """统一 Runtime 群聊回应（按账号的 agent_loop_group_chat 选路）：

    - 每个回应角色独立 build_context（世界认知/记忆/群聊动态按角色注入）→ 知识不串线：
      角色只知道自己的记忆与群里公开说过的信息，看不到其他角色的私事；
    - 群公开上下文（成员列表/最近群消息/@规则/状态联动/知识边界规则）作为共享 system 注入；
    - 逐角色生成并依次追加已生成回应（模拟真实发言顺序，后发言者自然承接、不重复不矛盾）；
    - 经统一 Runtime 薄封装（app/agent/runtime.py）：单次 LLM + 动作标记剥离；
      失败/空回应静默降级（该角色不回应），绝不编造成功。
    返回与旧链路同构的 [{"character_id": cid, "content": text}]。
    """
    # 轻量与完整上下文均保留角色自己的资料，群里只共享公开发言。
    from app.application.flag_service import resolve_flag
    light_context = await resolve_flag("agent_social_light_context", user_id)

    # #72 PR-C P2（2026-09-15）：群共享记忆注入公开上下文——所有角色看到同一份群里确认发生过的
    # FACT。受两级闸 group_cognition_enabled_for（关=不取不注入，与现状逐字节一致）；异常静默不阻塞主回复。
    shared_memory: list[str] = []
    try:
        from app.memory.group_memory import group_cognition_enabled_for, recall_group_longterm
        if await group_cognition_enabled_for(group_id):
            shared_memory = await recall_group_longterm(group_id)
    except Exception:
        shared_memory = []

    turn = await load_group_turn(db, group_id, user_message=user_content, before_id=current_message_id)
    group_context = turn.history(char_map, user_name)
    shared_memory = turn.distinct_facts(shared_memory, char_map)
    members_text = "、".join(c.name for c in chars)
    at_hint = ""
    if at_chars:
        at_hint = f"用户 @ 了：{'、'.join(c.name for c in at_chars)}——这些角色必须回应。\n"

    repair = None
    required = {c.id for c in at_chars}
    for c in speakers:
        try:
            _sl = await _state_line(c)
        except Exception:
            _sl = ""
        state_text = _sl or "（状态正常）"
        public = (
            f"【家庭群聊】你是{c.name}，只写自己的发言。群成员：{members_text}。\n"
            f"当前发言用户：{user_name}。请回应本轮用户消息。\n\n"
            f"最近群聊记录：\n{group_context}\n\n"
            f"{at_hint}"
            f"角色当前状态：\n{state_text}\n\n"
            f"用自己的口吻简短回答，长短自然，不要提及'AI/群聊'，不要互相@。{turn.guidance}\n"
            "知识边界（必须遵守）：你只知道'最近群聊记录'里公开出现的信息和你自己私下与用户的记忆；"
            "用户私下只跟别的角色说过的事、或别的角色私下的记忆，你不知道——不要替任何角色说出它不可能知道的私事。\n"
            "认知状态规则：提到推测/猜测用'可能、我觉得、也许'；提到计划（如'打算去、准备做'）不能说成已经做完。\n"
            "指代规则：用'我'自称，提到其他角色必须直接用名字（如'小丽'），禁止用'他/她'等模糊指代。\n"
            "不要输出任何动作标记（如 [SEARCH]/[GEN_IMAGE]/[CAL_NOTE]/[MEMO]/【状态更新】），直接输出要说的话。"
        )
        if shared_memory:
            public += (
                "\n\n【群共同记忆】（群里大家都确认发生过的事，以这些事实为准，不要与它们矛盾）\n"
                + "\n".join(shared_memory)
            )
        base_public = public
        if turn.replies:
            public += ("\n\n已有人先说了：\n" + _spoken_lines(turn, char_map)
                       + "\n从上一位没谈到的角度接话，可以补充细节、提出不同想法或追问。")
        else:
            public += "\n你先回应用户这次说的事。"
        request = dict(
            character_id=c.id, user_id=user_id, session_id=None, user_message=user_content,
            lang="zh", max_text=200, group_id=group_id, group_shared_fact=bool(shared_memory),
            save_memory=False, light_context=light_context,
        )
        text = await _run_group_speaker(request, public)
        if not text:
            continue
        if not turn.accept(c.id, text) and (repair is None or (
            c.id in required and repair[0]["character_id"] not in required
        )):
            repair = (request, base_public)

    # 只在全员复读或被点名者撞句时补答一次。单独重建该角色的上下文，避免串用私有信息。
    if repair and (not turn.replies or repair[0]["character_id"] in required):
        request, public = repair
        public += ("\n本轮已发言：\n" + (_spoken_lines(turn, char_map) or "暂无")
                   + "\n上一版重复了群里说过的话。请针对用户的问题换个角度，只说一点新的具体内容。")
        turn.accept(request["character_id"], await _run_group_speaker(request, public))
    return turn.replies


_GAME_ALIASES = {
    "undercover": "undercover", "谁是卧底": "undercover",
    "werewolf": "werewolf", "狼人杀": "werewolf",
    "liars_bar": "liars_bar", "骗子酒馆": "liars_bar",
    "turtle_soup": "turtle_soup", "海龟汤": "turtle_soup",
    "truth_or_dare": "truth_or_dare", "真心话大冒险": "truth_or_dare",
    "twenty_q": "twenty_q", "猜词20问": "twenty_q", "猜词": "twenty_q",
}


async def _group_active_chars(db: AsyncSession, group_id: int) -> list:
    """返回群里活跃的 AI 角色列表。"""
    rows = (await db.execute(
        select(ChatGroupMember.character_id).where(ChatGroupMember.group_id == group_id)
    )).scalars().all()
    if not rows:
        return []
    from app.models.character import AICharacter as _AC
    chars = (await db.execute(
        select(_AC).where(_AC.id.in_(rows), _AC.is_active.is_(True))
    )).scalars().all()
    return list(chars)


async def _handle_play_command(db: AsyncSession, group_id: int, content: str,
                               user_name: str, user_id: int, msg) -> dict:
    """处理 /play 命令：解析游戏 → 校验人数 → 创建群游戏会话 → 镜像 GM 播报进群。

    用户 /play 后不再走普通群聊回复。非法游戏名/人数不足返回群聊提示（不报 500）。
    """
    from app.games import list_games, engine_for
    from app.application.game_service import (
        _create_session_in_db, _mirror_to_group as _mirror, _resume_ai_turns,
    )
    from app.utils.async_tasks import spawn_background as _spawn_background

    arg = (content[len("/play"):] or "").strip()
    group_chars = await _group_active_chars(db, group_id)
    group_count = len(group_chars)
    gm = {g["game_type"]: g for g in list_games()}

    # 解析游戏类型
    game_type = None
    if arg:
        game_type = _GAME_ALIASES.get(arg.lower()) or _GAME_ALIASES.get(arg)
        if game_type is None:
            return await _play_reply(db, msg, user_name,
                               "没听懂要玩哪个游戏，试试 /play 狼人杀、/play werewolf 或 /play 骗子酒馆。")
    else:
        # /play 默认：随机一个能容纳当前群成员人数的多人游戏
        candidates = [g["game_type"] for g in list_games()
                      if g["player_mode"] == "multi" and g["needs_gm"]
                      and g["min_players"] <= group_count <= g["max_players"]]
        game_type = random.choice(candidates) if candidates else None
    if game_type is None:
        return await _play_reply(db, msg, user_name, "当前群成员不足以开局，试试 /play 狼人杀 或先多拉几个角色。")

    meta = gm.get(game_type) or engine_for(game_type)(None).meta()
    if not (meta["min_players"] <= group_count <= meta["max_players"]):
        return await _play_reply(
            db, msg, user_name,
            f"「{meta['name']}」需要 {meta['min_players']}-{meta['max_players']} 名玩家，当前群成员 {group_count} 人。",
        )

    # 创建群游戏会话（玩家=群内活跃 AI 角色，用户观战）
    char_ids = [c.id for c in group_chars]
    try:
        session, engine = await _create_session_in_db(
            db, user_id=user_id, game_type=game_type,
            player_ids=char_ids, spectator_ids=[], user_as_player=False,
            group_id=group_id, trigger="user_initiated",
        )
    except ValueError as e:
        return await _play_reply(db, msg, user_name, str(e))

    # 镜像 GM 初始播报进群（msg_type=game_event）
    for ev in engine.all_events_ordered():
        if ev.get("visibility", "public") == "public":
            await _mirror(db, engine, session, ev)
    await db.commit()

    # 首个行动者是 AI 时触发自动续跑
    ts = engine.current_turn_seat()
    if ts is not None and engine.is_ai(ts):
        _spawn_background(_resume_ai_turns(session.id))

    _logger.info("group /play started group=%d game=%s session=%d players=%d",
                 group_id, game_type, session.id, len(char_ids))
    return {
        "user_message": {
            "id": msg.id, "sender_type": "user", "character_id": None,
            "sender_name": user_name, "content": msg.content,
            "created_at": msg.created_at.isoformat(),
        },
        "replies": [],
        "game": {"session_id": session.id, "game_type": game_type,
                 "name": meta["name"], "player_mode": meta["player_mode"],
                 "player_count": len(char_ids)},
        "notice": f"🎮 已开启「{meta['name']}」，角色们开始啦！",
    }


async def _play_reply(db: AsyncSession, msg, user_name: str, notice: str) -> dict:
    """人数不足/非法游戏名：写入群提示消息并返回（不报 500）。"""
    try:
        db.add(ChatGroupMessage(
            group_id=msg.group_id, sender_type="ai", character_id=None,
            content=notice[:200], msg_type="game_event",
        ))
        await db.commit()
    except Exception:
        await db.rollback()
    return {
        "user_message": {
            "id": msg.id, "sender_type": "user", "character_id": None,
            "sender_name": user_name, "content": msg.content,
            "created_at": msg.created_at.isoformat(),
        },
        "replies": [], "game": None, "notice": notice,
    }


async def create_group(
    db: AsyncSession,
    data: dict,
    user_id: int,
    lang: str,
):
    """创建家庭群聊（name + character_ids，至少 2 个本人角色）"""
    name = str(data.get("name") or "").strip() or "家庭群聊"
    try:
        _raw_ids = data.get("character_ids") or []
        char_ids = [int(x) for x in _raw_ids]
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail=tr_lang(lang, "invalid_character_id"))
    char_ids = list(dict.fromkeys(cid for cid in char_ids if cid > 0))
    if len(char_ids) < MIN_MEMBERS:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_min_two"))
    if len(char_ids) > MAX_MEMBERS:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_max_members", max=MAX_MEMBERS))
    # 校验角色归属
    cr = await db.execute(
        select(AICharacter.id).where(AICharacter.id.in_(char_ids), AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)))
    )
    owned = {row[0] for row in cr.all()}
    if owned != set(char_ids):
        raise HTTPException(status_code=400, detail=tr_lang(lang, "chat_group_foreign_char"))

    group = ChatGroup(user_id=user_id, name=name)
    db.add(group)
    await db.flush()
    for cid in char_ids:
        db.add(ChatGroupMember(group_id=group.id, character_id=cid))
    await db.commit()
    await db.refresh(group)
    return {"id": group.id, "name": group.name}


async def list_groups(
    db: AsyncSession,
    user_id: int,
):
    """群列表（含成员角色名；账号独立 P1：本账号租户内共享、跨家庭隔离）"""
    groups = (
        await db.execute(
            select(ChatGroup).where(ChatGroup.user_id.in_(await tenant_scope_ids(db, user_id))).order_by(ChatGroup.id.desc())
        )
    ).scalars().all()
    items = []
    for g in groups:
        names = await _member_names(db, g.id)
        # L1 群控（2026-08-25）：成员带 muted 供前端气泡显示静音/取消
        mrows = (await db.execute(
            select(ChatGroupMember).where(ChatGroupMember.group_id == g.id)
        )).scalars().all()
        muted_map = {getattr(m, "character_id", m): bool(getattr(m, "muted", False)) for m in mrows}
        items.append({
            "id": g.id,
            "name": g.name,
            "members": [{"id": cid, "name": n, "muted": muted_map.get(cid, False)} for cid, n in names.items()],
            "created_at": g.created_at.isoformat(),
        })
    return {"items": items, "total": len(items)}


async def add_members(
    db: AsyncSession,
    group_id: int,
    data: dict,
    user_id: int,
    lang: str,
):
    """拉群：把角色加进群（仅本人角色，去重，最多 MAX_MEMBERS 人）"""
    await _owned_group(db, group_id, user_id, lang)
    try:
        _raw_ids = data.get("character_ids") or []
        char_ids = [int(x) for x in _raw_ids]
    except (TypeError, ValueError):
        raise HTTPException(status_code=400, detail=tr_lang(lang, "invalid_character_id"))
    char_ids = list(dict.fromkeys(cid for cid in char_ids if cid > 0))
    if not char_ids:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_min_two"))
    cr = await db.execute(
        select(AICharacter.id).where(AICharacter.id.in_(char_ids), AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)))
    )
    owned = {row[0] for row in cr.all()}
    if owned != set(char_ids):
        raise HTTPException(status_code=400, detail=tr_lang(lang, "chat_group_foreign_char"))
    existing = (await db.execute(
        select(ChatGroupMember.character_id).where(ChatGroupMember.group_id == group_id)
    )).scalars().all()
    existing_set = set(existing)
    new_ids = [cid for cid in char_ids if cid not in existing_set]
    if not new_ids:
        return {"added": [], "members": len(existing)}
    if len(existing_set) + len(new_ids) > MAX_MEMBERS:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_max_members", max=MAX_MEMBERS))
    for cid in new_ids:
        db.add(ChatGroupMember(group_id=group_id, character_id=cid))
    await db.commit()
    return {"added": new_ids, "members": len(existing_set) + len(new_ids)}


async def remove_member(
    db: AsyncSession,
    group_id: int,
    character_id: int,
    user_id: int,
    lang: str,
):
    """移除角色（群至少保留 2 个成员）"""
    await _owned_group(db, group_id, user_id, lang)
    existing = (await db.execute(
        select(ChatGroupMember.character_id).where(ChatGroupMember.group_id == group_id)
    )).scalars().all()
    if character_id not in existing:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "group_member_not_found"))
    if len(existing) <= MIN_MEMBERS:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_min_two"))
    await db.execute(
        delete(ChatGroupMember).where(
            ChatGroupMember.group_id == group_id,
            ChatGroupMember.character_id == character_id,
        )
    )
    await db.commit()
    return {"status": "ok", "members": len(existing) - 1}


async def update_member_mute(
    db: AsyncSession,
    group_id: int,
    character_id: int,
    data: dict,
    user_id: int,
    lang: str,
):
    """成员设置：静音/取消静音（muted 布尔，L1 群聊群控，2026-08-25）。

    静音角色不参与自动选择（被 @ 仍强制回）。仅本人群可操作；成员不存在 404。
    """
    await _owned_group(db, group_id, user_id, lang)
    member = (await db.execute(
        select(ChatGroupMember).where(
            ChatGroupMember.group_id == group_id,
            ChatGroupMember.character_id == character_id,
        )
    )).scalar_one_or_none()
    if member is None:
        raise HTTPException(status_code=404, detail=tr_lang(lang, "group_member_not_found"))
    member.muted = data.get("muted") is True
    await db.commit()
    return {"status": "ok", "character_id": character_id, "muted": member.muted}


async def delete_group(
    db: AsyncSession,
    group_id: int,
    user_id: int,
    lang: str,
):
    """删除群：级联成员/消息/群记忆；群游戏对局与群内沉淀的个人记忆脱离群（本体都保留）。"""
    await _owned_group(db, group_id, user_id, lang)
    # 1) 群记忆随群删除（group_memories.group_id → DB 兜底 CASCADE）
    await db.execute(delete(GroupMemory).where(GroupMemory.group_id == group_id))
    # 2) 群对局脱离群（置空 group_id，GameSession 本体保留作历史对局；DB 兜底 SET NULL）
    await db.execute(
        update(GameSession).where(GameSession.group_id == group_id).values(group_id=None)
    )
    # 3) D-5（2026-09-27 派单）：群内沉淀到个人记忆的指针同样脱群。memories.group_id 是**无外键**
    #    的节流标记列（models/memory/__init__.py:30），群没了指针还挂着 → 按群节流/分组展示的读
    #    路径会拿到查无此群的 id，且 PRAGMA foreign_key_check 永远查不出来。记忆本体属于角色/用户
    #    （群只是标签）⇒ 置 NULL 不删行；NULL 正是该列文档化的「非群聊」取值，与第 2 步同范式。
    await db.execute(update(Memory).where(Memory.group_id == group_id).values(group_id=None))
    # 4) 既有：成员 / 消息 / 群
    await db.execute(delete(ChatGroupMember).where(ChatGroupMember.group_id == group_id))
    await db.execute(delete(ChatGroupMessage).where(ChatGroupMessage.group_id == group_id))
    await db.execute(delete(ChatGroup).where(ChatGroup.id == group_id))
    await db.commit()
    return {"status": "ok"}


async def list_mentions(
    db: AsyncSession,
    user_id: int,
    after_id: int = 0,
):
    """@我的才弹：返回用户 @ 角色后该角色的回应（notify_user=1 且 id>after_id，时间正序）"""
    gids = select(ChatGroup.id).where(ChatGroup.user_id.in_(await tenant_scope_ids(db, user_id)))
    rows = (
        await db.execute(
            select(
                ChatGroupMessage.id,
                ChatGroupMessage.group_id,
                ChatGroupMessage.character_id,
                ChatGroupMessage.content,
                ChatGroupMessage.created_at,
            )
            .where(
                ChatGroupMessage.group_id.in_(gids),
                ChatGroupMessage.notify_user == 1,
                ChatGroupMessage.id > after_id,
            )
            .order_by(ChatGroupMessage.id.asc())
        )
    ).mappings().all()
    if not rows:
        return {"items": [], "total": 0}
    gmap = {}
    _grows = (await db.execute(
        select(ChatGroup.id, ChatGroup.name).where(ChatGroup.id.in_({r["group_id"] for r in rows}))
    )).all()
    gmap = {row[0]: (row[1] or "家庭群聊") for row in _grows}
    cmap = {}
    _cids = {r["character_id"] for r in rows if r["character_id"]}
    if _cids:
        _crows = (await db.execute(
            select(AICharacter.id, AICharacter.name, AICharacter.avatar_url).where(AICharacter.id.in_(_cids))
        )).all()
        cmap = {row[0]: {"name": row[1], "avatar": (row[2] or "")} for row in _crows}
    items = [
        {
            "id": r["id"],
            "group_id": r["group_id"],
            "group_name": gmap.get(r["group_id"], "家庭群聊"),
            "character_id": r["character_id"],
            "sender_name": cmap.get(r["character_id"], {}).get("name", "") if r["character_id"] else "",
            "sender_avatar": cmap.get(r["character_id"], {}).get("avatar") or None if r["character_id"] else None,
            "content": r["content"],
            "created_at": r["created_at"].isoformat(),
        }
        for r in rows
    ]
    return {"items": items, "total": len(items)}


async def upload_file(
    db: AsyncSession,
    group_id: int,
    file,
    user_id: int,
    lang: str,
):
    """保存群文件并落库；文件二进制走既有白名单/大小限制，不进入群上下文。"""
    await _owned_group(db, group_id, user_id, lang)
    fname = (getattr(file, "filename", None) or "").strip()
    if not fname:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "file_name_empty"))
    url = await save_file(file, f"groups/{group_id}", lang)
    rel = url.removeprefix("/uploads/").lstrip("/")
    try:
        size = os.path.getsize(str(UPLOAD_DIR / rel))
    except OSError:
        size = None
    msg = ChatGroupMessage(
        group_id=group_id,
        sender_type="user",
        content=fname,
        file_url=url,
        file_name=fname,
        file_size=size,
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)
    return {
        "message": {
            "id": msg.id,
            "group_id": group_id,
            "sender_type": "user",
            "character_id": None,
            "sender_name": "你",
            "sender_avatar": None,
            "content": msg.content,
            "file_url": msg.file_url,
            "file_name": msg.file_name,
            "file_size": msg.file_size,
            "created_at": msg.created_at.isoformat(),
        }
    }


async def list_messages(
    db: AsyncSession,
    group_id: int,
    user_id: int,
    lang: str,
    limit: int = 100,
):
    """群消息（时间正序）"""
    await _owned_group(db, group_id, user_id, lang)
    limit = max(1, min(limit, 300))
    rows = (
        await db.execute(
            select(
                ChatGroupMessage.id,
                ChatGroupMessage.sender_type,
                ChatGroupMessage.character_id,
                ChatGroupMessage.content,
                ChatGroupMessage.file_url,
                ChatGroupMessage.file_name,
                ChatGroupMessage.file_size,
                ChatGroupMessage.notify_user,
                ChatGroupMessage.created_at,
            )
            .where(ChatGroupMessage.group_id == group_id)
            .order_by(ChatGroupMessage.id.desc())
            .limit(limit)
        )
    ).mappings().all()
    rows = list(reversed(rows))
    names = await _member_names(db, group_id)
    # 头像（2026-08-14）：群消息带 sender_avatar 供前端显示角色头像
    avatars: dict[int, str] = {}
    try:
        cids = {r["character_id"] for r in rows if r["character_id"]}
        if cids:
            _cr = await db.execute(
                select(AICharacter.id, AICharacter.avatar_url).where(AICharacter.id.in_(cids))
            )
            avatars = {row[0]: (row[1] or "") for row in _cr.all()}
    except Exception:
        pass
    items = [
        {
            "id": r["id"],
            "sender_type": r["sender_type"],
            "character_id": r["character_id"],
            "sender_name": names.get(r["character_id"], "") if r["character_id"] else "你",
            "sender_avatar": avatars.get(r["character_id"]) if r["character_id"] else None,
            "content": r["content"],
            "file_url": r["file_url"],
            "file_name": r["file_name"],
            "file_size": r["file_size"],
            "notify_user": r["notify_user"],
            "created_at": r["created_at"].isoformat(),
        }
        for r in rows
    ]
    return {"items": items, "total": len(items)}


async def send_message(
    db: AsyncSession,
    group_id: int,
    data: dict,
    user_id: int,
    lang: str,
):
    """用户发言 → 落库 → 生成多角色回应（单次 LLM）"""
    await _owned_group(db, group_id, user_id, lang)
    content = str(data.get("content") or "").strip()
    if not content or len(content) > 500:
        raise HTTPException(status_code=400, detail=tr_lang(lang, "group_msg_empty"))

    msg = ChatGroupMessage(group_id=group_id, sender_type="user", content=content)
    db.add(msg)
    await db.commit()
    await db.refresh(msg)

    user_name = ""
    try:
        from app.models.user import User
        u = await db.get(User, user_id)
        user_name = (u.nickname if u and u.nickname else (u.username if u else "")) or "用户"
    except Exception:
        user_name = "用户"

    # 群聊游戏 Phase 2：/play 命令入口（不走普通群聊回复）
    if content.startswith("/play"):
        return await _handle_play_command(db, group_id, content, user_name, user_id, msg)

    _t0 = time.monotonic()
    replies = await _generate_replies(
        db, group_id, content, user_name, user_id=user_id, current_message_id=msg.id,
    )
    # Phase I：群聊角色回应 → AgentTask trace（只写不读；失败静默）
    try:
        _trace_group_reply(group_id, user_id, replies, bool(replies), int((time.monotonic() - _t0) * 1000))
    except Exception:
        pass
    # 群成员名字 + 头像（2026-08-15：返回给前端直接显示，避免 sender_name 兜底成"角色"）
    _names = await _member_names(db, group_id)
    _avatars: dict[int, str] = {}
    try:
        _cids = {r["character_id"] for r in replies if r.get("character_id")}
        if _cids:
            _cr = await db.execute(
                select(AICharacter.id, AICharacter.avatar_url).where(AICharacter.id.in_(_cids))
            )
            _avatars = {row[0]: (row[1] or "") for row in _cr.all()}
    except Exception:
        pass
    # @我的才弹：用户 @ 了某角色 → 该角色的回应 notify_user=1（前端轮询 /mentions 弹通知）
    at_cids: set[int] = set()
    if _parse_at_names(content):
        try:
            _all_members = (await db.execute(
                select(ChatGroupMember.character_id).where(ChatGroupMember.group_id == group_id)
            )).scalars().all()
            if _all_members:
                _mrows = (await db.execute(
                    select(AICharacter.id, AICharacter.name).where(AICharacter.id.in_(_all_members))
                )).all()
                _mnames = {row[1]: row[0] for row in _mrows}
                for _n in _parse_at_names(content):
                    _hit = next(
                        (cid for cname, cid in _mnames.items()
                         if cname == _n or (len(_n) >= 2 and (cname.startswith(_n) or _n in cname))),
                        None,
                    )
                    if _hit is not None:
                        at_cids.add(_hit)
        except Exception:
            pass

    ai_msgs = []
    for r in replies:
        am = ChatGroupMessage(
            group_id=group_id, sender_type="ai", character_id=r["character_id"], content=r["content"],
        )
        if am.character_id in at_cids:
            am.notify_user = 1
        db.add(am)
        await db.flush()
        await db.refresh(am)
        ai_msgs.append({
            "id": am.id,
            "sender_type": "ai",
            "character_id": am.character_id,
            "sender_name": _names.get(am.character_id, "") if am.character_id else "角色",
            "sender_avatar": _avatars.get(am.character_id) if am.character_id else None,
            "content": am.content,
            "created_at": am.created_at.isoformat(),
            "notify_user": am.notify_user,
        })
    await db.commit()

    # 群记忆（Phase 3，2026-08-14）：异步把本轮群聊提炼为记忆（每群 30 分钟节流，失败静默）
    try:
        from app.utils.async_tasks import spawn_background as _spawn_background
        _spawn_background(_save_group_memory(group_id, user_id, content, ai_msgs))
    except Exception:
        pass

    return {
        "user_message": {
            "id": msg.id, "sender_type": "user", "character_id": None,
            "sender_name": user_name,
            "content": msg.content, "created_at": msg.created_at.isoformat(),
        },
        "replies": ai_msgs,
    }
