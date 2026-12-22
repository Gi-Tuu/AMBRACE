# -*- coding: utf-8 -*-
"""「最终装配」级测试：append 分区真的进了 prompt + 结构性护栏（2026-09-18）。

背景：5 个 append 分区（``current_state_anchor`` / ``user_now`` / ``working_state`` /
``recall_capability`` / ``group_char_cognition``）此前「注册了但从未挂载」——builder 每轮
都跑、结果无人消费，等于永不注入（见 docs/context-order-convention.md §2.4）。本文件用
**真正的装配函数** ``assemble_context`` 断言这些块的文本确实出现在 ``context_messages``
里，并加一条**结构性护栏**：任何新增的 append 分区若忘了在 ``assembly.py`` 挂载，本文件直接变红。

覆盖：
1. 5 个分区的挂载点断言（块文本真的进了 system 消息）+ 闸门关/无数据时的零行为断言；
2. 挂载相对顺序断言（位置即语义）+ user 消息仍是最后一条（红线②）；
3. 真实 builder 端到端：``recall_capability``（闸门开/关）、``working_state``（有行/无行）；
4. 结构性护栏：所有 enabled 的 append 分区必须「已挂载」或「在显式豁免清单里」；
5. ``world_facts`` 槽位在 ``chat_history`` 之前（模板级 + 装配产物级）。

（项目未装 pytest-asyncio，统一 asyncio.run 同步执行。）
"""
import asyncio
import ast
import importlib.util
import json
import re
from pathlib import Path

import pytest
from sqlalchemy import select

from _dbclone import clone_engine, make_session_factory

import app.agent.context as _ctx  # noqa: F401  触发所有 section_*.py 注册
from app.agent.context import assembly as assembly_mod
from app.agent.context.sections import TARGET_APPEND, TARGET_TEMPLATE, get_sections

ASSEMBLY_PY = Path(__file__).resolve().parents[1] / "app" / "agent" / "context" / "assembly.py"
CONTEXT_BUILDER_PY = Path(__file__).resolve().parents[1] / "app" / "agent" / "context_builder.py"


def test_order_audit_expands_helpers_at_callsite(tmp_path, monkeypatch):
    """定义顺序不决定落位；未注册键也按主模板的执行边界分类。"""
    script = ASSEMBLY_PY.parents[4] / "scripts" / "audit_context_order.py"
    spec = importlib.util.spec_from_file_location("context_order_audit", script)
    audit = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(audit)
    source = tmp_path / "assembly.py"
    source.write_text('''async def _append_registered_second(state, _sv):
    if "second" in _sv:
        pass

async def _append_registered_first(state, _sv):
    if "first" in _sv:
        pass

async def assemble_context(state):
    value = _section_values.get("template_key")
    state["context_messages"] = []
    await _append_registered_first(state, _sv)
    await _append_registered_second(state, _sv)
''', encoding="utf-8")
    monkeypatch.setattr(audit, "ASSEMBLY_PY", source)
    points, _ = audit.legacy_consumption()
    assert [(key, kind) for _, key, kind in points] == [
        ("template_key", "template"), ("first", "append"), ("second", "append"),
    ]


# 本批挂载的 5 个分区（顺序 = assembly.py 挂载链中的先后，用于相对顺序断言）
MOUNTED_KEYS = (
    "current_state_anchor",
    "user_now",
    "working_state",
    "recall_capability",
    "group_char_cognition",
)

# 显式豁免清单（走「工具/资源声明」专用通道，不是 ``_sv[key]`` 直挂，属"已挂载"）：
# mcp_tools / mcp_resources 由 assembly.py 用 ``_section_values.get("mcp_*")`` 取出后经
# ``mcp_*_blocks`` 变量在主模板块之后统一 append（承载流式不注入 / 配额 / flag-off 内联兜底
# 等特殊逻辑），因此不出现在 ``if _sv and "<key>" in _sv`` 链里。
EXEMPT_APPEND_KEYS = {"mcp_tools", "mcp_resources"}

# 批 4 M2-b1（2026-10-01）：经 **context_builder 装配尾部**注入的 append 分区（非 assembly.py if 链）。
# 这类分区的 builder 仍由注册表 ``_run_sections`` 执行并把结果缓存进 ``state``，但**落位**由
# ``context_builder._inject_thought_pool_block`` 在装配尾部插到 continue_payload（【系统指令】）
# 之前（红线②：诉求/指令恒最后）——故它不在 assembly.py 的 ``_sv`` 消费点里，但**确实被消费**
# （不是"算了就丢"）。配套复核见 ``test_context_builder_mounted_keys_really_consumed``。
CONTEXT_BUILDER_MOUNTED_KEYS = {"thought_pool"}


# ────────────────────────────────────────────────────────────── 结构性护栏用的源码解析


def _append_mount_keys() -> set[str]:
    """从装配分区 helper 抽取被消费的 key（= 真实 append 挂载点）。

    落位仍由 helper 在 assembly.py 中的调用先后决定；此处核实每个 helper 实际读取的键。
    """
    source = ASSEMBLY_PY.read_text(encoding="utf-8")
    tree = ast.parse(source)
    mounted = {
        "_append_registered_state_sections",
        "_append_registered_material_sections",
        "_append_registered_instruction_sections",
        "_append_host_tail",
    }
    helper_sources = [
        ast.get_source_segment(source, node)
        for node in tree.body
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
        and node.name in mounted
    ]
    assert len(helper_sources) == len(mounted), "装配挂载 helper 缺失"
    pats = (re.compile(r'"([a-z_]+)"\s+in\s+_sv'),)
    keys: set[str] = set()
    for source_text in helper_sources:
        for ln in source_text.splitlines():
            for pat in pats:
                keys.update(pat.findall(ln))
    return keys


# ────────────────────────────────────────────────────────────── 装配夹具


@pytest.fixture(scope="session")
def asm_db(tmp_path_factory):
    """会话级临时库（模板库克隆，见 tests/_dbclone.py；pytest 托管 tmp_path_factory）：
    User + AICharacter(13) 一行就够。

    装配函数只查这两张表就能走到 append 链；其余分区走 try/except 内联兜底（空库返回空）。
    """
    db_file = (tmp_path_factory.mktemp("ctx") / "ctx.db").as_posix()
    engine = clone_engine(db_file)
    factory = make_session_factory(engine)

    async def _seed():
        from app.models.character import AICharacter
        from app.models.user import User

        async with factory() as db:
            db.add(User(id=1, username="u1", nickname="用户"))
            db.add(AICharacter(
                id=13, user_id=1, name="酱", personality="温柔",
                chat_style="口语化", relation_type="朋友", is_active=True,
            ))
            await db.commit()

    asyncio.run(_seed())
    old = assembly_mod.async_session_factory
    assembly_mod.async_session_factory = factory
    yield factory
    assembly_mod.async_session_factory = old
    asyncio.run(engine.dispose())


_NO_CALLER = object()  # 传给 _assemble(user_id=...) 表示「宿主 state 里根本没有 user_id」


def _assemble(sv: dict, *, user_id=1, group_id=None) -> list[dict]:
    """跑真正的装配函数，返回 state["context_messages"]。

    ``relationship`` 总是带上（注册表路径必然有该键）→ 跳过 assemble_persona_context；
    ``_trim`` 显式传入 → 跳过 _is_hot_character；两者都只是为了去掉与挂载无关的 DB 查询。
    ``user_id`` 默认 1（既有口径）；传 ``_NO_CALLER`` 模拟宿主拿不到调用者（键缺失，
    不是置 None——置 None 会让其它 ``state.get("user_id", 1)`` 分支读到 None，混进无关差异）。
    """
    from app.agent.context_builder import _trim_limits

    state = {
        "user_message": "在吗",
        "character_id": 13,
        "user_id": 1,
        "session_id": 1,
        "intent": "",
        "retrieved_memories": [],
        "context_messages": [],
        "character_info": {},
        "ai_response": "",
        "should_update_memory": False,
        "new_memories": [],
        "emotional_state": "",
        "bio_update": None,
        "status_update": None,
        "lang": "zh",
    }
    if group_id is not None:
        state["group_id"] = group_id
    if user_id is _NO_CALLER:
        state.pop("user_id")
    else:
        state["user_id"] = user_id
    out = asyncio.run(assembly_mod.assemble_context(
        state, _section_values={"relationship": "", **sv}, _trim=_trim_limits(True),
    ))
    return out["context_messages"]


def _system_texts(messages: list[dict]) -> list[str]:
    return [m["content"] for m in messages if m["role"] == "system"]


# ────────────────────────────────────────────────────────────── 1. 挂载点断言


@pytest.mark.parametrize("key", MOUNTED_KEYS)
def test_mounted_append_block_reaches_prompt(asm_db, key):
    """闸门开/有数据：builder 返回的块文本必须真的出现在 context_messages 的 system 消息里。"""
    marker = f"@@{key}-BLOCK@@"
    texts = _system_texts(_assemble({key: [marker]}))
    assert any(marker in t for t in texts), f"{key} 未进入 context_messages（挂载缺失）"


@pytest.mark.parametrize("key", MOUNTED_KEYS)
def test_append_block_absent_when_empty_or_missing(asm_db, key):
    """闸门关/无数据（空列表）或键缺失（纯自算路径 _section_values=None）→ 不追加任何块（零行为变化）。"""
    baseline = len(_system_texts(_assemble({})))
    assert len(_system_texts(_assemble({key: []}))) == baseline, f"{key} 空列表仍追加了块"
    assert len(_system_texts(_assemble({}))) == baseline


def test_mounted_blocks_keep_relative_order_and_user_last(asm_db):
    """位置即语义：5 块按挂载链先后出现；user 消息仍是最后一条（红线②）。"""
    messages = _assemble({k: [f"@@{k}@@"] for k in MOUNTED_KEYS})
    joined = "\n".join(_system_texts(messages))
    positions = [joined.index(f"@@{k}@@") for k in MOUNTED_KEYS]
    assert positions == sorted(positions), f"挂载顺序错乱: {list(zip(MOUNTED_KEYS, positions))}"
    assert messages[-1]["role"] == "user", "user 消息必须是最后一条"


def test_recall_capability_mounted_between_search_and_group(asm_db):
    """recall_capability 紧随 search_capability、在 group_dynamics 之前。"""
    joined = "\n".join(_system_texts(_assemble({
        "search_capability": ["@@SC@@"],
        "recall_capability": ["@@RC@@"],
        "group_dynamics": ["@@GD@@"],
    })))
    assert joined.index("@@SC@@") < joined.index("@@RC@@") < joined.index("@@GD@@")


# ────────────────────────────────────────────────────────────── 2. 真实 builder 端到端


def test_recall_capability_real_builder_injected_when_flag_on(asm_db, monkeypatch):
    """真实 builder + 真实装配：flag memory_recall_second_hop 开 → 规则声明进 prompt。"""
    from app.agent.context import section_memories as smem
    from app.agent.loop import AGENT_FLAGS

    monkeypatch.setitem(AGENT_FLAGS, "memory_recall_second_hop", True)
    blocks = asyncio.run(smem.recall_capability_section({"character_id": 13, "user_id": 1}, {}))
    assert len(blocks) == 1 and "【记忆调取规则】" in blocks[0]

    joined = "\n".join(_system_texts(_assemble({
        "search_capability": ["@@SC@@"],
        "recall_capability": blocks,
        "group_dynamics": ["@@GD@@"],
    })))
    assert "【记忆调取规则】" in joined
    assert joined.index("@@SC@@") < joined.index("【记忆调取规则】") < joined.index("@@GD@@")


def test_recall_capability_real_builder_absent_when_flag_off(asm_db, monkeypatch):
    """flag 关（默认）→ builder 返空 → 不追加任何块（与修复前逐字节一致）。"""
    from app.agent.context import section_memories as smem
    from app.agent.loop import AGENT_FLAGS

    monkeypatch.setitem(AGENT_FLAGS, "memory_recall_second_hop", False)
    blocks = asyncio.run(smem.recall_capability_section({"character_id": 13, "user_id": 1}, {}))
    assert blocks == []
    baseline = len(_system_texts(_assemble({})))
    out = _assemble({"recall_capability": blocks})
    assert len(_system_texts(out)) == baseline
    assert not any("【记忆调取规则】" in t for t in _system_texts(out))


def test_working_state_real_builder_injected(asm_db, monkeypatch):
    """真实 builder + 真实装配：灰度角色 char13 有 working_state 行 → 【工作记忆】进 prompt。

    section 内部是函数内 ``from app.db.database import async_session_factory``，故此处
    再打一次桩（函数级 monkeypatch 自动还原），让它与本文件的临时库同源。
    """
    from app.agent.context import section_working_state as sws
    from app.db import database as db_mod
    from app.models.memory import Memory

    monkeypatch.setattr(db_mod, "async_session_factory", asm_db)

    async def _seed():
        async with asm_db() as db:
            db.add(Memory(
                user_id=1, character_id=13, memory_type="working_state",
                content=json.dumps({
                    "version": 1,
                    "ongoing": [{"topic": "准备考试", "detail": "下周", "evidence_ids": [1]}],
                    "open_questions": [], "relationship_notes": [],
                }, ensure_ascii=False),
                scope="private", source="system", importance=60.0,
            ))
            await db.commit()

    asyncio.run(_seed())
    blocks = asyncio.run(sws.working_state_section(
        {"character_id": 13, "user_id": 1, "session_id": 1}, {},
    ))
    assert len(blocks) == 1 and "【工作记忆" in blocks[0]

    hit = [m for m in _assemble({"working_state": blocks})
           if m["role"] == "system" and "【工作记忆" in m["content"]]
    assert len(hit) == 1
    assert "正在进行：准备考试（下周）" in hit[0]["content"]

    # 清理种子行，避免污染同库其它用例
    async def _cleanup():
        async with asm_db() as db:
            for row in (await db.execute(
                select(Memory).where(Memory.character_id == 13)
            )).scalars().all():
                await db.delete(row)
            await db.commit()

    asyncio.run(_cleanup())


# ────────────────────────────────────────────────────────────── 3. 结构性护栏


def test_every_enabled_append_section_is_mounted_or_exempt():
    """护栏：新增 append 分区却忘了在 assembly.py 挂载 → 本条直接变红。

    判定 = ``get_sections()`` 里 target=append 且 enabled 的 key，必须落在
    assembly.py 主模板块之后的消费点里，或在显式豁免清单里（见 EXEMPT_APPEND_KEYS）。
    """
    mounts = _append_mount_keys()
    missing = [
        s.key for s in get_sections()
        if s.target == TARGET_APPEND and s.enabled
        and s.key not in mounts and s.key not in EXEMPT_APPEND_KEYS
        and s.key not in CONTEXT_BUILDER_MOUNTED_KEYS
    ]
    assert not missing, (
        f"以下 append 分区注册了但 assembly.py 从不消费（算了就丢），请在 assembly.py 挂载或加入豁免清单: {missing}"
    )


def test_guardrail_is_not_vacuous():
    """护栏自检：本批 5 个 key 必须来自真实挂载点（防止靠"全豁免"把护栏架空）。"""
    mounts = _append_mount_keys()
    assert mounts, "assembly.py 挂载点解析为空（解析逻辑失效）"
    for key in MOUNTED_KEYS:
        assert key in mounts, f"{key} 不在 assembly.py 挂载点里"


def test_exempt_keys_really_consumed_by_assembler():
    """豁免清单复核：mcp_tools / mcp_resources 确实走工具通道被消费（不是漏挂）。"""
    src = ASSEMBLY_PY.read_text(encoding="utf-8")
    for key in EXEMPT_APPEND_KEYS:
        assert f'_section_values.get("{key}"' in src, f"{key} 已不在 legacy 取值点（豁免需复核）"
        assert f"for _mcp_b in {key}_blocks:" in src, f"{key} 未走 _blocks 通道 append（豁免需复核）"


def test_context_builder_mounted_keys_really_consumed():
    """批 4 M2-b1 复核：context_builder 挂载的 append 分区确实被装配尾部消费（不是漏挂）。

    ``thought_pool`` 的 builder 由注册表执行并缓存进 state，落位由 context_builder 的
    ``_inject_thought_pool_block`` 在装配尾部完成——本条钉死该注入函数存在、被 build_context
    调用、且读的就是 section 缓存键（防止"注册了却没人注入"的真空豁免）。
    """
    src = CONTEXT_BUILDER_PY.read_text(encoding="utf-8")
    assert "async def _inject_thought_pool_block" in src, "context_builder 缺少念头块注入函数"
    assert "_inject_thought_pool_block(" in src, "build_context 未调用念头块注入（注册了却不消费）"
    # 注入函数读的缓存键须与 section 写入口径一致（_thought_pool_block）
    assert "_thought_pool_block" in src, "context_builder 未读 section 的念头缓存键（双查/漏接风险）"
    # 落位红线②：素材块插在 continue_payload（【系统指令】）之前
    assert "【系统指令】" in src, "context_builder 念头块未按红线②锚定 continue_payload"


# ────────────────────────────────────────────────────────────── 4. world_facts 位置


def test_world_facts_slot_precedes_chat_history_in_template():
    """模板级：{world_facts} 必须排在 {chat_history} 之前（状态/条件前置）。"""
    from app.agent.context_builder import SYSTEM_PROMPT_TEMPLATE

    assert SYSTEM_PROMPT_TEMPLATE.index("{world_facts}") < SYSTEM_PROMPT_TEMPLATE.index("{chat_history}")


def test_world_facts_block_precedes_chat_history_in_assembled_prompt(asm_db):
    """装配产物级：主模板块里「当前世界状态」整块在「最近的对话上下文」之前。"""
    first = _system_texts(_assemble({"world_facts": "@@WF@@", "chat_history": "@@CH@@"}))[0]
    assert "## 当前世界状态" in first and "## 最近的对话上下文" in first
    assert first.index("@@WF@@") < first.index("@@CH@@")


# ──────────────────────────────────────────── 3. 落位取舍固化（2026-09-18 拍板）


def test_trio_sits_after_mcp_before_materials(asm_db):
    """现状三连落位取舍固化（2026-09-18 拍板：采用 Codex 推荐）。

    固定次序：MCP 能力声明 → 现状三连（anchor → user_now → working_state）→ 素材块（织库/设定…）
    → …… → user 消息恒为最后一条。

    理由：①「MCP 最前」是既有约定（能力声明＝条件类）；②三连属状态类，必须排在**全部素材块之前**；
    ③三连变化频率低于每轮，靠前不显著伤缓存前缀（见 docs/context-order-convention.md §0.1）。
    本用例把该取舍从「口头约定」变成「会变红的不变式」，防日后同类漂移。
    """
    keys = ("mcp_tools", "current_state_anchor", "user_now", "working_state", "weave_full", "lorebook")
    sv = {k: [f"@@{k.upper()}@@"] for k in keys}
    messages = _assemble(sv)
    joined = "\n".join(_system_texts(messages))
    pos = [joined.index(f"@@{k.upper()}@@") for k in keys]
    assert pos == sorted(pos), f"落位漂移（期望 MCP→三连→素材）: {list(zip(keys, pos))}"
    assert messages[-1]["role"] == "user", "user 消息必须是最后一条"


# ──────────────────────────────── 4. 插件 hook 越位治理（方案 C，2026-09-18）


def _fake_plugin(name: str, hooks: dict):
    from app.plugins import registry

    registry._loaded[name] = {"info": {"name": name}, "hooks": hooks, "actions": {}, "router": None}
    registry._enabled[name] = True


def _drop_plugin(name: str):
    from app.plugins import registry

    registry._loaded.pop(name, None)
    registry._enabled.pop(name, None)


def test_context_inject_block_lands_before_user(asm_db):
    """方案 C 主断言：插件 context_inject 追加的块必须落在宿主 user **之前**（红线②）。

    dsh 设计 §4.3 A 组：位移后插件块落在 continue_payload 之前；并做「非空跑自检」——
    假插件 hook 必须真的被调用过，否则「user 最后」是空断言（原盲区）。
    """
    calls = {"n": 0}

    async def _hook(ctx):
        calls["n"] += 1
        ctx["context_messages"].append({"role": "system", "content": "@@PLUGIN@@"})

    _fake_plugin("_ctx_place", {"context_inject": [_hook]})
    try:
        msgs = _assemble({"continue_payload": ["@@CONTINUE@@"], "weave_full": ["@@WEAVE@@"]})
    finally:
        _drop_plugin("_ctx_place")

    assert calls["n"] == 1, "假插件 hook 未被调用 → 断言空跑"
    joined = "\n".join(m["content"] for m in msgs if m.get("role") == "system")
    assert "@@PLUGIN@@" in joined
    plugin_idx = next(i for i, m in enumerate(msgs) if "@@PLUGIN@@" in (m.get("content") or ""))
    last_user = max(i for i, m in enumerate(msgs) if m.get("role") == "user")
    assert msgs[-1]["role"] == "user", "宿主 user 必须是最后一条"
    assert plugin_idx < last_user, "插件块落在 user 之后（越位未修）"
    assert joined.index("@@PLUGIN@@") < joined.index("@@CONTINUE@@"), "插件块必须在【系统指令】之前"


def test_host_context_inject_requires_caller_fail_closed(asm_db):
    """A2-M0 收尾：宿主 state 缺 user_id → **不向插件分发 context_inject**（不再兜底成 1 号账号）。

    兜底写法 ``state.get("user_id", 1)`` 会把「拿不到调用者」的这一轮冒充 1 号账号：插件按
    user_id 读写自己的数据（快照/账号）会串号，runtime scope 开时可见性集也取错。
    先正跑（带 caller 必须注入）再反跑，确保「不注入」不是空断言（同 A 组自检口径）。
    """
    calls: list = []

    async def _hook(ctx):
        calls.append(ctx.get("user_id"))
        ctx["context_messages"].append({"role": "system", "content": "@@NOID@@"})

    _fake_plugin("_ctx_nocall", {"context_inject": [_hook]})
    try:
        msgs = _assemble({"continue_payload": ["@@CONTINUE@@"]})  # 带 caller（user_id=1）
        assert calls == [1], "带 caller 时 hook 未跑 → 下面的反证是空断言"
        assert any("@@NOID@@" in t for t in _system_texts(msgs))

        calls.clear()
        assembly_mod._warned_inject_no_caller.clear()
        msgs2 = _assemble({"continue_payload": ["@@CONTINUE@@"]}, user_id=_NO_CALLER)
        assert calls == [], "缺 caller 仍分发 hook（user_id 被兜底成了 1 号账号）"
        assert not any("@@NOID@@" in t for t in _system_texts(msgs2)), "缺 caller 时插件块仍进了上下文"
        assert assembly_mod._warned_inject_no_caller, "无 caller 应告警一次（不静默丢注入）"
        # 不注入 ≠ 装配失败：宿主 user 仍是最后一条、继续指令仍在
        assert msgs2[-1]["role"] == "user"
        assert any("@@CONTINUE@@" in t for t in _system_texts(msgs2))
    finally:
        _drop_plugin("_ctx_nocall")
        assembly_mod._warned_inject_no_caller.clear()


def test_enforce_user_message_last_moves_strays(asm_db):
    """护栏纯函数：越位块按原相对顺序归位到宿主 user 之前；已归位时任调零移动（幂等）。"""
    from app.agent.context_builder import _enforce_user_message_last

    msgs = [
        {"role": "system", "content": "s0"},
        {"role": "user", "content": "host"},
        {"role": "system", "content": "stray1"},
        {"role": "system", "content": "stray2"},
    ]
    assert _enforce_user_message_last(msgs, user_index=1) == 2
    assert [m["content"] for m in msgs] == ["s0", "stray1", "stray2", "host"]
    assert _enforce_user_message_last(msgs, user_index=1) == 0


def test_enforce_user_message_last_ignores_forged_user(asm_db):
    """锚点用宿主下标而非「最后一条 role=user」：插件伪造的 user 消息只被移位、不被当锚点。"""
    from app.agent.context_builder import _enforce_user_message_last

    host = {"role": "user", "content": "host"}
    msgs = [
        {"role": "system", "content": "s0"},
        host,
        {"role": "system", "content": "stray"},
        {"role": "user", "content": "FORGED"},
    ]
    assert _enforce_user_message_last(msgs, user_index=1) == 2
    assert msgs[-1] is host, "宿主的 user 消息必须回到最后"
    assert msgs[2]["content"] == "FORGED", "伪造 user 只移位、不删改"


def test_enforce_user_message_last_noop_cases(asm_db):
    """零行为变化面：空列表 / 无 user / user 已在末尾 → 全部零移动。"""
    from app.agent.context_builder import _enforce_user_message_last

    assert _enforce_user_message_last([], user_index=None) == 0
    assert _enforce_user_message_last([{"role": "system", "content": "s"}]) == 0
    msgs = [{"role": "system", "content": "s"}, {"role": "user", "content": "u"}]
    assert _enforce_user_message_last(msgs, user_index=1) == 0
    assert [m["content"] for m in msgs] == ["s", "u"]


def test_source_order_hooks_before_user_guard_after():
    """结构回归护栏：hooks 先于 user；finalizer 之后执行归位再裁总配额。"""
    source = ASSEMBLY_PY.read_text(encoding="utf-8")
    tree = ast.parse(source)
    functions = {
        node.name: ast.get_source_segment(source, node)
        for node in tree.body
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    tail = functions["_append_host_tail"].splitlines()
    finalize = functions["_finalize_host_context"].splitlines()
    assemble = functions["assemble_context"].splitlines()

    def _first(lines, pred):
        for _i, _ln in enumerate(lines):
            if pred(_ln):
                return _i
        return None

    ci = _first(tail, lambda ln: 'run_hook("context_inject"' in ln)
    ips = _first(tail, lambda ln: "inject_prompt_skill(state)" in ln)
    user_ln = _first(tail, lambda ln: '"role": "user"' in ln)
    enf = _first(finalize, lambda ln: "_enforce_user_message_last(" in ln)
    quota = _first(finalize, lambda ln: "_apply_system_total_quota(state[" in ln)
    tail_call = _first(assemble, lambda ln: "_append_host_tail(" in ln)
    finalize_call = _first(assemble, lambda ln: "_finalize_host_context(" in ln)
    assert None not in (ci, ips, user_ln, enf, quota, tail_call, finalize_call)
    assert ci < user_ln and ips < user_ln, "插件 hook 调用必须早于 user append"
    assert enf < quota, "护栏必须在 user append 之后、配额裁剪之前"
    assert tail_call < finalize_call, "宿主尾块必须先组装再执行不变式与裁剪"


# ────────────────────────────────────────────────────────────── 6. template 槽位护栏（2026-09-19）
# 与 §3 的 append 护栏同族：template 分区的 slot 若未出现在 SYSTEM_PROMPT_TEMPLATE 里，
# ``str.format(**kwargs)`` 会**静默丢弃**该值（算了就丢）。append 侧护栏只扫 TARGET_APPEND，
# 结构上盖不住 template 槽（2026-09-19 只读审计发现，见 output/AMBRACE_上下文分区顺序审计_dsh_20260919.md）。

# 棘轮清单（只减不增）：注册为 template 槽但模板无占位。当前已清空——
# 2026-09-19 storyline_status 已落位（模板「你们最近的剧情」段新增 {storyline_status}，
# assembly.py 同步做哨兵「无」归一），清单清空；此后新增 template 槽缺占位直接判红。
EXEMPT_TEMPLATE_SLOTS = set()


def _template_placeholders() -> set[str]:
    """从 context_builder.py 的 SYSTEM_PROMPT_TEMPLATE 字面量抽取 ``{槽}`` 占位名。"""
    src = CONTEXT_BUILDER_PY.read_text(encoding="utf-8")
    m = re.search(r'SYSTEM_PROMPT_TEMPLATE\s*=\s*r?(?:"""(.*?)"""|\'\'\'(.*?)\'\'\')', src, re.S)
    assert m, "未能定位 SYSTEM_PROMPT_TEMPLATE 字面量（解析逻辑失效）"
    body = m.group(1) if m.group(1) is not None else (m.group(2) or "")
    return set(re.findall(r"\{([a-z_][a-z0-9_]*)\}", body))


def test_every_template_section_has_placeholder_or_exempt():
    """护栏：enabled 的 template 分区，其 slot 必须在 SYSTEM_PROMPT_TEMPLATE 里有占位。

    否则 ``.format()`` 静默丢弃该分区产出 —— 与 09-18 append 侧「算了就丢」同类缺陷。
    """
    placeholders = _template_placeholders()
    assert placeholders, "模板占位解析为空（解析逻辑失效）"
    missing = [
        s.key for s in get_sections()
        if s.target == TARGET_TEMPLATE and s.enabled and s.slot
        and s.slot not in placeholders and s.slot not in EXEMPT_TEMPLATE_SLOTS
    ]
    assert not missing, (
        "以下 template 分区注册了 slot 但 SYSTEM_PROMPT_TEMPLATE 无对应占位"
        f"（.format() 会静默丢弃，算了就丢）: {missing}"
    )


def test_template_slot_guard_is_not_vacuous():
    """护栏自检：占位解析必须含已知真实槽；棘轮清单不得残留已注销的 slot。"""
    placeholders = _template_placeholders()
    for known in ("memories", "chat_history", "world_facts", "current_time"):
        assert known in placeholders, f"模板占位解析漏掉了已知槽 {known}"
    registered = {s.slot for s in get_sections() if s.target == TARGET_TEMPLATE}
    assert EXEMPT_TEMPLATE_SLOTS <= registered, (
        f"棘轮清单里的 slot 已不存在，请清理: {EXEMPT_TEMPLATE_SLOTS - registered}"
    )


@pytest.fixture(autouse=True)
def _plugin_scope_flags_off(monkeypatch):
    """11-14 批 7 常驻化：作用域闸默认转 True；本文件场景与作用域无关，显式回旧档
    （作用域专属覆盖见 test_plugin_tenant_scope_m0/m4）。"""
    from app.flags.agent_flags import AGENT_FLAGS
    monkeypatch.setitem(AGENT_FLAGS, "plugin_user_scope", False)
    monkeypatch.setitem(AGENT_FLAGS, "plugin_runtime_scope", False)
    monkeypatch.setitem(AGENT_FLAGS, "plugin_disabled_route_gate", False)


def test_group_keeps_own_cognition_without_cross_group_feed(asm_db):
    messages = _assemble({"group_dynamics": ["@@OTHER@@"], "group_char_cognition": ["@@OWN@@"]}, group_id=2)
    text = "".join(_system_texts(messages))
    assert "@@OTHER@@" not in text and "@@OWN@@" in text
    assert messages[-1] == {"role": "user", "content": "在吗"}
