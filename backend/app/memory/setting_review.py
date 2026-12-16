"""World-setting review. Text matches can suggest a review, never authorize a write."""
from __future__ import annotations

import hashlib
import json
import re
from heapq import nlargest

from sqlalchemy import select

from app.events.facts import TRANSIENT_PREDICATES, is_manual_setting, pending_review
from app.memory import corrections
from app.memory.correction_conflicts import _anchor
from app.models.memory import Memory, WorldFact
from app.schemas.memory import CORRECTION_LIMIT


def revision(row):
    # Include owner, type and all stored options. An ID alone is ambiguous across tables.
    values = {c.name: getattr(row, c.name) for c in row.__table__.columns}
    raw = json.dumps([row.__tablename__, values], sort_keys=True, default=str)
    return hashlib.sha256(raw.encode()).hexdigest()


def restorable(row):
    return (row.status == "expired" and row.superseded_by is None and row.expires_at is None
            and is_manual_setting(row))


def fact_item(row):
    return dict(
        id=row.id, subject_type=row.subject_type, subject_id=row.subject_id,
        predicate=row.predicate, object_value=row.object_value, source=row.source,
        author=row.author, is_authoritative=bool(row.is_authoritative),
        pending_review=pending_review(row), verify_state=row.verify_state,
        can_restore=is_manual_setting(row) and row.expires_at is None and row.superseded_by is None,
        is_transient=row.predicate in TRANSIENT_PREDICATES, revision=revision(row),
        epistemic_status=row.epistemic_status,
        asserted_at=row.asserted_at.isoformat() if row.asserted_at else None,
    )


def _keywords(raw):
    try:
        data = json.loads(raw or "[]")
        return [str(k) for k in data] if isinstance(data, list) else []
    except (ValueError, TypeError):
        return []


def encode_keywords(words, *, legacy_original=None):
    clean = [w.strip() for w in words if w.strip()]
    if legacy_original is not None:
        # 4.0.x 编辑器会先 join(",") 再 split(",")，正文未动的量词和字符集也会被拆开。
        original = _keywords(legacy_original)
        flattened = [p.strip() for w in original for p in w.split(",") if p.strip()]
        if original != flattened and clean == flattened:
            return legacy_original
    return json.dumps(clean, ensure_ascii=False)


def lore_item(row):
    return dict(
        id=row.id, title=row.title, content=row.content,
        keywords=_keywords(row.keywords),
        exclude_keywords=_keywords(row.exclude_keywords),
        active=bool(row.active), is_regex=row.is_regex, probability=row.probability,
        inclusion_group=row.inclusion_group, sticky_rounds=row.sticky_rounds,
        cooldown_rounds=row.cooldown_rounds, revision=revision(row),
        created_at=row.created_at.isoformat() if row.created_at else None,
        updated_at=row.updated_at.isoformat() if row.updated_at else None,
    )


def snapshot_before_edit(db, row, now):
    # Keep the active ID for old clients and link the old version to that ID.
    # A snapshot must never be eligible for either injection or restoration.
    skip = {"id", "status", "superseded_by", "superseded_at", "updated_at"}
    old = {c.name: getattr(row, c.name) for c in WorldFact.__table__.columns if c.name not in skip}
    db.add(WorldFact(**old, status="superseded", superseded_by=row.id, superseded_at=now))


def _terms(text):
    value = _anchor(text)
    # Use literal fragments only. Avoid matching every preference on boilerplate.
    words = re.split(r"用户|角色|一直|喜欢|希望|经常|不喜欢|最爱|固定|每周|告诉我|[^一-鿿\w]+", value)
    return value, {word[i:i+3] for word in words for i in range(len(word)-2)}


def _weight(anchors, content):
    value, terms = _terms(content)
    if not value:
        return 0
    weight = 0
    for text, keys in anchors:
        if value == text:
            return 10000
        if min(len(text), len(value)) >= 3 and (text in value or value in text):
            weight = max(weight, 1000)
        shared = keys & terms
        if len(shared) >= 2 or any(re.fullmatch(r"[一-鿿]{3}", term) for term in shared):
            weight = max(weight, len(shared))
    return weight


def _filters(row):
    return (Memory.character_id == row.character_id, Memory.user_id == row.user_id,
            Memory.is_pinned.is_(False), Memory.is_locked.is_(False), *corrections._active())


def _candidate(row, proposal, memory):
    # Bind the selection to this version of the setting, the proposed text and
    # the memory the user saw. An ordinary memory correction token is not valid here.
    ref = corrections._entry(memory, revision(row), relation=proposal.strip())
    return dict(id=ref["id"], revision=ref["revision"], content=ref["content"],
                source=ref["source"], created_at=memory.created_at.isoformat() if memory.created_at else None)


async def preview(db, row, proposal, actor_id):
    if actor_id != row.user_id or row.predicate in TRANSIENT_PREDICATES:
        return []
    anchors = [_terms(row.object_value), _terms(proposal)]
    # Only load full ORM objects for the best candidates. No embeddings, LLM or writes.
    data = await db.execute(select(Memory.id, Memory.content).where(*_filters(row)))
    ranked = nlargest(CORRECTION_LIMIT, ((score, mid) for mid, text in data
                                         if (score := _weight(anchors, text))))
    if not ranked:
        return []
    matches = await db.scalars(select(Memory).where(*_filters(row),
                                                   Memory.id.in_([mid for _, mid in ranked])))
    records = {m.id: m for m in matches}
    return [_candidate(row, proposal, records[mid]) for _, mid in ranked if mid in records]


async def archive_checked(db, row, data, actor_id, scope):
    """Caller holds the SQLite write lock until both edits commit together."""
    if not data.retire_memories:
        return []
    ids = {item.id: item.revision for item in data.retire_memories}
    if (actor_id != row.user_id or row.predicate in TRANSIENT_PREDICATES
            or len(ids) != len(data.retire_memories) or data.revision != revision(row)):
        raise corrections.CorrectionError()
    anchors = [_terms(row.object_value), _terms(data.content)]
    selected = (await db.scalars(select(Memory).where(*_filters(row), Memory.id.in_(ids)))).all()
    if len(selected) != len(ids) or any(
        not _weight(anchors, m.content) or ids[m.id] != _candidate(row, data.content, m)["revision"]
        for m in selected
    ):
        raise corrections.CorrectionError()
    return await corrections.archive_selected(db, actor_id, scope, selected)
