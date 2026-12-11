"""Generate a reviewed, reusable UI language pack using the backend model configuration.

Run with the backend virtual environment. Only the administrator CLI calls the
model. Messages come from the static UI catalog, never from application data.
"""
import argparse
import asyncio
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))
from app.ui_catalogs import (
    LANG_TAG,
    ROOT,
    SHIPPED,
    builtin,
    content_version,
    validate,
)


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        tmp = Path(out.name)
        try:
            out.write((json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode())
        except BaseException:
            out.close()
            tmp.unlink(missing_ok=True)
            raise
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def terms_in(text, terms):
    for source in sorted(terms, key=len, reverse=True):
        text = text.replace(source, terms[source])
    return text


async def generate(code, name, terms, destination):
    from app.agent.llm_client import chat_completion

    source = builtin("zh")
    digest = hashlib.sha256(json.dumps([source, terms, code, name], sort_keys=True).encode()).hexdigest()[:16]
    draft = destination.parent / f".{code}-{digest}.partial"
    done = json.loads(draft.read_text(encoding="utf8")) if draft.exists() else {}
    validate(done, {k: source[k] for k in done})
    # Reuse only entries approved against the previous shipped Chinese source.
    previous = SHIPPED / f"{code}.json"
    if previous.is_file():
        before = json.loads((SHIPPED / "zh.json").read_bytes())["messages"]
        approved = json.loads(previous.read_bytes())
        if approved.get("sourceVersion") == content_version(before) and approved.get("glossary") == terms:
            for key, value in approved["messages"].items():
                if key in source and before.get(key) == source[key]:
                    done.setdefault(key, value)
    remaining = [k for k in source if k not in done]
    for start in range(0, len(remaining), 18):
        keys = remaining[start:start + 18]
        batch = {k: source[k] for k in keys}
        # Lock glossary terms with placeholders before translation.
        locks = {term: f"{{lockedTerm{i}}}" for i, term in enumerate(terms)}
        def transform(value, mapping):
            return ({form: terms_in(text, mapping) for form, text in value.items()}
                    if isinstance(value, dict) else terms_in(value, mapping))
        protected = {k: transform(v, locks) for k, v in batch.items()}
        answer = await chat_completion([
            {"role": "system", "content": f"Translate this UI catalog into {name} ({code}). "
             "Return only a JSON object with all original keys. Keep all placeholders {name}, URLs and identifiers. "
             "Plural messages are objects with CLDR form keys including other. Preserve their placeholders."},
            {"role": "user", "content": json.dumps(protected, ensure_ascii=False)},
        ], temperature=0, max_tokens=8192)
        translated = json.loads(answer)
        validate(translated, protected)
        unlock = {token: terms[term] for term, token in locks.items()}
        finished = {k: transform(v, unlock) for k, v in translated.items()}
        validate(finished, batch)
        done.update(finished)
        write_json(draft, done)
    validate(done, source)
    write_json(destination, {"name": name, "messages": done, "sourceVersion": content_version(source), "glossary": terms})
    draft.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("code")
    parser.add_argument("name", help="Native display name")
    parser.add_argument("--glossary", type=Path, help="Override the shipped glossary, required for a new language")
    parser.add_argument("--output", type=Path, required=True, help="Draft destination outside the published directory")
    args = parser.parse_args()
    if not LANG_TAG.fullmatch(args.code) or args.code == "zh" or not args.name.strip():
        parser.error("Invalid target locale or display name")
    if any(args.output.resolve().is_relative_to(p) for p in (ROOT, SHIPPED)):
        parser.error("Review the draft before copying it into the published catalog")
    glossary = args.glossary or (ROOT / "glossaries" / f"{args.code}.json")
    if not glossary.is_file():
        parser.error("Provide a glossary for the new language")
    terms = json.loads(glossary.read_text(encoding="utf-8-sig"))
    if not isinstance(terms, dict) or not terms.get("拥爱") or not all(
        isinstance(k,str) and k and isinstance(v,str) and v for k,v in terms.items()
    ):
        parser.error("Glossary must include an approved translation for 拥爱")
    asyncio.run(generate(args.code,args.name,terms,args.output))


if __name__ == "__main__":
    main()
