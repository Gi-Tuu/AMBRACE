"""Correction review, races, provenance replay and search against a temporary database."""
import asyncio
from unittest.mock import AsyncMock, Mock

import pytest
from fastapi import FastAPI
from sqlalchemy import select
from starlette.testclient import TestClient

from _dbclone import clone_engine, make_session_factory
from app.api import memories
from app.auth.deps import get_current_user_id
from app.memory import bm25_index, embedding, source_binding
from app.memory.retrieve import _rerank
from app.memory.write_identity import persist_candidate, replay_key
from app.db import vector_store
from app.models.character import AICharacter
from app.models.memory import (Memory, MemoryTombstone, MemoryWriteReceipt,
                               WeaveCard, WeaveCardMemory)
from app.models.user import User

OLD = "周末去公园，我无法调用天气工具"
NEW = "周末去公园，那次查天气超时了"
URL = "/api/v1/memories/1/correction"


def _client(uid=1):
    app = FastAPI()
    app.include_router(memories.router)
    if uid:
        app.dependency_overrides[get_current_user_id] = lambda: uid
    return TestClient(app)


def _row(mid, content=None, source_id=None, **fields):
    attrs = dict(character_id=10, user_id=1, memory_type="event", scope="private", source="chat")
    attrs.update(fields)
    return Memory(id=mid, content=content or f"材料{mid}", source_id=source_id, **attrs)


@pytest.fixture
def store(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "review.db")
    factory = make_session_factory(engine)
    monkeypatch.setattr("app.db.database.async_session_factory", factory)
    monkeypatch.setattr("app.db.session.async_session_factory", factory)
    monkeypatch.setattr(embedding, "text_embedding", AsyncMock(return_value=[0.1, 0.2]))
    monkeypatch.setattr(vector_store, "upsert_memory_vector", AsyncMock())
    monkeypatch.setattr(vector_store, "delete_memory_vector", AsyncMock())
    monkeypatch.setattr(bm25_index, "invalidate", Mock())
    monkeypatch.setattr(source_binding, "enabled", lambda: False)

    async def seed():
        async with factory() as db:
            db.add_all([User(id=1, username="owner", nickname="账号1"), User(id=2, username="other", nickname="账号2"),
                        AICharacter(id=10, user_id=1, name="鹿"),
                        AICharacter(id=11, user_id=1, name="林"),
                        AICharacter(id=12, user_id=2, name="河")])
            await db.commit()
            root = _row(1, OLD, 77, version=2, is_locked=True, title="周末计划",
                        why_it_matters="没有工具权限")
            root.write_key = replay_key(root)
            db.add_all([
                root,
                _row(2, "不会查天气", source="summary", derived_from_ids="[1,3]", is_pinned=True),
                _row(3, "以后别问天气", derived_from_ids="[2]"),
                _row(4, "周末带伞", 77), _row(5, OLD, 81), _row(6, parent_id=1),
                _row(7, source_id=77, character_id=11, derived_from_ids="[1]"),
                _row(8, source_id=77, character_id=12, user_id=2, derived_from_ids="[1]"),
                _row(9, derived_from_ids='[true, "1", 1.0]'), _row(10, derived_from_ids="bad"),
                _row(11, derived_from_ids="[1]", is_archived=True), _row(12, source_id=77, group_id=99),
                _row(13, derived_from_ids="[1]", status="stale"), _row(14, derived_from_ids="[1]"),
                _row(15, derived_from_ids="[4]"),
                MemoryTombstone(memory_id=14, owner_user_id=1, character_id=10, epoch=1, revoked_seq=1),
                WeaveCard(id=1, user_id=1, character_id=10, title="周末", summary="旧稿",
                          detail="{}", content_hash="old"),
            ])
            await db.commit()
            db.add(WeaveCardMemory(card_id=1, memory_id=2))
            await db.commit()
    try:
        asyncio.run(seed())
        yield factory
    finally:
        asyncio.run(engine.dispose())


def _payload(preview, ids=(2,), content=NEW):
    revisions = {e["id"]: e["revision"] for e in preview["related"]}
    return dict(revision=preview["memory"]["revision"], content=content,
                retire=[dict(id=i, revision=revisions.get(i, "0" * 64)) for i in ids])


def test_review_only_actual_dependencies_and_direct_hints(store):
    with _client() as client:
        preview = client.get(URL).json()
        assert preview["memory"]["content"] == OLD
        assert preview["memory"]["source_id"] == 77
        assert {r["id"]: (r["relation"], r["depth"]) for r in preview["related"]} == {
            2: ("derived", 1), 3: ("derived", 2), 4: ("same_source", 1),
            5: ("duplicate", 1), 6: ("linked", 1)}
        assert not preview["truncated"]
        assert [r["id"] for r in preview["related"] if r["is_pinned"]] == [2]
        assert not preview["conflicts"]
        assert client.get(URL).json() == preview
        assert client.get("/api/v1/memories/8/correction").status_code == 404
        for mid in (11, 13, 14):
            assert client.get(f"/api/v1/memories/{mid}/correction").status_code == 409
    with _client(2) as other:
        assert other.get(URL).status_code == 404
        assert other.post(URL, json=_payload(preview)).status_code == 404
    with _client(0) as anonymous:
        assert anonymous.get(URL).status_code == 401
    embedding.text_embedding.assert_not_awaited()


def test_revision_core_consistency(store):
    async def set_flags():
        async with store() as db:
            for mid in (1, 2, 3):
                row = await db.get(Memory, mid)
                row.is_core = True
                row.core_category = "identity"
                row.confirmation_count = 3
            await db.commit()

    async def verify():
        async with store() as db:
            root, retired, untouched = [await db.get(Memory, mid) for mid in (1, 2, 3)]
            assert root.is_core and root.confirmation_count == 0 and root.content == NEW
            assert retired.is_archived and not retired.is_core and retired.core_category is None
            assert untouched.is_core and untouched.confirmation_count == 3

    with _client() as client:
        stale = _payload(client.get(URL).json(), [2])
        asyncio.run(set_flags())
        assert client.post(URL, json=stale).status_code == 409
        assert client.post(URL, json=_payload(client.get(URL).json(), [2])).status_code == 200
    asyncio.run(verify())


def test_edit_keeps_other_facts_retires_only_confirmed_and_blocks_exact_replay(store):
    with _client() as client:
        payload = _payload(client.get(URL).json(), [2, 3])
        result = client.post(URL, json=payload)
        assert result.json() == dict(status="ok", memory_id=1, content=NEW, retired_ids=[2, 3], version=3)
        assert client.post(URL, json=payload).status_code == 409

    async def check():
        async with store() as db:
            root = await db.get(Memory, 1)
            assert root.content == NEW and not root.why_it_matters
            assert root.title == "周末计划" and root.is_locked
            assert root.write_key == replay_key(root)
            assert (await db.get(WeaveCard, 1)).is_stale
            assert set(await db.scalars(select(Memory.id).where(Memory.is_archived))) == {2, 3, 11}
            receipts = (await db.scalars(select(MemoryWriteReceipt))).all()
            assert {r.memory_id for r in receipts} == {1, 2, 3}
            assert all(not r.authoritative and OLD not in r.detail_json and r.actor_user_id == 1
                       for r in receipts)
            for skip in (False, True):
                assert await persist_candidate(db, _row(None, OLD, 77), skip_dedup=skip) == (None, False)
            for candidate in (_row(None, OLD, 78), _row(None, "同一条消息的新事实", 77),
                              _row(None, OLD, 77, group_id=98), _row(None, OLD, 77, character_id=11)):
                assert (await persist_candidate(db, candidate))[1]
    asyncio.run(check())
    bm25_index.invalidate.assert_called_once_with(10)
    assert vector_store.upsert_memory_vector.await_args.kwargs["content"] == NEW
    assert [c.args[0] for c in vector_store.delete_memory_vector.await_args_list] == [2, 3]


def test_retire_only_keeps_unmodified_original_and_its_meaning(store):
    with _client() as client:
        payload = _payload(client.get(URL).json(), [5], OLD)
        assert client.post(URL, json=payload).json()["version"] == 2
        assert client.post(URL, json=payload).status_code == 409

    async def check():
        async with store() as db:
            root = await db.get(Memory, 1)
            assert root.content == OLD and root.why_it_matters == "没有工具权限"
            assert not (await db.get(Memory, 2)).is_archived
            assert (await db.get(Memory, 5)).is_archived
    asyncio.run(check())
    embedding.text_embedding.assert_not_awaited()


@pytest.mark.parametrize("mid,attr,value", [(1, "content", "别的设备改了"), (2, "is_locked", True),
                                            (2, "derived_from_ids", "[]"), (2, "is_archived", True)])
def test_newer_writes_cancel_the_entire_request_even_without_version_bump(store, mid, attr, value):
    async def race():
        async with store() as db:
            setattr(await db.get(Memory, mid), attr, value)
            await db.commit()

    with _client() as client:
        payload = _payload(client.get(URL).json(), [4, 2])
        asyncio.run(race())
        assert client.post(URL, json=payload).status_code == 409
        preview = client.get(URL).json()
        assert preview["memory"]["content"] == (value if mid == 1 else OLD)
        assert 4 in {r["id"] for r in preview["related"]}
    bm25_index.invalidate.assert_not_called()


def test_invalid_selection_or_noop_never_changes_data(store):
    with _client() as client:
        preview = client.get(URL).json()
        for mid in (1, 7, 8, 9, 14, 15):
            assert client.post(URL, json=_payload(preview, [2, mid])).status_code == 409
        for ids, content in (([2, 2], NEW), ([], OLD), ([], " "), ([], "x" * 10001)):
            assert client.post(URL, json=_payload(preview, ids, content)).status_code == 400
        payload = _payload(preview)
        payload["retire"][0]["id"] = True
        assert client.post(URL, json=payload).status_code == 422
        assert client.get(URL).json() == preview


def test_stale_search_indexes_do_not_reinject_old_text_or_archived_ids(store):
    embedding.text_embedding.side_effect = RuntimeError("offline")
    vector_store.delete_memory_vector.side_effect = RuntimeError("offline")
    with _client() as client:
        assert client.post(URL, json=_payload(client.get(URL).json())).status_code == 200
    hits = asyncio.run(_rerank([{"id": i, "content": OLD, "why_it_matters": OLD} for i in (1, 2)], 10))
    assert [(r["id"], r["content"], r["why_it_matters"]) for r in hits] == [(1, NEW, None)]


def test_preview_limit_cannot_be_bypassed_by_inventing_an_id(store):
    async def many():
        async with store() as db:
            db.add_all([_row(i, derived_from_ids="[1]") for i in range(30, 90)])
            await db.commit()
    asyncio.run(many())
    with _client() as client:
        preview = client.get(URL).json()
        assert len(preview["related"]) == 50 and preview["truncated"]
        assert client.post(URL, json=_payload(preview, [89])).status_code == 409


def test_extraction_cannot_republish_a_corrected_chat_fact_through_global_slots(store, monkeypatch):
    from app.memory import extractor
    from app.flags.agent_flags import AGENT_FLAGS

    async def seed():
        async with store() as db:
            db.add(_row(101, "用户正在备考考研", 103, memory_type="user_info", sub_type="goal_state"))
            await db.commit()
    asyncio.run(seed())
    url = "/api/v1/memories/101/correction"
    with _client() as client:
        data = _payload(client.get(url).json(), [], "用户已完成考试")
        assert client.post(url, json=data).status_code == 200
    llm = AsyncMock(return_value="USER_INFO: 用户正在备考考研 | 4\nSLOT_VALUE: goal_state|备考考研")
    monkeypatch.setattr(extractor, "llm_call", llm)
    monkeypatch.setattr(extractor, "_mark_processed", AsyncMock())
    monkeypatch.setattr("app.memory.user_facts.enabled_user_fact_slots_for",
                        AsyncMock(return_value=["goal_state"]))
    monkeypatch.setattr("app.memory.user_facts.settle_location_on_home_return", AsyncMock(return_value=False))
    upsert, save = AsyncMock(return_value=None), AsyncMock()
    monkeypatch.setattr("app.memory.user_facts.upsert_user_fact", upsert)
    monkeypatch.setattr("app.memory.save_memory", save)
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", False)
    monkeypatch.setitem(AGENT_FLAGS, "prospective_intent_enabled", False)
    assert asyncio.run(extractor._extract_single(12, 10, 1, "聊备考", "好", source_id=103)) == 0
    upsert.assert_not_awaited()
    save.assert_not_awaited()
    assert asyncio.run(extractor._extract_single(12, 10, 1, "重新备考", "好", source_id=104)) == 1
    upsert.assert_awaited_once_with(1, "goal_state", "备考考研", source="chat")
    save.assert_awaited_once()


def test_two_devices_only_one_review_can_commit(store):
    from app.memory.corrections import CorrectionError, apply_correction
    from app.schemas.memory import MemoryCorrection

    with _client() as client:
        preview = client.get(URL).json()
    async def race():
        requests = [MemoryCorrection(**_payload(preview, [mid], f"改为版本{mid}")) for mid in (2, 4)]
        results = await asyncio.gather(*(apply_correction(1, 1, d) for d in requests), return_exceptions=True)
        assert sum(isinstance(r, CorrectionError) and r.status == 409 for r in results) == 1
        winner = next(r for r in results if isinstance(r, dict))
        async with store() as db:
            retired = set(await db.scalars(select(Memory.id).where(Memory.is_archived))) - {11}
            assert retired == set(winner["retired_ids"])
            assert (await db.get(Memory, 1)).content == f"改为版本{retired.pop()}"
    asyncio.run(race())


def test_archive_between_edit_and_index_refresh_prevents_stale_upsert(store):
    async def race(_text):
        async with store() as db:
            (await db.get(Memory, 1)).is_archived = True
            await db.commit()
        return [0.1]
    embedding.text_embedding.side_effect = race
    with _client() as client:
        assert client.post(URL, json=_payload(client.get(URL).json(), [])).status_code == 200
    embedding.text_embedding.assert_awaited_once()
    vector_store.upsert_memory_vector.assert_not_awaited()


def test_reused_source_number_does_not_merge_different_events_or_block_new_evidence(store):
    from app.models.memory import MemorySourceEvent
    from app.utils.timeutil import now_naive_utc

    async def seed():
        async with store() as db:
            for n in (1, 2):
                db.add(MemorySourceEvent(event_uid=f"episode{n}", kind="chat", source_row_id=420,
                                         generation=n, seq=100+n, owner_user_id=1, character_id=10,
                                         event_at=now_naive_utc(), content_sha256="a"*64))
            await db.commit()
            db.add_all([_row(201, "角色周一休息", 420, source_event_uid="episode1"),
                        _row(202, "周一在家", 420, source_event_uid="episode1"),
                        _row(203, "这次改为周三", 420, source_event_uid="episode2"),
                        _row(204, "没有来源事件编号", 420)])
            await db.commit()
    asyncio.run(seed())
    url = "/api/v1/memories/201/correction"
    with _client() as client:
        preview = client.get(url).json()
        assert [(r["id"], r["relation"]) for r in preview["related"]] == [(202, "same_source")]
        assert client.post(url, json=_payload(preview, [], "角色周二休息")).status_code == 200

    async def replay():
        async with store() as db:
            prior = _row(None, "角色周一休息", 420, source_event_uid="episode1")
            other = _row(None, "角色周一休息", 420, source_event_uid="episode2")
            assert await persist_candidate(db, prior) == (None, False)
            assert (await persist_candidate(db, other))[1]
    asyncio.run(replay())


def _seed_conflicts(store, monkeypatch):
    """Three independent sources may repeat a fact, even without a derivation id."""
    from datetime import timedelta
    from app.memory import user_facts
    from app.models.memory import WorldFact
    from app.models.user import GlobalUserFact
    from app.utils.timeutil import now_naive_utc

    monkeypatch.setattr(user_facts, "readable_user_fact_slots_for", AsyncMock(return_value=["job", "living"]))
    monkeypatch.setattr(user_facts, "async_session_factory", store)
    old = "用户的工作是陶艺教师"
    stale = now_naive_utc() - timedelta(seconds=1)

    def setting(i, value=old, owner=1, cid=10, **fields):
        params = dict(user_id=owner, character_id=cid, subject_id=cid, source="user_setting",
                      author="user", is_authoritative=True, predicate="setting", object_value=value,
                      audience=f'["user:{owner}","char:{cid}"]')
        params.update(fields)
        return WorldFact(id=i, **params)

    async def seed():
        async with store() as db:
            (await db.get(AICharacter, 10)).relationship_summary = "我们是室友"
            db.add_all([
                _row(21, old, 88, memory_type="user_info", sub_type="job"),
                _row(22, "以前记下：" + old, is_pinned=True, source="summary", memory_type="user_info"),
                _row(23, "周日去公园", is_pinned=True, source="summary", memory_type="preference"),
                _row(24, "关系: 我们是室友", sub_type="relationship", memory_type="insight"),
                _row(25, old, 91, delete_at=stale),
                _row(26, "推测在教陶艺", derived_from_ids="[21]", epistemic_status="INFERRED"),
                GlobalUserFact(id=10, user_id=1, slot="job", value="陶艺教师", source="chat"),
                GlobalUserFact(id=11, user_id=2, slot="job", value="陶艺教师"),
                GlobalUserFact(id=12, user_id=1, slot="health", value=old),
                GlobalUserFact(id=13, user_id=1, slot="living", value="独居"),
                setting(10, "家庭背景：" + old), setting(11, cid=11), setting(12, owner=2, cid=12),
                setting(13, expires_at=stale), setting(14, "爱吃甜点"), setting(15, status="expired"),
                setting(16, author="system", source="chat_status", is_authoritative=False, predicate="status"),
                setting(17, author="system", source="extraction", is_authoritative=False, predicate="curated",
                        kind="fact", verify_state="unverified"),
            ])
            await db.commit()
    asyncio.run(seed())
    return "/api/v1/memories/21/correction"


def _choices(preview, *kinds):
    return [{key: item[key] for key in ("kind", "id", "revision")}
            for item in preview["conflicts"] if item["kind"] in kinds]


def test_independent_sources_need_explicit_choice_and_are_scoped(store, monkeypatch):
    from app.memory import user_facts
    from app.models.memory import WorldFact
    from app.models.user import GlobalUserFact

    url = _seed_conflicts(store, monkeypatch)
    with _client() as client:
        view = client.get(url).json()
        assert [(item["kind"], item["id"], item["scope"]) for item in view["conflicts"]] == [
            ("user_fact", 10, "account"), ("world_setting", 10, "character"), ("pinned", 22, "character")]
        assert not view["conflicts_truncated"]
        assert {item["id"]: (item["relation"], item["is_pinned"], item["epistemic_status"])
                for item in view["related"]} == {26: ("derived", False, "INFERRED")}
        data = _payload(view, [26], "用户的工作是园艺教师")
        data["retire_conflicts"] = _choices(view, "world_setting")
        result = client.post(url, json=data).json()
        assert result["retired_conflicts"] == [{"kind": "world_setting", "id": 10}]
        assert result["remaining_conflicts"] == 2
        # Unchecked suggestions remain available even though the new sentence differs.
        left = client.get(url).json()
        assert [c["kind"] for c in left["conflicts"]] == ["user_fact", "pinned"]
        data = _payload(left, [], left["memory"]["content"])
        data["retire_conflicts"] = _choices(left, "user_fact", "pinned")
        assert asyncio.run(user_facts.get_shared_user_facts(1))["job"] == "陶艺教师"
        assert client.post(url, json=data).json()["remaining_conflicts"] == 0
        assert "job" not in asyncio.run(user_facts.get_shared_user_facts(1))
        assert client.post(url, json=data).status_code == 409
        assert not client.get(url).json()["conflicts"]

    async def check():
        async with store() as db:
            assert (await db.get(WorldFact, 10)).status == "expired"
            for fid in (11, 12, 14, 16, 17):
                assert (await db.get(WorldFact, fid)).status == "active"
            for fid in (11, 12, 13):
                assert (await db.get(GlobalUserFact, fid)).valid_to is None
            receipts = list(await db.scalars(select(MemoryWriteReceipt).where(
                MemoryWriteReceipt.memory_id == 21)))
            assert all("陶艺教师" not in r.detail_json and not r.authoritative for r in receipts)
            assert any("world_setting" in r.detail_json for r in receipts)
            assert any("user_fact" in r.detail_json for r in receipts)
    asyncio.run(check())


def test_summary_is_a_separate_choice_and_does_not_change_unless_selected(store, monkeypatch):
    _seed_conflicts(store, monkeypatch)
    url = "/api/v1/memories/24/correction"
    with _client() as client:
        view = client.get(url).json()
        assert [r["content"] for r in view["conflicts"]] == ["我们是室友"]
        update = _payload(view, [], "关系: 我们是笔友")
        assert client.post(url, json=update).json()["remaining_conflicts"] == 1
        view = client.get(url).json()
        assert view["conflicts"][0]["content"] == "我们是室友"
        data = _payload(view, [], view["memory"]["content"])
        data["retire_conflicts"] = _choices(view, "relationship_summary")
        assert client.post(url, json=data).json()["remaining_conflicts"] == 0
        assert client.post(url, json=data).status_code == 409
        assert not client.get(url).json()["conflicts"]

    async def check():
        async with store() as db:
            assert not (await db.get(AICharacter, 10)).relationship_summary
            assert (await db.get(Memory, 24)).content == "关系: 我们是笔友"
    asyncio.run(check())


def test_changed_or_forged_independent_selection_rolls_back_every_edit(store, monkeypatch):
    from app.models.memory import WorldFact

    url = _seed_conflicts(store, monkeypatch)

    async def race():
        async with store() as db:
            (await db.get(WorldFact, 10)).object_value += "（将退休）"
            await db.commit()

    with _client() as client:
        view = client.get(url).json()
        data = _payload(view, [26], "换工作")
        choices = _choices(view, "user_fact", "world_setting")
        for invalid in [dict(choices[0], id=11), dict(choices[0], kind="world_setting")]:
            assert client.post(url, json=dict(data, retire_conflicts=[invalid])).status_code == 409
        assert client.post(url, json=dict(data, retire_conflicts=choices * 2)).status_code == 400
        asyncio.run(race())
        assert client.post(url, json=dict(data, retire_conflicts=choices)).status_code == 409
        latest = client.get(url).json()
        assert latest["memory"] == view["memory"]
        assert latest["related"] == view["related"]
        assert len(latest["conflicts"]) == 3
    bm25_index.invalidate.assert_not_called()


def test_household_member_cannot_edit_another_accounts_fact(store, monkeypatch):
    url = _seed_conflicts(store, monkeypatch)
    with _client() as owner:
        view = owner.get(url).json()
    monkeypatch.setattr("app.memory.corrections.tenant_scope_ids", AsyncMock(return_value=[1, 2]))
    with _client(2) as relative:
        shared = relative.get(url).json()
        assert all(r["scope"] != "account" for r in shared["conflicts"])
        data = _payload(shared, [], "换工作")
        data["retire_conflicts"] = _choices(view, "user_fact")
        assert relative.post(url, json=data).status_code == 409


def test_hidden_independent_items_survive_edit_without_becoming_selectable(store):
    from app.models.memory import WorldFact

    async def seed():
        async with store() as db:
            for i in range(51):
                db.add(WorldFact(id=i + 1, user_id=1, character_id=10, subject_id=10,
                                 predicate="setting", author="user", source="user_setting",
                                 object_value=f"{i} {OLD}", audience='["user:1","char:10"]'))
            await db.commit()
    asyncio.run(seed())
    with _client() as client:
        view = client.get(URL).json()
        assert view["conflicts_truncated"] and len(view["conflicts"]) == 50
        update = _payload(view, [], NEW)
        choices = _choices(view, "world_setting")
        update["retire_conflicts"] = [dict(choices[0], id=51)]
        assert client.post(URL, json=update).status_code == 409
        update["retire_conflicts"] = choices
        assert client.post(URL, json=update).json()["remaining_conflicts"] == 1
        left = client.get(URL).json()
        assert [row["id"] for row in left["conflicts"]] == [51]
        assert not left["conflicts_truncated"]


def test_relation_same_source_replay_cannot_overwrite_summary(store, monkeypatch):
    from app.flags.agent_flags import AGENT_FLAGS
    from app.memory import extractor, service
    from app.memory.correction_evidence import record_change

    monkeypatch.setattr(service, "async_session_factory", store)
    monkeypatch.setattr(service, "text_embedding", AsyncMock(return_value=[0.5, 0.5]))
    monkeypatch.setattr(service, "add_memory", AsyncMock())
    monkeypatch.setattr(extractor, "_mark_processed", AsyncMock())
    monkeypatch.setattr(extractor, "async_session_factory", store)
    monkeypatch.setitem(AGENT_FLAGS, "curated_knowledge", True)
    monkeypatch.setattr(extractor, "llm_call", AsyncMock(side_effect=[
        "RELATIONSHIP: 我们是室友 | 4\nCURATED: 我们是室友 | relationship_baseline | 4",
        "RELATIONSHIP: 我们是室友 | 4",
    ]))
    monkeypatch.setitem(AGENT_FLAGS, "prospective_intent_enabled", False)

    async def run():
        async with store() as db:
            old = _row(111, "关系: 我们是室友", 501, memory_type="insight", sub_type="relationship")
            db.add(old)
            await db.flush()
            record_change(db, old, 1, retired=False)
            old.content = "关系: 我们是笔友"
            char = await db.get(AICharacter, 10)
            char.setting_suggestions_enabled = True
            char.relationship_summary = "我们是笔友"
            await db.commit()
        for source_id, saved in [(501, 0), (502, 1)]:
            result = await extractor._extract_single(7, 10, 1, "我们的关系", "好的", source_id=source_id)
            assert result == saved
            async with store() as db:
                summary = (await db.get(AICharacter, 10)).relationship_summary
                assert ("我们是室友" in summary) == (source_id == 502)
                if source_id == 501:
                    assert summary == "我们是笔友"
                    from app.models.memory import WorldFact
                    assert not await db.scalar(select(WorldFact.id).where(
                        WorldFact.character_id == 10, WorldFact.object_value == "我们是室友"
                    ))
    asyncio.run(run())
