"""家庭群聊·角色主动冒泡（2026-08-15）

背景：群聊只有用户发言后才生成回应，角色从不主动说话。
方案：arbiter 事件源——群内最近一段时间无 AI 消息时，概率性选一个角色主动冒泡 1 句。

- collect_group_events：扫描用户所有群，空闲超时（默认 6h 无 AI 消息）且群内任一角色
  开启主动交流 → 概率（30s tick 下低概率）产出候选，绑定一个发言人
- run_group_active：LLM 生成 1 句话（结合最近群消息 + 发言人性格），落库为群消息
  （带 sender_name/sender_avatar，前端轮询拉到即显示）
- 「已发送」口径（E15，2026-09-29）：本通道按设计不受主动频控（arbiter 对 group_active
  早退、跳过每小时/最小间隔计数），发送时补写 ProactiveMessageLog 只为让其它通道的
  计数「看得见」它——不改任何闸门行为。
- 「每 tick 每群最多落地 1 条」（A34 批3，2026-10-07，B.3.5）：群内同秒出现 2 条 AI 冒泡
  （现场 chat_group_messages 2041/2043、2023/2025）。同秒多落的唯一来源是**双角色互聊**：
  采集侧每群每 tick 只产 1 个候选、arbiter 每角色每 tick 只成一条，所以只在落库侧收口——
  按 MAX_LANDS_PER_GROUP_TICK 截断（只落发起者第一句，其余轮次 INFO 留痕后丢弃，不排队顺延，
  避免跨 tick 补偿式刷屏）。只收紧落地条数，不改概率、不改空闲判定；生成侧只在 A34 尾
  （2026-10-13）改为「只请求发起者 1 条、预算 192」，协议（JSON schema / 解析 / 落库 / 闸③）不变。
"""
import json
import random
from datetime import timedelta

from sqlalchemy import select, func

from app.application.group_dialogue import load_group_turn
from app.db.database import async_session_factory
from app.models.chat import ChatGroup, ChatGroupMember, ChatGroupMessage
from app.models.character import AICharacter, ProactiveMessageLog, ProactiveSettings
from app.utils.logger import get_logger
from app.utils.timeutil import now_naive_utc, to_naive_utc

_logger = get_logger("scheduler.group_active")

GROUP_ACTIVE_TYPE = "group_active"
# 群内无 AI 消息超过此时长才有资格按每轮概率冒泡。
IDLE_HOURS = 6
PROBABILITY = 0.05
MAX_CHARS = 200
# A34 批3（2026-10-07，B.3.5）：每 tick 每群最多落地几条 AI 冒泡。
# 1 = 现场口径「一次冒泡只发一句」；互聊其余轮次 INFO 留痕后丢弃（不排队顺延，避免跨 tick 补偿式刷屏）。
MAX_LANDS_PER_GROUP_TICK = 1


async def _eligible_members(db, group_id: int, user_id: int, now) -> dict[int, AICharacter]:
    """采集和执行共用门槛，防止排队期间退群、禁言、开局或已有 AI 发言。"""
    from app.application.tenant_service import tenant_scope_ids
    from app.models.game import GameSession

    playing = await db.scalar(select(GameSession.id).where(
        GameSession.group_id == group_id, GameSession.status.in_(("created", "playing")),
    ).limit(1))
    if playing is not None:
        return {}
    last_ai = await db.scalar(select(func.max(ChatGroupMessage.created_at)).where(
        ChatGroupMessage.group_id == group_id, ChatGroupMessage.sender_type == "ai",
    ))
    if last_ai is not None and now - to_naive_utc(last_ai) <= timedelta(hours=IDLE_HOURS):
        return {}

    # 与加群使用相同的租户边界。没有主动配置时默认开启，显式关闭或静音均不代发。
    query = (
        select(AICharacter)
        .join(ChatGroupMember, AICharacter.id == ChatGroupMember.character_id)
        .join(ChatGroup, ChatGroup.id == ChatGroupMember.group_id)
        .outerjoin(ProactiveSettings, ProactiveSettings.character_id == AICharacter.id)
        .where(
            ChatGroup.id == group_id, ChatGroup.user_id == user_id,
            AICharacter.user_id.in_(await tenant_scope_ids(db, user_id)),
            AICharacter.is_active.is_(True), ChatGroupMember.muted.is_(False),
            ProactiveSettings.id.is_(None) | ProactiveSettings.enable_proactive.is_(True),
        )
    )
    return {char.id: char for char in (await db.scalars(query)).all()}


async def collect_group_events() -> list[dict]:
    """群空闲（无 AI 消息 > IDLE_HOURS）且有角色开主动 → 概率产出候选。"""
    try:
        now = now_naive_utc()
        async with async_session_factory() as db:
            groups = (await db.execute(
                select(ChatGroup).order_by(ChatGroup.id.desc())
            )).scalars().all()
            events = []
            for g in groups:
                members = await _eligible_members(db, g.id, g.user_id, now)
                if not members or random.random() > PROBABILITY:
                    continue
                speaker_id = random.choice(list(members))
                partners = [cid for cid in members if cid != speaker_id]
                # 群里只有一位可主动发言的角色时，也可以走单句分支。
                with_id = random.choice(partners) if partners else None
                events.append({
                    "type": GROUP_ACTIVE_TYPE,
                    "priority": 0.5,  # 低优先级，不抢占重要主动消息
                    "candidate": {
                        "character_id": speaker_id,
                        "group_id": g.id,
                        "user_id": g.user_id,
                        "with_id": with_id,
                    },
                })
            if events:
                _logger.info("Group active candidates: %d", len(events))
            return events
    except Exception as e:
        _logger.warning("collect_group_events failed: %s", e)
        return []


async def _pre_land_conflict(group_id: int, char_id: int, last_seen_id: int) -> str:
    """A40（A37 批 3，审计 §4 批 3 · C19 / I11）：落库前复检「这段时间里群里是否已有真人发言」。

    本通道是后台型（``BACKGROUND_TYPES``），按设计**豁免速率闸**（每小时上限/最小间隔/日配额，
    见模块头 E12/E15 口径）；但豁免只许豁免速率，**不许豁免新事件冲突**（不变量 I11）：
    群历史是在 ``run_group_active`` 开头读的（``:149-156``），中间还要跑一次 LLM，
    这期间用户如果在群里说了话，这条 AI 冒泡就变成"插不进用户那句话的自言自语"。
    判据只用一个单调量：**本次读到的群历史末尾那条 id 之后，是否又落了 ``sender_type='user'`` 的消息**
    （用 id 不用时间戳，避开 created_at 的秒级精度与跨连接时钟差）。

    两档 flag 默认关＝一次查询都不发（逐字节旧行为）。影子档命中只打 INFO、照常落地；
    实拦档命中返回原因串，调用方**直接 return False 且不写任何行**——没落地就没有 ProactiveMessageLog，
    也就不存在"跳过却标记已发送"（不变量 I3；本通道的"消费标记"就是那两条 add 的行）。
    读失败＝照落（fail-open）并把读失败写进 INFO（不变量 I5，发送侧不收紧）。
    """
    from app.scheduling import scheduler as engine

    shadow, enforce = engine.gate3_flags()
    if not (shadow or enforce):
        return ""
    try:
        # 另开一个会话读：外层 db 事务在 LLM 期间一直挂着，同一连接再查会读到自己的旧快照（WAL 下看不到别人新提交）
        async with async_session_factory() as _db:
            hit = (await _db.execute(
                select(ChatGroupMessage.id)
                .where(
                    ChatGroupMessage.group_id == group_id,
                    ChatGroupMessage.sender_type == "user",
                    ChatGroupMessage.id > last_seen_id,
                )
                .limit(1)
            )).scalars().first()
    except Exception as e:
        _logger.info("Group active 闸③复检读失败照落 group=%s: %s", group_id, e)
        return ""
    if hit is None:
        return ""
    _logger.info("Group active 闸③%s reason=human_spoke group=%d char=%d last_seen=%d%s",
                 "命中" if enforce else "（影子）", group_id, char_id, last_seen_id,
                 "" if enforce else "·照落")
    return "human_spoke" if enforce else ""


async def run_group_active(char_id: int, group_id: int, user_id: int,
                           with_id: int | None = None) -> bool:
    """请求发起者 1 条发言并落库（有搭档走 JSON 分支；无搭档退化为纯文本单句冒泡）。

    A34 批3（2026-10-07，B.3.5）：**每 tick 每群只落 1 条**（`MAX_LANDS_PER_GROUP_TICK`），
    其余轮次 INFO 留痕后丢弃；日志口径从 rounds 改为 lands，让「生成了几轮」与「落地了几条」不再混在一起。
    A34 尾（2026-10-13）：原先生成 2-4 轮、预算 512，落库只用第一句 ⇒ 生成侧改为**只请求发起者 1 条**
    （搭档只作背景、不要求代答），预算 512 → 192；JSON schema / 解析 / valid 遍历 / allowed / 截断日志 /
    闸③ 逐字不动，旧模型返回多条时仍照旧「只落 1 条 + INFO 留痕」＝兼容路径。
    """
    try:
        from app.agent.llm_client import chat_completion
        async with async_session_factory() as db:
            char_map = await _eligible_members(db, group_id, user_id, now_naive_utc())
            char = char_map.get(char_id)
            if char is None:
                return False
            partner = char_map.get(with_id) if with_id != char_id else None
            # 冲突检查覆盖所有类型的用户发言，判重与提示只看生成前的普通消息。
            _last_seen = await db.scalar(select(func.max(ChatGroupMessage.id)).where(
                ChatGroupMessage.group_id == group_id,
            )) or 0
            turn = await load_group_turn(db, group_id, before_id=_last_seen + 1)
            context = turn.history(char_map, "用户", count=8, width=60)

            if partner is None:
                # 退化为单句冒泡（无搭档）
                prompt = (
                    f"你在一个家庭群聊里，成员有：{'、'.join(c.name for c in char_map.values())}。\n"
                    f"最近群聊记录：\n{context}\n\n"
                    f"你是{char.name}（性格：{char.personality or '友善'}，聊天风格：{char.chat_style or '自然'}）。\n"
                    "你有点想大家了，主动在群里冒个泡说一句话（20-40 字，口语化、符合你的性格，"
                    f"像家人闲聊一样自然；不要说'AI''群聊'，不要@别人）。{turn.guidance}"
                )
                text = await chat_completion(
                    messages=[
                        {"role": "system", "content": "直接输出要说的话，不要加引号和标注。"},
                        {"role": "user", "content": prompt},
                    ],
                    temperature=0.9,
                    max_tokens=128,
                    task="message",
                    user_id=user_id, character_id=char_id,
                )
                text = (text or "").strip().strip('"').strip("'")
                if not turn.accept(char_id, text[:MAX_CHARS]):
                    return False
                text = turn.replies[0]["content"]
                if len(text) < 2:
                    return False
                if await _pre_land_conflict(group_id, char_id, _last_seen):
                    return False
                db.add(ChatGroupMessage(
                    group_id=group_id, sender_type="ai", character_id=char_id, content=text[:MAX_CHARS],
                ))
                meta = {"group_id": group_id}
                db.add(ProactiveMessageLog(
                    character_id=char_id,
                    session_id=None,
                    message_type=GROUP_ACTIVE_TYPE,
                    content=text[:500],
                    extra_meta=json.dumps(meta, ensure_ascii=False),
                ))
                await db.commit()
                _logger.info("Group active sent char=%d group=%d", char_id, group_id)
                return True

            # 双角色分支：单次 LLM 输出 JSON，只请求发起者 1 条（旧多条 JSON 仍按原样解析，见下方截断）
            prompt = (
                f"你在一个家庭群聊里，成员有：{'、'.join(c.name for c in char_map.values())}。\n"
                f"最近群聊记录：\n{context}\n\n"
                f"你是{char.name}（性格：{char.personality or '友善'}，聊天风格：{char.chat_style or '自然'}）。\n"
                f"{partner.name}（性格：{partner.personality or '友善'}，聊天风格：{partner.chat_style or '自然'}）也在群里。\n"
                "你有点想大家了，主动在群里冒个泡，只说一句话（像家人闲聊一样自然；"
                f"不要说'AI''群聊'，不要@别人）。{turn.guidance}\n"
                "只输出 JSON：{\"messages\": [{\"character_id\": 1, \"content\": \"...\"}]}。要求：\n"
                f"1. messages 里只放 1 条，就是你（发起者）开口那一句，不要替对方说话；\n"
                f"2. character_id 填 {char_id}（你）；\n"
                "3. 这一条 15-40 字，口语化、符合你的性格，自然承接上面的记录。"
            )
            text = await chat_completion(
                messages=[
                    {"role": "system", "content": "你是输出 JSON 的助手，直接输出 JSON，不要多余文字。"},
                    {"role": "user", "content": prompt},
                ],
                temperature=0.9,
                max_tokens=192,
                task="message",
                user_id=user_id, character_id=char_id,
            )
            raw = (text or "").strip()
            if raw.startswith("```"):
                raw = raw.strip("`")
                if raw.startswith("json"):
                    raw = raw[4:]
            try:
                data = json.loads(raw)
                msgs = data.get("messages") or []
            except Exception:
                msgs = []
            valid = []
            allowed = {char_id, with_id}
            for m in msgs:
                cid = int(m.get("character_id") or 0)
                content = str(m.get("content") or "").strip()
                if cid in allowed and content and len(content) <= MAX_CHARS:
                    valid.append((cid, content[:MAX_CHARS]))
            if not valid:
                _logger.warning("Group multi-chat: no valid messages group=%d", group_id)
                return False
            # A34 批3（B.3.5）：每 tick 每群最多落地 MAX_LANDS_PER_GROUP_TICK 条——
            # 生成侧已只请求发起者 1 条；截断保留作旧多条 JSON 的兼容闸（只落第一句，其余 INFO 留痕
            # 后丢弃，不顺延到下个 tick）。
            if len(valid) > MAX_LANDS_PER_GROUP_TICK:
                dropped = valid[MAX_LANDS_PER_GROUP_TICK:]
                _logger.info(
                    "Group multi-chat trimmed char=%d group=%d keep=%d drop=%d",
                    char_id, group_id, MAX_LANDS_PER_GROUP_TICK, len(dropped),
                )
                valid = valid[:MAX_LANDS_PER_GROUP_TICK]
            if not turn.accept(*valid[0]):
                return False
            if await _pre_land_conflict(group_id, char_id, _last_seen):
                return False
            for reply in turn.replies:
                cid, content = reply["character_id"], reply["content"]
                db.add(ChatGroupMessage(
                    group_id=group_id, sender_type="ai", character_id=cid, content=content,
                ))
                db.add(ProactiveMessageLog(
                    character_id=cid,
                    session_id=None,
                    message_type=GROUP_ACTIVE_TYPE,
                    content=content[:500],
                    extra_meta=json.dumps({"group_id": group_id, "with_id": with_id},
                                          ensure_ascii=False),
                ))
            await db.commit()
            _logger.info("Group multi-chat sent char=%d group=%d lands=%d", char_id, group_id, len(valid))
            return True
    except Exception as e:
        _logger.warning("run_group_active failed char=%d: %s", char_id, e)
        return False
