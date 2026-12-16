"""Review and correct a single character memory and explicitly selected dependants."""
import hashlib
import json
from collections import defaultdict, deque

from sqlalchemy import exists, select, text, update

from app.application.tenant_service import tenant_scope_ids
from app.db import database
from app.memory.content_revision import recompute_write_key
from app.memory.core import clear_core
from app.memory.correction_conflicts import independent_sources, retire_independent
from app.memory.correction_evidence import record_change
from app.memory.derivations import parse_forward_ids
from app.memory.sources import memory_source_meta
from app.memory.visibility import current_clause
from app.models.character import AICharacter
from app.models.memory import Memory, MemoryTombstone, WeaveCard, WeaveCardMemory
from app.schemas.memory import CORRECTION_LIMIT, MemoryCorrection
from app.utils.logger import get_logger

_logger = get_logger("memory.corrections")


class CorrectionError(Exception):
    def __init__(self, status=409, key="memory_revision_conflict"):
        super().__init__(key)
        self.status, self.key = status, key


def _entry(row, root_id, relation=None, depth=0):
    # Some legacy writers do not increment version. Bind exactly what is being reviewed,
    # including the relationship to this root, but ignore automatic review timestamps.
    identity = [root_id, relation, depth, row.id, row.user_id, row.character_id, row.created_at,
                row.version, row.content, row.title, row.why_it_matters, row.source, row.source_id,
                row.source_event_uid, row.group_id, row.memory_type, row.sub_type, row.derived_from_ids,
                row.parent_id, row.is_pinned, row.is_locked, row.epistemic_status, row.scope,
                row.is_core, row.core_category, row.confirmation_count]
    revision = hashlib.sha256(json.dumps(identity, default=str).encode()).hexdigest()
    return dict(id=row.id, character_id=row.character_id, content=row.content, title=row.title,
                source=row.source, source_id=row.source_id, revision=revision,
                source_label=memory_source_meta(row.source, row.sub_type)["label"],
                is_pinned=row.is_pinned, epistemic_status=row.epistemic_status,
                relation=relation, depth=depth)


def _same_source(root, row):
    if not root.source or root.source != row.source or root.group_id != row.group_id:
        return False
    if root.source_event_uid or row.source_event_uid:
        return root.source_event_uid == row.source_event_uid
    return (root.source_id or 0) > 0 and root.source_id == row.source_id


def _relations(root, rows):
    # Follow actual forward evidence in reverse. A chain link is weaker, and a shared
    # source or identical sentence is only a suggestion, never a seed for traversal.
    children = defaultdict(list)
    hints = {}
    for row in rows:
        if row.id == root.id:
            continue
        ids, _ = parse_forward_ids(row.derived_from_ids)
        for parent in ids:
            children[parent].append((row.id, "derived"))
        if row.parent_id and row.parent_id not in ids:
            children[row.parent_id].append((row.id, "linked"))
        if _same_source(root, row):
            hints[row.id] = ("same_source", 1)
        elif row.same_text:
            hints[row.id] = ("duplicate", 1)
    pending = deque([(root.id, "derived", 0)])
    result = {}
    while pending:
        parent, kind, depth = pending.popleft()
        for child, edge in children[parent]:
            if child in result:
                continue
            relation = edge if kind == "derived" else "linked"
            result[child] = (relation, depth + 1)
            pending.append((child, relation, depth + 1))
    for mid, hint in hints.items():
        result.setdefault(mid, hint)
    return result


def _active():
    revoked = exists().where(
        MemoryTombstone.memory_id == Memory.id,
        (MemoryTombstone.state != "reallowed_active") |
        (MemoryTombstone.owner_user_id != Memory.user_id) |
        (MemoryTombstone.character_id != Memory.character_id),
    )
    return current_clause(), ~revoked


async def _review(db, memory_id, scope, actor_id):
    if not 0 < memory_id <= 2**63 - 1:
        raise CorrectionError(404, "memory_not_found")
    owned = select(Memory).join(AICharacter, AICharacter.id == Memory.character_id).where(
        Memory.id == memory_id, Memory.user_id.in_(scope), AICharacter.user_id.in_(scope))
    root = await db.scalar(owned.where(*_active()))
    if root is None:
        if await db.scalar(owned.with_only_columns(Memory.id)) is None:
            raise CorrectionError(404, "memory_not_found")
        raise CorrectionError()
    filters = (Memory.user_id == root.user_id, Memory.character_id == root.character_id, *_active())
    # Fetch only edges and comparison flags for the character; load text for the first
    # page only. Retiring items and reopening exposes any remaining candidates.
    edges = await db.execute(select(
        Memory.id, Memory.parent_id, Memory.derived_from_ids, Memory.source, Memory.source_id,
        Memory.source_event_uid, Memory.group_id, (Memory.content == root.content).label("same_text"),
    ).where(*filters).order_by(Memory.id))
    related = _relations(root, edges)
    ids = list(related)[:CORRECTION_LIMIT]
    records = {}
    if ids:
        records = {m.id: m for m in await db.scalars(select(Memory).where(
            *filters, Memory.id.in_(ids)))}
    conflicts, revisions = await independent_sources(db, root, actor_id, related, filters)
    preview = dict(status="ok", memory=_entry(root, root.id),
                   conflicts=[entry.item for entry in conflicts.values()],
                   conflicts_truncated=len(revisions) > CORRECTION_LIMIT,
                   related=[_entry(records[mid], root.id, *related[mid]) for mid in ids if mid in records],
                   truncated=len(related) > CORRECTION_LIMIT)
    return preview, root, records, conflicts, revisions


async def preview_correction(memory_id, user_id):
    async with database.async_session_factory() as db:
        preview, *_ = await _review(db, memory_id, await tenant_scope_ids(db, user_id), user_id)
        return preview


def _validate(data, preview):
    if preview["memory"]["revision"] != data.revision:
        raise CorrectionError()
    allowed = {r["id"]: r["revision"] for r in preview["related"]}
    ids = [r.id for r in data.retire]
    if any(allowed.get(r.id) != r.revision for r in data.retire):
        raise CorrectionError()
    allowed_conflicts = {(c["kind"], c["id"]): c["revision"] for c in preview["conflicts"]}
    selected = [(r.kind, r.id) for r in data.retire_conflicts]
    if any(allowed_conflicts.get((r.kind, r.id)) != r.revision for r in data.retire_conflicts):
        raise CorrectionError()
    old = preview["memory"]["content"]
    content = old if data.content.strip() == old.strip() else data.content.strip()
    if (not content.strip() or len(content) > max(10000, len(old)) or
            len(set(ids)) != len(ids) or len(set(selected)) != len(selected) or
            (content == old and not ids and not selected)):
        raise CorrectionError(400, "memory_revision_invalid")
    return content, ids, selected


async def _revise(db, root, content, actor_id):
    record_change(db, root, actor_id, retired=False)
    if root.title == root.content:
        root.title = content[:200]
    root.content = content
    root.why_it_matters = None
    # 确认次数针对旧正文，保留有效核心位置和用户手动置顶。
    root.confirmation_count = 0
    if not root.is_core or root.sub_type == "goal_state":
        clear_core(root)
    root.version = (root.version or 0) + 1
    if parse_forward_ids(root.derived_from_ids)[1]:
        root.write_key = None
    else:
        result = await recompute_write_key(db, root)
        if result["collision"] or not result["new"]:
            root.write_key = None


async def apply_correction(memory_id: int, user_id: int, data: MemoryCorrection):
    async with database.async_session_factory() as db:
        # Serialize validation and mutation, never holding a write lock during embedding.
        await db.execute(text("BEGIN IMMEDIATE"))
        scope = await tenant_scope_ids(db, user_id)
        preview, root, records, conflicts, revisions = await _review(db, memory_id, scope, user_id)
        content, ids, selected = _validate(data, preview)
        edited = content != root.content
        if edited:
            await _revise(db, root, content, user_id)
        result = {}
        pins = []
        if conflicts:
            pins, result = retire_independent(db, root, user_id, conflicts, selected, revisions)
        retired = await archive_selected(db, user_id, scope, [records[mid] for mid in ids] + pins,
                                         edited_ids=[root.id] if edited else [])
        await db.commit()
    if edited or retired:
        await _refresh_indexes(root, edited, retired)
    return dict(status="ok", memory_id=root.id, version=root.version, content=content, retired_ids=ids, **result)


async def archive_selected(db, actor_id, scope, rows, *, edited_ids=()):
    """Archive only already reviewed rows in the caller's transaction."""
    for row in rows:
        record_change(db, row, actor_id, retired=True)
        row.is_archived = True
        clear_core(row)
        row.version = (row.version or 0) + 1
    retired = [row.id for row in rows]
    changed = [*edited_ids, *retired]
    if changed:
        cards = select(WeaveCardMemory.card_id).where(WeaveCardMemory.memory_id.in_(changed))
        await db.execute(update(WeaveCard).where(
            WeaveCard.id.in_(cards), WeaveCard.user_id.in_(scope)).values(is_stale=True))
    return retired


async def _refresh_indexes(root, edited, retired):
    # SQLite is authoritative during retrieval, even with a stale/unavailable vector store.
    from app.memory import bm25_index
    from app.db import vector_store
    try:
        bm25_index.invalidate(root.character_id)
    except Exception as exc:
        _logger.warning("Correction BM25 id=%s: %s", root.id, type(exc).__name__)
    for mid in retired:
        try:
            await vector_store.delete_memory_vector(mid)
        except Exception as exc:
            _logger.warning("Correction vector delete id=%s: %s", mid, type(exc).__name__)
    if edited:
        try:
            from app.memory.embedding import text_embedding
            from app.memory.service import star_from_pct
            embedding = await text_embedding(root.content)
            async with database.async_session_factory() as db:
                current = await db.scalar(select(Memory).where(Memory.id == root.id, *_active()))
                if not current or _entry(current, root.id)["revision"] != _entry(root, root.id)["revision"]:
                    return
            await vector_store.upsert_memory_vector(
                memory_id=root.id, character_id=root.character_id, memory_type=root.memory_type,
                content=root.content, embedding=embedding, importance=star_from_pct(float(root.importance or 0)),
                user_id=root.user_id)
        except Exception as exc:
            _logger.warning("Correction vector refresh id=%s: %s", root.id, type(exc).__name__)
