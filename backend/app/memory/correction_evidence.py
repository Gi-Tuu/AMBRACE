"""User-directed corrections. Preserve provenance without retaining a second copy of the text."""
import hashlib
import json

from sqlalchemy import select

from app.memory.content_revision import REASON
from app.models.memory import MemoryWriteReceipt
from app.utils.timeutil import now_naive_utc


def _key(user_id, character_id, source, source_id, event_uid, group_id, content):
    # A sentence alone is never enough to block another episode or a different speaker's input.
    if not source or (not event_uid and not source_id):
        return None
    origin = ("event", event_uid) if event_uid else ("row", source_id)
    identity = (user_id, character_id, source, origin, group_id, content.strip())
    return "correction-v1:" + hashlib.sha256(json.dumps(identity, ensure_ascii=False).encode()).hexdigest()


def record_change(db, memory, actor_id: int, *, retired: bool):
    """A transaction receipt for an explicit edit, never an authoritative source grant."""
    db.add(MemoryWriteReceipt(
        character_id=memory.character_id, memory_id=memory.id,
        owner_user_id=memory.user_id, actor_kind="user", actor_user_id=actor_id,
        action="update", reason="correction archived" if retired else REASON,
        authoritative=False, created_at=now_naive_utc(),
        idempotency_key=_key(memory.user_id, memory.character_id, memory.source, memory.source_id,
                             memory.source_event_uid, memory.group_id, memory.content),
        detail_json=json.dumps({"version": (memory.version or 0) + 1, "retired": retired}),
    ))


async def was_corrected(db, *, user_id, character_id, source, source_id, content,
                        event_uid=None, group_id=None) -> bool:
    """Exact source and previous value only. An unrelated statement from that turn remains valid."""
    key = _key(user_id, character_id, source, source_id, event_uid, group_id, content)
    if not key:
        return False
    return await db.scalar(select(MemoryWriteReceipt.id).where(
        MemoryWriteReceipt.character_id == character_id,
        MemoryWriteReceipt.owner_user_id == user_id,
        MemoryWriteReceipt.authoritative.is_(False),
        MemoryWriteReceipt.action == "update",
        MemoryWriteReceipt.idempotency_key == key,
    ).limit(1)) is not None
