import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock

import pytest

from app.application import weather_service as weather


def test_house_weather_authorization_city_and_cache(monkeypatch):
    calls = []
    def get_json(url, timeout):
        calls.append(url)
        return {"current": {"weather_code": 63, "temperature_2m": 18}}
    monkeypatch.setattr(weather, "_get_json", get_json)
    monkeypatch.setattr(weather, "_weather_cache", {})
    monkeypatch.setattr(weather, "_weather_ts", {})
    locate = AsyncMock(return_value={"lat": -30, "lng": 120})
    monkeypatch.setattr(weather, "city_to_coords", locate)
    user = SimpleNamespace(location_enabled=False, location_gps_enabled=False,
                           location_city="old", user_location="city",
                           location_lat=25, location_lng=110)
    async def run():
        assert await weather.user_weather_snapshot(user) is None
        assert not calls
        locate.assert_not_called()
        user.location_enabled = True
        info = await weather.user_weather_snapshot(user)
        assert info["south"] and info["city"] == "city" and info["code"] == 63
        assert "18°C" in info["weather"]
        assert await weather.get_weather_text(-30, 120) == info["weather"]
        assert len(calls) == 1
        user.location_gps_enabled = True
        assert not (await weather.user_weather_snapshot(user))["south"]
        locate.assert_awaited_once_with("city")
        assert len(calls) == 2

    asyncio.run(run())


def test_house_weather_no_fake_sun(monkeypatch):
    fetch = AsyncMock(return_value=None)
    monkeypatch.setattr(weather, "get_weather", fetch)
    async def run():
        assert await weather.weather_snapshot(None, None, "") is None
        fetch.assert_not_awaited()
        assert await weather.weather_snapshot(0, 0, "") is None
        fetch.assert_awaited_once_with(0, 0)

    asyncio.run(run())


def test_house_weather_loop_survives_failure_and_cancels(monkeypatch):
    from app.db import database
    factory = MagicMock()
    db = factory.return_value.__aenter__.return_value
    db.scalars.return_value = MagicMock()
    db.scalars.return_value.all.return_value = [1, 2]
    monkeypatch.setattr(database, "async_session_factory", factory)
    refresh = AsyncMock(side_effect=[ValueError(), None])
    monkeypatch.setattr(weather, "refresh_weather_for", refresh)

    async def pause(seconds):
        if seconds == 300:
            raise asyncio.CancelledError

    monkeypatch.setattr(weather, "asyncio", SimpleNamespace(sleep=pause))
    with pytest.raises(asyncio.CancelledError):
        asyncio.run(weather.weather_loop())
    assert [call.args for call in refresh.await_args_list] == [(1,), (2,)]


@pytest.mark.parametrize("body_fails", [False, True])
def test_house_weather_lifespan_joins_task_on_exit(monkeypatch, body_fails):
    started = asyncio.Event()
    stopped = asyncio.Event()

    async def refresh():
        started.set()
        try:
            await asyncio.Event().wait()
        finally:
            stopped.set()

    monkeypatch.setattr(weather, "weather_loop", refresh)
    task = None
    async def run():
        nonlocal task
        async with weather.weather_lifespan():
            await asyncio.wait_for(started.wait(), timeout=1)
            task = next(t for t in asyncio.all_tasks() if t.get_name() == "house-weather")
            assert not task.done()
            if body_fails:
                raise ValueError("application body failed")

    if body_fails:
        with pytest.raises(ValueError, match="application body failed"):
            asyncio.run(run())
    else:
        asyncio.run(run())
    assert stopped.is_set()
    assert task.cancelled()
