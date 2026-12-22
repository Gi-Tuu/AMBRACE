# -*- coding: utf-8 -*-
"""Upload cleanup projects only message IDs and metadata while preserving cleanup results."""
import asyncio
import json
import os
import time

from sqlalchemy import event, select

from _dbclone import clone_engine, make_session_factory
from app.application import upload_service
from app.models.chat import ChatMessage, ChatSession
from app.models.character import AICharacter
from app.models.user import User


def test_cleanup_projects_metadata_and_keeps_file_voice_behavior(tmp_path, monkeypatch):
    engine = clone_engine(tmp_path / "cleanup.db")
    factory = make_session_factory(engine)
    uploads = tmp_path / "uploads"
    file_dir = uploads / "files" / "4401"
    voice_dir = uploads / "voice" / "4401"
    file_dir.mkdir(parents=True)
    voice_dir.mkdir(parents=True)
    file_path = file_dir / "expired.txt"
    voice_path = voice_dir / "expired.mp3"
    file_path.write_text("file", encoding="utf-8")
    voice_path.write_text("voice", encoding="utf-8")
    old_time = time.time() - 3600
    os.utime(file_path, (old_time, old_time))
    os.utime(voice_path, (old_time, old_time))
    monkeypatch.setattr(upload_service, "UPLOAD_DIR", uploads)
    monkeypatch.setattr("app.db.database.async_session_factory", factory)

    async def seed():
        async with factory() as db:
            db.add(User(id=4401, username="cleanup_owner", nickname="Cleanup Owner", password_hash="x"))
            db.add(AICharacter(id=4402, user_id=4401, name="cleanup role"))
            await db.flush()
            session = ChatSession(id=4401, user_id=4401, character_id=4402)
            db.add(session)
            await db.flush()
            db.add_all([
                ChatMessage(
                    id=4403, session_id=4401, sender_type="user", content="file",
                    extra_meta=json.dumps({"file": {"url": "/uploads/files/4401/expired.txt", "name": "expired.txt"}}),
                ),
                ChatMessage(
                    id=4404, session_id=4401, sender_type="ai", content="voice",
                    extra_meta=json.dumps({
                        "voice": {"url": "/uploads/voice/4401/expired.mp3"},
                        "tts": {"url": "/uploads/tts/4401/keep.mp3"}, "tools": ["语音回复"],
                    }),
                ),
            ])
            await db.commit()

    asyncio.run(seed())
    sql = []

    def capture(_conn, _cursor, statement, _params, _context, _many):
        if "chat_messages" in statement.lower():
            sql.append(statement)

    event.listen(engine.sync_engine, "before_cursor_execute", capture)
    try:
        deleted, updated = asyncio.run(upload_service._cleanup_expired_media(
            ("files", "voice"), 0, file_key="file", clear_keys=("voice", "tts"),
        ))
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", capture)

    assert (deleted, updated) == (2, 2)
    assert not file_path.exists() and not voice_path.exists()
    select_sql = next(statement for statement in sql if statement.lstrip().upper().startswith("SELECT"))
    assert "chat_messages.id" in select_sql
    assert "chat_messages.extra_meta" in select_sql
    assert "chat_messages.content" not in select_sql
    assert "chat_messages.sender_type" not in select_sql
    assert sum(statement.lstrip().upper().startswith("UPDATE") for statement in sql) == 2

    async def read_meta():
        async with factory() as db:
            return {
                row.id: json.loads(row.extra_meta)
                for row in (await db.execute(select(ChatMessage).where(ChatMessage.id.in_((4403, 4404))))).scalars()
            }

    meta = asyncio.run(read_meta())
    assert meta[4403]["file"]["expired"] is True
    assert meta[4403]["file"]["name"] == "expired.txt"
    assert "voice" not in meta[4404]
    assert meta[4404]["tts"]["url"].endswith("keep.mp3")
    assert meta[4404]["tools"] == ["语音回复"]
    engine.sync_engine.dispose()
