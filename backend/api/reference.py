"""Writes docs/API.md from the routes of the service themselves.

    python -m backend.api.reference            # writes the file
    python -m backend.api.reference --check    # exit status 1 when the file is not up to date

FastAPI describes every route as OpenAPI. This turns that description into a page that can be read
without starting the service. backend/tests/test_deployment.py fails when the two differ.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import sys
from collections.abc import Iterator, Sequence
from pathlib import Path
from typing import Any

from backend.api.app import create_app
from backend.config import REPO_ROOT, Settings

TARGET = REPO_ROOT / "docs" / "API.md"
OLDER = ("/assistant/query", "/fault_facts/{code}")

HEAD = """# API of the backend

<!-- Written by "python -m backend.api.reference". Do not edit it by hand. -->

Version {version}. The service listens on `http://127.0.0.1:8765`. While it runs, `/docs` lets you try every route and
`/openapi.json` holds the same description for programs. [backend/README.md](../backend/README.md) explains how the parts work,
and [DEPLOYMENT.md](DEPLOYMENT.md) how to start them.

## For every route

| | |
|---|---|
| Who may call | Programs on this computer. Requests from another one need `Authorization: Bearer <BOWLINGSIM_API_TOKEN>`. Adding manuals needs the token from here too, once one is set |
| Size | At most 1,000,000 bytes, otherwise 413 |
| Pace | `BOWLINGSIM_REQUESTS_PER_MINUTE` for each caller (1200), and `BOWLINGSIM_CHATS_PER_MINUTE` for questions (30). Beyond that 429 with `Retry-After` |
| Time | A request ends with 504 after `BOWLINGSIM_REQUEST_TIMEOUT_S` (30 s). A stream that has begun is not cut |
| Request id | Every answer carries `X-Request-ID`, which is also in the log. A caller may send its own |
| Errors | `{{"detail": …}}` with 401, 404, 409, 413, 422, 429, 503 or 504. 503 means that something is away for the moment, such as the database, and carries `Retry-After` |

**No route changes a machine.** The game sends what it has recorded and asks questions. It never receives an order.
"""

EVENTS = """
The answer is a stream of server-sent events. Each has a name and one JSON object:

| Event | When | What it holds |
|---|---|---|
| `plan` | first | `chat_id`, `kind`, `sources`, `lanes`, `codes`, `parts`: how the question was read |
| `notice` | before the first statement | `code` and `text`: something to know first, such as no live readings, no manuals, no language model, or an order that the assistant does not carry out |
| `evidence` | before the first statement | `items`: the numbered pieces that were found, see `EvidenceOut` |
| `action` | orders first, offers last | `ActionOut`. With `asked` the question itself ordered it |
| `statement` | as soon as one is checked | `n` and the fields of `StatementOut` |
| `follow_up` | after the statements | `text`: a question that could come next |
| `done` | last | `chat_id`, `provider`, `model`, `ms`, `first_token_ms`, `first_ms`, `statements`, `refused`, `tokens` |
| `error` | instead of `done` | `text`: the answer broke off |
"""


def named(schema: dict[str, Any]) -> str:
    """The type of a value in a few words, with the name of an object that is described further down."""
    if "$ref" in schema:
        name = schema["$ref"].rsplit("/", 1)[1]
        return f"[{name}](#{name.lower()})"
    if "anyOf" in schema:
        return " or ".join(named(one) for one in schema["anyOf"])
    if "enum" in schema:
        return ", ".join(f"`{value}`" for value in schema["enum"])
    if "const" in schema:
        return f"`{schema['const']}`"
    kind = schema.get("type", "any")
    if kind == "array":
        return f"list of {named(schema.get('items', {}))}"
    if kind == "object" and isinstance(schema.get("additionalProperties"), dict):
        return f"object of {named(schema['additionalProperties'])}"
    words = str(schema.get("format") or kind)
    limits = [f"{sign} {schema[key]:g}" for key, sign in (("minimum", "≥"), ("maximum", "≤")) if key in schema]
    limits += [f"{word} {schema[key]}" for key, word in (("minLength", "at least"), ("maxLength", "at most")) if key in schema]
    limits += [f"{word} {schema[key]} entries" for key, word in (("minItems", "at least"), ("maxItems", "at most")) if key in schema]
    return f"{words} ({', '.join(limits)})" if limits else "nothing" if words == "null" else words


def row(name: str, schema: dict[str, Any], needed: bool, more: str = "") -> str:
    default = "" if needed or schema.get("default") is None else f"`{json.dumps(schema['default'])}`"
    about = " ".join(filter(None, (more, schema.get("description", "")))).replace("|", "\\|").replace("\n", " ")
    return f"| `{name}` | {named(schema).replace('|', chr(92) + '|')} | {'yes' if needed else default or 'no'} | {about} |"


def objects(schema: Any) -> Iterator[str]:
    """The names of the objects that a part of the description points to."""
    if isinstance(schema, dict):
        if "$ref" in schema:
            yield schema["$ref"].rsplit("/", 1)[1]
        for value in schema.values():
            yield from objects(value)
    elif isinstance(schema, list):
        for value in schema:
            yield from objects(value)


def route(method: str, path: str, operation: dict[str, Any]) -> tuple[list[str], list[str]]:
    """One route as Markdown, and the objects that it uses."""
    lines = [f"\n### {method.upper()} {path}", "", operation.get("summary", "").rstrip(".") + "."]
    if text := operation.get("description", ""):
        lines += ["", text.strip()]
    if given := operation.get("parameters"):
        lines += ["", "| Parameter | Type | Needed | |", "|---|---|---|---|"]
        lines += [row(p["name"], {**p["schema"], "description": p.get("description", p["schema"].get("description", ""))}, p.get("required", False), "In the path." if p["in"] == "path" else "") for p in given]
    used: list[str] = []
    if body := operation.get("requestBody"):
        schema = body["content"]["application/json"]["schema"]
        lines += ["", f"Takes {named(schema)}."]
        used += objects(schema)
    for code, answer in operation["responses"].items():
        for kind, content in (answer.get("content") or {}).items():
            if code != "422" and content.get("schema"):
                lines += ["", f"Answers {code} with {named(content['schema'])}." if kind == "application/json" else f"Answers {code} as `{kind}`."]
                used += objects(content["schema"])
        if code == "204":
            lines += ["", "Answers 204 without a body."]
    if path.endswith("/chat/stream"):
        lines.append(EVENTS.rstrip())
        used += ["EvidenceOut", "ActionOut", "StatementOut"]
    return lines, used


def reference() -> str:
    """The whole page. No database, no key and no file of this computer has a part in it."""
    settings = dataclasses.replace(Settings.from_env({}, None), database_url=None, reader_password=None, gemini_api_key=None, anthropic_api_key=None, api_token=None)
    spec = create_app(settings=settings).openapi()
    schemas = spec["components"]["schemas"]
    lines = [HEAD.format(version=spec["info"]["version"]), "## Routes"]
    wanted: list[str] = []
    for older in (False, True):
        if older:
            lines += ["\n## Routes of the first assistant", "", "The game falls back to these. `docs/adr/0002-ai-boundary.md` and `data/schemas/ai_response.schema.json` describe them."]
        for path, methods in spec["paths"].items():
            if (path in OLDER) == older:
                for method, operation in methods.items():
                    text, used = route(method, path, operation)
                    lines += text
                    wanted += used
    lines += ["\n## Objects"]
    seen: set[str] = set()
    while wanted:
        name = wanted.pop(0)
        # The snapshot of the game has its own document, and a schema that the game and the service share.
        if name in seen or name == "AssistantContext":
            continue
        seen.add(name)
        schema = schemas[name]
        lines += [f"\n### {name}"] + (["", schema["description"].strip()] if schema.get("description") else [])
        if fields := schema.get("properties"):
            lines += ["", "| Field | Type | Always there | |", "|---|---|---|---|"]
            lines += [row(field, about, field in schema.get("required", ())) for field, about in fields.items()]
            wanted += objects(fields)
        elif "enum" in schema:
            lines += ["", named(schema)]
    lines += ["\n### AssistantContext", "", "The game's own snapshot of the machine, filtered for the level. `docs/adr/0004-context-snapshot-and-value-domains.md` describes it."]
    return "\n".join(lines).rstrip() + "\n"


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--out", type=Path, default=TARGET)
    options = parser.parse_args(argv)
    text = reference()
    if options.check:
        same = options.out.exists() and options.out.read_text(encoding="utf-8") == text
        print("up to date" if same else f"{options.out} is not up to date: python -m backend.api.reference")
        return 0 if same else 1
    options.out.write_text(text, encoding="utf-8")
    print(f"wrote {options.out}, {text.count(chr(10))} lines")
    return 0


if __name__ == "__main__":
    sys.exit(main())
