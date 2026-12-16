"""Merged world settings, exercised against the real routes and isolated SQLite."""
import asyncio
from datetime import timedelta
from unittest.mock import AsyncMock

from fastapi import FastAPI
import pytest
from starlette.testclient import TestClient

from _dbclone import clone_engine, make_session_factory
from app.api import characters as api
from app.application import characters
from app.auth.deps import get_current_user_id
from app.db import vector_store
from app.db.database import get_db
from app.events import facts
from app.flags.agent_flags import AGENT_FLAGS
from app.memory import lorebook, setting_usage
from app.models.character import AICharacter
from app.models.memory import LorebookEntry, Memory, WorldFact
from app.models.user import User
from app.utils.timeutil import now_naive_utc

BASE = "/api/v1/characters/7"
WORLD = BASE + "/world-facts"
OLD = "用户每周日固定去白鹭书店看书。"
NEW = "用户每周六固定去松风书店看书。"


@pytest.fixture
def sheet(tmp_path, monkeypatch):
    engine = clone_engine(str(tmp_path / "sheet.db"))
    factory = make_session_factory(engine)
    for module in (characters, facts, lorebook):
        monkeypatch.setattr(module, "async_session_factory", factory)
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", True)
    monkeypatch.setattr(vector_store, "delete_memory_vector", AsyncMock())
    monkeypatch.setattr(setting_usage, "_recent", setting_usage._recent.copy())

    async def session():
        async with factory() as db:
            yield db

    async def seed():
        async with factory() as db:
            db.add_all([User(id=i, username=f"sheet{i}", nickname="甲") for i in (1, 2)])
            await db.flush()
            for cid, uid in ((7, 1), (8, 1), (9, 2)):
                db.add(AICharacter(id=cid, user_id=uid, name="小林"))
            await db.commit()

    asyncio.run(seed())
    app = FastAPI()
    app.include_router(api.router)
    app.dependency_overrides[get_db] = session
    app.dependency_overrides[get_current_user_id] = lambda: 1
    try:
        with TestClient(app) as client:
            yield client, factory
    finally:
        asyncio.run(engine.dispose())


def _list(client):
    result = client.get(WORLD, params={"settings": True})
    assert result.status_code == 200, result.text
    return result.json()


def _seed_review(factory):
    async def seed():
        async with factory() as db:
            for mid, extra in enumerate((
                {}, {}, {"character_id": 8}, {"is_locked": True}, {"is_pinned": True},
                {"is_archived": True}, {"valid_to": now_naive_utc() - timedelta(hours=1)},
                {"user_id": 2}, {"content": "用户经常去市集买菜"},
            ), 1):
                attrs = dict(id=mid, character_id=7, user_id=1, source_id=mid, source="chat",
                             memory_type="user_info", content="用户每周日都去白鹭书店读书，这个习惯已持续三年")
                db.add(Memory(**(attrs | extra)))
            await db.commit()
    asyncio.run(seed())


def _review(client, factory):
    _seed_review(factory)
    fid = client.post(WORLD, json={"content": OLD}).json()["id"]
    item = _list(client)["items"][0]
    url = f"{WORLD}/{fid}"
    matches = client.post(url + "/conflicts", json={"content": NEW}).json()["items"]
    assert {m["id"] for m in matches} == {1, 2}
    chosen = [{"id": m["id"], "revision": m["revision"]} for m in matches]
    return url, dict(content=NEW, previous_value=OLD, revision=item["revision"], retire_memories=chosen)


def test_review_archive_only_selected_and_preserve_history(sheet, monkeypatch):
    from app.db import session
    from app.memory import retrieve

    client, factory = sheet
    monkeypatch.setattr(session, "async_session_factory", factory)
    url, payload = _review(client, factory)
    payload["retire_memories"] = payload["retire_memories"][:1]
    mid = payload["retire_memories"][0]["id"]
    assert client.put(url, json=payload).json()["retired_ids"] == [mid]
    vector_store.delete_memory_vector.assert_awaited_once_with(mid)
    assert client.put(url, json=payload).status_code == 409
    assert _list(client)["items"][0]["object_value"] == NEW
    versions = client.get(url + "/history").json()["versions"]
    assert {v["object_value"]: v["status"] for v in versions} == {OLD: "superseded", NEW: "active"}
    assert client.post(f"{WORLD}/{versions[-1]['id']}/restore", json={"revision": payload["revision"]}).status_code == 404

    async def verify():
        async with factory() as db:
            for j in (1, 2, 3, 4, 5, 8, 9):
                m = await db.get(Memory, j)
                assert m.is_archived == (j == mid)
        # Even a stale vector hit must be filtered, while the identical unselected
        # memory from another source is still retrievable.
        hits = await retrieve._rerank([{"id": 1}, {"id": 2}], 7)
        assert {hit["id"] for hit in hits} == {1, 2} - {mid}
        text = await facts.get_character_view(7, 1)
        assert NEW in text and OLD not in text
    asyncio.run(verify())


@pytest.mark.parametrize("invalid", ["version", "other", "duplicate", "proposal"])
def test_review_rechecks_selection_before_saving_any_change(sheet, invalid):
    client, factory = sheet
    url, payload = _review(client, factory)
    refs = payload["retire_memories"]
    if invalid == "version":
        async def race():
            async with factory() as db:
                (await db.get(Memory, refs[-1]["id"])).content = "这是一条已经改过的白鹭书店记忆"
                await db.commit()
        asyncio.run(race())
    if invalid == "other":
        refs[-1]["id"] = 3
    if invalid == "duplicate":
        refs[-1] = refs[0]
    if invalid == "proposal":
        payload["content"] = "另一项设定"
    assert client.put(url, json=payload).status_code == 409
    assert _list(client)["items"][0]["object_value"] == OLD
    assert len(client.post(url + "/conflicts", json={"content": NEW}).json()["items"]) == 2
    vector_store.delete_memory_vector.assert_not_called()


def test_confirm_original_keep_ordinary_and_pause_then_restore(sheet):
    client, factory = sheet
    _seed_review(factory)

    async def seed():
        async with factory() as db:
            db.add(WorldFact(character_id=7, user_id=1, subject_type="character", subject_id=7,
                             predicate="curated", kind="fact", source="extractor",
                             object_value=OLD, audience='["char:7"]'))
            await db.commit()
    asyncio.run(seed())
    initial = _list(client)
    assert not initial["suggestions_enabled"]
    pending = initial["items"][0]
    assert pending["pending_review"]
    url = f"{WORLD}/{pending['id']}"
    assert len(client.post(url + "/conflicts", json={"content": OLD}).json()["items"]) == 2
    assert client.put(url, json={"content": OLD, "revision": pending["revision"]}).is_success
    assert client.put(BASE + "/world-suggestions", json={"enabled": True}).is_success
    assert _list(client)["suggestions_enabled"]
    assert not client.get(WORLD.replace("/7/", "/8/") + "?settings=true").json()["suggestions_enabled"]
    assert client.put(BASE.replace("/7", "/9") + "/world-suggestions", json={"enabled": True}).status_code == 404
    assert client.put(BASE + "/world-suggestions", json={"enabled": False}).is_success
    assert OLD in asyncio.run(facts.get_character_view(7, 1))
    assert client.delete(url, params={"revision": pending["revision"]}).status_code == 409
    assert client.delete(url).is_success
    assert client.get(WORLD).json()["items"] == []
    inactive = _list(client)["inactive"]
    assert len(inactive) == 1
    assert client.post(url + "/restore", json={"revision": inactive[0]["revision"]}).is_success
    assert not _list(client)["items"][0]["pending_review"]
    assert len(client.post(url + "/conflicts", json={"content": NEW}).json()["items"]) == 2
    vector_store.delete_memory_vector.assert_not_called()


def test_two_clients_edit_the_same_trigger_without_splitting_patterns(sheet):
    client, _ = sheet
    api = BASE + "/lorebook"
    opts = dict(title="时刻表", content="夜间", is_regex=True, probability=71,
                keywords=[r"列车\d{2,4}", "[南,北]站", r"慢\,车"], exclude_keywords=["停运,检修"],
                sticky_rounds=2, cooldown_rounds=3, inclusion_group="列车", active=True)
    eid = client.post(api, json=opts).json()["id"]
    url = f"{api}/{eid}"
    current = _list(client)["lorebook"][0]

    # 4.0.x 直接把两个字段转成 List，再用英文逗号拼接和拆分，无 revision。
    legacy = client.get(api).json()["items"][0]
    old_form = {key: legacy[key] for key in opts}
    for key in ("keywords", "exclude_keywords"):
        assert legacy[key] == opts[key]
        old_form[key] = [s.strip() for s in ",".join(legacy[key]).split(",") if s.strip()]
    assert client.put(url, json={**old_form, "content": "白天"}).is_success
    changed = _list(client)["lorebook"][0]
    assert {k: changed[k] for k in opts} == {**opts, "content": "白天"}
    assert changed["revision"] != current["revision"]
    assert client.put(url, json={**opts, "revision": current["revision"]}).status_code == 409
    assert client.delete(url, params={"revision": current["revision"]}).status_code == 409

    # 新版明确按当前版本更改分隔，尊重原意。旧版有意更换触发词也应生效。
    new_form = {**opts, "content": "午后", "exclude_keywords": ["停运", "检修"]}
    assert client.put(url, json={**new_form, "revision": changed["revision"]}).is_success
    reread = client.get(api).json()["items"][0]
    assert {k: reread[k] for k in opts} == new_form
    assert client.put(url, json={**new_form, "keywords": ["客车"], "exclude_keywords": []}).is_success
    last = _list(client)["lorebook"][0]
    assert last["keywords"] == ["客车"] and last["exclude_keywords"] == []
    assert client.delete(url).is_success
    assert not _list(client)["lorebook"]
    assert client.put(url, json={**new_form, "revision": last["revision"]}).status_code == 404


def test_legacy_edit_refreshes_manual_setting_and_never_silently_truncates(sheet):
    client, factory = sheet
    fid = client.post(WORLD, json={"content": OLD}).json()["id"]
    url = f"{WORLD}/{fid}"
    initial = _list(client)["items"][0]
    assert client.put(url, json={"content": NEW}).is_success
    changed = _list(client)["items"][0]
    assert changed["id"] == fid and changed["object_value"] == NEW
    assert client.put(url, json={"content": OLD, "revision": initial["revision"]}).status_code == 409
    assert client.put(url, json={"content": "花" * 201}).status_code == 400
    assert _list(client)["items"][0] == changed
    assert client.put(url, json={"content": "🌷" * 200, "revision": changed["revision"]}).is_success
    assert client.get(WORLD).json()["items"][0]["object_value"] == "🌷" * 200

    async def seed_long_value():
        async with factory() as db:
            row = await db.get(WorldFact, fid)
            row.object_value = "原文" * 120
            await db.commit()
    asyncio.run(seed_long_value())
    assert client.put(url, json={"content": "原文" * 120}).is_success
    assert _list(client)["items"][0]["object_value"] == "原文" * 120


def test_keywords_full_round_trip_and_independent_ids(sheet):
    client, _ = sheet
    fid = client.post(WORLD, json={"content": "手写条目"}).json()["id"]
    options = dict(title="小花", content="白色", keywords=["花朵"], exclude_keywords=["印花"],
                   is_regex=True, probability=42, sticky_rounds=3, cooldown_rounds=1,
                   inclusion_group="春天", active=True)
    eid = client.post(BASE + "/lorebook", json=options).json()["id"]
    assert eid == fid
    row = _list(client)["lorebook"][0]
    assert all(row[k] == v for k, v in options.items())
    # 已发布客户端在读取时直接强转 List，不能把存储层的 JSON 文本透传。
    assert client.get(BASE + "/lorebook").json()["items"][0] == row
    url = f"{BASE}/lorebook/{eid}"
    assert client.patch(url, json={"active": False, "revision": row["revision"]}).is_success
    assert client.put(url, json={**options, "revision": row["revision"]}).status_code == 409
    assert client.get(WORLD).json()["items"][0]["object_value"] == "手写条目"
    disabled = _list(client)["lorebook"][0]
    assert not disabled["active"]
    assert client.patch(url, json={"active": True, "revision": disabled["revision"]}).is_success
    restored = _list(client)["lorebook"][0]
    assert all(restored[k] == v for k, v in options.items())
    assert client.delete(url, params={"revision": disabled["revision"]}).status_code == 409
    assert _list(client)["lorebook"] == [restored]
    assert client.delete(url, params={"revision": restored["revision"]}).is_success
    assert not _list(client)["lorebook"]
    assert _list(client)["items"][0]["id"] == fid


def test_actual_limits_are_visible_without_retriggering(sheet):
    from app.agent.context.section_world import world_facts_section
    from app.agent.context.section_overlay import lorebook_section
    client, factory = sheet

    async def build():
        async with factory() as db:
            for i in range(55):
                db.add(WorldFact(character_id=7, user_id=1, subject_type="character", subject_id=7,
                                 predicate="setting", author="user", source="user_setting",
                                 object_value=f"第{i}条约定", audience='["char:7"]'))
                db.add(LorebookEntry(character_id=7, user_id=1, title=str(i), active=True,
                                     keywords='["周末"]', content=f"周末活动{i}"))
            await db.commit()
        with setting_usage.capture_omissions(1, 7):
            state = dict(user_id=1, character_id=7, user_message="周末")
            assert (await world_facts_section(state, {})).count("条约定") == 12
            assert await lorebook_section({**state, "user_id": None}, {}) == []
            assert await lorebook_section({**state, "user_id": 2}, {}) == []
            assert (await lorebook_section(state, {}))[0].count("周末活动") == 3
        assert not setting_usage.last_omissions(2, 7)["world"]
    asyncio.run(build())
    data = _list(client)
    assert len(data["items"]) == len(data["lorebook"]) == 55
    assert len(data["omitted_world_ids"]) == 43
    assert len(data["omitted_lorebook_ids"]) == 52
    assert _list(client) == data
