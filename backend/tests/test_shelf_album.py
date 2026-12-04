"""Verify album ownership, existing-file filtering, and the legacy response."""

import asyncio

from fastapi import FastAPI
from fastapi.testclient import TestClient

from _dbclone import clone_engine, make_session_factory
from app.api import phone_desktop
from app.auth.deps import get_current_user_id
from app.models.character import AICharacter
from app.models.life import ImageGenTask
from app.models.user import User


def test_shelf_album_filters_photos_by_owned_character(monkeypatch, tmp_path):
    engine = clone_engine(tmp_path / "album.db")
    factory = make_session_factory(engine)
    monkeypatch.setattr(phone_desktop, "async_session_factory", factory)
    uploads = tmp_path / "uploads"
    monkeypatch.setattr(phone_desktop, "UPLOAD_DIR", uploads)

    def photo(directory, name):
        folder = uploads / directory
        folder.mkdir(parents=True, exist_ok=True)
        (folder / name).touch()
        return f"/uploads/{directory}/{name}"

    first = photo("images/701", "first.png")
    second = photo("images/701", "second.png")
    unattributed = photo("images/701", "unattributed.png")
    upload = photo("phone/701/album", "upload.png")
    foreign = photo("images/702", "foreign.png")

    async def seed():
        async with factory() as db:
            db.add_all([User(id=701, username="album1", nickname="Album 1"), User(id=702, username="album2", nickname="Album 2")])
            await db.flush()
            db.add_all([
                AICharacter(id=11, user_id=701, name="First"),
                AICharacter(id=12, user_id=701, name="Second"),
                AICharacter(id=21, user_id=702, name="Foreign"),
            ])
            for user, character, url in [
                (701, 11, first), (701, 12, second),
                (701, 11, "/uploads/images/701/deleted.png"),
                (702, 21, foreign), (702, 11, second),
            ]:
                db.add(ImageGenTask(user_id=user, character_id=character,
                                   status="done", prompt="photo", image_url=url))
            await db.commit()

    app = FastAPI()
    app.include_router(phone_desktop.router)
    app.dependency_overrides[get_current_user_id] = lambda: 701
    path = "/api/v1/phone-desktop/photos"
    try:
        asyncio.run(seed())
        with TestClient(app) as client:
            result = client.get(path)
            assert result.json() == {
                "ai_photos": [first, second, unattributed], "user_photos": [upload],
            }
            assert client.get(path, params={"character_id": 11}).json() == {
                **result.json(), "character_ai_photos": [first],
            }
            assert client.get(path, params={"character_id": 12}).json()[
                "character_ai_photos"
            ] == [second]
            assert client.get(path, params={"character_id": 21}).status_code == 404
    finally:
        engine.sync_engine.dispose()
