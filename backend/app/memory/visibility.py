"""记忆的可见范围与生命周期。删除倒计时与事实有效期是不同的时钟。"""
from __future__ import annotations

from datetime import timedelta
import re

from sqlalchemy import and_, case, func, or_, select
from sqlalchemy.orm import aliased

from app.models.character import AICharacter
from app.models.memory import Memory
from app.models.user import User
from app.utils.timeutil import now_naive_utc, to_naive_utc


def owner_clause(model=Memory):
    """核对记忆归属与角色归属，兼容同一家庭共享。链节点还须与锚点账号完全相同。"""
    from app.application.tenant_service import TENANT_KEY_MODE_USER, get_tenant_key_mode

    owner = select(AICharacter.user_id).where(
        AICharacter.id == model.character_id
    ).correlate(model).scalar_subquery()
    if get_tenant_key_mode() == TENANT_KEY_MODE_USER:
        return model.user_id == owner

    def root(uid):
        return select(func.coalesce(User.parent_id, User.id)).where(
            User.id == uid
        ).correlate(model).scalar_subquery()

    return or_(model.user_id == owner, root(model.user_id) == root(owner))


def retained_clause(now=None, *, model=Memory):
    """删除时点一到立即停止自动使用。锁定/置顶免衰减，仍须尊重归档。"""
    now = now or now_naive_utc()
    return and_(
        model.is_archived.is_(False),
        or_(model.delete_at.is_(None), model.delete_at > now,
            model.is_locked.is_(True), model.is_pinned.is_(True)),
        or_(model.valid_from.is_(None), model.valid_from <= now),
    )


def current_clause(now=None, *, model=Memory):
    """用于检索以外直接给模型供料的查询，含旧状态行缺失 valid_to 时的统一期限。"""
    from app.events.facts import STATUS_FRESH_HOURS, STATUS_MEMORY_SOURCE, STATUS_MEMORY_SUB_TYPE

    now = now or now_naive_utc()
    return and_(
        retained_clause(now, model=model),
        model.status == "active",
        or_(model.valid_to.is_(None), model.valid_to > now),
        or_(model.valid_to.is_not(None), model.source.is_(None), model.sub_type.is_(None),
            model.source != STATUS_MEMORY_SOURCE, model.sub_type != STATUS_MEMORY_SUB_TYPE,
            model.created_at.is_(None), model.created_at > now - timedelta(hours=STATUS_FRESH_HOURS)),
    )


def summary_sources_clause(now=None):
    """自动摘要引用的原料已过期/归档时，不再代替原文注入。手改摘要仍由用户管理。"""
    from app.memory.content_revision import REASON
    from app.models.memory import MemoryWriteReceipt as Receipt

    raw = Memory.derived_from_ids
    safe = case((func.json_valid(raw), raw), else_="[]")
    refs = func.json_each(safe).table_valued("type", "value")
    source = aliased(Memory)
    # 强化也会刷新 updated_at，只有明确的正文修订回执才代表原文变化。
    # 新纠正和摘要使用精确 UTC 时间。同一时刻的先后顺序不明时先停供。
    revised = select(1).where(
        Receipt.memory_id == source.id, Receipt.character_id == source.character_id,
        Receipt.owner_user_id == source.user_id, Receipt.action == "update", Receipt.reason == REASON,
        Receipt.created_at >= Memory.updated_at,
    ).correlate(source, Memory).exists()
    expired = select(1).select_from(refs).outerjoin(
        source, and_(source.id == refs.c.value, source.character_id == Memory.character_id)
    ).where(refs.c.type == "integer", or_(
        source.id.is_(None), ~owner_clause(source), ~current_clause(now, model=source), revised,
    )).correlate(Memory).exists()
    return or_(Memory.source.is_(None), Memory.source != "summary", Memory.version > 0,
               Memory.is_locked.is_(True), raw.is_(None), ~expired)


def is_current(m, now=None) -> bool:
    """已加载 ORM 行的同一判断，供写入前复核。"""
    return _usable_at(m, now, history=False)


def _usable_at(m, now, *, history: bool) -> bool:
    """明确追问历史仅扩大允许的状态，仍须通过删除、起止时间和状态来源期限。"""
    from app.events.facts import status_memory_expired

    now = now or now_naive_utc()
    status = getattr(m, "status", None) or "active"
    if getattr(m, "is_archived", False) or (status != "active" and not (history and status == "stale")):
        return False
    locked = getattr(m, "is_locked", False) or getattr(m, "is_pinned", False)
    if not locked and getattr(m, "delete_at", None) and to_naive_utc(m.delete_at) <= now:
        return False
    if getattr(m, "valid_from", None) and to_naive_utc(m.valid_from) > now:
        return False
    if getattr(m, "valid_to", None) and to_naive_utc(m.valid_to) <= now:
        return False
    return not status_memory_expired(getattr(m, "sub_type", None), getattr(m, "source", None),
                                     getattr(m, "valid_to", None), getattr(m, "created_at", None), now)


def asks_history(query: str | None) -> bool:
    """仅明确的过去时提示可带回仍保留的历史，不把一般的‘记得吗’当历史。"""
    text = query or ""
    current = re.search(r"现在|現在|如今|目前|当下|當下|\b(?:now|currently|today)\b", text, re.I)
    if current:
        # 过去只是铺垫时，按最后的现状问题处理。双向比较保留两侧。
        contrast = re.search(r"分别|分別|对比|對比|比较|比較|相比|区别|區別|不同|变化|變化|一样|一樣|各自|\b(?:compare|both|versus|difference)\b", text, re.I)
        if not contrast and not re.search(r"(?:以前|之前|过去|過去|从前|去年|上次)\s*(?:和|跟|与|與|、|及)\s*$", text[:current.start()]):
            prefix = text[:current.start()].rstrip("，,。 ")
            if not re.search(r"[?？]|哪|什么|什麼|怎么|怎麼|多少|几[点时]|誰|谁|\b(?:what|where|when|who|how)\b[^,]*\b(?:previously|used to|back then|last|past)\b", prefix, re.I):
                text = text[current.start():]
    return bool(re.search(
        r"以前|从前|從前|过去|過去|当时|當時|那时|那時|原来|原來|曾经|曾經|之前|上次|那天|去年|上个月|上個月"
        r"|\b(?:previously|used to|back then|last (?:week|month|year)|in the past)\b",
        text, re.I,
    ))


def conversation_clause(group_id: int | None = None):
    """模型使用记忆时与检索的场景规则对齐。私聊只保留群摘要，群聊只认本群的群记录。"""
    allowed_group = (Memory.group_id == group_id if group_id is not None else
                     and_(Memory.source == "group", Memory.sub_type == "group_summary"))
    return or_(Memory.source.is_(None), Memory.source.notin_(("group", "group_cognition")),
               allowed_group)


def chain_key(m):
    return m.character_id, m.user_id, m.group_id, m.chain_id


def chain_scope(m):
    return and_(Memory.character_id == m.character_id, Memory.user_id == m.user_id,
                Memory.group_id == m.group_id, Memory.chain_id == m.chain_id)


def as_hit(m) -> dict:
    """沿链补回的材料沿用命中行的来源、认知、纠正、说话人和时态字段。"""
    from app.memory.reliability import reliability_score

    return {
        "id": m.id, "content": m.content, "type": m.memory_type,
        "created_at": m.created_at, "importance": float(m.importance or 0),
        "speaker_type": m.speaker_type, "speaker_id": m.speaker_id,
        "sub_type": m.sub_type, "source": m.source, "status": m.status,
        "epistemic_status": m.epistemic_status, "reliability_score": reliability_score(m),
        "contradiction_count": m.contradiction_count, "why_it_matters": m.why_it_matters,
        "chain_id": m.chain_id, "group_id": m.group_id, "user_id": m.user_id,
    }

def _past_first(rows, query):
    """只在复核通过的同一主题内交换顺序，保留插件位置和原有召回名额。"""
    if not query or re.search(r"现在|現在|如今|目前|当下|當下|\b(?:now|currently|today)\b", query, re.I):
        return rows
    def terms(text):
        text = re.sub(r"以前|之前|过去|過去|上次|去年|当时|曾经|用户|我的|什么|哪[里儿]|怎么|多少|那时", " ", text)
        return set(re.findall(r"(?=([\u3400-\u9fff]{2}|[a-z]{4,}))", text.lower()))

    requested = terms(query)
    groups = {}
    for i, row in enumerate(rows):
        if not isinstance(row, dict) or row.get("type") == "plugin" or row.get("status") not in ("active", "stale"):
            continue
        overlap = requested & terms(row.get("content") or "")
        chain = row.get("chain_id")
        if not overlap:
            continue
        key = (row.get("speaker_id"), row.get("speaker_type"), chain, frozenset(overlap))
        groups.setdefault(key, []).append(i)
    for positions in groups.values():
        ordered = sorted((rows[i] for i in positions), key=lambda row: row["status"] != "stale")
        for i, row in zip(positions, ordered):
            rows[i] = row
    return rows


async def recheck_prompt_hits(rows, character_id, user_id, *, history=False, group_id: int | None = None, query=None):
    """在组装和二跳注入前检查真实检索行，延迟到达的旧正文一律丢弃。

    扩展插件和调用方传入的无状态文本没有本地记忆凭证，不把它们的编号当库内 ID。
    """
    from app.db.database import async_session_factory
    from app.application.tenant_service import tenant_scope_ids
    from app.memory.service import _retrievable_status_clause

    native = [r for r in rows if isinstance(r, dict) and "status" in r
              and r.get("type") != "plugin" and isinstance(r.get("id"), int)]
    if not native:
        return rows
    when = now_naive_utc()
    async with async_session_factory() as db:
        clauses = [Memory.id.in_([r["id"] for r in native]), Memory.character_id == character_id,
                   owner_clause(), retained_clause(when), summary_sources_clause(when), conversation_clause(group_id),
                   _retrievable_status_clause()]
        if user_id:
            clauses.append(Memory.user_id.in_(await tenant_scope_ids(db, user_id)))
        found = (await db.scalars(select(Memory).where(*clauses))).all()
    data = {m.id: m for m in found if _usable_at(m, when, history=history)}
    out = []
    for row in rows:
        if not isinstance(row, dict) or "status" not in row or row.get("type") == "plugin":
            out.append(row)
            continue
        m = data.get(row.get("id"))
        if not m:
            continue
        body = row.get("content") or ""
        if body != m.content and not (body.startswith("[事项状态核验：") and body.endswith("\n" + m.content)):
            continue
        out.append({**row, **as_hit(m), "content": body})
    return _past_first(out, query) if history else out
