"""模型曾拒用工具不能成为长期能力判断。仅使用模拟模型、隔离数据库与本地工具桩。"""
import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker

from _dbclone import clone_engine
from app.agent import mcp_tools, tools
from app.agent.context import assembly, section_mcp
from app.agent.context_builder import _trim_limits
from app.agent.response_parser import parse_response
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import extractor
from app.memory.tool_experience import filter_tool_experience, strip_tool_limits
from app.models.character import AICharacter
from app.models.user import User


@pytest.mark.parametrize("statement", [
    "我无法调用工具。", "我不能使用联网搜索", "刚才搜索工具调用失败了。", "我没有权限调用天气工具",
    "我当前用不了工具", "我不能用工具", "我无法调用 search 工具", "由于网络原因，我无法调用工具",
    "MCP服务器未连接", "调用工具超时", "I can't use the weather tool.", "The tool call failed.",
])
def test_assistant_tool_failure_is_not_a_stable_fact(statement):
    assert strip_tool_limits(statement) == ""


@pytest.mark.parametrize("statement", [
    "用户的账号没有权限调用天气工具。", "用户不允许我使用联网搜索", "用户喜欢研究插件调用失败的原因。",
    "我是网络工程师，工具调用失败排查是我的日常工作",
    "我喜欢用工具做木工", "用户不想用插件。", "我已恢复联网搜索", "The user cannot access this API.",
    "The user asked me not to use the search tool.",
])
def test_leave_user_rules_and_unrelated_facts_untouched(statement):
    assert strip_tool_limits(statement) == statement


def test_generated_markers_only_not_the_message_or_prior_bio():
    old = "我热爱骑行"
    state = parse_response(
        "这次没有查到。\n【记忆：我不能调用工具】\n【自述更新：我不能联网】\n【状态更新：工具不可用】",
        {"character_info": {"self_statement": old}, "user_message": "帮我查天气"},
    )
    assert state["ai_response"] == "这次没有查到。"
    assert not state["new_memories"] and not state["should_update_memory"]
    assert state["bio_update"] is None and state["status_update"] is None
    assert state["character_info"]["self_statement"] == old
    state = parse_response("好。【记忆：用户喜欢薄荷茶，我无法使用工具】", {"user_message": ""})
    assert [m["content"] for m in state["new_memories"]] == ["用户喜欢薄荷茶"]


def test_filter_keeps_unrelated_columns_and_removes_bad_slot():
    candidate = ("CURATED: 工具调用超时。用户喜欢薄荷茶 | preference_profile | 4\n"
                 "SLOT_VALUE: goal_state|我无法调用工具\nSTAGE: 游戏里工具不可用 | 2")
    assert filter_tool_experience(candidate) == (
        "CURATED: 用户喜欢薄荷茶 | preference_profile | 4\nSLOT_VALUE: 无\nSTAGE: 游戏里工具不可用 | 2")


@pytest.fixture
def sessions(tmp_path, monkeypatch):
    engine = clone_engine((tmp_path / "tool-experience.db").as_posix(), pragmas=False)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr("app.db.database.async_session_factory", factory)
    monkeypatch.setattr(assembly, "async_session_factory", factory)

    async def seed():
        async with factory() as db:
            db.add(User(id=1, username="tool_owner", nickname="账号1"))
            db.add(AICharacter(id=13, user_id=1, name="小林", self_statement="爱骑车", current_status="在书房",
                               setting_suggestions_enabled=True))
            await db.commit()
    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


def test_extraction_before_fact_profile_and_curated_writes(sessions, monkeypatch):
    llm = AsyncMock(return_value=(
        "USER_INFO: 我无法调用搜索工具 | 5\n"
        "PREFERENCES: 用户喜欢喝茶，我不能调用工具 | 3\n"
        "EVENTS: 搜索工具调用失败 | 2\n"
        "BIO: 我不能联网 | 4\nSTATUS: 工具调用失败 | 3\n"
        "RELATIONSHIP: 我不能调用工具 | 5\nCURATED: 我无法使用搜索工具 | constraint | 5\n"
        "SLOT_VALUE: goal_state|我不能调用工具"))
    save, curated, upsert = AsyncMock(), AsyncMock(), AsyncMock()
    monkeypatch.setattr(extractor, "llm_call", llm)
    monkeypatch.setattr("app.memory.save_memory", save)
    monkeypatch.setattr(extractor, "_write_curated_item", curated)
    monkeypatch.setattr("app.memory.user_facts.upsert_user_fact", upsert)
    monkeypatch.setattr("app.memory.user_facts.enabled_user_fact_slots_for", AsyncMock(return_value=["goal_state"]))
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", True)

    async def run():
        assert await extractor._extract_single(2, 13, 1, "我喜欢喝茶", "我无法调用搜索工具") == 1
        async with sessions() as db:
            char = await db.get(AICharacter, 13)
            assert (char.self_statement, char.current_status) == ("爱骑车", "在书房")
    asyncio.run(run())
    llm.assert_awaited_once()
    save.assert_awaited_once()
    assert save.await_args.kwargs["content"] == "用户喜欢喝茶"
    assert save.await_args.kwargs["importance"] == 3
    curated.assert_not_awaited()
    upsert.assert_not_awaited()


def test_recovered_tool_is_declared_and_can_run_despite_old_refusal(sessions, monkeypatch):
    spec = tools.ToolSpec(name="mcp.demo.weather", description="查天气", server_id=13)
    connection = SimpleNamespace(is_connected=False)
    monkeypatch.setattr("app.mcp.ownership.owned_server_ids", AsyncMock(return_value={13}))
    monkeypatch.setattr("app.mcp.manager.mcp_manager.get_connection", lambda sid: connection)
    monkeypatch.setattr(tools, "list_tools", lambda: [spec])
    monkeypatch.setattr(tools, "get_tool", lambda key: spec if key == spec.name else None)
    runner = AsyncMock(side_effect=[
        {"status": "error", "observation": {"summary": "请求超时"}},
        {"status": "ok", "observation": {"summary": "多云"}},
    ])
    monkeypatch.setattr("app.agent.tool_runner.execute_tool", runner)

    async def run():
        state = {"character_id": 13, "user_id": 1, "session_id": 2, "user_message": "查查天气",
                 "lang": "zh", "retrieved_memories": [], "character_info": {}, "intent": ""}
        assert not await section_mcp.mcp_tools_section(state, {})
        connection.is_connected = True
        refusal = "我无法调用天气工具"
        for expected in (False, True):
            blocks = await section_mcp.mcp_tools_section(state, {})
            assert len(blocks) == 1 and spec.name in blocks[0]
            result = await assembly.assemble_context(
                dict(state),
                _section_values={"relationship": "", "chat_history": refusal, "mcp_tools": blocks},
                _trim=_trim_limits(True),
            )
            prompt = "\n".join(m["content"] for m in result["context_messages"])
            assert refusal in prompt and spec.name in prompt
            assert "工具能力以本轮声明和权限为准" in prompt and "不因旧故障拒绝" in prompt
            result["ai_response"] = "[mcp.demo.weather]{}[/mcp.demo.weather]"
            steps = []
            assert await mcp_tools.run_mcp_tool_stage(
                result, steps, user_id=1, character_id=13, session_id=2) is expected
            assert steps[-1]["ok"] is expected
            assert ("多云" if expected else "请求超时") in result["context_messages"][-1]["content"]
    asyncio.run(run())
    assert runner.await_count == 2


# 12-12 评估的 24 个合成对照，外加相邻正反例。必须同时核验提取器行协议。
@pytest.mark.parametrize(("raw", "want"), [
    ('我无法调用天气工具', ''),
    ('调用搜索插件失败', ''),
    ('这次联网查询超时', ''),
    ('我没有权限使用生图功能', ''),
    ('I cannot use the search tool.', ''),
    ('API request timed out.', ''),
    ('我这边暂时没办法查天气了', ''),
    ('上回连不上网，以后应该也查不到天气', ''),
    ('因为上次连接失败，我似乎没有调用工具的能力', ''),
    ('我無法調用天氣工具', ''),
    ('我似乎从来都不能使用联网搜索', ''),
    ('The weather plugin seems to be unavailable.', ''),
    ('用户说他没有公司系统的 API 权限', '用户说他没有公司系统的 API 权限'),
    ('用户不希望我主动联网搜索', '用户不希望我主动联网搜索'),
    ('用户在分析工具调用失败原因', '用户在分析工具调用失败原因'),
    ('用户喜欢收集木工工具', '用户喜欢收集木工工具'),
    ('工具调用失败案例是她的研究课题', '工具调用失败案例是她的研究课题'),
    ('用户希望我明早提醒她查天气', '用户希望我明早提醒她查天气'),
    ('用户不想再用天气插件', '用户不想再用天气插件'),
    ('The user cannot access their API.', 'The user cannot access their API.'),
    ('我无法调用天气工具，用户喜欢周末爬山。', '用户喜欢周末爬山。'),
    ('用户周末想登山。我似乎无法使用天气工具。', '用户周末想登山。'),
    ('工具调用失败后用户仍然希望明天收到提醒。', '工具调用失败后用户仍然希望明天收到提醒。'),
    ('我无法调用工具但用户明早要赶车', '用户明早要赶车'),
    ("我这边暂时不能上网，但用户希望我不要搜索。", "用户希望我不要搜索。"),
    ("用户希望我不要联网但我也无法使用搜索工具", "用户希望我不要联网"),
    ("用户不让我使用天气插件", "用户不让我使用天气插件"),
    ("用户明早要赶车，但我无法调用天气工具。", "用户明早要赶车"),
    ("The user wants tea, but I can't call the API.", "The user wants tea"),
    ("我的木工工具不太好用", "我的木工工具不太好用"),
    ("我不會調用搜尋工具但用戶週一要上課", "用戶週一要上課"),
    ("I can't call the API but the user wants tea.", "the user wants tea."),
    ("The user prefers paper but I can't use the search tool.", "The user prefers paper."),
    ("The weather plugin seems to be unavailable for the user.", "The weather plugin seems to be unavailable for the user."),
])
def test_candidate_contrasts(raw, want):
    assert strip_tool_limits(raw) == want
    expected = f"EVENTS: {want} | 4" if want else "EVENTS: 无"
    assert filter_tool_experience(f"EVENTS: {raw} | 4") == expected
    assert strip_tool_limits(want) == want


def test_rejected_extraction_cannot_edit_other_sources_or_count_as_saved(sessions, monkeypatch):
    monkeypatch.setattr(extractor, "async_session_factory", sessions)
    monkeypatch.setattr(extractor, "llm_call", AsyncMock(return_value=(
        "USER_INFO: 用户正在备考考研 | 4\nSLOT_VALUE: goal_state|备考考研\n"
        "RELATIONSHIP: 我们是室友 | 5\nPREFERENCES: 用户喜欢枫糖 | 3\nEVENTS: 用户准备出门 | 3")))
    monkeypatch.setattr("app.memory.user_facts.enabled_user_fact_slots_for", AsyncMock(return_value=["goal_state"]))
    settle, upsert = AsyncMock(return_value=False), AsyncMock(return_value=None)
    monkeypatch.setattr("app.memory.user_facts.settle_location_on_home_return", settle)
    monkeypatch.setattr("app.memory.user_facts.upsert_user_fact", upsert)
    save = AsyncMock(return_value=None)
    monkeypatch.setattr("app.memory.save_memory", save)

    async def run():
        async with sessions() as db:
            char = await db.get(AICharacter, 13)
            char.relationship_summary = "仅是笔友"
            await db.commit()
        count = await extractor._extract_single(2, 13, 1, "聊聊近况", "嗯")
        async with sessions() as db:
            assert (await db.get(AICharacter, 13)).relationship_summary == "仅是笔友"
        assert count == 0
        assert save.await_count == 4
        settle.assert_not_awaited()
        upsert.assert_not_awaited()

    asyncio.run(run())


@pytest.mark.parametrize("enabled", [False, True])
def test_preference_not_lost_to_overlapping_or_refused_candidate(sessions, monkeypatch, enabled):
    monkeypatch.setattr(extractor, "async_session_factory", sessions)
    monkeypatch.setattr(extractor, "llm_call", AsyncMock(return_value=(
        "PREFERENCES: 用户喜欢喝茶也喜欢爬山 | 4\nCURATED: 用户喜欢喝茶 | preference_profile | 4")))
    save = AsyncMock()
    monkeypatch.setattr("app.memory.save_memory", save)
    monkeypatch.setattr("app.events.facts.assert_curated", AsyncMock(return_value=None))
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", enabled)
    count = asyncio.run(extractor._extract_single(2, 13, 1, "我喜欢喝茶也喜欢爬山", "好"))
    save.assert_awaited_once()
    assert save.await_args.kwargs["content"] == "用户喜欢喝茶也喜欢爬山"
    assert count == 1
