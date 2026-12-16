"""朋友圈调度入口 — 由调度器触发，统一委托 application.moment_service 发布（上限/间隔/生成逻辑收敛到服务层）"""
from app.db.database import async_session_factory
from app.models.character import AICharacter
from app.application.moment_service import moment_characters, publish_moment, generate_comments_for_moment
from app.utils.logger import get_logger

_logger = get_logger("scheduler.moments")


async def publish_pending_moments():
    """检查所有开启了朋友圈的角色，发布待发动态（每日上限/时间间隔由 moment_service 统一控制）"""
    async with async_session_factory() as db:
        eligible = moment_characters().with_only_columns(AICharacter.id)
        character_ids = (await db.scalars(eligible)).all()

    for character_id in character_ids:
        try:
            result = await publish_moment(character_id)
            if result is not None:
                try:
                    await generate_comments_for_moment(result["id"])
                except Exception as e:
                    _logger.warning("Moment comments failed char=%d: %s", character_id, e)
        except Exception as e:
            _logger.warning("Moment publish failed char=%d: %s", character_id, e)
