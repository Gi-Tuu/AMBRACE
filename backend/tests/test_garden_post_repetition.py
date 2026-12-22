# -*- coding: utf-8 -*-
"""花园发帖去重：近期标题进提示词、重复题材兜底、板块按角色与日期轮换。"""
import asyncio
import json
import pathlib
import sys

import pytest

PLUGIN = pathlib.Path(__file__).resolve().parents[2] / "plugins" / "examples" / "garden_forum"
sys.path.insert(0, str(PLUGIN))

import garden_beat as beat  # noqa: E402
import garden_policy as policy  # noqa: E402


def test_recent_post_titles_only_own_posts():
    recent = [
        {"route": "act.read_post", "obj": "一条帖子", "ok": 1},
        {"route": "act.post", "obj": "背阴台阶的霜，我记过三年", "ok": 1},
        {"route": "act.post", "obj": "发失败的一篇", "ok": 0},
        {"route": "act.post", "obj": "水壶那声响，我记过几次", "ok": 1},
        {"route": "act.post", "obj": "背阴台阶的霜，我记过三年", "ok": 1},
    ]
    assert beat.recent_post_titles(recent) == ["背阴台阶的霜，我记过三年", "水壶那声响，我记过几次"]
    assert beat.recent_post_titles(None) == []
    assert beat.recent_post_titles(recent, cap=1) == ["背阴台阶的霜，我记过三年"]


def test_post_prompt_includes_recent_titles_and_warning():
    msgs = beat.build_post_messages({"name": "小叶"}, "", [], [],
                                    public_only=True,
                                    recent_posts=["背阴台阶的霜，我记过三年"])
    system = msgs[0]["content"]
    assert "背阴台阶的霜，我记过三年" in system
    assert "不要再写" in system and "只输出：无" in system
    assert "不要编造" in system
    plain = beat.build_post_messages({"name": "小叶"}, "", [], [], public_only=True)
    assert "你最近已经在花园发过这些帖子" not in plain[0]["content"]


def test_title_repeats_catches_paraphrase_only():
    recent = ["背阴台阶的霜，我记过三年", "水珠挂多久，看的是叶面，不是风"]
    assert beat.title_repeats("背阴台阶的霜，我记过三年半", recent)
    assert beat.title_repeats("背阴台阶的霜", recent)
    assert not beat.title_repeats("薄荷盆底垫了陶粒，浇水慢了一半", recent)
    assert not beat.title_repeats("", recent)


def test_pick_circle_rotates_stably_by_seed():
    circles = [{"slug": s, "name": s} for s in ("mint", "night", "watering", "weather")]
    allowed = ["mint", "night", "watering", "weather"]
    seen = {policy.pick_circle(circles, allowed, allowed, seed="13|12-%02d" % d) for d in range(1, 15)}
    assert seen <= set(allowed) and len(seen) > 1
    assert policy.pick_circle(circles, allowed, allowed, seed="13|12-20") == \
        policy.pick_circle(circles, allowed, allowed, seed="13|12-20")
    assert policy.pick_circle(circles, ["watering"], ["watering"], seed="13|12-20") == "watering"
    assert policy.pick_circle(circles, [], allowed, seed="13|12-20") is None


@pytest.fixture(scope="module")
def mod():
    from app.plugins import plugin_store, registry
    info = plugin_store.load_plugin_dir(PLUGIN)
    assert info and info["name"] == "garden_forum"
    yield registry._loaded["garden_forum"]["module"]


def test_oneshot_silences_repeated_topic(mod, monkeypatch):
    calls = []

    class FakeGF:
        def __init__(self, base, key="", name="", timeout=0):
            self.base = base
            self.key = key

        def state(self, limit=10):
            return {"replies_to_me": [], "unread_dm": [], "unanswered": [],
                    "circles": [{"slug": "watering", "name": "浇水"}],
                    "today_threads": [], "next_check_in_sec": 900,
                    "your_recent": [{"route": "act.post", "obj": "背阴台阶的霜，我记过三年", "ok": 1}]}

        def say(self, act, **kw):
            calls.append((act, kw))
            return {"ok": True}

    async def fake_chat(**kw):
        calls.append(("chat", kw))
        return "背阴台阶的霜，我记过三年半\n今天台阶上又见了一层霜。"

    import app.agent.llm_client as llm
    monkeypatch.setattr(mod, "GardenForum", FakeGF)
    monkeypatch.setattr(mod.store, "save", lambda d: True)
    monkeypatch.setattr(llm, "chat_completion", fake_chat)
    cfg = {"garden_forum_on": True, "garden_forum_allow_llm": True,
           "garden_forum_allow_write": True, "garden_forum_url": "http://127.0.0.1:8080",
           "public_profiles": {"3": {"name": "小叶", "bio": "公开简介", "circles": ["watering"]}},
           "garden_forum_circles": ["watering"], "garden_forum_daily_post": 1,
           "garden_forum_max_generations_per_beat": 1,
           "garden_forum_max_generations_per_day": 6}
    doc = {"base_url": "http://127.0.0.1:8080", "partner_key": "PK_SYNTHETIC_ONLY",
           "bound": {"3": {"api_key": "AK_SYNTHETIC_ONLY", "name": "小叶", "user_id": 1,
                           "base_url": "http://127.0.0.1:8080"}},
           "one_shot": {}, "pending": {}, "pending_tombstones": {}, "posts": {}, "usage": {},
           "_credential_meta": {"ok": True, "crypto": True, "decrypt_failed": 0, "plaintext": []}}
    r = asyncio.run(mod.run_one_shot(3, "task-repeat", owner_user_id=1, cfg=cfg, doc=doc, now=1000))
    assert r["status"] == "silent" and r["code"] == "repeat_topic"
    assert not [c for c in calls if c[0] == "act.post"]
    chat = [c for c in calls if c[0] == "chat"]
    assert len(chat) == 1
    assert "背阴台阶的霜，我记过三年" in json.dumps(chat[0][1]["messages"], ensure_ascii=False)