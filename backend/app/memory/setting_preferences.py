"""Owner-only generation preference. Reading existing facts never uses this switch."""

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from app.flags.agent_flags import AGENT_FLAGS
from app.models.character import AICharacter


def _available() -> bool:
    return bool(AGENT_FLAGS.get("curated_knowledge", False))


def may_suggest(character: AICharacter | None, user_id: int) -> bool:
    """Use the character already fetched for extraction, without another query."""
    return bool(character and character.user_id == user_id
                and character.setting_suggestions_enabled and _available())


async def get_setting_preferences(
    db: AsyncSession, character_id: int, user_id: int,
) -> dict[str, bool] | None:
    # Read the column, not a cached ORM instance, for the final pre-commit check.
    enabled = await db.scalar(select(AICharacter.setting_suggestions_enabled).where(
        AICharacter.id == character_id, AICharacter.user_id == user_id,
    ))
    if enabled is None:
        return None
    return {"enabled": bool(enabled), "available": _available()}


async def set_setting_preferences(
    db: AsyncSession, character_id: int, user_id: int, enabled: bool,
) -> dict[str, bool] | None:
    """The API owns the transaction. A global pause leaves the saved choice intact."""
    result = await db.execute(update(AICharacter).where(
        AICharacter.id == character_id, AICharacter.user_id == user_id,
    ).values(setting_suggestions_enabled=enabled))
    if result.rowcount != 1:
        return None
    return {"enabled": enabled, "available": _available()}
