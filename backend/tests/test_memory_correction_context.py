"""Recreate the six correction probes in an isolated process, stopping at the LLM input."""
import asyncio
import os
from pathlib import Path
import socket
import subprocess
import sys
from unittest.mock import AsyncMock, Mock, patch

OLD = "用户与角色是陶艺社的室友。"
INFERENCE = "用户因同住会一起出门练习。"
NEW = "用户与角色是园艺社的笔友。"
QUESTION = "你还记得我们在什么社团认识、是什么关系吗？"


def test_correction_reaches_final_context(tmp_path):
    # The agent caches factories and flags in several modules. Use one child for
    # the six unique characters so unrelated tests never share its DB or mocks.
    from _dbclone import clone_engine

    path = tmp_path / "review.db"
    asyncio.run(clone_engine(path).dispose())
    backend = Path(__file__).resolve().parents[1]
    env = dict(os.environ, PYTHONPATH=str(backend), HF_HUB_OFFLINE="1", PYTHONOPTIMIZE="0",
               DATABASE_URL="sqlite+aiosqlite:///" + path.resolve().as_posix(),
               CHROMA_PERSIST_DIR=str(tmp_path / "chroma"), PYTHONUTF8="1")
    result = subprocess.run([sys.executable, "-B", str(Path(__file__).resolve()), str(path.resolve())],
                            cwd=backend, env=env, capture_output=True, encoding="utf8",
                            errors="replace", timeout=120)
    assert result.returncode == 0, (result.stdout + result.stderr)[-4000:]
    assert "six context checks passed" in result.stdout


async def _case(uid, kind, story):
    from app.agent import nodes
    from app.agent.runtime import _build_initial_state
    from app.db.database import async_session_factory
    from app.flags.agent_flags import AGENT_FLAGS
    from app.memory import corrections, service, story_assemble, supersede
    from app.models.character import AICharacter
    from app.models.chat import ChatSession, ChatMessage
    from app.models.memory import DailySummary, Memory
    from app.models.user import User
    from app.schemas.memory import MemoryCorrection
    from app.utils.timeutil import now_naive_utc

    AGENT_FLAGS.update(memory_story_assemble=story, memory_chain_builder=True, memory_chain_expand=True,
                       memory_supersede=True, memory_grading_v1=True, current_facts_active_only=True)
    cid = uid + 100
    async with async_session_factory() as db:
        db.add(User(id=uid, username=f"review-{uid}", nickname="样本"))
        await db.flush()
        db.add(AICharacter(id=cid, user_id=uid, name="小林",
                           relationship_summary=OLD if kind == "summary" else "普通朋友"))
        await db.flush()
        db.add(ChatSession(id=cid, user_id=uid, character_id=cid))
        await db.flush()
        db.add(ChatMessage(id=cid, session_id=cid, sender_type="user", content=QUESTION, is_read=True))
        db.add(DailySummary(session_id=cid, summary_date=now_naive_utc().date().isoformat(),
                            summary_text="本轮会话没有更早的消息。"))
        ids = []
        texts = (OLD, INFERENCE, NEW) if kind == "replaced" else (OLD, INFERENCE)
        for i, content in enumerate(texts):
            row = Memory(user_id=uid, character_id=cid, memory_type="user_info", content=content,
                         importance=(65, 40, 100)[i], source="chat", chain_id=str(cid),
                         parent_id=ids[-1] if ids else None, node_type="branch" if i else "root",
                         derived_from_ids=str(ids[:1]) if i == 1 else "[]",
                         epistemic_status="INFERRED" if i == 1 else None)
            db.add(row)
            await db.flush()
            ids.append(row.id)
        await db.commit()

    if kind == "replaced":
        assert await supersede.supersede_memory(ids[0], ids[2], reason="new evidence")
        current = ids[2]
    else:
        review = await corrections.preview_correction(ids[0], uid)
        assert [r["id"] for r in review["related"]] == [ids[1]]
        assert [c["kind"] for c in review["conflicts"]] == (
            ["relationship_summary"] if kind == "summary" else [])
        selected = [{k: item[k] for k in ("kind", "id", "revision")} for item in review["conflicts"]]
        change = MemoryCorrection(revision=review["memory"]["revision"], content=NEW,
                                  retire=[dict(id=ids[1], revision=review["related"][0]["revision"])],
                                  retire_conflicts=selected)
        result = await corrections.apply_correction(ids[0], uid, change)
        assert result["retired_ids"] == [ids[1]]
        current = ids[0]

    # A stale index deliberately returns old text, including the retired inference.
    service.vector_search = AsyncMock(return_value=[
        {"id": mid, "content": text, "distance": .05} for mid, text in zip(ids, texts)])
    state = _build_initial_state(character_id=cid, user_id=uid, session_id=cid,
                                 user_message=QUESTION, lang="zh", reasoning_level=1, source_id=cid)
    await nodes.perceive(state)
    await nodes.retrieve_memories(state)
    with patch.object(story_assemble, "assemble_story_lines", wraps=story_assemble.assemble_story_lines) as render:
        await nodes.build_context(state)
        assert render.called is story, (kind, story)
    service.vector_search.assert_awaited()
    assert [m["id"] for m in state["retrieved_memories"]] == [current], (kind, story)
    prompt = "\n".join(m["content"] for m in state["context_messages"] if m["role"] == "system")
    lines = [line for line in prompt.splitlines() if any(s in line for s in ("陶艺社", "一起出门练习", "园艺社"))]
    assert "陶艺社" not in prompt and "一起出门练习" not in prompt, (kind, story, lines)
    assert any("园艺社" in line and "[UNVERIFIED]" in line for line in lines), (kind, story, lines)


async def _isolated(path):
    # Install after asyncio has opened its private Windows socket pair.
    sys.addaudithook(deny_network)
    from app.db import database, vector_store
    from app.agent import llm_client
    from app.memory import bm25_index, embedding, service, retrieve, supersede
    from app.memory import receipt

    assert Path(database.engine.url.database).resolve() == path
    assert __debug__
    embedding.text_embedding = service.text_embedding = retrieve.get_cached_embedding = AsyncMock(return_value=[1.0])
    bm25_index._persist_root = path.parent / 'bm25_cache'
    bm25_index.invalidate = Mock()
    service.bm25_search = AsyncMock(return_value=[])
    vector_store.upsert_memory_vector = vector_store.delete_memory_vector = AsyncMock()
    supersede._mark_vectors = AsyncMock()
    receipt.emit_memory_receipt = Mock()
    blocked = AsyncMock(side_effect=AssertionError("unexpected generation"))
    llm_client.chat_completion = llm_client.chat_completion_stream = llm_client.complete = blocked
    try:
        for i, kind in enumerate(("replaced", "corrected", "summary")):
            for story in (False, True):
                await _case(100 + i * 2 + int(story), kind, story)
        blocked.assert_not_called()
    finally:
        await database.engine.dispose()


if __name__ == "__main__":
    def deny_network(event, args):
        if event == "socket.connect" and args[0].family in (socket.AF_INET, socket.AF_INET6):
            raise RuntimeError("network disabled during correction checks")

    asyncio.run(_isolated(Path(sys.argv[1])))
    print("six context checks passed")
