"""Versioned, public UI text. Catalogs contain system strings only."""
import hashlib
import json
import logging
import re
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parent
BUILTINS = ROOT.parents[2] / "flutter_app/lib/l10n"
SHIPPED = ROOT.parents[2] / "flutter_app/assets/ui_catalogs"
LANG_TAG = re.compile(r"[a-z]{2,3}(?:-[A-Z][a-z]{3})?(?:-[A-Z]{2}|-[0-9]{3})?")
TOKEN = re.compile(r"\{(\w+)\}")
PLURAL = re.compile(r"(=?\w+)\s*\{((?:[^{}]|\{\w+\})*)\}")


def builtin(code):
    if code != "zh":
        return json.loads((SHIPPED / f"{code}.json").read_bytes())["messages"]
    data = json.loads((BUILTINS / "app_zh.arb").read_text(encoding="utf-8-sig"))
    messages = {k: v for k, v in data.items() if not k.startswith("@")}
    for key, value in messages.items():
        if ", plural," in value:
            _, body = value[1:-1].split(", plural,", 1)
            messages[key] = dict(PLURAL.findall(body))
    from app.i18n import _MESSAGES
    messages.update({f"server.{key}": text for key, text in _MESSAGES.items()})
    from app.application.flag_catalog import ui_strings
    messages.update(ui_strings(code))
    extras = json.loads((ROOT / "supplemental.json").read_text(encoding="utf-8"))
    messages.update(extras)
    return messages


def validate(messages, template):
    if not isinstance(messages, dict):
        raise ValueError("Expected a message dictionary")
    missing = sorted(template.keys() - messages.keys())
    extra = sorted(messages.keys() - template.keys())
    if missing or extra:
        raise ValueError(f"Catalog differs: missing={missing}, extra={extra}")
    for key, value in messages.items():
        source = template[key]
        if isinstance(source, dict):
            if not isinstance(value, dict) or "other" not in value or not all(
                re.fullmatch(r"zero|one|two|few|many|other|=\d+", form) for form in value
            ):
                raise ValueError(f"Invalid plural: {key}")
            source = source["other"]
            variants = value.values()
        else:
            variants = [value]
        for text in variants:
            if not isinstance(text, str) or (source and not text.strip()) or set(TOKEN.findall(text)) != set(TOKEN.findall(source)):
                raise ValueError(f"Invalid placeholders: {key}")


def content_version(messages):
    raw = json.dumps(messages, ensure_ascii=False, sort_keys=True).encode()
    return hashlib.sha256(raw).hexdigest()


def catalogs():
    # A reviewed pack can be atomically replaced while the server is running.
    files = sorted(SHIPPED.glob("*.json"))
    files.extend(sorted(ROOT.glob("*.json")))
    return _load(tuple((p, p.stat().st_mtime_ns, p.stat().st_size) for p in files))


@lru_cache(maxsize=1)
def _load(snapshot):
    chinese = json.loads((SHIPPED / "zh.json").read_bytes())
    packs = {"zh": (chinese["name"], chinese["messages"])}
    for path, _, _ in snapshot:
        code = path.stem
        if not LANG_TAG.fullmatch(code) or code == "zh":
            continue
        try:
            pack = json.loads(path.read_text(encoding="utf-8"))
            validate(pack["messages"], packs["zh"][1])
            if not isinstance(pack["name"], str) or not pack["name"].strip():
                raise ValueError("Missing language name")
        except (ValueError, KeyError, TypeError):
            logging.getLogger(__name__).warning("Skipping incomplete UI language pack %s", code)
            continue
        packs[code] = (pack["name"], pack["messages"])
    result = {}
    for code, (name, messages) in packs.items():
        result[code] = {"code": code, "name": name, "version": content_version(messages), "messages": messages}
    return result


def language_index():
    return [{k: p[k] for k in ("code", "name", "version")} for p in catalogs().values()]
