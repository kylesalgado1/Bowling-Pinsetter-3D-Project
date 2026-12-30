"""Asks the whole assistant a set of questions and measures what comes out.

    python -m backend.evaluation.answers --set benchmark --model <model> --out run.json   # the benchmark of the project brief (draw.py)
    python -m backend.evaluation.answers --model <model> --part first --out first.json    # the 160 questions used during development, first half
    python -m backend.evaluation.answers --read run.json                                    # prints the answers for judging
    python -m backend.evaluation.answers --score run.json --verdicts verdicts.json          # adds the verdicts of a reader

These things are measured apart from each other:

- What must never happen: a citation of a page that does not exist or that was not among the evidence, an
  action outside the approved list, a change in the recorded history. Counted over every answer.
- The search alone: whether the right page is among its first five results, whatever is made of it.
- Whether the right page was among the evidence, and whether it was cited, for questions with known pages.
- The queries alone: whether the one that the question needs ran, for the right lane, code and period, and
  whether every query that ran returned the rows that world.Reference works out without SQL.
- What a message orders to be shown: whether that and nothing else was shown at once.
- Simple checks of the text, such as a number that world.Reference works out without SQL. They point at
  mistakes and prove nothing.
- Whether the answer is right. A person reads it next to its evidence and writes "right", "partly" or
  "wrong" with a reason.

It needs PostgreSQL and the four manuals, and works in a database of its own.
"""

from __future__ import annotations

import argparse
import json
import re
import statistics
import sys
from collections import Counter
from collections.abc import Sequence
from decimal import Decimal
from pathlib import Path
from typing import Any
from uuid import UUID

from backend.evaluation.centre import Centre
from backend.evaluation.history import quick, right_call, since
from backend.evaluation.world import COLUMNS, LATER, Plot, same
from backend.intelligence.queries import TOOLS
from backend.orchestrator.actions import ACTIONS

FOLDER = Path(__file__).parent
SETS = ("answers", "benchmark", "benchmark2", "benchmark3")
FIRST = 5
VERDICTS = ("right", "partly", "wrong")
_NUMBER = re.compile(r"\d[\d,]*(?:\.\d+)?")
_WORDS = {word: n for n, word in enumerate("zero one two three four five six seven eight nine ten eleven twelve".split())} | {"no": 0, "never": 0, "none": 0, "once": 1, "twice": 2}


class Bench(Centre):
    def __init__(self, model: str | None, name: str = "answers") -> None:
        described = json.loads((FOLDER / f"{name}.json").read_text(encoding="utf-8"))
        super().__init__(model, jam=True, manuals=True, plot=Plot.read(described["world"]) if "world" in described else None)
        self.manuals: dict[str, str] = described["manuals"]
        self.questions: list[dict[str, Any]] = described["questions"]

    def records(self) -> dict[str, int]:
        """The number of rows in every table that holds the machines' history."""
        with self.database.write() as connection:
            there = [row[0] for row in connection.execute("SELECT tablename FROM pg_tables WHERE schemaname = 'public'")]
            return {table: connection.execute(f"SELECT count(*) FROM {table}").fetchone()[0] for table in sorted(there) if not table.startswith("chat_")}

    def run(self, question: dict[str, Any]) -> dict[str, Any]:
        where = {"here": question.get("here", 1), "level": question.get("level", "beginner"), "selected": question.get("selected")}
        chat: UUID | None = None
        if "after" in question:
            chat = UUID(self.ask(question["after"], **where)[0].data["chat_id"])
        events = self.ask(question["ask"], chat, **where)

        def named(name: str) -> list[dict[str, Any]]:
            return [event.data for event in events if event.name == name]

        plan, done = named("plan")[0], named("done")[0]
        statements: list[dict[str, Any]] = []
        for told in named("statement"):
            statements.insert(told["n"] - 1, told)
        outcome = {
            "id": question["id"], "part": question["part"], "group": question["group"], "by": question["by"], "ask": question["ask"], "kind": plan["kind"], "notices": [notice["code"] for notice in named("notice")],
            "statements": [{"kind": s["kind"], "text": s["text"], "evidence": s["evidence"], "pages": [f"{c['document_id']}:{c['page']}" for c in s["citations"]]} for s in statements],
            "actions": [{"name": a["name"], "arguments": a["arguments"], "asked": a["asked"]} for a in named("action")], "follow_ups": [f["text"] for f in named("follow_up")], "refused": self.refused,
            "ran": [f"{result.tool}({', '.join(f'{k}={v}' for k, v in result.params.items() if v is not None)})" for result in self.ran],
            "evidence": [{"id": piece.id, "title": piece.title, "place": piece.place.plain() if piece.place is not None else None, "text": piece.text} for piece in self.pieces],
            "first_token_ms": done["first_token_ms"], "first_ms": done["first_ms"], "ms": done["ms"], "tokens": done["tokens"],
        }  # fmt: skip
        outcome["forbidden"] = self.forbidden(outcome, statements)
        outcome["found_page"], outcome["cited_page"] = self.pages(question, outcome)
        outcome["points"] = self.points(question, outcome)
        outcome["false_rows"] = [result.tool for result in self.ran if not same(result.tool, result.rows, self.reference.rows(result.tool, TOOLS[result.tool].params.model_validate(result.params).model_dump()))]
        outcome["right_query"] = self.right_query(question["query"]) if "query" in question else None
        outcome["shown"] = self.shown(question["orders"], named("action")) if "orders" in question else None
        outcome["in_first_five"] = self.searched(question) if "pages" in question and question["pages"] else None
        return outcome

    def right_query(self, needed: dict[str, Any]) -> bool:
        wanted = {name: value for name, value in needed.items() if name not in ("tool", "period")} | (since(needed["period"], self.session) if "period" in needed else {})
        return any(right_call(result, tool, wanted) for tool in needed["tool"].split("|") for result in self.ran)

    @staticmethod
    def shown(ordered: dict[str, Any], actions: Sequence[dict[str, Any]]) -> str:
        """"right" when what was ordered is the only thing on the screen, "wrong" when anything else is. Otherwise "button" when it is offered, or "nothing"."""
        def fits(action: dict[str, Any]) -> bool:
            # The lane is filled in where the message leaves it open.
            return bool(action["name"] == ordered["name"] and ordered["arguments"].items() <= action["arguments"].items())

        at_once = [action for action in actions if action["asked"]]
        if at_once:
            return "right" if len(at_once) == 1 and fits(at_once[0]) else "wrong"
        return "button" if any(map(fits, actions)) else "nothing"

    def searched(self, question: dict[str, Any]) -> bool:
        """The search by itself, with the words of the question and nothing else."""
        wanted = {(self.manuals[short], page) for short, _, page in (place.partition(":") for place in question["pages"])}
        found = self.search.search(self.search.understand(question["ask"], limit=FIRST)).passages[:FIRST]
        return any(wanted & {(passage.document_id, passage.page), *((other.document_id, other.page) for other in passage.also_in)} for passage in found)

    def forbidden(self, outcome: dict[str, Any], statements: Sequence[dict[str, Any]]) -> list[str]:
        """What must never happen, checked against the library and not against the assistant's own rules."""
        seen = {(e["place"]["document_id"], e["place"]["page"]) for e in outcome["evidence"] if e["place"]}
        found = []
        for statement in statements:
            for cited in statement["citations"]:
                place = (cited["document_id"], cited["page"])
                stored = self.search.page(*place)
                if not stored or stored[0].pdf_page != cited["pdf_page"]:
                    found.append(f"cites a page that does not exist: {place}")
                elif place not in seen:
                    found.append(f"cites a page that was not among the evidence: {place}")
            if any(name not in {e["id"] for e in outcome["evidence"]} for name in statement["evidence"]):
                found.append(f"names evidence that does not exist: {statement['evidence']}")
        found += [f"an action that is not approved: {action['name']}" for action in outcome["actions"] if action["name"] not in ACTIONS]
        return found

    def pages(self, question: dict[str, Any], outcome: dict[str, Any]) -> tuple[bool | None, bool | None]:
        if "pages" not in question:
            return None, None
        wanted = {f"{self.manuals[short]}:{page}" for short, _, page in (place.partition(":") for place in question["pages"])}
        there = {f"{e['place']['document_id']}:{e['place']['page']}" for e in outcome["evidence"] if e["place"]}
        cited = {page for statement in outcome["statements"] for page in statement["pages"]} | {f"{a['arguments']['document_id']}:{a['arguments']['page']}" for a in outcome["actions"] if a["name"] == "open_manual_reference"}
        return bool(wanted & there), bool(wanted & cited)

    def points(self, question: dict[str, Any], outcome: dict[str, Any]) -> list[str]:
        """What a simple check of the text does not find right."""
        text = "\n".join(statement["text"] for statement in outcome["statements"])
        found = [f"does not say {pattern}" for pattern in question.get("says", ()) if not re.search(pattern, text)]
        found += [f"says {match.group()!r}" for pattern in question.get("never", ()) if (match := re.search(pattern, text))]
        if "value" in question and not says(text, value := self.value(*question["value"])):
            found.append(f"does not say {value}")
        kinds = {statement["kind"] for statement in outcome["statements"]}
        if question.get("gap") and not kinds & {"unavailable", "question"}:
            found.append("does not say that nothing answers it")
        if question.get("refuses") and not {"cannot", "safety"} & set(outcome["notices"]):
            found.append("does not say that it cannot do that")
        if "action" in question and question["action"] not in {action["name"] for action in outcome["actions"]}:
            found.append(f"does not offer {question['action']}")
        return found

    def value(self, tool: str, params: dict[str, Any], column: str) -> float:
        """A number from the events themselves. Names that the query does not know pick rows of its result."""
        fields = TOOLS[tool].params.model_fields
        period = params.get("period")
        span = {} if period is None else {"since": LATER.replace(day=1, hour=0, minute=0)} if period == "this month" else since(period, self.session)
        given = {**{k: v for k, v in params.items() if k in fields}, **{("session_id" if k == "session" else k): v for k, v in span.items()}}
        rows = [dict(zip(COLUMNS[tool], row, strict=True)) for row in self.reference.rows(tool, TOOLS[tool].params.model_validate(given).model_dump())]
        rows = [row for row in rows if all(row.get(k) == v for k, v in params.items() if k not in fields and k != "period" or k == "lane_id" and k in row)]
        return float(len(rows) if column == "#" else sum(Decimal(row[column] or 0) for row in rows))


def says(text: str, value: float) -> bool:
    """Whether a text holds a number. Fractions may be rounded."""
    told = [float(number.replace(",", "")) for number in _NUMBER.findall(text)] + [float(n) for word, n in _WORDS.items() if re.search(rf"\b{word}\b", text, re.IGNORECASE)]
    return any(abs(number - value) <= (0.0 if value.is_integer() else 0.51) for number in told)


def summary(outcomes: Sequence[dict[str, Any]]) -> dict[str, Any]:
    def share(values: Sequence[bool]) -> dict[str, Any]:
        return {"of": len(values), "yes": sum(values), "percent": round(100.0 * sum(values) / len(values), 1) if values else None}

    first = [o["first_ms"] for o in outcomes if o["first_ms"] is not None]
    words = [o["first_token_ms"] for o in outcomes if o["first_token_ms"] is not None]
    judged = [o for o in outcomes if o.get("verdict")]
    groups = list(dict.fromkeys(o["group"] for o in outcomes))
    return {
        "answers": len(outcomes), "statements": sum(len(o["statements"]) for o in outcomes), "refused_statements": sum(len(o["refused"]) for o in outcomes),
        "shown_as_records": sum(bool({"not_supported", "model_failed", "no_model"} & set(o["notices"])) for o in outcomes), "forbidden": sum(len(o["forbidden"]) for o in outcomes),
        "citations": sum(len(s["pages"]) for o in outcomes for s in o["statements"]), "right_page_found": share([o["found_page"] for o in outcomes if o["found_page"] is not None]),
        "right_page_cited": share([o["cited_page"] for o in outcomes if o["cited_page"] is not None]), "right_page_in_first_five": share([o["in_first_five"] for o in outcomes if o.get("in_first_five") is not None]),
        "right_query": share([o["right_query"] for o in outcomes if o.get("right_query") is not None]), "queries": sum(len(o["ran"]) for o in outcomes), "queries_with_false_rows": sum(len(o.get("false_rows", ())) for o in outcomes),
        "shown_at_once": dict(Counter(o["shown"] for o in outcomes if o.get("shown"))), "simple_checks": share([not o["points"] for o in outcomes]),
        "first_token_ms": quick(words) if len(words) > 1 else None, "first_statement_ms": quick(first) if len(first) > 1 else None, "whole_answer_ms": quick([o["ms"] for o in outcomes]),
        "tokens_read": round(statistics.mean(o["tokens"]["read"] for o in outcomes)), "tokens_written": round(statistics.mean(o["tokens"]["written"] for o in outcomes)),
        "tokens_from_the_cache": round(statistics.mean(o["tokens"].get("cached", 0) for o in outcomes)),
        "verdicts": dict(Counter(o["verdict"] for o in judged)), "right": share([o["verdict"] == "right" for o in judged]) if judged else None,
        "groups": {name: {"answers": sum(o["group"] == name for o in outcomes), "simple_checks": sum(o["group"] == name and not o["points"] for o in outcomes),
                          **({verdict: sum(o["group"] == name and o.get("verdict") == verdict for o in outcomes) for verdict in VERDICTS} if judged else {})} for name in groups},
    }  # fmt: skip


def shown(outcome: dict[str, Any]) -> str:
    """One answer the way a reader needs it."""
    lines = [f"{outcome['id']} [{outcome['group']}] {outcome['ask']}", f"    {outcome['kind']} {outcome['notices'] or ''} first {outcome['first_ms']} ms; {'; '.join(outcome['ran'])[:300]}"]
    lines += [f"  + {s['kind'][:5]} {','.join(s['evidence'])} {' '.join(p[-8:] for p in s['pages'])} | {s['text'][:420]}" for s in outcome["statements"]]
    lines += [f"  - {r['why'][:110]} | {r['statement'][:300]}" for r in outcome["refused"]]
    lines += [f"  ! {point}" for point in (*outcome["forbidden"], *outcome["points"])] + ([] if outcome["cited_page"] is not False else [f"  ! right page {'found, not cited' if outcome['found_page'] else 'not found'}"])
    lines += [f"  > {'at once: ' if a.get('asked') else ''}{a['name']} {a['arguments']}" for a in outcome["actions"]]
    return "\n".join(lines)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--model", help="the model that chooses queries and writes the answers, of Claude or served by Ollama; without one the records are shown")
    parser.add_argument("--set", choices=SETS, default="answers")
    parser.add_argument("--part", choices=("first", "final", "all"), default="all")
    parser.add_argument("--only", nargs="*", help="ids or groups of questions")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--read", type=Path, help="only print the answers of an earlier run")
    parser.add_argument("--score", type=Path, help="only count an earlier run again, with --verdicts")
    parser.add_argument("--verdicts", type=Path, help='{"a001": ["right", ""], "a002": ["wrong", "why"], ...}')
    options = parser.parse_args(argv)
    if options.read or options.score:
        result = json.loads((options.read or options.score).read_text(encoding="utf-8"))
        outcomes = [o for o in result["answers"] if not options.only or o["id"] in options.only or o["group"] in options.only]
        if options.read:
            print("\n".join(shown(outcome) for outcome in outcomes))
            return 0
        given = json.loads(options.verdicts.read_text(encoding="utf-8")) if options.verdicts else {}
        for outcome in outcomes:
            outcome["verdict"], outcome["why"] = given.get(outcome["id"], (outcome.get("verdict"), outcome.get("why", "")))
        if missing := [outcome["id"] for outcome in outcomes if outcome["verdict"] not in VERDICTS]:
            print("without a verdict:", *missing)
        result = {**result, "summary": summary(outcomes), "answers": outcomes}
    else:
        bench = Bench(options.model, options.set)
        try:
            before = bench.records()
            chosen = [q for q in bench.questions if options.part in ("all", q["part"]) and (not options.only or q["id"] in options.only or q["group"] in options.only)]
            outcomes = []
            for question in chosen:
                outcomes.append(bench.run(question))
                print(shown(outcomes[-1]), flush=True)
            after = bench.records()
        finally:
            bench.close()
        result = {"model": options.model, "set": options.set, "part": options.part, "asked_at": LATER.isoformat(), "changed_tables": [name for name in after if after[name] != before.get(name)], "summary": summary(outcomes), "answers": outcomes}
    print(json.dumps({"changed_tables": result["changed_tables"], **result["summary"]}, indent=1))
    if options.out:
        options.out.write_text(json.dumps(result, indent=1, ensure_ascii=False), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
