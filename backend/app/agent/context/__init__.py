"""context 注册表：build_context 主函数（步骤5：全 section 注册表驱动）。

``build_context`` 运行所有已注册 section（template 槽 + append 块），把各分区值收集进
``_section_values`` 后委托 ``context.assembly.assemble_context`` 完成最终组装
（模板 .format + 追加块 + 系统总量裁剪）。

入口口径（A22 ⑤-b，2026-10-03 转正）：``agent_context_registry`` flag 与其 flag-off 回退分支**已删除**，
本模块的 ``build_context`` 是 ``context_builder.build_context`` 的唯一装配入口（判据＝生产库无该键覆盖行
＋回退观测 ``context_legacy_flag_off`` 接入后 7 周 0 命中）。最终组装器 ``assemble_context`` 现居 ``context/assembly.py``（A23 归位，2026-10-04：旧文件
``legacy.py``、旧入口名 ``build_context_legacy`` 与 ``context_builder`` 里的薄壳委托一并退场）。

每个 section 异常仅记 ``_logger.warning`` 跳过（不拖垮整体，维持现状）。
单 section 抛异常不影响其他 section 的注入。

注：对 ``context_builder`` 的 import 一律放在函数内（惰性）——因 context_builder 顶层
import 本包的子模块（section_*）会先触发本包 ``__init__``，若在顶层再回引 context_builder
会造成 import 循环。
"""
from __future__ import annotations

import logging

from app.agent.context.sections import get_sections, TARGET_APPEND, TARGET_TEMPLATE
from app.agent.context import section_mcp as _section_mcp  # noqa: F401  # 触发 MCP section 注册
from app.agent.context import section_memories as _section_memories  # noqa: F401  # 触发记忆 section 注册
from app.agent.context import section_persona as _section_persona  # noqa: F401
from app.agent.context import section_summaries as _section_summaries  # noqa: F401
from app.agent.context import section_moments as _section_moments  # noqa: F401
from app.agent.context import section_pet as _section_pet  # noqa: F401
from app.agent.context import section_phone as _section_phone  # noqa: F401
from app.agent.context import section_world as _section_world  # noqa: F401
from app.agent.context import section_overlay as _section_overlay  # noqa: F401
from app.agent.context import section_curated as _section_curated  # noqa: F401  # Ariadne 模块F：触发 curated 分区注册
from app.agent.context import section_prospective_cue as _section_prospective_cue  # noqa: F401  # Ariadne 模块G：触发 prospective cue 分区注册
from app.agent.context import section_working_state as _section_working_state  # noqa: F401  # M3-b（2026-09-07）：触发工作记忆注入分区注册
from app.agent.context import section_user_now as _section_user_now  # noqa: F401  # §20（2026-09-04）：触发用户最新状态分区注册
from app.agent.context import section_current_state as _section_current_state  # noqa: F401  # C3（2026-09-10）：触发用户现状锚点分区注册
# A42 ②c 注入档（2026-10-10）：触发投影 append 分区注册。**必须在这里 import**——注册靠 import 时登记，
# 而本包顶层不能引 assembly（会撞 context_builder 的 import 循环，见本文件 §注）。
from app.agent.context import section_projection as _section_projection  # noqa: F401
from app.agent.context.section_memories import _bump_memory_round  # P3-5：注册表路径先 bump 再跑 sections

_logger = logging.getLogger("agent.context")

# B10 埋点小活（2026-09-29，Z1）：section_budget 补「空段 key 名单」的体积阈值。
# obs_event 落库时把 steps_json 硬截到 1600 字符（见 memory/observability.py），既有 sections
# 段已按 top-16 截断；名单再不加阈值就会顶穿上限、把留痕截成坏 JSON。三段阈值任一超限即
# 截断并标 truncated=True（只影响观测载荷，注入行为/配额/裁剪一字未动）。
# 阈值取意：整轮 46 段全空（现实最坏形态）时 detail 序列化仍 <1600——按真注册表 key 实测，
# sections(top-16)+计数字段约 1000 字符，留给名单 ≤320 字符 / ≤24 个（现实每轮约 7 段空，余量充足）。
_EMPTY_KEYS_MAX = 24
_EMPTY_KEYS_CHAR_BUDGET = 320
_EMPTY_KEY_MAX_CHARS = 60  # 与读端 _aggregate_section_breakdown 的 key[:60] 同一口径


def _empty_keys_payload(loads: list[dict]) -> tuple[list[str], bool]:
    """从逐段累计结果里取「空段 key 名单」：去重、保持声明序，超阈值截断并回报是否被截。

    纯函数、只读 ``loads``，不碰注入结果。重复 key 不算截断（先判重再判阈值）。
    """
    keys: list[str] = []
    seen: set[str] = set()
    used = 0
    for item in loads:
        if not item.get("empty"):
            continue
        key = str(item.get("key") or "")[:_EMPTY_KEY_MAX_CHARS]
        if not key or key in seen:
            continue
        if len(keys) >= _EMPTY_KEYS_MAX or used + len(key) > _EMPTY_KEYS_CHAR_BUDGET:
            return keys, True
        seen.add(key)
        keys.append(key)
        used += len(key)
    return keys, False


def _declared_keys_n(loads: list[dict]) -> int:
    """本轮**去重后**的声明段 key 数（含空段）——空段名单的分母，与 total（按执行次数计）区分。"""
    return len({str(x.get("key") or "") for x in loads if x.get("key")})


def _load_ctx_builder():
    """惰性导入 context_builder（含 _EST_CHARS_PER_TOKEN 等裁剪常量）。"""
    from app.agent import context_builder as _cb
    return _cb


async def _resolve_trim(state: dict) -> dict:
    """热度裁剪参数（与 assemble_context 口径一致）：core/anchors 注入上限需要。"""
    _cb = _load_ctx_builder()
    hot = True
    try:
        hot = await _cb._is_hot_character(state["character_id"], state.get("user_id"))
    except Exception:
        hot = True
    return _cb._trim_limits(hot)


async def _run_sections(state: dict, ctx: dict) -> dict:
    """注册表驱动：调用已注册 section 的 builder，收集各分区值。

    - template 槽：``values[key] = text``（str，未裁剪原始值，由 assemble_context 统一裁剪）；
      key 采用 ``sec.key``（legacy 覆盖块按 key 读取；pets 的 slot 为 ``pets_info``、key 为 ``pets``，
      以 key 记录才能被 legacy 覆盖块识别并跳过内联）；
    - append 块：``values[key] = list[str]``（每条即一条追加 system 消息内容）。
    单个 section 抛异常仅记 warning 跳过（不拖垮整体，维持现状）。

    P3-1（2026-08-31）：记录**所有已执行** section 的键——包括结果为空的键（template 空串 /
    append 空列表）——一并写入 ``values``，供 ``assemble_context`` 用「key in _sv」判断并
    跳过对应内联计算（消除注册表 + legacy 双重 DB 查询）。空值亦写入，使 legacy 占位符语义
    （如 moments 无内容仍「暂无」、pets 仍「无」）与内联一致；section 抛异常未执行时不写入，
    legacy 照常内联计算兜底（行为与现状一致）。
    """
    values: dict[str, object] = {}
    # T5 M0 项3（2026-09-27，A4 批 6）：每段注入体量留痕——逐段累计 (key, chars, empty) 三元信息，
    # 循环结束后**只写一条**聚合事件（不每段一条，避免刷量）。只读已收集结果，不改任何 section
    # 返回值；复用既有观测通道与既有门控 memory_trace_debug（obs_event 内部已按它开关，不新造开关）；
    # 异常一律吞掉。detail 里的 sections 取 chars 最大的前 16 段（obs_event 落库截到 1600 字符，
    # 全量 40+ 段会截断成坏 JSON），总数/空段数/总字符数恒按全部段计。
    # B10（2026-09-29，Z1）：追加 empty_keys/declared_keys_n/truncated 三项观测载荷——空段 key
    # 名单此前只有 n_empty 计数没有名字，无法判断「哪些段长期为空」；阈值见 _EMPTY_KEYS_* 常量。
    # 仍是每轮一条、仍只读累计结果，不改任何注入行为。
    _loads: list[dict] = []
    for sec in get_sections():
        if not sec.enabled:
            continue
        try:
            text = await sec.builder(state, ctx)
        except Exception as e:
            _logger.warning("context section %s failed: %s", sec.key, e)
            # F8 回退观测：section 异常→legacy 内联重算兜底（观测一版本零命中后可内联分支随 legacy 收编，F8-2 前置 B）
            try:
                from app.memory.observability import obs_event
                obs_event(state.get("character_id"), "context_section_failed",
                          {"key": sec.key, "error": str(e)[:100]})
            except Exception:
                pass
            continue
        if sec.target == TARGET_TEMPLATE and sec.slot:
            values[sec.key] = text
        elif sec.target == TARGET_APPEND:
            # 统一为 list[str]（每条即一条追加 system 消息内容）
            if isinstance(text, str):
                values[sec.key] = [text]
            else:
                values[sec.key] = list(text)
        if sec.key in values:
            _v = values[sec.key]
            if isinstance(_v, str):
                _chars = len(_v)
            elif isinstance(_v, (list, tuple)):
                _chars = sum(len(str(x)) for x in _v)
            else:
                _chars = 0
            _loads.append({"key": sec.key, "chars": _chars, "empty": _chars <= 0})
    try:
        from app.memory.observability import obs_event

        _top = sorted(_loads, key=lambda x: -x["chars"])[:16]
        # B10（Z1）：既有四个字段名与取值一字未动（读端 Y2 按它们取值），只新增名单三项。
        # 空段 key 名单此前只有计数没有名字 ⇒ 无法判断「哪些段长期为空」。
        _empty_keys, _keys_truncated = _empty_keys_payload(_loads)
        obs_event(state.get("character_id"), "section_budget", {
            "sections": _top,
            "total": len(_loads),
            "n_empty": sum(1 for x in _loads if x["empty"]),
            "chars_total": sum(x["chars"] for x in _loads),
            "empty_keys": _empty_keys,
            "declared_keys_n": _declared_keys_n(_loads),
            "truncated": _keys_truncated,
        })
    except Exception as e:
        _logger.warning("section budget obs failed: %s", e)
    return values


async def build_context(state: dict, *, stream: bool | None = None) -> dict:
    """组装 state["context_messages"]（注册表驱动版，行为与旧版 build_context 零变化）。

    - `stream`（P2-A）：显式标记流式模式；None 时从 state 推断（state["stream_sink"] 非空 = 流式）。
    - 检索区轮次 +1 在 assemble_context 的角色存在检查后执行（与旧版位置一致，
      保证 N 轮去重语义不变）。
    """
    _cb = _load_ctx_builder()

    from app.agent.context.assembly import assemble_context
    est_chars_per_token = _cb._EST_CHARS_PER_TOKEN
    is_stream = bool(state.get("stream_sink")) if stream is None else bool(stream)

    trim = await _resolve_trim(state)

    ctx = {
        "is_stream": is_stream,
        "trim": trim,
        "est_chars_per_token": est_chars_per_token,
    }
    # Resolve before sections and reuse these rows for this assembly only.
    try:
        if int(state.get("reasoning_level", 0) or 0) in (1, 2):
            await _section_overlay._ensure_reasoning_names(state, ctx)
    except (TypeError, ValueError):
        pass
    # P3-5（2026-08-25）：检索区轮次 +1 移到 sections 之前——注册表路径与纯 legacy 路径都先 bump
    # 再算记忆/检索区/Lorebook（sticky/cooldown），保证两条路径轮次一致（消除 off-by-one）。
    # assemble_context 在 _section_values 非空（注册表路径）时不再重复 bump。
    _bump_memory_round(state["character_id"])

    from app.memory.setting_usage import capture_omissions
    with capture_omissions(state.get("user_id"), state["character_id"]):
        values = await _run_sections(state, ctx)
        return await assemble_context(state, stream=stream, _section_values=values, _trim=trim, _read_context=ctx)
