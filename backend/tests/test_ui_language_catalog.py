from fastapi import FastAPI
from fastapi.testclient import TestClient
import pytest

from app.api.system import router
from app.i18n import tr_lang
from app.ui_catalogs import builtin, validate


def test_public_language_pack_and_server_placeholders():
    app = FastAPI()
    app.include_router(router)
    client = TestClient(app)
    endpoint = "/api/v1/system/languages"
    listing = {p["code"]: p for p in client.get(endpoint).json()}
    assert {"zh", "en", "zh-Hant"} <= listing.keys()
    for code in listing:
        response = client.get(f"{endpoint}/{code}")
        assert response.status_code == 200
        pack = response.json()
        assert pack["version"] == listing[code]["version"]
        validate(pack["messages"], builtin("zh"))
    assert client.get(f"{endpoint}/missing").status_code == 404
    assert tr_lang("zh-Hant", "password_too_short") == "密碼長度至少 8 位"
    assert "{name}" in tr_lang("zh-Hant", "too_many_attempts", minutes="{name}", name="changed")
    assert "AMBRACE" == client.get(f"{endpoint}/en").json()["messages"]["appName"]


def test_translation_preserves_params_and_plural_variants():
    validate({"x":{"one":"{n} item", "other":"{n} items"}}, {"x":{"other":"共 {n} 项"}})
    with pytest.raises(ValueError):
        validate({"x":{"other":"items"}}, {"x":{"other":"共 {n} 项"}})
    with pytest.raises(ValueError):
        validate({"x":"hello"}, {"x":"hello","y":"world"})

def test_batch_translation_resumes_and_locks_project_terms(tmp_path, monkeypatch):
    import asyncio
    import importlib.util
    import json
    from pathlib import Path
    from app.agent import llm_client

    path = Path(__file__).resolve().parents[2] / "scripts/translate_ui_catalog.py"
    spec = importlib.util.spec_from_file_location("translate_ui_catalog", path)
    job = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(job)
    source = {f"k{i}": "拥爱 {name}" for i in range(19)}
    monkeypatch.setattr(job, "builtin", lambda _: source)
    calls = []

    async def model(messages, **_):
        batch = json.loads(messages[-1]["content"])
        calls.append(list(batch))
        assert all(v == "{lockedTerm0} {name}" for v in batch.values())
        if len(calls) == 2:
            raise RuntimeError("interrupted")
        return json.dumps({k: f"Welcome {v}" for k, v in batch.items()})

    monkeypatch.setattr(llm_client, "chat_completion", model)
    out = tmp_path / "draft.json"
    args = ("ja", "日本語", {"拥爱": "AMBRACE"}, out)
    with pytest.raises(RuntimeError):
        asyncio.run(job.generate(*args))
    assert not out.exists()
    asyncio.run(job.generate(*args))
    assert calls[1] == calls[2] == ["k18"]
    values = json.loads(out.read_text(encoding="utf8"))["messages"]
    assert values == {k: "Welcome AMBRACE {name}" for k in source}


def test_house_catalog_covers_every_furniture_and_offered_country():
    from app.api.life_home import ROOMS_LAYOUT, _build_rooms
    from app.ui_catalogs import catalogs, BUILTINS
    import re

    choices = (BUILTINS.parent / "features/character/nationalities.dart").read_text(encoding="utf-8-sig")
    countries = set(re.findall(r"^  '([A-Z]{2})':", choices, re.M))
    assert len(countries) == 195
    from app.application.flag_catalog import FLAG_CATALOG
    for code, pack in catalogs().items():
        messages = pack["messages"]
        assert all(messages[f"flag.{key}.{field}"] for key in FLAG_CATALOG for field in ("title", "desc"))
        assert {k[8:] for k in messages if k.startswith("country.")} == countries
        for room in _build_rooms({}, code):
            rid = room["id"]
            assert {f["key"] for f in room["furniture"]} == {f["key"] for f in ROOMS_LAYOUT[rid]["furniture"]}
            for item in room["furniture"]:
                key = f"furniture.{rid}.{item['key']}"
                assert messages[key]
                assert item["name"] == messages["livingRecordPlayer" if item["key"] == "speaker" else key]
    assert tr_lang("en", "house_item_position", item="{item}") == "Furniture {item} position out of range (0-16)"


def test_error_detail_only_translates_its_system_template():
    from starlette.requests import Request
    from app.i18n import SystemDetail

    req = Request({"type": "http", "headers": [(b"x-lang", b"en")]})
    detail = SystemDetail("game_unknown", game_type="示例{key}")
    assert str(detail) == "未知游戏: 示例{key}"
    assert detail.localized(req) == "Unknown game: 示例{key}"


def test_build_inputs_match_reviewed_catalogs():
    import subprocess
    import sys
    from pathlib import Path

    root = Path(__file__).resolve().parents[2]
    subprocess.run([sys.executable, "scripts/build_ui_catalogs.py", "--check"], cwd=root, check=True)


def test_changed_chinese_source_reuses_only_unchanged_approved_entries(tmp_path, monkeypatch):
    import asyncio
    import importlib.util
    import json
    from pathlib import Path
    from app.agent import llm_client
    from app.ui_catalogs import content_version

    script = Path(__file__).resolve().parents[2] / "scripts/translate_ui_catalog.py"
    spec = importlib.util.spec_from_file_location("translate_ui_catalog", script)
    job = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(job)
    old = {"keep": "旧条目", "changed": "一", "removed": "删除"}
    new = {"keep": "旧条目", "changed": "二", "added": "新条目"}
    glossary = {"拥爱": "AMBRACE"}
    (tmp_path / "zh.json").write_text(json.dumps({"messages": old}), encoding="utf-8")
    approved = {"sourceVersion": content_version(old), "glossary": glossary,
                "messages": {"keep": "Kept", "changed": "One", "removed": "Removed"}}
    (tmp_path / "en.json").write_text(json.dumps(approved), encoding="utf-8")
    monkeypatch.setattr(job, "SHIPPED", tmp_path)
    monkeypatch.setattr(job, "builtin", lambda _: new)
    async def model(messages, **_):
        assert json.loads(messages[-1]["content"]) == {"changed": "二", "added": "新条目"}
        return '{"changed":"Two","added":"New"}'
    monkeypatch.setattr(llm_client, "chat_completion", model)
    out = tmp_path / "draft.json"
    asyncio.run(job.generate("en", "English", glossary, out))
    result = json.loads(out.read_bytes())
    assert result["messages"] == {"keep": "Kept", "changed": "Two", "added": "New"}
    assert result["sourceVersion"] == content_version(new)
    with pytest.raises(ValueError, match="added"):
        validate(approved["messages"], new)
