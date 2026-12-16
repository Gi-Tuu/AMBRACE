"""Successful row reads shared only inside one context construction.

The caller owns the dictionary and discards it after assembly. Scope is part of
every key, including absent rows; failures are not cached, so another section can
still retry. Returned detached ORM rows are read-only inputs, never write targets.
"""
from sqlalchemy import select


def session_factory(ctx):
    if "_session_factory" in ctx:
        return ctx["_session_factory"]
    from app.db.database import async_session_factory
    return async_session_factory


async def read_row(state, ctx, model, column, identity):
    key = (state.get("user_id"), state.get("character_id"),
           state.get("session_id"), model, column.key, identity)
    rows = ctx.setdefault("_read_rows", {})
    if key not in rows:
        async with session_factory(ctx)() as db:
            result = await db.execute(select(model).where(column == identity))
            rows[key] = result.scalar_one_or_none()
    return rows[key]
