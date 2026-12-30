"""Measures whether questions about the past lead to the right query, and whether the query is right.

    python -m backend.evaluation.history                       # all three parts
    python -m backend.evaluation.history --out result.json     # with every question and call
    python -m backend.evaluation.history --model <model>     # with a model that chooses queries and answers
    python -m backend.evaluation.history --prove               # spoils every query on purpose: is it noticed?
    python -m backend.evaluation.history --write <model>     # lets a model on this computer write questions

1. Every fixed query runs with random parameters over a made-up month, and its rows are compared with
   those that world.Reference works out from the events without SQL.
2. Questions go through the whole assistant: those of history_questions.json by the author of the
   service, those of the other files by a language model that knows nothing about how questions are read.
   A question counts as right when a query that answers it ran, for the right lane, part, code and period,
   and every query that ran brought the right rows. That is recall. Queries that were not needed do not
   count against it, so their number per question is printed beside it.

It needs PostgreSQL and works in a database of its own, which is dropped at the end.
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import random
import statistics
import sys
from collections import Counter
from collections.abc import Sequence
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any
from unittest import mock

from backend.evaluation.centre import SEED, Centre
from backend.evaluation.world import CONTACTS, NOW, same
from backend.evaluation.write_questions import ask
from backend.intelligence.queries import TOOLS, Result
from backend.telemetry.catalog import DRIVES
from backend.tests.support import registry

FOLDER = Path(__file__).parent
FILES = ("history_questions", "history_model", "history_model2", "history_model3", "history_heldout")
# These answer for every lane at once, so a call without a lane also answers a question about one.
BY_LANE = {"fault_counts", "recurring_faults", "cycle_times", "reliability", "component_usage", "last_known_state"}


def since(words: str, session: str) -> dict[str, Any]:
    """What a period in a question file means. Written apart from question.py on purpose."""
    midnight = NOW.replace(hour=0, minute=0)
    if words == "today":
        return {"since": midnight}
    if words == "yesterday":
        return {"since": midnight - timedelta(days=1), "until": midnight}
    if words == "this week":
        return {"since": midnight - timedelta(days=2)}  # 23 December 2026 is a Wednesday.
    if words == "session":
        return {"session": session}
    if words == "any":
        return {"any_period": True}
    if ".." in words:
        first, last = (datetime.fromisoformat(end).astimezone() if end else None for end in words.split(".."))
        return {name: end for name, end in (("since", first), ("until", last)) if end is not None}
    number, unit = words.split()
    return {"since": NOW - timedelta(**{unit: float(number)})}


def dice_params(tool: str, dice: random.Random, sessions: Sequence[str]) -> dict[str, Any]:
    """Random parameters that a query accepts."""
    fields = TOOLS[tool].params.model_fields
    p: dict[str, Any] = {}
    if "lane_id" in fields and (fields["lane_id"].is_required() or dice.random() < 0.5):
        p["lane_id"] = dice.randrange(1, 5)
    if "session_id" in fields and dice.random() < 0.25:
        p["session_id"] = dice.choice(sessions)
    if "since" in fields and dice.random() < 0.5:
        p["since"] = NOW - timedelta(hours=dice.uniform(0.3, 700))
        if dice.random() < 0.4:
            p["until"] = p["since"] + timedelta(hours=dice.uniform(1, 400))
    if "code" in fields and dice.random() < 0.4:
        p["code"] = dice.choice(("J1", "75", "EJ", "EL", "01", "74"))
    if "open_only" in fields and dice.random() < 0.3:
        p["open_only"] = True
    if "kind" in fields and dice.random() < 0.3:
        p["kind"] = dice.choice(("step", "restart_test"))
    if "sensor_id" in fields and dice.random() < 0.4:
        p["sensor_id"] = dice.choice(CONTACTS)
    if "component_id" in fields:
        if tool == "component_usage":
            p |= {"component_id": dice.choice(list(DRIVES.values()))} if dice.random() < 0.6 else {}
        elif dice.random() < 0.3:
            p["component_id"] = dice.choice(sorted({step.target_component_id for procedure in registry().procedures.values() for step in procedure.steps}))
    if "seconds" in fields and dice.random() < 0.5:
        p["seconds"] = round(dice.uniform(0.5, 120), 1)
    if "limit" in fields and dice.random() < 0.7:
        p["limit"] = dice.randrange(1, 201)
    return p


# One wrong condition for each query, as somebody might write it by mistake.
SPOILED = {
    "faults": ("ORDER BY f.recorded_at DESC, f.event_id DESC", "ORDER BY f.recorded_at, f.event_id"), "fault_counts": ("f.resolved_at IS NULL", "f.resolved_at IS NOT NULL"),
    "recurring_faults": ("sum(p.n - 1)", "sum(p.n)"), "before_stop": ("AND s.to_state <> 'clearing'", ""), "contact_activity": ("count(*) - 1 AS changes", "count(*) AS changes"),
    "contact_history": ("c.sensor_id = %(sensor_id)s::text", "c.sensor_id <> %(sensor_id)s::text"), "maintenance": ("m.kind = %(kind)s::text", "true"),
    "cycle_times": ("avg(c.duration_ms) FILTER (WHERE c.completed)", "avg(c.duration_ms)"), "reliability": ("c.stopped AND NOT coalesce(c.was_stopped, false)", "c.stopped"),
    "component_usage": ("PARTITION BY d.session_id, d.lane_id, d.component_id", "PARTITION BY d.session_id, d.lane_id"), "events": ("recorded_at < %(until)s::timestamptz", "recorded_at <> %(until)s::timestamptz"),
    "last_known_state": ("s.recorded_at DESC", "s.recorded_at"), "history_span": ("min(started_at)", "max(started_at)"),
}


def right_call(result: Result, tool: str, params: dict[str, Any]) -> bool:
    """Whether a query that ran is the one a question needs.

    Lane 0 stands for a question that leaves the lane open, and "loose" for one that names a part or a
    code only in passing, so that both the narrow and the wide query answer it.
    """
    if result.tool != tool:
        return False
    ran = result.params
    if params.get("lane_id") not in (0, ran.get("lane_id")) and not (tool in BY_LANE and "lane_id" not in ran):
        return False
    if params.get("session") and str(ran.get("session_id")) != params["session"]:
        return False
    for name in () if params.get("any_period") else ("since", "until"):
        one, other = params.get(name), ran.get(name)
        if (one is None) != (other is None) or one is not None and other is not None and abs((one - other).total_seconds()) > 90:
            return False
    if params.get("loose"):
        return True
    if any(params.get(name) != ran.get(name) for name in ("sensor_id", "component_id")):
        return False
    # A list for every code also answers for one of them, if it is long enough to hold it.
    if ran.get("code") is not None and params.get("code") != ran["code"] or params.get("code") is not None and ran.get("code") is None and tool != "fault_counts":
        return False
    return "limit" not in params or int(ran.get("limit", 0)) >= int(params["limit"])


def quick(times: Sequence[float]) -> dict[str, int]:
    return {"median": round(statistics.median(times)), "p95": round(statistics.quantiles(times, n=20)[-1])}


class Bench(Centre):
    def spoiled(self, each: int = 40) -> dict[str, int]:
        """How many of ``each`` runs show that a query is wrong, for one spoiled version of every query."""
        noticed = {}
        for tool, (right, wrong) in SPOILED.items():
            if right not in TOOLS[tool].sql:
                raise ValueError(f"{tool}: {right!r} is not in the query any more")
            with mock.patch.dict(TOOLS, {tool: dataclasses.replace(TOOLS[tool], sql=TOOLS[tool].sql.replace(right, wrong))}):
                noticed[tool] = len(self.queries(each, [tool])["wrong"])
        return noticed

    def queries(self, each: int = 40, tools: Sequence[str] = tuple(TOOLS)) -> dict[str, Any]:
        """Part 1."""
        dice = random.Random(SEED)
        sessions = list(self.reference.sessions)
        wrong: list[dict[str, Any]] = []
        times: dict[str, list[float]] = {}
        empty = Counter[str]()
        for tool in tools:
            for _ in range(each):
                params = dice_params(tool, dice, sessions)
                result = self.intelligence.run(tool, **params)
                times.setdefault(tool, []).append(result.elapsed_ms)
                expected = self.reference.rows(tool, TOOLS[tool].params.model_validate(params).model_dump())
                empty[tool] += not expected
                if not same(tool, result.rows, expected):
                    wrong.append({"tool": tool, "params": {k: str(v) for k, v in params.items()}, "got": str(result.rows[:3]), "expected": str(expected[:3])})
        every = [ms for row in times.values() for ms in row]
        return {"runs": len(every), "right": len(every) - len(wrong), "without_rows": dict(empty), "wrong": wrong, "ms": {"median": round(statistics.median(every), 2), "p95": round(statistics.quantiles(every, n=20)[-1], 2), "max": round(max(every), 2)},
                "slowest_tool_p95": max(((round(statistics.quantiles(row, n=20)[-1], 2), tool) for tool, row in times.items()))}

    def questions(self, path: Path) -> dict[str, Any]:
        """Parts 2 and 3."""
        outcomes = []
        for question in json.loads(path.read_text(encoding="utf-8"))["questions"]:
            events = self.ask(question["ask"], here=question.get("here", 1), selected=question.get("selected"))
            plan, done = events[0].data, events[-1].data
            # All of "expect" must have run, or one of several that answer equally well.
            needs = [question["expect"]] if isinstance(question["expect"], dict) else question["expect"]
            missing, false_rows = [], []
            for need in needs:
                ways = [need | {"tool": tool} for tool in need["tool"].split("|")]
                if not any(right_call(result, way["tool"], {k: v for k, v in way.items() if k not in ("tool", "period")} | (since(way["period"], self.session) if "period" in way else {}))
                           for way in ways for result in self.ran):
                    missing.append(need)
            for result in self.ran:
                full = TOOLS[result.tool].params.model_validate(result.params).model_dump()
                if not same(result.tool, result.rows, self.reference.rows(result.tool, full)):
                    false_rows.append(result.tool)
            outcomes.append({"id": question["id"], "ask": question["ask"], "kind": plan["kind"], "first_token_ms": done["first_token_ms"], "first_ms": done["first_ms"], "ms": done["ms"], "tokens": done["tokens"],
                             "notices": [event.data["code"] for event in events if event.name == "notice"], "refused": self.refused,
                             "answer": [event.data["text"] for event in events if event.name == "statement"] if self.assistant.model is not None else [], "right": not missing and not false_rows, "missing": missing, "false_rows": false_rows,
                             "ran": list(dict.fromkeys(f"{result.tool}({', '.join(f'{k}={v:%m-%d %H:%M}' if isinstance(v, datetime) else f'{k}={v}' for k, v in result.params.items())})" for result in self.ran))})
        first = [outcome["first_ms"] for outcome in outcomes if outcome["first_ms"] is not None]
        words = [outcome["first_token_ms"] for outcome in outcomes if outcome["first_token_ms"] is not None]
        return {"file": path.name, "questions": len(outcomes), "right": sum(outcome["right"] for outcome in outcomes), "queries_per_question": round(statistics.mean(len(outcome["ran"]) for outcome in outcomes), 2),
                "first_statement_ms": quick(first), "first_token_ms": quick(words) if words else None,
                "shown_as_records": sum(any(code in ("not_supported", "model_failed") for code in outcome["notices"]) for outcome in outcomes), "statements_refused": sum(len(outcome["refused"]) for outcome in outcomes),
                "statements": sum(len(outcome["answer"]) for outcome in outcomes), "wrong": [outcome for outcome in outcomes if not outcome["right"]], "all": outcomes}


# ---------------------------------------------------------------------- another author

TASK = """You are a mechanic in a bowling centre with four pinsetters, on lanes 1 to 4. An assistant keeps the records of these machines.
Below is what you want to know. Write the one question you would ask the assistant to find it out.
- Use your own everyday words. Do not copy phrases from below.
- Name the lane, part, error code and period that stand below. Do not add any others.
- One sentence, at most 20 words.
{manner}

What you want to know: {what}"""
MANNERS = ("- Be brief.", "- Be polite.", "- Sound a little annoyed.", "- Ask it as you would ask a workmate.", "- You are in a hurry.")
PERIODS = {"today": "today", "yesterday": "yesterday", "7 days": "in the last seven days", "24 hours": "in the last 24 hours", "2 hours": "in the last two hours", "session": "since the current session started", "30 days": "in the last 30 days"}


def wishes(dice: random.Random, count: int) -> list[dict[str, Any]]:
    """What a technician may want to know, with the query that answers it."""
    made: list[dict[str, Any]] = []
    names = {"table.switch_ts1": "switch TS1", "sweep.switch_g": "switch G", "table.switch_a": "switch A", "sweep.switch_sm": "switch SM", "elevator.switch_ec": "the elevator control switch EC"}
    drives = {"sweep.assembly": "the sweep", "elevator.assembly": "the pin elevator", "distributor.motor": "the distributor motor", "ball_accelerator.motor": "the ball accelerator motor"}
    parts = {"sweep.motor": "the sweep motor", "table.switch_ts1": "switch TS1", "sweep.switch_g": "switch G"}
    kinds = ("list", "list_code", "count", "count_code", "recurring", "before", "contacts", "contact", "service", "service_part", "slow", "reliable", "usage", "log", "worst")
    for n in range(count):
        kind, lane, other = kinds[n % len(kinds)], dice.randrange(1, 5), dice.randrange(1, 5)
        other = other if other != lane else lane % 4 + 1
        period = dice.choice([None, None, *PERIODS])
        when = f" {PERIODS[period]}" if period else ""
        spell = {"period": period} if period else {}
        code = dice.choice(("J1", "75", "EJ", "EL"))
        sensor, drive, part = dice.choice(list(names)), dice.choice(list(drives)), dice.choice(list(parts))
        five = dice.choice((3, 5, 10))
        what, expect = {
            "list": (f"the {five} newest stops with an error code on lane {lane}", {"tool": "faults", "lane_id": lane, "limit": five}),
            "list_code": (f"on which dates lane {lane} stopped with error code {code}", {"tool": "faults", "lane_id": lane, "code": code}),
            "count": (f"how many stops with an error code lane {lane} had{when}", {"tool": "fault_counts", "lane_id": lane, **spell}),
            "count_code": (f"how many times error code {code} came up, on any lane{when}", {"tool": "fault_counts", "code": code, **spell}),
            "recurring": (f"which lanes stop again and again with the same error code{when}", {"tool": "recurring_faults", **spell}),
            "before": (f"what the switches and motors of lane {lane} did in the seconds before its last stop", {"tool": "before_stop", "lane_id": lane}),
            "contacts": (f"which switch of lane {lane} did not change when it should have, before the last stop", {"tool": "contact_activity", "lane_id": lane}),
            "contact": (f"when {names[sensor]} on lane {lane} last changed", {"tool": "contact_history", "lane_id": lane, "sensor_id": sensor}),
            "service": (f"which repair work was done on lane {lane}{when}", {"tool": "maintenance", "lane_id": lane, **spell}),
            "service_part": (f"when {parts[part]} on lane {lane} was last worked on", {"tool": "maintenance", "lane_id": lane, "component_id": part}),
            "slow": (f"which lane needs the most time for one machine cycle, on average{when}", {"tool": "cycle_times", **spell}),
            "reliable": (f"whether lane {lane} or lane {other} is the more reliable one{when}", {"tool": "reliability|fault_counts", **spell}),
            "usage": (f"how long {drives[drive]} of lane {lane} has been running in total{when}", {"tool": "component_usage", "lane_id": lane, "component_id": drive, **spell}),
            "log": (f"everything that was logged for lane {lane}{when or ' today'}", {"tool": "events", "lane_id": lane, **(spell or {"period": "today"})}),
            "worst": (f"which lane broke down the most{when}", {"tool": "recurring_faults|fault_counts|reliability", **spell}),
        }[kind]
        made.append({"here": dice.randrange(1, 5), "what": what, "expect": expect})
    return made


def write(model: str, count: int, path: Path) -> None:
    dice = random.Random(SEED)
    questions = []
    for n, wish in enumerate(wishes(dice, count), start=1):
        text = ask(model, TASK.format(what=wish["what"], manner=dice.choice(MANNERS)), SEED + n)
        questions.append({"id": f"m{n:02d}", "ask": text, "here": wish["here"], "wanted": wish["what"], "expect": wish["expect"]})
        print(f"{n:3d} {wish['what'][:70]:70s} | {text}", flush=True)
    about = f"Written by {model} in Ollama from wishes that a random number generator put together (seed {SEED}). See history.py."
    path.write_text(json.dumps({"about": about}, indent=2)[:-2] + ',\n  "questions": [\n' + ",\n".join("    " + json.dumps(q, ensure_ascii=False) for q in questions) + "\n  ]\n}\n", encoding="utf-8")


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--write", metavar="MODEL", help="write history_model.json with this Ollama model")
    parser.add_argument("--count", type=int, default=60)
    parser.add_argument("--each", type=int, default=40, help="random runs of every query")
    parser.add_argument("--prove", action="store_true", help="only this: spoil every query and see whether the comparison notices")
    parser.add_argument("--model", help="an Ollama model that chooses queries and writes the answers")
    parser.add_argument("--only", nargs="*", default=list(FILES), choices=FILES)
    parser.add_argument("--out", type=Path)
    options = parser.parse_args(argv)
    if options.write:
        write(options.write, options.count, FOLDER / "history_model.json")
        return 0
    bench = Bench(options.model)
    try:
        if options.prove:
            noticed = bench.spoiled(options.each)
            print("\n".join(f"{tool:18s} wrong in {n} of {options.each} runs" for tool, n in noticed.items()))
            print(f"{sum(n > 0 for n in noticed.values())} of {len(noticed)} spoiled queries were noticed")
            return 0 if all(noticed.values()) else 1
        result: dict[str, Any] = {"entries": bench.entries, "queries": bench.queries(options.each)}
        for name in options.only:
            if (FOLDER / f"{name}.json").is_file():
                result[name] = bench.questions(FOLDER / f"{name}.json")
    finally:
        bench.close()
    queries = result["queries"]
    print(f"{result['entries']} telemetry entries in {len(bench.made)} sessions")
    print(f"queries:   {queries['right']} of {queries['runs']} right, median {queries['ms']['median']} ms, p95 {queries['ms']['p95']} ms, slowest tool {queries['slowest_tool_p95']}")
    for wrong in queries["wrong"][:10]:
        print("   ", json.dumps(wrong)[:700])
    for name in FILES:
        if name in result:
            part = result[name]
            print(f"{name}: {part['right']} of {part['questions']} right ({100 * part['right'] / part['questions']:.1f}%), {part['queries_per_question']} queries per question, first statement after {part['first_statement_ms']} ms")
            if bench.assistant.model is not None:
                print(f"    {part['statements']} statements shown, {part['statements_refused']} refused, {part['shown_as_records']} questions fell back to the records, first word after {part['first_token_ms']} ms")
            for wrong in result[name]["wrong"]:
                print(f"    {wrong['id']} {wrong['ask']}\n        kind {wrong['kind']}, needed {wrong['missing']}, false rows {wrong['false_rows']}, ran {wrong['ran']}")
    if options.out:
        options.out.write_text(json.dumps(result, indent=1, default=str), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
