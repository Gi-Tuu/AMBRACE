"""The optional crate's locked dependency set must retain original license bytes."""
import hashlib
import importlib.util
import json
import tomllib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def test_gate_optional_rust_lock_has_notices_for_every_dependency():
    lock = tomllib.loads((ROOT / "native/bm25_kernel/Cargo.lock").read_text(encoding="utf-8"))
    manifest = json.loads((ROOT / "THIRD_PARTY_LICENSES/MANIFEST.json").read_text(encoding="utf-8"))
    expected = {(p["name"], p["version"]) for p in lock["package"] if "source" in p}
    recorded = {(p["name"], p["version"]) for p in manifest["rust_crates"]}
    assert expected == recorded
    entries = {e["path"]: e for e in manifest["entries"]}
    notices = (ROOT / "THIRD_PARTY_NOTICES.md").read_text(encoding="utf-8")
    for package in manifest["rust_crates"]:
        assert package["spdx"] and package["files"]
        for name in package["files"]:
            data = (ROOT / "THIRD_PARTY_LICENSES" / name).read_bytes()
            assert hashlib.sha256(data).hexdigest() == entries[name]["sha256"]
            assert len(data) == entries[name]["bytes"]
            assert f"(THIRD_PARTY_LICENSES/{name})" in notices


def test_gate_python_notice_refresh_keeps_optional_crate_records(tmp_path):
    script = ROOT / "scripts/collect_license_notices.py"
    spec = importlib.util.spec_from_file_location("optional_license_refresh", script)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    original = json.loads((ROOT / "THIRD_PARTY_LICENSES/MANIFEST.json").read_text(encoding="utf-8"))
    target = tmp_path / "MANIFEST.json"
    target.write_text(json.dumps(original), encoding="utf-8")
    mod.MANIFEST = str(target)
    mod._manifest_from_records([], {"python_dists": [], "upstream": []})
    actual = json.loads(target.read_text(encoding="utf-8"))
    assert actual["rust_crates"] == original["rust_crates"]
    assert actual["entries"] == [e for e in original["entries"] if e["path"].startswith("rust/")]
