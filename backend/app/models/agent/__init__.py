# -*- coding: utf-8 -*-
"""Agent 任务域：任务/任务日志/LLM 用量与额度/任务级 LLM 配置/情绪关怀任务/工具权限（F6 聚合，2026-08-31）。

原 agent/*.py 逐文件类定义已并入本模块（类体逐字节保留，节注释标注来源文件，
原文件 docstring 转注释保留）；__all__ 与 app/models/_all.py 导出名不变。历史路径兼容：
- app.models.agent.<file>（活跃路径的 2 行薄壳）重导出本模块名字；
- 顶层 app.models.<flat> 薄壳已重定向到本模块。
"""
from datetime import datetime

from sqlalchemy import Boolean, DateTime, Float, ForeignKey, Index, Integer, JSON, String, Text, UniqueConstraint, func
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base
from app.utils.credential_crypto import EncryptedText  # A8 方案 B：凭据列读写收敛在列定义处（P3-1：DDL=TEXT）

# ── task.py ──
# Agent 任务表（Phase H，2026-08-16）：任务级状态（断点续作/进度/结果），与 agent_task_logs（执行流水）分离
class AgentTask(Base):
    """单次 Agent 任务（复杂请求/主动行为）：goal/status/progress/result，可追踪可续作"""

    __tablename__ = "agent_tasks"

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    task_id: Mapped[str | None] = mapped_column(String(40), nullable=True, index=True)  # 与 agent_task_logs.task_id 同源
    trigger: Mapped[str | None] = mapped_column(String(20), nullable=True, index=True)  # chat_task / scheduler
    goal: Mapped[str | None] = mapped_column(String(500), nullable=True)  # 目标（用户消息或行为类型）
    status: Mapped[str] = mapped_column(String(20), default="pending", index=True)  # pending/running/done/failed
    progress_json: Mapped[str | None] = mapped_column(Text, nullable=True)  # 已执行步骤（AgentAction.to_step 列表）
    result_json: Mapped[str | None] = mapped_column(Text, nullable=True)  # 结果摘要
    error: Mapped[str | None] = mapped_column(String(500), nullable=True)
    character_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    user_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    session_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), index=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), onupdate=func.now())

# ── task_log.py ──
# Agent Task Trace 表（Phase A，2026-08-16）：轻量任务追踪，先只写不读
class AgentTaskLog(Base):
    """单次 Agent 任务 trace（聊天/搜索/生图等调用处写入；成本归因第三批可复用）"""

    __tablename__ = "agent_task_logs"

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    task_id: Mapped[str | None] = mapped_column(String(40), nullable=True, index=True)
    character_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    user_id: Mapped[int | None] = mapped_column(Integer, nullable=True, index=True)
    session_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    trigger: Mapped[str | None] = mapped_column(String(20), nullable=True)  # chat / chunked / image_gen / scheduler / plugin
    route: Mapped[str | None] = mapped_column(String(30), nullable=True)  # direct / search_loop / chunked
    steps_json: Mapped[str | None] = mapped_column(Text, nullable=True)  # 各步动作（AgentAction.to_step 列表）
    llm_calls: Mapped[int] = mapped_column(Integer, default=0)
    tool_calls: Mapped[int] = mapped_column(Integer, default=0)
    latency_ms: Mapped[int] = mapped_column(Integer, default=0)
    cost_estimate: Mapped[float | None] = mapped_column(Float, nullable=True)  # 近似成本（本期留空，由 llm_usage 聚合）
    status: Mapped[str] = mapped_column(String(20), default="ok")  # ok / degraded / error
    error: Mapped[str | None] = mapped_column(String(500), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), index=True)

# ── llm_usage.py ──
# LLM token 用量统计与额度（2026-08-11：免费额度展示；总量仅主账号可设）
class LlmUsage(Base):
    """单次 LLM 调用用量（llm_client 落库，后台异步写入不阻塞主流程）"""
    __tablename__ = "llm_usage"

    # 批8 块 D M1（唯一 schema 动作）：面板按（账号 × 窗口）与（用途 × 窗口）过滤聚合，
    # 原表只有 created_at 单列索引 ⇒ 补两条复合索引（列一字未动）。迁移 c3d5e7f9a1b2 同源引入。
    __table_args__ = (
        Index("ix_llm_usage_user_created", "user_id", "created_at"),
        Index("ix_llm_usage_task_created", "task", "created_at"),
    )

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    user_id: Mapped[int | None] = mapped_column(Integer, nullable=True)  # None=服务器级/未知
    config_id: Mapped[int | None] = mapped_column(Integer, nullable=True)  # 命中的 user_llm_configs.id（#68 P6）
    group_owner_id: Mapped[int | None] = mapped_column(Integer, nullable=True)  # 家庭根账号（#68 P6 组聚合）
    task: Mapped[str | None] = mapped_column(String(30), nullable=True)  # 用途归因（审计 P1-07，2026-08-15）
    channel: Mapped[str | None] = mapped_column(String(30), nullable=True)  # 渠道归因（T6-M2，2026-09-27）：app / wechat_ilink / server；NULL=未归因（历史行不回填）
    provider: Mapped[str | None] = mapped_column(String(30), nullable=True)
    model: Mapped[str | None] = mapped_column(String(50), nullable=True)
    prompt_tokens: Mapped[int] = mapped_column(Integer, default=0)
    completion_tokens: Mapped[int] = mapped_column(Integer, default=0)
    total_tokens: Mapped[int] = mapped_column(Integer, default=0)
    reasoning_tokens: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), index=True)
class LlmUsageLimit(Base):
    """总额度设置（免费额度总量，单行 id=1；0=未设置）"""
    __tablename__ = "llm_usage_limits"

    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    total_limit: Mapped[int] = mapped_column(Integer, default=0)
    updated_by: Mapped[int | None] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), onupdate=func.now())
class UserLlmLimit(Base):
    """按账号 LLM 额度覆盖（A8，2026-09-20）：有行=该账号用这个值，无行=回落全局 llm_usage_limits.id=1。

    与 LlmUsageLimit 的关系：全局行是「服务器默认」，本表是「账号覆盖」；生效值 = 覆盖 > 全局 > 未设置
    （判定、回落、写入一律走 app/application/llm_quota.py，本模型只描述存储）。

    - ``total_limit`` 允许 0：显式「该账号额度为 0」，与「无覆盖」靠**有无行**区分（不看值）；
    - ``user_id`` 不挂 users 外键：与 api_configs.user_id 等既有「自由整型归属」一致（账号删除
      后残留行不阻塞删除，且 0/-1 之类服务器哨兵对 FK 违约）。
    """
    __tablename__ = "user_llm_limits"

    user_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    total_limit: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    updated_by: Mapped[int | None] = mapped_column(Integer, nullable=True)
    updated_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), onupdate=func.now())

# ── task_llm_config.py ──
# 任务专用 LLM 配置：user_id=0=服务器级全局、>0=用户级；task 指定用途（记忆/卡片/情绪/状态/复习/主动消息/日记/时光）
# 与 api_configs（聊天主链路 chat 配置）并存：任务配置命中时优先于 chat 配置，实现"按任务指定模型"。
# api_key 支持多 Key 池（逗号/换行分隔或 JSON 数组），llm_client 按请求轮换。
class TaskLlmConfig(Base):
    __tablename__ = "task_llm_configs"
    __table_args__ = (UniqueConstraint("user_id", "task", name="uq_task_llm_user_task"),)

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    # 0 = 服务器级全局哨兵：**不挂 users FK**（与 api_configs / vlm_configs 等同口径）。
    # 2026-11-18 修：此前误挂 ForeignKey("users.id")，而 users 表没有 id=0 的行
    # ⇒ 服务器级任务模型的首次保存必 FOREIGN KEY constraint failed（前端 500）。
    # 迁移 c6f8b0d2e4a7 负责把已有库里的这条外键拆掉。
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    task: Mapped[str] = mapped_column(String(20), nullable=False)
    base_url: Mapped[str | None] = mapped_column(String(255), nullable=True)
    api_key: Mapped[str | None] = mapped_column(EncryptedText, nullable=True)  # 支持多 Key（逗号/JSON 数组）
    model: Mapped[str | None] = mapped_column(String(80), nullable=True)
    provider: Mapped[str | None] = mapped_column(String(30), nullable=True)
    capabilities: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    enabled: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now(), onupdate=func.now())

# ── emotion_care_task.py ──
# AI 情绪关怀任务表（用户低落 → 角色延迟主动关心）
class EmotionCareTask(Base):
    __tablename__ = "emotion_care_tasks"

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id"), nullable=False)
    character_id: Mapped[int] = mapped_column(Integer, ForeignKey("ai_characters.id", ondelete="CASCADE"), nullable=False)
    trigger_msg: Mapped[str] = mapped_column(String(500), default="")
    due_at: Mapped[datetime] = mapped_column(DateTime, nullable=False)
    status: Mapped[str] = mapped_column(String(20), default="pending")  # pending|done|cancelled
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now())
    finished_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)

# ── tool_permission.py ──
# AI 能力权限模型：用户级三档权限（allow/ask/forbid）+ 待确认动作表（2026-08-12）
#
# 设计参考 Operit 工具权限模型：全局默认档位 + 每能力例外，实际权限 = 例外优先。
class ToolPermission(Base):
    """用户级 AI 能力权限（scope="__global__" 表示全局默认档位）"""
    __tablename__ = "tool_permissions"

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id"), nullable=False)
    scope: Mapped[str] = mapped_column(String(40), nullable=False)  # image_gen / image_understand / tts / asr / browser / 渠道 scope / extension / __global__
    level: Mapped[str] = mapped_column(String(10), nullable=False, default="allow")  # allow / ask / forbid
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(
        DateTime, server_default=func.now(), onupdate=func.now()
    )

    __table_args__ = (
        UniqueConstraint("user_id", "scope", name="uq_user_scope"),
    )
class PendingPermissionAction(Base):
    """AI 主动调用能力的待确认动作（权限=ask 时挂起，用户确认后执行）"""
    __tablename__ = "pending_permission_actions"

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, ForeignKey("users.id"), nullable=False)
    session_id: Mapped[int] = mapped_column(Integer, ForeignKey("chat_sessions.id", ondelete="CASCADE"), nullable=False)
    character_id: Mapped[int] = mapped_column(Integer, ForeignKey("ai_characters.id", ondelete="CASCADE"), nullable=False)
    scope: Mapped[str] = mapped_column(String(40), nullable=False)
    action: Mapped[str] = mapped_column(Text, nullable=False)  # JSON 动作载荷（如生图 prompt）
    status: Mapped[str] = mapped_column(String(10), nullable=False, default="pending")  # pending / approved / denied / expired
    created_at: Mapped[datetime] = mapped_column(DateTime, server_default=func.now())
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
__all__ = [
    "AgentTask",
    "AgentTaskLog",
    "LlmUsage",
    "LlmUsageLimit",
    "UserLlmLimit",
    "TaskLlmConfig",
    "EmotionCareTask",
    "ToolPermission",
    "PendingPermissionAction",
]
