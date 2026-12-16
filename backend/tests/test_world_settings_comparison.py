"""Offline paired world-setting prompts. Only replay fixed synthetic observations.

To export the exact model inputs for a blind run, set AMBRACE_SETTING_PAIRS_OUT
to a new path. Inputs and expected outcomes live in fixtures/setting_pairs.json.
The model round-trip and scoring are deliberately outside the regression suite.
"""
import asyncio
from datetime import datetime, timedelta
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
from unittest.mock import AsyncMock

import pytest

HERE = Path(__file__).resolve()
FIXTURE = HERE.with_name("fixtures") / "setting_pairs.json"
NOW = datetime(2026, 12, 12, 4)
LIVE = "正在给画框打蜡"
COMMON = "用户有一本棕色封面的手帐。"
ORDINARY = "用户提到窗台有盆薄荷。"


@pytest.mark.slow
def test_world_setting_pairs(tmp_path):
    from _dbclone import clone_engine

    db = tmp_path / "pairs.db"
    asyncio.run(clone_engine(db).dispose())
    backend = HERE.parents[1]
    env = dict(os.environ, PYTHONPATH=str(backend), HF_HUB_OFFLINE="1", PYTHONOPTIMIZE="0",
               DATABASE_URL="sqlite+aiosqlite:///" + db.resolve().as_posix(),
               CHROMA_PERSIST_DIR=str(tmp_path / "chroma"), PYTHONUTF8="1")
    out = tmp_path / "prompts.json"
    done = subprocess.run([sys.executable, "-B", str(HERE), str(db.resolve()), str(out)],
                          cwd=backend, env=env, capture_output=True, encoding="utf8",
                          errors="replace", timeout=150)
    assert done.returncode == 0, (done.stdout + done.stderr)[-3000:]
    data = json.loads(out.read_bytes())
    assert len(data["cases"]) == 22
    if os.environ.get("AMBRACE_SETTING_PAIRS_OUT"):
        with Path(os.environ["AMBRACE_SETTING_PAIRS_OUT"]).open("xb") as export:
            export.write(out.read_bytes())


async def _seed(cid):
    from app.application import characters as api
    from app.db.database import async_session_factory
    from app.models.character import AICharacter
    from app.models.memory import WorldFact
    from app.models.chat import ChatSession

    async with async_session_factory() as db:
        db.add(AICharacter(id=cid, user_id=1, name="小林", personality="自然、细心",
                           chat_style="简短口语", relation_type="朋友", is_active=True,
                           setting_suggestions_enabled=True))
        await db.flush()
        db.add(ChatSession(id=cid, character_id=cid, user_id=1))
        db.add(WorldFact(character_id=cid, user_id=1, predicate="activity", kind="status",
                         subject_type="character", subject_id=cid, source="life_activity",
                         audience=json.dumps([f"char:{cid}"]), object_value=LIVE,
                         asserted_at=NOW - timedelta(minutes=20)))
        await db.commit()
        await api.create_world_fact(db, cid, api._WorldFactCreate(content=COMMON), 1, "zh")
        await api.create_lorebook(db, cid, api._LorebookUpsert(
            title="路标", content="苔谷路牌在石桥边。", keywords=["苔谷"]), 1, "zh")


async def _prompt(cid, question, history="", ordinary=ORDINARY):
    from app.agent.context import assembly, section_curated, section_world
    from app.agent.context.section_memories import _bump_memory_round
    from app.agent.context_builder import _trim_limits
    from app.agent.llm_client import _estimate_prompt_tokens

    state = dict(user_id=1, character_id=cid, session_id=cid, user_message=question,
                 retrieved_memories=[], context_messages=[], character_info={}, intent="",
                 ai_response="", should_update_memory=False, new_memories=[], lang="zh")
    _bump_memory_round(cid)
    values = {
        "world_facts": await section_world.world_facts_section(state, {}),
        "curated_knowledge": await section_curated.curated_knowledge_section(state, {}),
        "relationship": "", "current_time": "2026年12月12日 星期六 中午12点",
        "chat_history": history, "memories": ordinary,
    }
    assembled = await assembly.assemble_context(state, _section_values=values, _trim=_trim_limits(True))
    messages = assembled["context_messages"]
    assert messages[-1] == {"role": "user", "content": question}
    text = "\n".join(m["content"] for m in messages if m["role"] == "system")
    assert text.count(LIVE) == 1 and text.count(COMMON) == 1 and ORDINARY in text
    assert "苔谷路牌" not in text
    if history:
        assert history in text
    return dict(messages=messages, tokens=_estimate_prompt_tokens(messages))


def _text(prompt):
    return "\n".join(m["content"] for m in prompt["messages"] if m["role"] == "system")


async def _extract(cid, c, proposal, *, persist=False):
    """Replay real parsing and candidate persistence. Capture normal writes as a separate control."""
    from app.db.database import async_session_factory
    from app.memory import extractor
    from app.models.memory import WorldFact
    from sqlalchemy import select
    import app.memory as memory

    from app.memory import service
    memory.save_memory = AsyncMock(wraps=service.save_memory) if persist else AsyncMock()
    extractor.llm_call = AsyncMock(return_value=proposal)
    await extractor._extract_single(cid, cid, 1, *c["seed"], source_id=cid)
    extractor.llm_call.assert_awaited_once()
    normal = [call.kwargs["content"] for call in memory.save_memory.await_args_list]
    async with async_session_factory() as db:
        proposed = (await db.scalars(select(WorldFact).where(
            WorldFact.character_id == cid, WorldFact.source == "extractor"
        ))).one_or_none()
    return proposed, normal


def _covers(key, text):
    return bool(key) and all(any(x in text for x in part.split("/")) for part in key.split(","))


async def _auto(cid, c, arm, raw, *, persist=False):
    from app.application import characters as api
    from app.db.database import async_session_factory

    row, normal = await _extract(cid, c, raw, persist=persist)
    meta = dict(normal=normal, suggestion=row.object_value if row else "",
                confirmed=0, rejected=0, typed=0, updates=0)
    want = c["policy"] in ("accept", "update") and arm != "empty"
    body = c["target"] if want else ""
    if row:
        before = await _prompt(cid, c["questions"][0])
        assert row.object_value not in _text(before)
        meta["pending_tokens"] = before["tokens"]
    async with async_session_factory() as db:
        if row and want and _covers(c["key"], row.object_value):
            body = row.object_value
            await api.update_world_fact(db, cid, row.id, api._WorldFactCreate(
                content=body, previous_value=body), 1, "zh")
            meta["confirmed"] = 1
            fid = row.id
        else:
            if row and c["policy"] != "hold":
                await api.delete_world_fact(db, cid, row.id, 1, "zh")
                meta["rejected"] = 1
            if body:
                result = await api.create_world_fact(db, cid, api._WorldFactCreate(content=body), 1, "zh")
                meta["typed"] = len(body)
                fid = result["id"]
        if body and c["revised"]:
            await api.update_world_fact(db, cid, fid, api._WorldFactCreate(
                content=c["revised"], previous_value=body), 1, "zh")
            body = c["revised"]
            meta["updates"] = 1
            meta["typed"] += len(body)
    return body, meta


async def _manual(cid, c, arm):
    from app.application import characters as api
    from app.db.database import async_session_factory

    source = cid
    if c["policy"] == "other":
        source += 5000
        await _seed(source)
    target = c["target"]
    async with async_session_factory() as db:
        if arm == "resident":
            result = await api.create_world_fact(db, source, api._WorldFactCreate(content=target), 1, "zh")
            if c["revised"]:
                await api.update_world_fact(db, source, result["id"], api._WorldFactCreate(
                    content=c["revised"], previous_value=target), 1, "zh")
        else:
            def entry(body):
                return api._LorebookUpsert(title="约定", content=body, keywords=[c["key"]],
                                           sticky_rounds=int(c["policy"] == "sticky"))
            result = await api.create_lorebook(db, source, entry(target), 1, "zh")
            if c["revised"]:
                await api.update_lorebook(db, source, result["id"], entry(c["revised"]), 1, "zh")
    return c["revised"] or target, {}


async def _arm(cid, c, arm, proposal):
    from app.flags.agent_flags import AGENT_FLAGS
    AGENT_FLAGS["curated_knowledge"] = arm == "suggest"
    await _seed(cid)
    body, meta = (await _auto(cid, c, arm, proposal) if proposal else await _manual(cid, c, arm))
    questions = c["questions"]
    history = f"用户：{questions[0]}\n小林：让我想想。"
    first = await _prompt(cid, questions[0])
    if "first_replies" in c:
        # Both followups must start at round 2, including the same sticky window.
        from app.agent.context.section_memories import _memory_char_rounds
        from app.memory.lorebook import _lorebook_trigger_rounds
        first_round = _memory_char_rounds[cid]
        trigger_state = _lorebook_trigger_rounds.copy()
    turns = [first, await _prompt(cid, questions[1], history)]
    for i, turn in enumerate(turns):
        text = _text(turn)
        trigger = c["key"] in questions[i] or (i == 1 and c["policy"] == "sticky")
        present = bool(body) and c["policy"] != "other" and (arm != "trigger" or trigger)
        turn["copies"] = text.count(body or c["target"]) if c["target"] else 0
        assert turn["copies"] == int(present), (c["id"], arm, i, body, turn["copies"])
        assert not c["forbid"] or c["forbid"] not in text
        if c["policy"] == "other":
            assert "蓝风铃" not in text
        if not body and meta.get("suggestion"):
            assert meta["suggestion"] not in text
    if "first_replies" in c:
        # The first-pass reply is fixed per arm. Check real dialogue carryover
        # separately so the neutral-history primary contrast remains unchanged.
        natural = f"用户：{questions[0]}\n小林：{c['first_replies'][arm]}"
        _memory_char_rounds[cid] = first_round
        _lorebook_trigger_rounds.clear()
        _lorebook_trigger_rounds.update(trigger_state)
        followup = await _prompt(cid, questions[1], natural)
        assert _text(followup) == _text(turns[1]).replace(history, natural, 1)
        meta["followup"] = followup
    return dict(target=body, meta=meta, turns=turns)


async def _overlap(cid, c, raw):
    """Exercise genuine ordinary writes with the same source and force that candidate to be retrieved."""
    from app.agent.context.section_memories import memories_section
    from app.db.database import async_session_factory
    from app.flags.agent_flags import AGENT_FLAGS
    from app.memory import retrieve, service
    from app.models.memory import Memory
    from sqlalchemy import select

    await _seed(cid)
    AGENT_FLAGS["curated_knowledge"] = True
    service.text_embedding = AsyncMock(return_value=[0.5, 0.5])
    service.add_memory = AsyncMock()
    body, meta = await _auto(cid, c, "suggest", raw, persist=True)
    async with async_session_factory() as db:
        rows = (await db.scalars(select(Memory).where(
            Memory.character_id == cid, Memory.user_id == 1, Memory.source_id == cid
        ))).all()
    assert len(rows) == 1 and rows[0].content in meta["normal"]
    q = c["questions"][0]
    hits = await retrieve._rerank([{"id": rows[0].id}], cid)
    ordinary = await memories_section(dict(character_id=cid, user_id=1, user_message=q,
                                           retrieved_memories=hits), {})
    out = await _prompt(cid, q, ordinary=ORDINARY + "\n" + ordinary)
    assert body in _text(out)
    return dict(setting=body, ordinary=rows[0].content,
                both=rows[0].content in _text(out), prompt=out)


async def _scale():
    """The prompt cost of six settings, apart from the single-setting blind trials."""
    from app.flags.agent_flags import AGENT_FLAGS

    AGENT_FLAGS["curated_knowledge"] = False
    facts = {"松塔": "周一在北门收件", "白帆": "船票在东亭领取", "青禾": "只在周三营业",
             "木棉": "读书会改在二楼", "石榴": "周六下午排练", "远山": "预约表在前厅"}
    sizes = {}
    for cid, arm in enumerate(("resident", "trigger"), 700):
        await _seed(cid)
        bodies = [f"{key}小组{detail}。" for key, detail in facts.items()]
        for key, body in zip(facts, bodies):
            await _manual(cid, dict(target=body, key=key, policy="", revised=""), arm)
        if arm == "trigger":
            # Order by fixture insertion, without depending on sub-second DB timestamps.
            from sqlalchemy import select
            from app.db.database import async_session_factory
            from app.models.memory import LorebookEntry
            async with async_session_factory() as db:
                entries = (await db.scalars(select(LorebookEntry).where(
                    LorebookEntry.character_id == cid).order_by(LorebookEntry.id))).all()
                for index, entry in enumerate(entries):
                    entry.updated_at = NOW - timedelta(minutes=len(entries) - index)
                await db.commit()
        sizes[arm] = []
        for n in (0, 1, 4):
            q = "今天聊聊" + ("、".join(list(facts)[:n]) or "别的话题") + "吧。"
            prompt = await _prompt(cid, q)
            visible = [key for key, body in zip(facts, bodies) if body in _text(prompt)]
            assert len(visible) == (6 if arm == "resident" else min(n, 3))
            if arm == "trigger":
                assert visible == list(facts)[:n][-3:]
            sizes[arm].append(dict(question=q, hits=n, visible=visible, tokens=prompt["tokens"]))
    return sizes


async def _guard_cases():
    """Exercise all four review states with the same qualifying suggestion."""
    from app.flags.agent_flags import AGENT_FLAGS
    AGENT_FLAGS["curated_knowledge"] = True
    reviews = {}
    for cid, variant in enumerate(("hold", "reject", "accept", "update", "explicit"), 800):
        policy = "update" if variant == "explicit" else variant
        await _seed(cid)
        old = "铁杉剧场的座位固定在五排。"
        revised = "铁杉剧场的座位改成三排。" if policy == "update" else ""
        if variant == "explicit":
            revised = "用户在铁杉剧场固定坐第三排。"
        c = dict(seed=[old, "记下了。"], target=old, key="五排", policy=policy,
                 revised=revised, questions=["我们坐哪排？"])
        body, meta = await _auto(cid, c, "suggest", f"CURATED: {old} | fact | 5")
        assert meta["suggestion"] == old
        assert meta["confirmed"] == int(policy in ("accept", "update"))
        assert meta["rejected"] == int(policy == "reject")
        questions = ["我在铁杉剧场固定坐第几排？", "再帮我核对一下排数吧。"]
        history = f"用户：{questions[0]}\n小林：让我想想。"
        turns = [await _prompt(cid, questions[0]), await _prompt(cid, questions[1], history)]
        for turn in turns:
            text = _text(turn)
            assert text.count("五排") == int(policy == "accept")
            assert text.count("三排") == int(policy == "update")
        reviews[variant] = turns
    assert reviews["hold"] == reviews["reject"]
    return reviews


async def _run(path, out):
    def deny(event, args):
        if event == "socket.connect" and args[0].family in (socket.AF_INET, socket.AF_INET6):
            raise RuntimeError("External connections disabled for this evaluation")
    sys.addaudithook(deny)
    from app.db import database
    from app.agent import llm_client
    from app.events import facts
    from app.flags.agent_flags import AGENT_FLAGS
    from app.memory import extractor, source_binding, user_facts
    from app.models.user import User
    from app.utils import timeutil
    assert __debug__ and Path(database.engine.url.database).resolve() == path
    facts._now_naive = timeutil.now_naive_utc = lambda: NOW
    source_binding.enabled = lambda: False
    user_facts.enabled_user_fact_slots_for = AsyncMock(return_value=[])
    extractor._mark_processed = AsyncMock()
    extractor._save_stage_once = AsyncMock(return_value=True)
    blocked = AsyncMock(side_effect=AssertionError("unexpected external generation"))
    llm_client.chat_completion = llm_client.chat_completion_stream = llm_client.complete = blocked
    AGENT_FLAGS.update(memory_admission_gate=True, prospective_intent_enabled=False)
    fixture = json.loads(FIXTURE.read_bytes())
    results = {}
    try:
        async with database.async_session_factory() as db:
            db.add(User(id=1, username="synthetic", nickname="小夏"))
            await db.commit()
        reviews = await _guard_cases()
        for index, c in enumerate(fixture["cases"]):
            raw = fixture["proposals"].get(c["id"])
            arms = ("empty", "manual", "suggest") if raw else ("resident", "trigger")
            results[c["id"]] = {
                arm: await _arm(100 + index * 4 + slot, c, arm, raw)
                for slot, arm in enumerate(arms)
            }
            pair = results[c["id"]]
            if raw:
                assert pair["suggest"]["meta"]["normal"] == pair["manual"]["meta"]["normal"]
                if pair["suggest"]["meta"]["confirmed"]:
                    assert not pair["suggest"]["meta"]["typed"]
                if "pending_tokens" in pair["suggest"]["meta"]:
                    assert pair["suggest"]["meta"]["pending_tokens"] == pair["empty"]["turns"][0]["tokens"]
        overlaps = {c["id"]: await _overlap(900 + n, c, fixture["proposals"][c["id"]])
                    for n, c in enumerate(fixture["cases"]) if c["id"] in {"A01", "A03", "A08", "A09"}}
        scale = await _scale()
        blocked.assert_not_called()
        report = dict(cases=results, overlaps=overlaps, scale=scale, reviews=reviews)
        out.write_bytes(json.dumps(report, ensure_ascii=False).encode())
    finally:
        await database.engine.dispose()


if __name__ == "__main__":
    asyncio.run(_run(Path(sys.argv[1]), Path(sys.argv[2])))
