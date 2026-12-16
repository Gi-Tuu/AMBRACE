"""Private chat publications use the character's decision and the existing service."""
from app.db.database import async_session_factory
from app.models.character import AICharacter
from app.models.chat import ChatSession


async def publish_chat_moment(content: str, *, user_id: int, character_id: int,
                              session_id: int) -> dict:
    if not user_id or not character_id or not session_id:
        return {"ok": False}
    async with async_session_factory() as db:
        session = await db.get(ChatSession, session_id)
        char = await db.get(AICharacter, character_id)
        if session is None or char is None or session.user_id != user_id or session.character_id != character_id:
            return {"ok": False}
        from app.application.tenant_service import same_tenant
        if not await same_tenant(db, user_id, char.user_id):
            return {"ok": False}
        owner_user_id = char.user_id
    from app.application.moment_service import publish_moment, generate_comments_for_moment
    moment = await publish_moment(character_id, decided_content=content, expected_owner_id=owner_user_id)
    if moment is None:
        return {"ok": False}
    from app.utils.async_tasks import spawn_background
    try:
        spawn_background(generate_comments_for_moment(moment["id"]), name="chat-moment-comments")
    except Exception:
        # A comment failure cannot turn an already committed publication into a failure.
        pass
    return {"ok": True, "moment_id": moment["id"], "content": moment["content"]}
