"""Per-construction reads: query counts, scope isolation and retry boundaries."""
import asyncio

from sqlalchemy import event

from _dbclone import clone_engine, make_session_factory


def test_gate_context_rows_are_shared_only_within_the_same_scope(tmp_path):
    from app.agent.context.reads import read_row
    from app.agent.context.section_overlay import _ensure_reasoning_names, weave_full_section, image_gen_section
    from app.agent.context.section_summaries import _load_char_and_user
    from app.agent.context.section_world import _load_user
    from app.models.character import AICharacter, ProactiveSettings
    from app.models.user import User

    engine = clone_engine(tmp_path / "context.db")
    factory = make_session_factory(engine)
    queries = []

    def record(conn, cursor, statement, params, context, many):
        if statement.lstrip().upper().startswith("SELECT"):
            queries.append(statement)

    async def run():
        try:
            async with factory() as db:
                db.add_all([User(id=1, username="reader1", nickname="Reader 1"),
                            User(id=2, username="reader2", nickname="Reader 2")])
                await db.flush()
                db.add_all([AICharacter(id=10, user_id=1, name="Role A"),
                            AICharacter(id=20, user_id=2, name="Role B")])
                await db.flush()
                db.add(ProactiveSettings(character_id=10, weave_full_inject_enabled=False,
                                         image_gen_enabled=False))
                await db.commit()
            event.listen(engine.sync_engine, "before_cursor_execute", record)
            state = {"user_id": 1, "character_id": 10, "session_id": 1}
            ctx = {"_session_factory": factory}
            await _ensure_reasoning_names(state, ctx)
            character, user = await _load_char_and_user(state, ctx)
            assert await _load_user(state, ctx) is user
            assert await read_row(state, ctx, AICharacter, AICharacter.id, 10) is character
            assert await weave_full_section(state, ctx) == []
            assert await image_gen_section(state, ctx) == []
            assert len(queries) == 3  # character, user, and one shared settings read
            other = {"user_id": 2, "character_id": 20, "session_id": 2}
            other_char, other_user = await _load_char_and_user(other, ctx)
            assert (other_char.name, other_user.username) == ("Role B", "reader2")
            assert await _load_user(other, ctx) is other_user
            missing = {"user_id": None, "character_id": 10, "session_id": 1}
            _, absent = await _load_char_and_user(missing, ctx)
            assert absent is None
            assert await _load_user(missing, ctx) is None
            async with factory() as db:
                row = await db.get(AICharacter, 10)
                row.name = "Role A updated"
                await db.commit()
            assert (await read_row(state, ctx, AICharacter, AICharacter.id, 10)).name == "Role A"
            fresh = {"_session_factory": factory}
            assert (await read_row(state, fresh, AICharacter, AICharacter.id, 10)).name == "Role A updated"
        finally:
            await engine.dispose()
    asyncio.run(run())


def test_gate_history_budget_survives_registry_to_assembly(tmp_path, monkeypatch):
    from datetime import datetime, timedelta, timezone

    from app.agent import context as registry, context_builder as cb
    from app.agent.context import assembly, section_summaries
    from app.agent.context.sections import get_sections
    from app.models.character import AICharacter, ProactiveSettings
    from app.models.chat import ChatMessage, ChatSession
    from app.models.user import User

    engine = clone_engine(tmp_path / "history.db")
    factory = make_session_factory(engine)
    monkeypatch.setattr("app.db.database.async_session_factory", factory)
    monkeypatch.setattr(cb, "async_session_factory", factory)
    monkeypatch.setattr(assembly, "async_session_factory", factory)
    history_section = next(section for section in get_sections() if section.key == "chat_history")
    monkeypatch.setattr(registry, "get_sections", lambda: [history_section])
    monkeypatch.setattr(cb, "_effective_system_budget_tokens", lambda **kw: 100000)
    now = datetime(2026, 12, 16, 4, tzinfo=timezone.utc)

    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return now.astimezone(tz) if tz else now.replace(tzinfo=None)

    monkeypatch.setattr(section_summaries, "datetime", Clock)
    old = "OLD_MESSAGE " + "o" * 160
    latest = "LATEST_MESSAGE first line\nLATEST_MESSAGE second line"

    async def run():
        try:
            async with factory() as db:
                db.add(User(id=1, username="history_reader", nickname="Reader"))
                await db.flush()
                db.add(AICharacter(id=10, user_id=1, name="Role"))
                await db.flush()
                db.add(ProactiveSettings(character_id=10, life_share_enabled=False))
                db.add(ChatSession(id=1, user_id=1, character_id=10))
                await db.flush()
                db.add_all([
                    ChatMessage(session_id=1, sender_type="user", content=text,
                                created_at=now.replace(tzinfo=None) - timedelta(minutes=2-i))
                    for i, text in enumerate((old, latest))
                ])
                await db.commit()
            def state():
                return dict(user_id=1, character_id=10, session_id=1, user_message="NEXT_TURN")

            wide = await registry.build_context(state())
            content = wide["context_messages"][0]["content"]
            assert old in content and latest in content
            tokens = (len(content) - 100) // cb._EST_CHARS_PER_TOKEN
            monkeypatch.setattr(cb, "_effective_system_budget_tokens", lambda **kw: tokens)
            narrow = await registry.build_context(state())
            text = narrow["context_messages"][0]["content"]
            assert old not in text and latest in text
            assert len(text) <= tokens * cb._EST_CHARS_PER_TOKEN
            assert narrow["context_messages"][-1] == {"role": "user", "content": "NEXT_TURN"}
            assert "_history_boundaries" not in narrow
        finally:
            await engine.dispose()

    asyncio.run(run())


def test_gate_failed_context_read_can_be_retried():
    from types import SimpleNamespace
    from app.agent.context.reads import read_row
    from app.models.user import User

    attempts = []
    row = SimpleNamespace(username="reader")

    class Session:
        async def __aenter__(self):
            attempts.append(1)
            if len(attempts) == 1:
                raise RuntimeError("temporary database failure")
            return self

        async def __aexit__(self, *_):
            pass

        async def execute(self, query):
            return SimpleNamespace(scalar_one_or_none=lambda: row)

    async def run():
        state = {"user_id": 1, "character_id": 10}
        ctx = {"_session_factory": Session}
        try:
            await read_row(state, ctx, User, User.id, 1)
        except RuntimeError:
            pass
        else:
            raise AssertionError("the first failure must propagate to its section")
        assert await read_row(state, ctx, User, User.id, 1) is row
        assert await read_row(state, ctx, User, User.id, 1) is row
        assert len(attempts) == 2
    asyncio.run(run())
