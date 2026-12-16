"""独立合成反例。固定候选路，使用真实的 SQLite 可见性、融合、重排和查询出口。"""
import asyncio
from datetime import datetime, timedelta
from unittest.mock import AsyncMock, Mock

import pytest

from _dbclone import clone_engine, make_session_factory
from app.db import database, session
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import reliability, retrieve, service, visibility
from app.models.character import AICharacter
from app.models.memory import Memory
from app.models.user import User

NOW = datetime(2026, 12, 12, 2, 25, 57)  # naive UTC
DAY = timedelta(days=1)
SECOND = timedelta(seconds=1)


@pytest.fixture
def store(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "temporal.db")
    factory = make_session_factory(engine)
    for module in (database, session, service):
        monkeypatch.setattr(module, "async_session_factory", factory)
    for module in (retrieve, reliability):
        monkeypatch.setattr(module, "_now_naive", lambda: NOW)
    monkeypatch.setattr(visibility, "now_naive_utc", lambda: NOW)
    for flag, enabled in {
        "memory_supersede": True, "memory_peak_cutoff": True, "memory_temporal_recall": True,
        "recall_recency_bonus": False, "recall_neighbor_block": False, "recall_entity_match": False,
    }.items():
        monkeypatch.setitem(AGENT_FLAGS, flag, enabled)

    monkeypatch.setattr(service, "text_embedding", AsyncMock(return_value=[0.1, 0.2]))
    monkeypatch.setattr(service, "vector_search", AsyncMock())
    monkeypatch.setattr(service, "bm25_search", AsyncMock())
    monkeypatch.setattr(service, "delete_memory_vector", AsyncMock())
    monkeypatch.setattr(service, "bm25_invalidate", Mock())
    monkeypatch.setattr(retrieve, "_emit_search_trace", Mock())
    monkeypatch.setattr("app.plugins.registry.run_hook_collect", AsyncMock(return_value=[]))

    async def seed(rows):
        async with factory() as db:
            db.add_all(User(id=i, username=f"probe_{i}", nickname=f"用户{i}") for i in (1, 2))
            await db.flush()
            db.add_all(AICharacter(id=i, user_id=u, name=f"角色{i}")
                       for i, u in ((11, 1), (12, 1), (21, 2)))
            await db.flush()
            db.add_all(rows)
            await db.commit()

    def insert(*rows):
        asyncio.run(seed(rows))

    try:
        yield insert
    finally:
        asyncio.run(engine.dispose())


def row(mid, content, *, age=2 * DAY, **fields):
    data = dict(character_id=11, user_id=1, source="chat", status="active",
                memory_type="event", importance=80, created_at=NOW - age, updated_at=NOW - age,
                speaker_type="user", epistemic_status="FACT")
    return Memory(id=mid, content=content, **{**data, **fields})


def search(question, dense=(), sparse=(), *, character=11, user=1, **options):
    # 每次重新构造索引命中行，避免重排原地回填的正文泄漏到下一次检索。
    service.vector_search.return_value = [
        {"id": mid, "distance": 0.1, "content": "索引残留旧文"} for mid in dense
    ]
    service.bm25_search.return_value = [(mid, 1.0) for mid in sparse]
    return asyncio.run(retrieve.search_memories(character, question, user_id=user, **options))


@pytest.mark.parametrize("kind,horizon,minimum", [
    ("preference", 180, 0.95),
    ("event", 90, 0.80),
])
def test_age_only_affects_old_records_and_levels_off(kind, horizon, minimum):
    memory = row(1, "我喜欢喝绿茶。", memory_type=kind)
    weight = retrieve._age_weight
    assert [weight(memory, day) for day in (-1, 0, 30, 45, 60)] == [1.0] * 5
    weights = [weight(memory, h / 24) for h in range(60 * 24, horizon * 24 + 1)]
    assert all(earlier >= later for earlier, later in zip(weights, weights[1:]))
    assert weights[len(weights) // 2] == pytest.approx((1 + minimum) / 2)
    assert weights[-1] == weight(memory, 3650) == minimum
    assert weight(memory, float("inf")) == 0.8


@pytest.mark.parametrize("fields", [
    {"sub_type": "plan"},
    {"sub_type": "location"},
    {"sub_type": "meta_guard"},
    {"epistemic_status": "INFERRED"},
    {"epistemic_status": "PLANNED"},
    {"epistemic_status": "UNVERIFIED"},
    {"epistemic_status": "FICTIONAL"},
    {"source": "perception", "epistemic_status": None},
    {"contradiction_count": 1},
    {"status": "stale"},
])
def test_unconfirmed_or_temporary_information_does_not_age_like_a_fact(fields):
    memory = row(1, "我在海边。", memory_type="user_info", **fields)
    assert retrieve._age_weight(memory, 180) == 0.8


@pytest.mark.parametrize("kind", ["fact", "user_info", "preference"])
def test_top_level_types_without_explicit_plan_do_not_change_tier_by_a_single_word(kind):
    fields = dict(age=180 * DAY, memory_type=kind, epistemic_status=None)
    ordinary = row(1, "星期四晚上固定上陶艺课。", **fields)
    future_word = row(2, "星期四晚上固定要去上陶艺课。", **fields)
    assert retrieve._age_weight(ordinary, 180) == retrieve._age_weight(future_word, 180) == 0.95


@pytest.mark.parametrize("fields", [
    {"memory_type": "event"},
    {"memory_type": "user_info", "sub_type": "extracted"},
    {"memory_type": "fact", "sub_type": "plan", "is_core": True},
    {"memory_type": "preference", "valid_to": NOW + DAY},
    {"memory_type": "preference", "epistemic_status": "PLANNED"},
])
def test_explicit_or_extracted_trip_is_not_a_permanent_fact(fields):
    memory = row(1, "明天要去上课。", age=180 * DAY, **fields)
    assert retrieve._age_weight(memory, 180) == 0.80


@pytest.mark.parametrize("age", [95 * DAY, 180 * DAY])
def test_old_one_star_preference_needs_more_than_substring_overlap(store, age):
    store(row(1, "我喜欢读《江畔花路》的封面。", memory_type="preference", importance=20, age=age))
    assert search("江畔花路") == []
    # 有独立检索信号时仍可召回，不直接屏蔽弱记忆。
    assert [h["id"] for h in search("江畔花路", dense=(1,), sparse=(1,))] == [1]


def test_old_memory_factors_are_not_rescaled_by_age(store, monkeypatch):
    monkeypatch.setitem(AGENT_FLAGS, "perception_isolate", True)
    store(row(1, "临时购买车票。", age=200 * DAY, contradiction_count=2),
          row(2, "拍下海边日落。", age=200 * DAY, source="perception", epistemic_status="INFERRED"),
          row(3, "参观海洋馆。", age=200 * DAY, why_it_matters="第一次见鲸鲨", is_pinned=True))
    hits, _ = asyncio.run(retrieve._rerank(
        [{"id": i} for i in (1, 2, 3)], 11, hit_count={2: 2},
        relevance_bonus={1: 8}, return_debug=True, _keep_score=True))
    scores = {hit["id"]: hit["_score"] for hit in hits}
    assert scores == pytest.approx({
        1: 64 - 20 + 8,
        2: 64 - 15 + 5,
        3: 64 + 20 + retrieve.PINNED_BONUS,
    })
    assert all(hit["importance"] == 80 for hit in hits)


@pytest.mark.parametrize("kind,body", [
    ("preference", "我一直喜欢无糖杏仁茶。"),
    ("event", "那天下午我点了杏仁茶。"),
])
def test_no_score_cliff_at_former_day_boundary(store, kind, body):
    # 旧逻辑取整天数后判断 >60，因此在第 61 天整才发生跳变。
    store(*(row(mid, body, age=61 * DAY + delta, memory_type=kind)
            for mid, delta in enumerate((-SECOND, timedelta(), SECOND), 1)))
    hits, _ = asyncio.run(retrieve._rerank(
        [{"id": i} for i in (1, 2, 3)], 11, return_debug=True, _keep_score=True))
    scores = {hit["id"]: hit["_score"] for hit in hits}
    assert scores[1] >= scores[2] >= scores[3] > 0
    assert scores[1] == pytest.approx(scores[3], abs=0.001)


def test_enduring_preference_outlasts_an_equally_important_purchase(store):
    store(row(1, "在小店买了一支细尖钢笔。", age=160 * DAY),
          row(2, "我习惯用细尖钢笔写字。", age=160 * DAY, memory_type="preference",
              reliability_score=0.95, confirmation_count=3))
    # 相关性和重要度相同时，一次性的购买记录不应挤掉反复确认的偏好。
    hits = asyncio.run(retrieve._rerank([{"id": 1}, {"id": 2}], 11))
    assert [h["id"] for h in hits] == [2, 1]


@pytest.mark.parametrize("age", [18 * DAY, 146 * DAY])
def test_same_age_keyword_overlap_does_not_reverse_preference(store, age):
    # 强同词干扰同时进入两路。两条均未过期，只有观测日龄发生变化。
    store(row(1, "水彩写生时我喜欢棉浆纸。", age=age, memory_type="preference",
              reliability_score=0.95, confirmation_count=3, importance=88),
          row(2, "我喜欢翻看水彩写生用纸的包装设计。", age=age,
              memory_type="preference", importance=64))
    hits = search("水彩写生用纸我喜欢什么材质？", dense=(2, 1), sparse=(2,))
    assert [h["id"] for h in hits] == [1, 2]


def test_recent_routine_event_beats_slightly_higher_old_one(store):
    store(row(1, "周末在河堤跑了五公里。", age=150 * DAY, importance=83),
          row(2, "周末在河堤跑了八公里。", age=3 * DAY, importance=80))
    hits = search("最近一次在河堤跑了多远？", dense=(1, 2))
    assert [h["id"] for h in hits] == [2, 1]


def test_history_can_use_stale_but_never_removed_or_wrong_owner_rows(store):
    store(row(1, "排练改到竹厅。", speaker_id=1),
          row(2, "以前排练在木厅。", age=125 * DAY, status="stale"),
          row(3, "排练在石厅。", status="superseded", is_pinned=True),
          row(4, "排练在玉厅。", valid_to=NOW, is_locked=True),
          row(5, "排练在兰厅。", is_archived=True, is_pinned=True),
          row(6, "排练在荷厅。", delete_at=NOW),
          row(7, "排练在松厅。", valid_from=NOW + SECOND),
          row(8, "排练在梅厅。", character_id=12),
          row(9, "排练在菊厅。", user_id=2),
          row(10, "排练在桂厅。", user_id=2, character_id=21))
    # 全部 ID 均由失效索引提名，包括同账号不同角色、跨账号以及角色归属错误的行。
    dense = tuple(range(10, 0, -1))
    for question in ("目前在哪排练？", "你记得我在哪排练吗？"):
        hits = search(question, dense)
        assert [(h["id"], h["content"], h["speaker_id"]) for h in hits] == [(1, "排练改到竹厅。", 1)]
    history = search("以前在哪排练？", dense)
    assert {(h["id"], h["status"]) for h in history} == {(1, "active"), (2, "stale")}
    # 没有关键词和向量命中，只有时间窗补回历史。
    dated = search("那次在哪儿？", time_range=(NOW - 126 * DAY, NOW - 124 * DAY))
    assert [(h["id"], h["status"]) for h in dated] == [(2, "stale")]
    assert [h["id"] for h in search("以前在哪排练？", dense, character=12)] == [8]
    assert [h["id"] for h in search("以前在哪排练？", dense, character=21, user=2)] == [10]


def test_user_deletion_blocks_residual_index_and_in_flight_history(store):
    store(row(1, "我给手风琴取名叫南风。", age=121 * DAY, importance=96, is_pinned=True))
    old = search("以前手风琴叫什么？", dense=(1,), sparse=(1,))
    assert [h["id"] for h in old] == [1]
    assert asyncio.run(service.delete_memory(1))
    # 主动删除后，双路旧索引、历史问题和删除前已出发的命中都不能恢复原文。
    for question in ("手风琴叫什么？", "以前手风琴叫什么？"):
        assert search(question, dense=(1,), sparse=(1,)) == []
    assert asyncio.run(visibility.recheck_prompt_hits(old, 11, 1, history=True)) == []


def test_no_answer_weak_keyword_match_stays_below_the_floor(store, monkeypatch):
    store(row(1, "收到一张题为《青苇站月台号》的明信片。", importance=10, age=95 * DAY))
    # 输入只有标题同词。用实际 SQL 兜底确认候选存在，再验证低分过滤。
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", False)
    assert [h["id"] for h in search("青苇站月台号")] == [1]
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", True)
    assert search("青苇站月台号") == []


def test_no_answer_does_not_make_expired_fare_eligible(store):
    store(row(1, "柳溪码头夜航九点开船。"),
          row(2, "柳溪码头夜航票价十元。", importance=99, valid_to=NOW - SECOND),
          row(3, "柳溪码头夜航票价五元。", importance=98, character_id=12))
    dense = (2, 3, 1)
    assert [h["id"] for h in search("柳溪码头夜航几点开船？", dense)] == [1]
    hits = search("柳溪码头夜航票价是多少？", dense)
    # 开船时间可以是背景。这里只检查无权/过期证据，不把背景命中算成有答案或正确拒答。
    assert {h["id"] for h in hits} <= {1}
    assert all("票价" not in h["content"] for h in hits)


@pytest.mark.parametrize("status", ["active", "stale"])
@pytest.mark.parametrize("derived", [False, True])
def test_in_flight_history_cannot_outlive_deadline(store, monkeypatch, status, derived):
    from app.events.facts import STATUS_FRESH_HOURS
    fields = (
        dict(source="status", sub_type="status", age=timedelta(hours=STATUS_FRESH_HOURS) - SECOND)
        if derived else dict(valid_to=NOW + SECOND)
    )
    store(row(1, "我在音乐厅。", status=status, is_pinned=True, **fields),
          row(2, "看过音乐剧。", status=status))
    old = search("以前去过哪些地方？", dense=(1, 2))
    assert {h["id"] for h in old} == {1, 2}
    assert len(asyncio.run(visibility.recheck_prompt_hits(old, 11, 1, history=True))) == 2
    monkeypatch.setattr(visibility, "now_naive_utc", lambda: NOW + SECOND)
    hits = asyncio.run(visibility.recheck_prompt_hits(old, 11, 1, history=True))
    assert [h["id"] for h in hits] == [2]


@pytest.mark.parametrize("mode,allowed", [("family", True), ("user", False)])
def test_history_recheck_respects_caller_family_mode(store, monkeypatch, mode, allowed):
    from app.application import tenant_service
    monkeypatch.setattr(tenant_service, "_mode_override", mode)
    store(row(1, "中学时拉过手风琴。", status="stale"))

    async def link():
        async with session.async_session_factory() as db:
            member = await db.get(User, 2)
            member.parent_id = 1
            await db.commit()

    old = search("以前学什么乐器？", dense=(1,))
    assert len(old) == 1
    assert asyncio.run(visibility.recheck_prompt_hits(old, 11, 2, history=True)) == []
    asyncio.run(link())
    assert bool(asyncio.run(visibility.recheck_prompt_hits(old, 11, 2, history=True))) is allowed
    assert asyncio.run(visibility.recheck_prompt_hits(old, 11, 2, history=False)) == []


@pytest.mark.parametrize("peak", [True, False])
def test_current_question_does_not_lose_only_slot_to_a_stale_pin(store, monkeypatch, peak):
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", peak)
    store(row(1, "先前住柳巷。", status="stale", is_pinned=True),
          row(2, "现在住槐巷。"))
    assert [h["id"] for h in search("住在哪？", dense=(1, 2), limit=1)] == [2]
    assert [h["id"] for h in search("以前住在哪？", dense=(1, 2), limit=1)] == [1]


@pytest.mark.parametrize("scene,group_id", [("dm", None), ("group", 80)])
def test_invisible_group_hit_cannot_take_only_slot(store, scene, group_id):
    store(row(1, "别的群周末在松林集合。", source="group", group_id=81, is_pinned=True),
          row(2, "周末想去海滩。"))
    result = search("周末去哪？", dense=(1, 2), scene=scene, group_id=group_id, limit=1)
    assert [h["id"] for h in result] == [2]


@pytest.mark.parametrize("peak", [True, False])
@pytest.mark.parametrize("extra", [[], [90], [90, 91], [90, 91, 92]])
def test_hidden_pins_yield_to_visible_pins_within_plugin_budget(store, monkeypatch, peak, extra):
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", peak)
    store(row(1, "外群排练在河畔。", source="group", group_id=80, is_pinned=True, importance=99),
          row(2, "外群惯常在河畔排练。", source="group_cognition", group_id=80, is_pinned=True, importance=98),
          row(3, "本群排练在湖畔。", source="group", group_id=81, is_pinned=True),
          row(4, "本群习惯在湖畔排练。", source="group_cognition", group_id=81, is_pinned=True))
    hook = AsyncMock(return_value=[{"result": [{"id": i, "content": "插件补充"} for i in extra]}])
    monkeypatch.setattr("app.plugins.registry.run_hook_collect", hook)
    hits = search("排练", dense=(1, 2, 3, 4), scene="group", group_id=81, limit=2)
    assert [h["id"] for h in hits] == [3, 4][:max(0, 2 - len(extra))] + extra[:2]
    hook.assert_awaited_once()
    assert service.vector_search.await_count == 1
    seen = hook.await_args.args[1]["results"]
    assert [r["id"] for r in seen] == [1, 2]
    assert all("user_id" not in r and "_score" not in r for r in hits + seen)


def test_current_only_filter_precedes_pin_quota_even_when_supersede_is_off(store, monkeypatch):
    monkeypatch.setitem(AGENT_FLAGS, "memory_supersede", False)
    store(row(1, "过期的安排。", status="expired", is_pinned=True),
          row(2, "被取代的安排。", status="superseded", is_pinned=True),
          row(3, "本月安排。", is_pinned=True, importance=40))
    for question in ("目前的安排？", "以前的安排？"):
        assert [h["id"] for h in search(question, dense=(1, 2, 3), limit=1)] == [3]


def test_scene_refill_preserves_dm_summaries_and_excludes_requested_sources(store, monkeypatch):
    store(row(1, "日记记录的进度。", source="diary", is_pinned=True),
          row(2, "群里的进度。", source="group", group_id=12, is_pinned=True),
          row(3, "小组进度总结。", source="group", sub_type="group_summary", group_id=12))
    hook = AsyncMock(side_effect=RuntimeError("fixture hook unavailable"))
    monkeypatch.setattr("app.plugins.registry.run_hook_collect", hook)
    hits = search("进度", dense=(1, 2, 3), scene="dm", exclude_sources={"diary"}, limit=1)
    assert [h["id"] for h in hits] == [3]
    hook.assert_awaited_once()


def _channel_candidates(store, monkeypatch):
    # 高分干扰项、当前群私有认知、允许跨场景的摘要、普通私聊。
    store(row(1, "松林群逐条流水", source="group", group_id=81, is_pinned=True),
          row(2, "海滩群私有认知", source="group_cognition", group_id=82),
          row(3, "公园群活动摘要", source="group", group_id=83, sub_type="group_summary"),
          row(4, "两人约在书店"))
    service.vector_search.return_value = [{"id": mid, "distance": .1} for mid in range(1, 5)]
    service.bm25_search.return_value = []
    monkeypatch.setitem(AGENT_FLAGS, "recall_gate", False)
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", False)


@pytest.mark.parametrize("group,expected", [(None, {3, 4}), (81, {1, 4}), (82, {2, 4})])
def test_agent_retrieval_keeps_its_channel(store, monkeypatch, group, expected):
    from app.agent.nodes import retrieve_memories

    _channel_candidates(store, monkeypatch)
    state = {"character_id": 11, "user_id": 1, "group_id": group, "user_message": "我们约在哪里？"}
    hits = asyncio.run(retrieve_memories(state))["retrieved_memories"]
    assert {h["id"] for h in hits} == expected


@pytest.mark.parametrize("group,expected", [(None, {3, 4}), (82, {2, 4})])
def test_second_hop_only_injects_and_reviews_this_channel(store, monkeypatch, group, expected):
    from app.agent.loop import run_recall_loop

    _channel_candidates(store, monkeypatch)
    monkeypatch.setitem(AGENT_FLAGS, "memory_recall_second_hop", True)
    review = AsyncMock()
    monkeypatch.setattr(service, "reinforce_memories", review)
    generate = AsyncMock(side_effect=lambda state: state)
    monkeypatch.setattr("app.agent.nodes.generate_response", generate)
    state = {"ai_response": "[RECALL]约在哪儿[/RECALL]", "user_message": "我们约在哪里？",
             "context_messages": [], "group_id": group}
    out, steps = asyncio.run(run_recall_loop(state, character_id=11, user_id=1))
    assert [s["n"] for s in steps] == [len(expected)]
    generate.assert_awaited_once()
    review.assert_awaited_once()
    assert set(review.await_args.args[0]) == expected
    prompt = out["context_messages"][-1]["content"]
    for mid, term in enumerate(("松林群", "海滩群", "公园群", "书店"), start=1):
        assert (term in prompt) == (mid in expected)


@pytest.mark.parametrize("intent", [None, "RECALL_SHARED"])
def test_outreach_material_and_eligibility_agree_on_dm(store, monkeypatch, intent):
    from app.scheduling.outreach_gates import _collect_outreach_materials
    from app.scheduling.proactive_material import _load_recent_memories

    _channel_candidates(store, monkeypatch)
    monkeypatch.setitem(AGENT_FLAGS, "memory_chain_builder", False)
    monkeypatch.setattr("app.application.flag_service.resolve_flag", AsyncMock(return_value=False))
    monkeypatch.setattr("app.agent.topic_tracker.load_fresh_active_topics_text", AsyncMock(return_value=""))
    kwargs = dict(outreach_intent=intent, outreach_plan={"memory_query": "我们约在哪里？"})
    lines = asyncio.run(_load_recent_memories(11, 1, **kwargs))
    assert "书店" in lines and "公园群" in lines
    assert "松林群" not in lines and "海滩群" not in lines
    for mid, allowed in ((1, False), (2, False), (3, True), (4, True)):
        service.vector_search.return_value = [{"id": mid, "distance": .1}]
        result = asyncio.run(_collect_outreach_materials({"character_id": 11, "user_id": 1}))
        assert result.has_shared_memory is allowed
        assert result.has_user_interest is allowed


def test_proactive_chain_filters_group_rows_before_count_and_timeline(store, monkeypatch):
    from app.memory import chain_builder as cb

    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return NOW.replace(tzinfo=tz)

    monkeypatch.setattr(cb, "datetime", Clock)
    monkeypatch.setattr(cb, "async_session_factory", session.async_session_factory)
    store(row(1, "外群发言甲", source="group", group_id=82, chain_id="group", age=6 * DAY),
          row(2, "外群发言乙", source="group", group_id=82, chain_id="group", age=5 * DAY),
          row(3, "外群私有认知", source="group_cognition", group_id=82, chain_id="group", age=4 * DAY),
          row(4, "一起选书", chain_id="dm", age=7 * DAY),
          row(5, "一起读书", chain_id="dm", age=6 * DAY),
          row(6, "漏标群号的发言", source="group", chain_id="dm", age=5 * DAY))
    chain = asyncio.run(cb.pick_recall_chain(11))
    assert chain and "选书" in chain and "读书" in chain
    assert "外群" not in chain and "漏标" not in chain


@pytest.mark.parametrize("group,expected", [(None, {2, 4, 6}), (82, {1, 2, 3, 6})])
def test_search_and_injection_agree_including_dissolved_groups(store, group, expected):
    store(row(1, "本群发言", source="group", group_id=82),
          row(2, "本群摘要", source="group", group_id=82, sub_type="group_summary"),
          row(3, "本群认知", source="group_cognition", group_id=82),
          row(4, "外群摘要", source="group", group_id=83, sub_type="group_summary"),
          row(5, "解散群的发言", source="group", group_id=None),
          row(6, "普通记忆"))
    all_hits = search("回想一下", dense=range(1, 7), limit=7)
    assert len(all_hits) == 6
    hits = search("回想一下", dense=range(1, 7), limit=7,
                  scene="group" if group else "dm", group_id=group)
    checked = asyncio.run(visibility.recheck_prompt_hits(all_hits, 11, 1, group_id=group))
    assert {r["id"] for r in hits} == {r["id"] for r in checked} == expected


@pytest.mark.parametrize("group", [None, 82])
@pytest.mark.parametrize("expand,story", [(True, False), (False, True), (True, True)])
def test_group_summary_cannot_pull_dm_forbidden_neighbors(store, monkeypatch, group, expand, story):
    from app.agent.context.section_memories import memories_section
    from app.memory import chain_builder as cb

    monkeypatch.setattr(cb, "async_session_factory", session.async_session_factory)
    monkeypatch.setitem(AGENT_FLAGS, "memory_chain_builder", True)
    monkeypatch.setitem(AGENT_FLAGS, "memory_chain_expand", expand)
    monkeypatch.setitem(AGENT_FLAGS, "memory_story_assemble", story)
    common = dict(source="group", group_id=82, chain_id="linked")
    store(row(1, "只对群内的发言", **common),
          row(2, "相约爬山的摘要", parent_id=1, sub_type="group_summary", **common),
          row(3, "活动结束的摘要", parent_id=2, sub_type="group_summary", age=DAY, **common))
    hits = search("爬山", dense=(2,))
    state = {"character_id": 11, "user_id": 1, "group_id": group, "retrieved_memories": hits}
    prompt = asyncio.run(memories_section(state, {}))
    assert "相约爬山" in prompt and "活动结束" in prompt
    assert ("只对群内" in prompt) == (group == 82)


def test_plugin_dedupes_against_refilled_slot_before_truncation(store, monkeypatch):
    store(row(1, "仅群内可见", source="group", group_id=81, is_pinned=True),
          row(2, "本地补位"))
    hook = AsyncMock(return_value=[{"result": [{"id": 2, "content": "重复的候选"},
                                               {"id": 91, "content": "独立材料"}]}])
    monkeypatch.setattr("app.plugins.registry.run_hook_collect", hook)
    hits = search("回想一下", dense=(1, 2), scene="dm", limit=1)
    assert [(r["id"], r["content"]) for r in hits] == [(91, "独立材料")]
    hook.assert_awaited_once()


@pytest.mark.parametrize("second_hop", [False, True])
@pytest.mark.parametrize("asks_past", [False, True])
def test_chat_uses_user_intent_even_when_search_text_differs(store, monkeypatch, second_hop, asks_past):
    from app.agent import loop, nodes

    store(row(1, "历史住址", status="stale", is_pinned=True),
          *(row(i, f"有效记录{i}") for i in range(2, 8)))
    service.vector_search.return_value = [{"id": i, "distance": .1} for i in range(1, 8)]
    service.bm25_search.return_value = []
    monkeypatch.setitem(AGENT_FLAGS, "recall_gate", False)
    monkeypatch.setitem(AGENT_FLAGS, "memory_peak_cutoff", False)
    monkeypatch.setitem(AGENT_FLAGS, "memory_recall_second_hop", True)
    query = "住址" if asks_past else "以前的住址"
    state = {"character_id": 11, "user_id": 1, "user_message": "以前住哪？" if asks_past else "继续说"}
    if second_hop:
        review = AsyncMock()
        monkeypatch.setattr(service, "reinforce_memories", review)
        monkeypatch.setattr(nodes, "generate_response", AsyncMock(side_effect=lambda state: state))
        state["ai_response"] = f"[RECALL]{query}[/RECALL]"
        out, steps = asyncio.run(loop.run_recall_loop(state, character_id=11, user_id=1))
        assert steps == [{"action": "RECALL", "query": query, "n": 6}]
        assert ("历史住址" in out["context_messages"][-1]["content"]) == asks_past
        ids = review.await_args.args[0]
    else:
        state["continue_payload"] = {"last_ai_content": query}
        hits = asyncio.run(nodes.retrieve_memories(state))["retrieved_memories"]
        assert len(hits) == 5
        ids = [row["id"] for row in hits]
    assert (1 in ids) == asks_past
    assert service.vector_search.await_count == 1
