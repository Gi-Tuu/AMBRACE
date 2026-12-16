"""AI 角色管理 API——F5 瘦身后只留 FastAPI 壳：收参 → 调 application 服务 → 返回。

业务体在 app/application/characters.py（F5-b，2026-08-31 迁入）；本文件保留路由与
参数依赖注入（门面重导出已随 F8 删旧移除，历史 import 路径请改指 app.application.characters）。
"""
from fastapi import APIRouter, Depends, Header, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession

from app.application import characters as _svc
from app.application.characters import _LorebookUpsert, _WorldFactCreate  # 路由签名用请求模型
from app.auth.deps import get_current_user_id
from app.db.character_id_guard import CharacterIdCapacityExceeded
from app.db.database import get_db
from app.schemas.character import (
    CharacterCreate,
    CharacterListResponse,
    CharacterResponse,
    CharacterUpdate,
)

router = APIRouter(prefix="/api/v1/characters", tags=["Characters"])


def _check_voice_or_400(value: str | None) -> None:
    """S3 音色值域校验：空 ∪ 既有预设 key ∪ 云端音色清单 id；其余拒 400，脏值不入库。

    值域解析口径收敛在 tts_service（VOICE_PRESETS / list_cloud_voices），此处只做入口把关。
    """
    from app.application.tts_service import VOICE_PRESETS, resolve_cloud_voice
    v = (value or "").strip()
    if not v or v in VOICE_PRESETS or resolve_cloud_voice(v):
        return
    raise HTTPException(status_code=400, detail="invalid_voice")


@router.post("", response_model=CharacterResponse, status_code=status.HTTP_201_CREATED)
async def create_character(
    data: CharacterCreate,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
):
    """创建新 AI 角色。

    可选 ``Idempotency-Key`` 头：带上即启用**持久化幂等**（同用户+同键+同请求只建一个角色）；
    不带则保持旧语义（每次可新建），手机端不受影响。
    """
    _check_voice_or_400(data.voice)
    try:
        if idempotency_key is None:
            return await _svc.create_character(db, data, user_id)
        from app.application.character_creation_idempotency import create_character_once
        return await create_character_once(db, data, user_id, idempotency_key)
    except CharacterIdCapacityExceeded as exc:
        raise HTTPException(status_code=409, detail="character_id_capacity_exhausted") from exc


@router.post("/{character_id}/generate-greeting")
async def generate_greeting(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """为角色生成一句符合人设的开场白（LLM），写回 greeting_message（主账号/本人）"""
    return await _svc.generate_greeting(db, character_id, user_id, lang)


@router.get("", response_model=CharacterListResponse)
async def list_characters(
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    """获取当前用户的 AI 角色列表"""
    return await _svc.list_characters(db, user_id)


@router.get("/{character_id}/states")
async def get_character_states(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """获取角色八维可视化状态（心情/体温/性欲/占有欲/疲惫感/敏感度/舒适感/怒气值，0-100）"""
    return await _svc.get_character_states(db, character_id, user_id, lang)


@router.get("/{character_id}", response_model=CharacterResponse)
async def get_character(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """获取单个 AI 角色详情"""
    return await _svc.get_character(db, character_id, user_id, lang)


@router.put("/{character_id}", response_model=CharacterResponse)
async def update_character(
    character_id: int,
    data: CharacterUpdate,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """修改 AI 角色信息"""
    _check_voice_or_400(data.voice)
    return await _svc.update_character(db, character_id, data, user_id, lang)


@router.delete("/{character_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_character(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """删除 AI 角色（硬删除：清空全部关联数据 + 删除角色行，用户要求"删除角色=完全清除"）"""
    await _svc.delete_character(db, character_id, user_id, lang)


@router.get("/{character_id}/emotion-timeline")
async def get_emotion_timeline(
    character_id: int,
    days: int = 7,
    dimension: str | None = None,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """状态情绪记忆时间线（只读，零 LLM）：情绪记忆 + 状态触发日志 + 剧情线事件三源合并"""
    return await _svc.get_emotion_timeline(db, character_id, user_id, lang, days, dimension)


@router.get("/{character_id}/agent-mind")
async def get_agent_mind(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
):
    """AI 内心世界（Phase J/P1，2026-08-16）：最近复盘 + 任务记录 + 工具使用轨迹"""
    return await _svc.get_agent_mind(db, character_id, user_id)


@router.get("/{character_id}/lorebook")
async def list_lorebook(
    character_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """Lorebook 条目列表（P1-2）：角色拥有的关键词触发设定"""
    return await _svc.list_lorebook(db, character_id, user_id, lang)


@router.post("/{character_id}/lorebook")
async def create_lorebook(
    character_id: int,
    data: _LorebookUpsert,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """新建 Lorebook 条目（P1-2；P2-5 Journal 化：每角色条目上限防失控）"""
    return await _svc.create_lorebook(db, character_id, data, user_id, lang)


@router.put("/{character_id}/lorebook/{entry_id}")
async def update_lorebook(
    character_id: int,
    entry_id: int,
    data: _LorebookUpsert,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """更新 Lorebook 条目（P1-2）"""
    return await _svc.update_lorebook(db, character_id, entry_id, data, user_id, lang)


@router.delete("/{character_id}/lorebook/{entry_id}")
async def delete_lorebook(
    character_id: int,
    entry_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
    revision: str | None = None,
):
    """删除 Lorebook 条目（P1-2）"""
    return await _svc.delete_lorebook(db, character_id, entry_id, user_id, lang, revision=revision)


@router.patch("/{character_id}/lorebook/{entry_id}")
async def set_lorebook_active(
    character_id: int, entry_id: int, data: _svc.LorebookActivation,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    return await _svc.set_lorebook_active(db, character_id, entry_id, data, user_id, lang)


@router.put("/{character_id}/world-suggestions")
async def change_suggestions(
    character_id: int, data: _svc.SuggestionPreference,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    return await _svc.change_suggestions(db, character_id, user_id, data, lang)


@router.post("/{character_id}/world-facts/{fact_id}/conflicts")
async def preview_setting_conflicts(
    character_id: int, fact_id: int, data: _svc.SettingPreview,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    return await _svc.preview_setting_conflicts(db, character_id, fact_id, user_id, data, lang)


@router.post("/{character_id}/world-facts/{fact_id}/restore")
async def restore_world_fact(
    character_id: int, fact_id: int, data: _svc.SettingRevision,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    return await _svc.restore_world_fact(db, character_id, fact_id, user_id, data, lang)


@router.get("/{character_id}/world-facts")
async def list_world_facts(
    character_id: int,
    settings: bool = False,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """世界事实列表（P1-3）：活跃事实，含作者与权威标记（用户定义的不可动摇设定优先展示）"""
    return await _svc.list_world_facts(db, character_id, user_id, lang, settings=settings)


@router.post("/{character_id}/world-facts")
async def create_world_fact(
    character_id: int,
    data: _WorldFactCreate,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """创建用户定义的权威世界设定（P1-3）：不可动摇事实，AI 推断不能覆盖"""
    return await _svc.create_world_fact(db, character_id, data, user_id, lang)


@router.put("/{character_id}/world-facts/{fact_id}")
async def update_world_fact(
    character_id: int,
    fact_id: int,
    data: _WorldFactCreate,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """编辑世界事实（2026-09-15）：本角色本用户的活跃事实均可改，改后升为权威（author=user/FACT）"""
    return await _svc.update_world_fact(db, character_id, fact_id, data, user_id, lang)


@router.delete("/{character_id}/world-facts/{fact_id}")
async def delete_world_fact(
    character_id: int,
    fact_id: int,
    revision: str | None = None,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """删除世界事实（P1-3，2026-09-15 放宽）：本角色本用户的任意活跃事实均可删（软删留痕）"""
    return await _svc.delete_world_fact(db, character_id, fact_id, user_id, lang, revision=revision)


@router.get("/{character_id}/world-facts/{fact_id}/history")
async def get_world_fact_history(
    character_id: int,
    fact_id: int,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """事实「修正历史」只读（小增量 2026-09-16）：返回该事实槽的当前值 + 历史版本链（含 superseded 旧版）。
    零新表、零写、无回滚；鉴权/用户隔离照旧。"""
    return await _svc.get_world_fact_history(db, character_id, fact_id, user_id, lang)


@router.get("/{character_id}/state-history")
async def get_state_history(
    character_id: int,
    days: int = 30,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """八维状态历史快照（Phase 2）：每次聊天评估后的状态，按时间倒序，供情绪曲线/蛛网对比"""
    return await _svc.get_state_history(db, character_id, user_id, lang, days)


@router.get("/{character_id}/memory-trace")
async def get_memory_trace(
    character_id: int,
    limit: int = 20,
    db: AsyncSession = Depends(get_db),
    user_id: int = Depends(get_current_user_id),
    lang: str = Header(default="zh"),
):
    """#70-B：最近的记忆检索轨迹（只读），供调试面板查看「AI 这一轮想起了什么、为什么」"""
    return await _svc.get_memory_trace(db, character_id, user_id, lang, limit)
