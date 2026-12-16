"""Independent sources to review, never automatically changed by a memory edit."""
import hashlib
import json
import re
from dataclasses import dataclass

from sqlalchemy import select

from app.events.facts import fact_visible, is_manual_setting
from app.memory import user_facts
from app.models.character import AICharacter
from app.models.memory import Memory, MemoryWriteReceipt, WorldFact
from app.models.user import GlobalUserFact
from app.schemas.memory import CORRECTION_LIMIT
from app.utils.timeutil import now_naive_utc

_REVIEW_REASON = "correction independent review"


@dataclass
class Conflict:
    row: AICharacter | GlobalUserFact | WorldFact | Memory
    item: dict


def _anchor(value):
    return re.sub(r"[\s，。！？、；：:,.!?;]+", "", value or "").casefold()


def _echoes(anchors, content):
    # Literal evidence only. Shorter names need an exact match or a known slot.
    value = _anchor(content)
    return any(a and (a == value or (min(len(a), len(value)) >= 3 and
                                     (a in value or value in a))) for a in anchors)


async def _pending(db, root, actor_id):
    """Remember unselected suggestions across a text edit, without storing the old text.

    Treat the digest as a hint only. The caller rechecks scope, flags, activity and
    the exact target revision under the same rules as for a fresh candidate.
    """
    previous = await db.scalar(select(MemoryWriteReceipt.detail_json).where(
        MemoryWriteReceipt.memory_id == root.id, MemoryWriteReceipt.owner_user_id == root.user_id,
        MemoryWriteReceipt.character_id == root.character_id, MemoryWriteReceipt.actor_user_id == actor_id,
        MemoryWriteReceipt.reason == _REVIEW_REASON, MemoryWriteReceipt.authoritative.is_(False),
    ).order_by(MemoryWriteReceipt.id.desc()).limit(1))
    try:
        data = json.loads(previous or "{}")
        if data.get("version") == root.version:
            return set(data.get("pending", []))
    except (AttributeError, ValueError, TypeError):
        pass
    return set()


async def independent_sources(db, root, actor_id, related_ids, active_filters):
    """Cap the page but retain digests of hidden candidates so edits do not orphan them."""
    pending = await _pending(db, root, actor_id)
    candidates = {}
    revisions = []
    now = now_naive_utc()
    anchors = [_anchor(root.content)]

    def consider(row, kind, content, source, slot, version, *, same_slot=False):
        if not (content or "").strip():
            return
        scope = "account" if kind == "user_fact" else "character"
        item = dict(kind=kind, id=row.id, content=content, source=source or "", scope=scope,
                    slot=slot or "")
        identity = [root.user_id, root.character_id, root.id, root.created_at, row.user_id, item, version]
        digest = hashlib.sha256(json.dumps(identity, default=str).encode()).hexdigest()
        if not (same_slot or digest in pending or _echoes(anchors, content)):
            return
        revisions.append(digest)
        if len(revisions) <= CORRECTION_LIMIT:
            item["revision"] = digest
            candidates[kind, row.id] = Conflict(row, item)

    char = await db.get(AICharacter, root.character_id)
    summary = (char.relationship_summary or "").strip()
    if char.user_id == root.user_id and summary and summary != "普通朋友":
        consider(char, "relationship_summary", summary, "character", "relationship",
                 [char.created_at, char.relationship_summary],
                 same_slot=root.sub_type == "relationship" or root.content.startswith(("关系:", "关系：")))

    # Access to a household character does not grant access to another member's private slots.
    if actor_id == root.user_id:
        slots = await user_facts.readable_user_fact_slots_for(actor_id)
        facts = await db.scalars(select(GlobalUserFact).where(
            GlobalUserFact.user_id == actor_id, GlobalUserFact.slot.in_(slots),
        ).order_by(GlobalUserFact.id))
        for fact in facts:
            if user_facts.fact_is_expired(fact, now):
                continue
            value = fact.value
            if fact.slot == "location":
                value = user_facts.resolve_location_value(fact) or value
            consider(fact, "user_fact", value, fact.source, fact.slot,
                     [fact.valid_from, fact.valid_to, fact.updated_at, fact.value,
                      fact.previous_value, fact.epistemic_status],
                     same_slot=root.memory_type == "user_info" and root.sub_type == fact.slot)
            if len(_anchor(value)) >= 3 and _echoes(anchors[:1], value):
                anchors.append(_anchor(value))

    settings = await db.scalars(select(WorldFact).where(
        WorldFact.user_id == root.user_id, WorldFact.character_id == root.character_id,
        WorldFact.status == "active",
    ).order_by(WorldFact.id))
    for fact in settings:
        if not is_manual_setting(fact) or not fact_visible(fact, "user", actor_id, now):
            continue
        consider(fact, "world_setting", fact.object_value, fact.source, fact.predicate,
                 [fact.created_at, fact.updated_at, fact.author, fact.verify_state, fact.subject_type,
                  fact.subject_id, fact.asserted_at, fact.expires_at, fact.audience, fact.kind])

    pins = await db.scalars(select(Memory).where(*active_filters, Memory.is_pinned.is_(True),
                                                 Memory.id != root.id).order_by(Memory.id))
    for pin in pins:
        if pin.id not in related_ids:
            consider(pin, "pinned", pin.content, pin.source, pin.sub_type,
                     [pin.created_at, pin.version, pin.is_locked, pin.source_id, pin.source_event_uid,
                      pin.group_id, pin.scope, pin.derived_from_ids, pin.parent_id, pin.epistemic_status])
    return candidates, revisions


def retire_independent(db, root, actor_id, candidates, selected, revisions):
    """All selected rows were authorized and version checked inside BEGIN IMMEDIATE."""
    retired = []
    pins = []
    for key in selected:
        target = candidates[key]
        row = target.row
        if isinstance(row, AICharacter):
            row.relationship_summary = None
        elif isinstance(row, GlobalUserFact):
            row.valid_to = now_naive_utc()
        elif isinstance(row, WorldFact):
            row.status = "expired"
        else:
            # Use the standard archive path, including receipt, index and weave invalidation.
            pins.append(row)
        retired.append(dict(kind=key[0], id=key[1], revision=target.item["revision"]))
    removed = {item["revision"] for item in retired}
    pending = [digest for digest in revisions if digest not in removed]
    db.add(MemoryWriteReceipt(
        character_id=root.character_id, memory_id=root.id, owner_user_id=root.user_id,
        actor_kind="user", actor_user_id=actor_id, action="update", reason=_REVIEW_REASON,
        authoritative=False, detail_json=json.dumps(
            dict(version=root.version, retired_conflicts=retired, pending=pending)),
    ))
    return pins, dict(retired_conflicts=[dict(kind=k, id=i) for k, i in selected],
                      remaining_conflicts=len(pending))
