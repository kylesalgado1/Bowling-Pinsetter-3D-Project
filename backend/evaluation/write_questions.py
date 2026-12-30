"""Lets a language model on this computer write questions for the search, as a check by another author.

    python -m backend.evaluation.write_questions --model <model> --count 60

The author of the search also wrote retrieval_tuning.json and retrieval_heldout.json, and so knew the
words that it understands. Here a model that knows nothing about the search reads passages that a random
number generator chose, and asks what a mechanic would ask. The page of the passage counts as the only
right one, although others may answer as well, so the result is a lower bound.

The model runs in Ollama (http://127.0.0.1:11434). Nothing leaves the computer.
"""

from __future__ import annotations

import argparse
import json
import random
import re
import sys
import urllib.request
from collections.abc import Sequence
from pathlib import Path
from typing import Any

from backend.config import Settings
from backend.db.database import Database

OLLAMA = "http://127.0.0.1:11434/api/chat"
SHORT = {"bb_osm_47_902735_000": "osm", "bb_om_47_902005_gbr": "om", "GS-TS-47-902739-000": "ts", "bb_parts_47_902712_000": "parts"}
TASK = """You are a mechanic in a bowling centre who repairs pinsetters. You have never seen the service manual.
Below is a passage that answers something you want to know. Write the one question you would ask a colleague so that this passage is the answer.
- Use your own everyday words. Do not copy phrases from the passage.
- Ask about something specific that only this passage answers, not about the whole machine.
- Do not mention a manual, a page, a passage, a figure or a table.
- One sentence, at most 25 words.
{extra}
Heading: {heading}
Passage:
{body}"""
EXTRA = {"parts": "- The passage is a list of spare parts. Pick one part and ask for its part number. Say which part and where it sits.\n"}


def ask(model: str, prompt: str, seed: int, called: str = "question", most: int | None = None) -> str:
    """One string from the model, of at most ``most`` characters. ``called`` tells the model what it is writing."""
    body = {"model": model, "stream": False, "think": False, "keep_alive": "2m", "messages": [{"role": "user", "content": prompt}],
            "format": {"type": "object", "properties": {called: {"type": "string", **({"maxLength": most} if most else {})}}, "required": [called]}, "options": {"seed": seed, "temperature": 0.7, "num_ctx": 4096}}
    request = urllib.request.Request(OLLAMA, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as answer:
        content: str = json.loads(answer.read())["message"]["content"]
    return " ".join(str(json.loads(re.sub(r"(?s)^.*</think>", "", content))[called]).split())


def choose(rows: Sequence[Sequence[Any]], count: int, seed: int) -> list[Sequence[Any]]:
    """The same share of every kind of passage as in the library, but at most a quarter from the parts catalog."""
    dice = random.Random(seed)
    parts = [row for row in rows if row[3] == "parts"]
    others = [row for row in rows if row[3] != "parts"]
    few = min(count // 4, len(parts))
    return sorted([*dice.sample(parts, few), *dice.sample(others, min(count - few, len(others)))], key=lambda row: str(row[0]))


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--model", required=True)
    parser.add_argument("--count", type=int, default=60)
    parser.add_argument("--seed", type=int, default=2027)
    parser.add_argument("--out", type=Path, default=Path(__file__).with_name("retrieval_model.json"))
    options = parser.parse_args(argv)
    database = Database(Settings.from_env())
    with database.read() as connection:
        rows = connection.execute(
            "SELECT chunk_id, document_id, page, kind, concat_ws(' › ', nullif(section, ''), heading), body FROM assistant.chunks "
            "WHERE 'GS-X' = ANY(applies_to) AND NOT 'not_for:GS-X' = ANY(tags) AND kind <> 'figure' AND length(body) BETWEEN 200 AND 1600 ORDER BY chunk_id").fetchall()
    database.close()
    questions: list[dict[str, Any]] = []
    for n, (chunk_id, document_id, page, kind, heading, body) in enumerate(choose(rows, options.count, options.seed), start=1):
        question = ask(options.model, TASK.format(extra=EXTRA.get(kind, ""), heading=heading, body=body), options.seed + n)
        questions.append({"id": f"m{n:02d}", "ask": question, "topic": kind, "words": "model", "gold": [[f"{SHORT[document_id]}:{page}"]], "written_from": chunk_id})
        print(f"{n:3d} {chunk_id:34s} {question}", flush=True)
    head = {"about": f"Written by {options.model} in Ollama from {len(questions)} passages that a random number generator chose (seed {options.seed}). See write_questions.py.",
            "manuals": {short: name for name, short in SHORT.items()}}
    lines = json.dumps(head, indent=2, ensure_ascii=False)[:-2] + ',\n  "questions": [\n' + ",\n".join("    " + json.dumps(q, ensure_ascii=False) for q in questions) + "\n  ]\n}\n"
    options.out.write_text(lines, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
