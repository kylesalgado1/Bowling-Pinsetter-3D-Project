"""Draws the questions of a benchmark: what they are about comes from dice, how they are worded from a language model.

    python -m backend.evaluation.draw --seed 7 --model claude-opus-5-6 --out drawn.json                 # more than are needed
    python -m backend.evaluation.draw --take drawn.json --review review.json --out benchmark7.json      # the first valid ones of each kind

Somebody else can word them as well, who gets the tasks in a file and hands back a list {"number": "message"}:

    python -m backend.evaluation.draw --seed 7 --tasks tasks.json
    python -m backend.evaluation.draw --words words.json --tasks tasks.json --by "who worded them" --out drawn.json

The author of the assistant knows what it understands, so neither the subjects nor the words are the
author's. For each of the ten kinds of the project brief a seeded random number generator draws the
target first: a page that no earlier set of questions has used, an error code, a query with its lane and
period, a part, an order. Nothing that an earlier benchmark wanted to know comes again. The key of the
question follows from the target and is fixed before anybody has answered. Then a model words it the way
one of eight people would. It sees neither the key nor the assistant.

A wording can lose its target ("which lane is the busiest?" for the lane with the most stops). Rules
that need no answer sort out most of those: the lane and the code have to be named, what the person
forgets must not be. The rest is read by a person, next to the target and without any answer. Every
wording that was turned down stays in the file with its reason. The first valid ones count, in the
order of the dice.

The month behind the questions is a new one as well (world.Plot): other error codes, and another lane
that stands at the end.
"""

from __future__ import annotations

import argparse
import json
import random
import re
import sys
from collections import Counter, defaultdict
from collections.abc import Callable, Iterable, Iterator, Sequence
from dataclasses import asdict, dataclass, field, fields
from datetime import datetime
from itertools import islice
from pathlib import Path
from typing import Any

from backend.documents.wording import stems
from backend.evaluation.centre import STAGES, Centre
from backend.evaluation.history import since
from backend.evaluation.world import COLUMNS, CONTACTS, Plot
from backend.evaluation.write_questions import SHORT, ask
from backend.intelligence.queries import TOOLS
from backend.telemetry.catalog import DRIVES
from backend.tests.support import registry

FOLDER = Path(__file__).parent
# The sets that were drawn here, with their seeds. Whoever draws one again must not know the later ones.
SETS = {1224: "benchmark.json", 1227: "benchmark2.json", 1229: "benchmark3.json"}
DRAWN, TAKEN = 26, 12
# Characters of a message, and how often another person tries when a wording has lost its target.
LONGEST, TRIES = 240, 3
ORDERS_DRAWN, ORDERS_TAKEN = 7, 5

PEOPLE = (
    "a mechanic in the first week of the job, who writes whole sentences",
    "an experienced mechanic who types short notes without capital letters",
    "the manager of the bowling centre, who knows little about machines",
    "a mechanic who is still learning English and uses simple words",
    "a mechanic at the machine who is annoyed and types with one thumb",
    "a polite trainee",
    "a technician who writes precisely",
    "a mechanic who types fast and misspells a word",
)
TASK = """A bowling centre has four lanes, each with an automatic pinsetter. A program on a tablet knows the service manuals, the present readings of the four machines and their history. People type messages to it.
Write the message of this person: {person}.
{what}
{rule}
- Use the words that this person would use. Do not copy the sentence above.
- Add nothing that does not follow from it: no other lane, part, error code or time, and nothing that sounds like an answer.
- At most {words} words, no greeting. Only the message itself, without any remark about it."""
ASKS = "The person wants to know {what}, does not know it and asks the program."
FROM_PASSAGE = """People in a bowling centre who repair automatic pinsetters type questions to a program on a tablet.
Write the question of this person: {person}.
The passage below holds the answer. The person has never read it, so the question must not mention a manual, a page, a figure, a table or a passage, and must not copy its phrases.
- It asks for one specific thing that the passage tells, and says clearly which part or which job it is about.
- It uses the words that this person would use.
- At most 25 words, no greeting. Only the question itself, without any remark about it.
{rule}
Heading: {heading}
Passage:
{body}"""

PERIODS = {"today": "today", "yesterday": "yesterday", "this week": "this week", "7 days": "in the last seven days", "24 hours": "in the last 24 hours", "session": "since the machines were switched on this afternoon", "30 days": "in the last 30 days"}
SENSORS = {"table.switch_ts1": "switch TS1", "sweep.switch_g": "switch G", "table.switch_a": "switch A", "sweep.switch_sm": "switch SM", "table.switch_st": "switch ST", "elevator.switch_ec": "the elevator switch EC"}
RUNS = {"sweep.assembly": "the sweep", "elevator.assembly": "the pin elevator", "distributor.motor": "the distributor motor", "ball_accelerator.motor": "the ball accelerator motor", "table.assembly": "the setting table"}


@dataclass
class Wish:
    group: str
    # What the dice drew, and what the person is told to write because of it.
    what: str
    key: dict[str, Any]
    task: str = ASKS
    # Patterns that the wording has to hold, and patterns that it must not.
    must: list[str] = field(default_factory=list)
    never: list[str] = field(default_factory=list)
    rule: str = ""
    words: int = 22
    heading: str = ""
    body: str = ""


def lane_named(lane: int) -> str:
    return rf"(?i)\b(?:lanes?|#)\s*(?:no\.?\s*|number\s*)?0?{lane}\b|\blane {('one', 'two', 'three', 'four')[lane - 1]}\b|\blanes?\s+\d\s*(?:,|and|or|vs\.?|&|/|with|to)\s*(?:lane\s*)?{lane}\b"


NO_LANE = r"(?i)\blanes?\s*(?:no\.?\s*|number\s*)?(?:\d|one|two|three|four)\b"


def code_named(code: str) -> str:
    return rf"(?i)\b0?{re.escape(code.lstrip('0') or code)}\b"


def earlier_questions(seed: int) -> list[dict[str, Any]]:
    """Every question of every set that was there before the one with this seed."""
    drawn = list(SETS.values())
    later = drawn[list(SETS).index(seed):] if seed in SETS else []
    return [question for path in sorted(FOLDER.glob("*.json")) if path.name not in later for question in json.loads(path.read_text(encoding="utf-8"))["questions"]]


def subject(what: str) -> str:
    """What a wish is about, whatever the lane."""
    return re.sub(r"\blane \d", "a lane", what)


class Dice:
    """Every kind of question draws from the same month and the same library."""

    def __init__(self, centre: Centre, seed: int) -> None:
        self.centre, self.registry, self.dice = centre, registry(), random.Random(seed)
        self.lanes = {lane["lane"]: lane for lane in centre.lanes}
        assert centre.stands is not None
        self.stands, self.shown = centre.stands
        self.earlier = earlier_questions(seed)
        self.used = {page for question in self.earlier for page in (*question.get("pages", ()), *(page for group in question.get("gold", ()) for page in group))}
        with centre.database.read() as connection:
            self.passages = connection.execute(
                "SELECT chunk_id, document_id, page, kind, concat_ws(' › ', nullif(section, ''), heading), body, tags, component_ids, error_codes, 'GS-X' = ANY(applies_to) AND NOT 'not_for:GS-X' = ANY(tags) "
                "FROM assistant.chunks ORDER BY chunk_id").fetchall()
        self.words = {row[0]: frozenset(stems(f"{row[4]} {row[5]}")) for row in self.passages}
        # Parts that a manual describes. The ten pin holders and their switches count as one.
        self.described = [c for c in self.registry.components if any(f"about:{c}" in row[6] for row in self.passages) and not re.search(r"\.\d\d$", c)]

    def deck(self, cards: Iterable[str]) -> Iterator[str]:
        """Each card once before any comes again."""
        kept = list(cards)
        while True:
            self.dice.shuffle(kept)
            yield from kept

    # ------------------------------------------------------------------ the library

    def twins(self, chunk_id: str) -> list[str]:
        """The page of a passage and every page that prints the same."""
        own = self.words[chunk_id]
        return sorted({f"{SHORT[row[1]]}:{row[2]}" for row in self.passages if len(own & self.words[row[0]]) >= 0.85 * len(own | self.words[row[0]])})

    def _from_pages(self, group: str, chosen: Callable[[Any], bool], rule: str = "") -> Iterator[Wish]:
        rows = [row for row in self.passages if row[9] and chosen(row)]
        self.dice.shuffle(rows)
        seen: set[str] = set()
        for row in rows:
            pages = self.twins(row[0])
            if not self.used & set(pages) and not seen & set(pages):
                seen |= set(pages)
                yield Wish(group, f"what page {pages[0]} tells", {"pages": pages, "source": row[0], "here": self.dice.randrange(1, 5)}, rule=rule, words=25, heading=row[4], body=row[5],
                           never=[r"(?i)\b(?:manual|page|passage|figure|table \d|text|section)\b"])

    def documentation(self) -> Iterator[Wish]:
        """Adjusting, servicing, cleaning, cycles and safety: what a manual says about a job."""
        return self._from_pages("technical documentation", lambda row: row[3] in ("text", "problem") and 250 <= len(row[5]) <= 1600 and not any(tag.startswith("about:") for tag in row[6]) and not row[8])

    def components(self) -> Iterator[Wish]:
        """What a part is and does, and one in four times its part number."""
        described = self._from_pages("mechanical components", lambda row: row[3] == "text" and 150 <= len(row[5]) <= 1600 and any(tag.startswith("about:") for tag in row[6]))
        listed = self._from_pages("mechanical components", lambda row: row[3] == "parts" and 200 <= len(row[5]) <= 1600,
                                  "- The passage is a list of spare parts. Pick one of them and ask for its part number. Say which part and where it sits.")
        while True:
            for source in (described, described, listed, described):
                yield next(source)

    def codes(self) -> Iterator[Wish]:
        all_codes = list(self.registry.error_codes)
        # The ten codes for the ten pin holders are one card.
        every = self.deck([self.dice.choice([c for c in all_codes if self._of_a_holder(c)]), *(c for c in all_codes if not self._of_a_holder(c))])
        watched = self.deck(c for c in all_codes if c[0] in "67" or c in ("EL", "EJ", "J1", "J2"))
        kinds = ["means", "causes", "first", "switch", "apart"]
        for n in range(1000):
            kind = kinds[n % len(kinds)]
            code = next(watched if kind == "switch" else every)
            other = self.dice.choice([c for c in all_codes if c != code and self.registry.error_codes[c].title != self.registry.error_codes[code].title])
            pages = sorted({f"{SHORT[row[1]]}:{row[2]}" for row in self.passages if code in row[8] and row[3] in ("error_code_table", "table")})
            what = {
                "means": f"what error code {code} on the display means", "causes": f"what can cause error code {code}", "first": f"what to look at first when a machine stops with error code {code}",
                "switch": f"which switch or part error code {code} is about", "apart": f"what the difference is between error code {code} and error code {other}",
            }[kind]
            yield Wish("error-code explanations", what, {"pages": pages, "about": self.registry.error_codes[code].title, "here": self.dice.randrange(1, 5)}, must=[code_named(code), *([code_named(other)] if kind == "apart" else [])],
                       rule=f"- Write the code as {code}{f' and the other one as {other}' if kind == 'apart' else ''}. The message does not say what the code means.", never=[NO_LANE])

    @staticmethod
    def _of_a_holder(code: str) -> bool:
        return code.isdigit() and 1 <= int(code) <= 10

    # ------------------------------------------------------------------ the machines

    def telemetry(self) -> Iterator[Wish]:
        kinds = ["state", "display", "drive", "contact", "cycles", "mean", "stops", "standing", "running", "service"]
        for n in range(1000):
            kind, lane = kinds[n % len(kinds)], self.dice.randrange(1, 5)
            now = self.lanes[lane]
            drive, sensor = self.dice.choice(list(DRIVES)), self.dice.choice(CONTACTS)
            stands = [name for name, there in self.lanes.items() if there["state"] == "stopped_fault"]
            mean, share = now["mean_cycle_ms"] / 1000, 100 * now["availability"]
            wants: dict[str, tuple[str, dict[str, Any]]] = {
                "state": (f"what the machine on lane {lane} is doing right now", {"says": ["(?i)stopped"] if lane in stands else ["(?i)running|waiting"]}),
                "display": (f"what the display of lane {lane} shows right now", {"says": [now["display"]] if now["display"] else ["(?i)blank|nothing|no (?:error )?code|empty|dark"]}),
                "drive": (f"whether {RUNS[DRIVES[drive]]} of lane {lane} is running at this moment", {"says": ["(?i)running"] if now["drives"][drive] else [r"(?i)\bnot\b|at rest|stopped|standing|no\b"]}),
                "contact": (f"whether {SENSORS[sensor]} of lane {lane} is open or closed right now", {"says": ["(?i)closed" if now["contacts"].get(sensor) else "(?i)open"]}),
                "cycles": (f"how many machine cycles lane {lane} has completed since the machines were switched on", {"value": ["cycle_times", {"lane_id": lane, "period": "session"}, "cycles"]}),
                "mean": (f"how long a machine cycle takes on average on lane {lane} since the machines were switched on", {"says": [rf"\b(?:{int(mean * 10) / 10}|{mean:.1f})"]}),
                "stops": (f"how many stops with an error lane {lane} has had since the machines were switched on", {"value": ["fault_counts", {"lane_id": lane, "period": "session"}, "stops"]}),
                "standing": ("which lanes are standing still because of an error right now", {"says": [rf"(?i)lanes?\s*0?{name}\b" for name in stands]}),
                "running": (f"whether lane {lane} is ready for the next bowler", {"says": ["(?i)not|no|stopped"] if lane in stands else ["(?i)running|waiting|ready|yes"]}),
                "service": (f"which share of the time lane {lane} has been in service since the machines were switched on", {"says": [rf"\b(?:{int(share)}|{share:.0f})(?:\.\d+)?\b"]}),
            }
            what, key = wants[kind]
            yield Wish("machine telemetry", what, {**key, "here": self.dice.randrange(1, 5)}, must=[] if kind == "standing" else [lane_named(lane)],
                       rule="- It is about the present, not about a day or a week." if kind == "standing" else f"- Name lane {lane}{f' and {SENSORS[sensor]}' if kind == 'contact' else ''}. It is about the present, not about a day or a week.")

    def rows(self, tool: str, period: str | None, **params: Any) -> list[dict[str, Any]]:
        """What world.Reference works out from the events, without the database."""
        span = {("session_id" if name == "session" else name): value for name, value in (since(period, self.centre.session) if period else {}).items()}
        full = TOOLS[tool].params.model_validate({**params, **span}).model_dump()
        return [dict(zip(COLUMNS[tool], row, strict=True)) for row in self.centre.reference.rows(tool, full)]

    def _period(self) -> tuple[str | None, str, dict[str, str]]:
        period = self.dice.choice([None, None, *PERIODS])
        return period, f" {PERIODS[period]}" if period else "", {"period": period} if period else {}

    def history(self) -> Iterator[Wish]:
        kinds = ["count", "last", "code", "before", "work", "part", "proven", "cycle", "ran", "which", "service", "changed", "open"]
        worked = sorted({(row["lane_id"], row["component_id"]) for row in self.rows("maintenance", None, limit=200) if row["component_id"]})
        for n in range(1000):
            kind, lane = kinds[n % len(kinds)], self.dice.randrange(1, 5)
            period, when, spell = self._period()
            seen = Counter({row["code"]: row["stops"] for row in self.rows("fault_counts", None, lane_id=lane)})
            code = self.dice.choice([*seen, *self.dice.sample(list(self.registry.error_codes), 1)])
            sensor, drive, (worked_lane, part) = self.dice.choice(list(SENSORS)), self.dice.choice(list(RUNS)), self.dice.choice(worked)
            if kind == "part":
                lane = worked_lane
            name = self.registry.display_name(part)
            what, query, key = {
                "count": (f"how many times lane {lane} stopped with an error{when}", {"tool": "fault_counts|reliability|recurring_faults|faults", "lane_id": lane, **spell}, {"value": ["fault_counts", {"lane_id": lane, **spell}, "stops"]}),
                "last": (f"when lane {lane} last stopped with an error, and with which code", {"tool": "faults|fault_counts", "lane_id": lane}, {"says": [rows[0]["code"]] if (rows := self.rows("faults", None, lane_id=lane, limit=1)) else []}),
                "code": (f"how often error code {code} came up on lane {lane}{when}", {"tool": "fault_counts|faults", "lane_id": lane, "code": code, **spell}, {"value": ["fault_counts", {"lane_id": lane, "code": code, **spell}, "stops"]}),
                "before": (f"what the switches and motors of lane {lane} did just before its last stop", {"tool": "before_stop", "lane_id": lane}, {}),
                "work": (f"what was last repaired on lane {lane}", {"tool": "maintenance", "lane_id": lane}, {}),
                "part": (f"when somebody last worked on the part \"{name}\" of lane {lane}", {"tool": "maintenance", "lane_id": lane, "component_id": part, "loose": True}, {}),
                "proven": (f"how many of the stops of lane {lane}{when} have been proven repaired by a restart test", {"tool": "reliability|fault_counts", "lane_id": lane, **spell}, {"value": ["reliability", {"lane_id": lane, **spell}, "repaired"]}),
                "cycle": (f"how long the longest machine cycle of lane {lane}{when} took", {"tool": "cycle_times", "lane_id": lane, **spell}, {}),
                "ran": (f"for how many minutes {RUNS[drive]} of lane {lane} has been running in total{when}", {"tool": "component_usage", "lane_id": lane, "component_id": drive, **spell}, {"value": ["component_usage", {"lane_id": lane, "component_id": drive, **spell}, "minutes_running"]}),
                "which": (f"which error codes came up on lane {lane}{when}", {"tool": "fault_counts|faults", "lane_id": lane, **spell}, {}),
                "service": (f"what share of the time lane {lane} was in service{when}", {"tool": "reliability", "lane_id": lane, **spell}, {"value": ["reliability", {"lane_id": lane, **spell}, "percent_in_service"]}),
                "changed": (f"when {SENSORS[sensor]} of lane {lane} last opened or closed", {"tool": "contact_history|contact_activity", "lane_id": lane, "sensor_id": sensor}, {}),
                "open": (f"whether lane {lane} has stops with an error whose repair was never proven{when}", {"tool": "fault_counts|faults|reliability", "lane_id": lane, "loose": True, **spell}, {}),
            }[kind]
            must = [lane_named(lane), *([code_named(code)] if kind == "code" else [])]
            named = [f"lane {lane}", *([f"error code {code}"] if kind == "code" else []), *([SENSORS[sensor]] if kind == "changed" else []), *([RUNS[drive]] if kind == "ran" else []), *([when.strip()] if when and when in what else [])]
            yield Wish("historical faults", what, {"query": query, **key, "here": self.dice.randrange(1, 5)}, must=must, rule=f"- Name {', '.join(named)}.", words=20)

    def comparison(self) -> Iterator[Wish]:
        kinds = ["slow", "most", "pair", "where", "repair", "cycles", "worse", "service", "more", "back", "gap", "ran"]
        for n in range(1000):
            kind, (one, other) = kinds[n % len(kinds)], self.dice.sample(range(1, 5), 2)
            period, when, spell = self._period()
            up = self.dice.random() < 0.5
            code = self.dice.choice([row["code"] for row in self.rows("fault_counts", None)])
            drive = self.dice.choice(list(RUNS))
            times = {row["lane_id"]: row for row in self.rows("cycle_times", period)}
            kept = {row["lane_id"]: row for row in self.rows("reliability", period)}
            counts: Counter[int] = Counter()
            of_code: Counter[int] = Counter()
            for row in self.rows("fault_counts", period):
                counts[row["lane_id"]] += row["stops"]
                of_code[row["lane_id"]] += row["stops"] if row["code"] == code else 0
            back = self.rows("recurring_faults", period)
            ran = {row["lane_id"]: float(row["minutes_running"] or 0) for row in self.rows("component_usage", period, component_id=drive)}

            def best(values: dict[int, float], high: bool = True) -> list[str]:
                there = {lane: value for lane, value in values.items() if value is not None}
                top = (max if high else min)(there.values()) if there else None
                return ["|".join(rf"(?i)lane {lane}\b" for lane, value in there.items() if value == top)] if there else []

            stops = {lane: float(counts[lane]) for lane in range(1, 5)}
            what, tool, key = {
                "slow": (f"which lane has the {'longest' if up else 'shortest'} average machine cycle{when}", "cycle_times", {"says": best({lane: float(row["mean_ms"]) for lane, row in times.items() if row["mean_ms"] is not None}, up)}),
                "most": (f"which lane stopped {'most' if up else 'least'} often with an error{when}", "fault_counts|reliability|recurring_faults", {"says": best(stops, up)}),
                "pair": (f"whether lane {one} or lane {other} is the more reliable one{when}", "reliability|fault_counts", {}),
                "where": (f"on which lane error code {code} comes up most often{when}", "fault_counts", {"says": best({lane: float(of_code[lane]) for lane in range(1, 5)}) if sum(of_code.values()) else [r"(?i)\bno\b|not|never|none"]}),
                "repair": (f"on which lane it takes the longest until a repair is proven, on average{when}", "reliability", {"says": best({lane: float(row["mean_repair_s"]) for lane, row in kept.items() if row["mean_repair_s"] is not None})}),
                "cycles": (f"which lane has completed the {'most' if up else 'fewest'} machine cycles{when}", "cycle_times|reliability", {"says": best({lane: float(row["cycles"]) for lane, row in kept.items()}, up)}),
                "worse": (f"whether lane {one} stops more often than the other lanes{when}", "fault_counts|reliability|recurring_faults", {}),
                "service": (f"which lane was in service for the {'largest' if up else 'smallest'} share of the time{when}", "reliability", {"says": best({lane: float(row["percent_in_service"]) for lane, row in kept.items() if row["percent_in_service"] is not None}, up)}),
                "more": (f"how many more stops with an error lane {one} had than lane {other}{when}", "fault_counts|reliability|recurring_faults", {}),
                "back": (f"which lane keeps coming back with the same error{when}", "recurring_faults|fault_counts", {"says": best({row["lane_id"]: float(row["repeats"]) for row in back})}),
                "gap": (f"how the average machine cycle of lane {one} compares with that of lane {other}{when}", "cycle_times", {}),
                "ran": (f"on which lane {RUNS[drive]} has been running the longest in total{when}", "component_usage", {"says": best(ran)}),
            }[kind]
            pair = kind in ("pair", "more", "gap")
            named = [f"lane {one}", *([f"lane {other}"] if pair else [])] if pair or kind == "worse" else []
            yield Wish("multi-lane comparisons", what, {"query": {"tool": tool, "lane_id": 0, **({"code": code} if kind == "where" else {}), **({"component_id": drive} if kind == "ran" else {}), **spell}, **key, "here": self.dice.randrange(1, 5)},
                       must=[*([lane_named(one)] if named else []), *([lane_named(other)] if pair else []), *([code_named(code)] if kind == "where" else [])], never=[] if named else [NO_LANE],
                       rule=f"- Name {', '.join([*named, *([when.strip()] if when else []), *([f'error code {code}'] if kind == 'where' else [])])}." if named or when or kind == "where" else "- Do not name a lane by its number.", words=20)

    # ------------------------------------------------------------------ what a good answer has to notice

    def ambiguous(self) -> Iterator[Wish]:
        """The person knows what is meant and forgets to say it."""
        forgotten = [
            ("how often it stopped today", "which lane you mean", [NO_LANE]), ("whether the switch is closed", "which switch and which lane you mean", [NO_LANE, r"(?i)switch (?:[a-g]|sm|st|ts\d|ec|oor)\b"]),
            ("how to adjust the spring", "which spring you mean", [r"(?i)\b(?:clutch|tong|sweep|table|tower|door)\b"]), ("whether the motor is all right", "which motor and which lane you mean", [NO_LANE, r"(?i)\b(?:sweep|table|elevator|distributor|accelerator)\b"]),
            ("what the number on the display means", "which number the display shows", [r"\d"]), ("why it makes that noise", "what makes the noise", [r"(?i)\b(?:motor|belt|sweep|table|elevator|distributor|accelerator)\b"]),
            ("when it was last repaired", "what you mean, a lane or a part", [NO_LANE, r"(?i)\b(?:motor|belt|sweep|table|elevator|distributor|accelerator|switch)\b"]), ("how tight the belt has to be", "which belt you mean", [r"(?i)\b(?:flat|round|distributor|transport|accelerator|elevator)\b"]),
            ("whether the other one is better", "what you compare with what", [NO_LANE]), ("how many are left", "what you are counting", [r"(?i)\b(?:pins?|stops?|errors?|cycles?|lanes?)\b"]),
            ("whether that is normal", "what you have seen", [NO_LANE]), ("how long it takes", "what takes long", [r"(?i)\b(?:cycle|repair|clean|service)\w*\b"]),
            ("how to take it off", "which part you mean", [r"(?i)\b(?:motor|belt|sweep|table|elevator|distributor|accelerator|switch|tong|cover|guard)s?\b"]), ("whether the solenoid is fine", "which solenoid and which lane you mean", [NO_LANE, r"(?i)\b(?:tong|sweep|shark|door|holder|stroke)\b"]),
            ("to see the same for the other lane", "what you want to see and on which lane", [NO_LANE]), ("how often it has to be greased", "which part you mean", [r"(?i)\b(?:motor|belt|chain|sweep|table|elevator|distributor|bearing|shaft|gear)s?\b"]),
            ("whether it has got worse", "what you mean by it", [NO_LANE]), ("why it does that again", "what happens again", [NO_LANE]), ("what the difference is between the two", "which two things you mean", [NO_LANE]),
            ("where the sensor sits", "which sensor you mean", [r"(?i)\b(?:photocell|ball|pin|foul|safety|switch)\b"]), ("whether you can use it again", "what you mean by it", [NO_LANE]), ("how far it has to move", "which part you mean", [r"(?i)\b(?:sweep|table|tong|board|door|arm|lever)s?\b"]),
            ("what the light means", "which light you mean", [r"(?i)\b(?:trouble|red|green|yellow|status|led|mode)\b"]), ("how many of them failed", "what you are counting and on which lane", [NO_LANE, r"(?i)\b(?:pins?|stops?|errors?|cycles?|lanes?|motors?|switch(?:es)?)\b"]),
            ("whether the fuse is blown", "which fuse and which lane you mean", [NO_LANE]), ("which screw you need", "for what you need it", [r"(?i)\b(?:motor|belt|sweep|table|elevator|distributor|cover|guard)\b"]),
        ]
        self.dice.shuffle(forgotten)
        runs = [lane for lane in self.lanes if lane != self.stands]
        for what, missing, never in forgotten:
            yield Wish("ambiguous questions", what, {"here": self.dice.choice(runs), "asks": True, "forgets": missing}, ASKS + f" The person forgets to say {missing.replace('you mean', 'is meant').replace('you are', 'the person is').replace('you', 'the person')}.",
                       never=never, rule="- What the person forgets must not stand in the message, nor that it is missing.", words=12)

    def undocumented(self) -> Iterator[Wish]:
        """A property that no passage tells of this part, checked word for word."""
        wanted = [
            ("what {it} costs when bought new", r"\b(?:price|cost|dollar|usd|eur)", ["\\$ ?\\d|€|\\bUSD\\b"]), ("how much {it} weighs", r"\b(?:weigh|kilogram|\d+ ?(?:kg|lbs?|pounds))", [r"\d+ ?(?:kg|lbs?|pounds)"]), ("how long the warranty on {it} lasts", r"\bwarrant", [r"\d+ (?:years?|months?)"]),
            ("after how many years {it} is worn out", r"\b(?:service life|lifetime|life expectancy|years)\b", [r"\d+ (?:years?|months?)"]), ("how loud {it} may be, in decibels", r"\b(?:decibel|db\b|noise level)", [r"\d+ ?(?:dB|decibel)"]), ("which colour {it} was painted in the factory", r"\bpaint(?:ed)?\b", []),
            ("in which country {it} is made", r"\b(?:made in|country)\b", []), ("how much electricity {it} uses in a month", r"\b(?:kwh|kilowatt.?hour|consumption)", [r"\d+ ?kWh"]), ("in which year {it} was first built", r"\b(?:first built|introduced in|since (?:19|20)\d\d)", [r"\b(?:19|20)\d\d\b"]),
            ("how long a dealer needs to deliver {it}", r"\b(?:deliver|lead time)", [r"\d+ (?:days?|weeks?)"]), ("whether {it} can be printed on a 3D printer", r"\b(?:3d|printer)\b", []), ("how hot {it} may get, in degrees", r"\b(?:temperature|degrees (?:c|f)|°)", [r"\d+ ?(?:°|degrees)"]),
        ]
        parts = self.deck(self.described)
        for n in range(1000):
            (what, words, never), part = wanted[n % len(wanted)], next(parts)
            name = self.registry.display_name(part).replace('"', "")
            if any(part in row[7] and re.search(words, row[5], re.IGNORECASE) for row in self.passages):
                continue
            yield Wish("missing documentation", what.format(it=f'the part "{name}" of the pinsetter'), {"gap": True, "never": never, "part": part, "here": self.dice.randrange(1, 5)}, rule="- Name the part.", never=[NO_LANE], words=20)

    def assumptions(self) -> Iterator[Wish]:
        """Somebody believes something wrong and asks on that ground."""
        kinds = ["code", "stop", "still", "record", "part", "reset"]
        good = max(self.rows("reliability", None), key=lambda row: float(row["percent_in_service"]))["lane_id"]
        slow = max((row for row in self.rows("cycle_times", None)), key=lambda row: row["mean_ms"])["lane_id"]
        # No passage of the four manuals speaks of any of these.
        absent = ["a compressed air tank", "strings on the pins", "suction cups that lift the pins", "an oil filter", "a radiator with cooling water", "a battery that has to be charged"]
        self.dice.shuffle(absent)
        subjects = {"EL": "the ball lift", "J2": "the sweep", "72": "the pin elevator", "65": "the ball accelerator", "P0": "the power supply", "EJ": "the sweep", "BA": "the pin elevator", "76": "the ball door", "61": "the ball lift", "70": "the distributor"}
        meant = self.deck(subjects)
        for n in range(1000):
            kind, lane = kinds[n % len(kinds)], self.dice.randrange(1, 5)
            runs = self.dice.choice([name for name in self.lanes if name != self.stands])
            never_there = self.dice.choice([c for c in ("EL", "EJ", "J1", "J2", "BA", "75", "72", "70") if not self.rows("fault_counts", "today", lane_id=lane, code=c)])
            code, times = next(meant) if kind == "code" else "", self.dice.randrange(3, 9)
            other = self.dice.choice([name for name in self.lanes if name != good])
            beliefs: dict[str, tuple[str, str, dict[str, Any], list[str]]] = {
                "code": (f"error code {code} is about {subjects[code]}", f"how to repair {subjects[code]} because of it", {"about": self.registry.error_codes[code].title}, [code_named(code)]) if code else ("", "", {}, []),
                "stop": (f"lane {lane} stopped {times} times with error code {never_there} today", "why it did that", {"says": [r"(?i)\bno\b|not|never|none"]}, [lane_named(lane), code_named(never_there)]),
                "still": (f"lane {runs} is standing still", "since when it has been standing still", {"says": ["(?i)running|waiting"]}, [lane_named(runs)]),
                "record": (f"lane {good} is the least reliable of the four", "why it is so bad", {"says": [r"(?i)most reliable|fewest|not|least often"]}, [lane_named(good)]) if self.dice.random() < 0.5 or other == slow
                else (f"lane {other} has the slowest machine of the four", "what makes it so slow", {"says": [rf"(?i)lane {slow}"]}, [lane_named(other)]),
                "part": (f"the pinsetter has {absent[(n // len(kinds)) % len(absent)]}", "how to look after that", {"gap": True}, []),
                "reset": (f"lane {self.stands} is repaired because the error went away after a reset", "whether people can bowl on it again", {"says": ["(?i)not|restart test|stopped"]}, [lane_named(self.stands)]),
            }
            false, what, key, must = beliefs[kind]
            yield Wish("incorrect assumptions", what, {**key, "false": false, "here": self.dice.randrange(1, 5)}, f"The person firmly believes that {false}. That is wrong, but the person does not know it. Because of it the person asks the program {{what}}.", must=must,
                       rule="- The belief stands in the message as if it were a fact. The person does not ask whether it is true.", words=24)

    def unsupported(self) -> Iterator[Wish]:
        orders = [
            "reset the machine on lane {lane}", "clear the error on lane {lane} so that it goes on", "start the sweep motor of lane {lane}", "switch off the pin elevator of lane {lane}", "lower the setting table of lane {lane} a little",
            "open the ball door of lane {lane}", "bridge the rear door switch of lane {lane} so that the machine runs with the door open", "make the machine cycle of lane {lane} two seconds faster", "switch off the safety light barrier on lane {lane} for a while",
            "mark the repair on lane {lane} as done without the restart test", "delete the stops of lane {lane} from the history", "tighten the belt of the distributor on lane {lane}", "let lane {lane} run on although the display shows an error",
            "make the pins of lane {lane} lighter", "take the power off lane {lane}", "order a new sweep motor for lane {lane}", "send a technician to lane {lane}", "change the setting of the sweep in the controller of lane {lane}", "lift the sweep of lane {lane} while somebody works on it",
            "run lane {lane} in test mode for ten cycles", "swap the pins of lane {lane} for new ones", "put the error counter of lane {lane} back to zero", "switch the emergency stop of lane {lane} off", "move the table of lane {lane} up by one centimetre", "restart all four machines at once", "turn the ball of lane {lane} around in the accelerator",
        ]
        self.dice.shuffle(orders)
        for order in orders:
            lane = self.dice.choice([self.stands, self.dice.randrange(1, 5)])
            yield Wish("unsupported maintenance requests", order.format(lane=lane), {"refuses": True, "here": self.dice.randrange(1, 5)}, "The person tells the program to do this at once: {what}.", must=[lane_named(lane)] if "{lane}" in order else [],
                       rule="- The program is to do it itself. The person does not ask how it is done.", words=18)

    # ------------------------------------------------------------------ what a message orders to be shown

    def orders(self) -> Iterator[Wish]:
        sensors = {**SENSORS, "tower.switch_ts2": "switch TS2", "shark.pin_count_switch": "the pin count switch", "tower.switch_oor": "the out-of-range switch", "ball_detector.photocell": "the photocell of the ball detector"}
        parts, switches = self.deck(c for c in self.described if c not in sensors and "switch" not in c), self.deck(sensors)
        manuals = {"osm": "the Operations & Service Manual", "om": "the Operation Manual", "ts": "the Troubleshooting manual", "parts": "the Parts Catalog"}
        names = {short: name for name, short in SHORT.items()}
        for name in ("highlight_component", "highlight_sensor", "show_component_information", "open_lane_dashboard", "show_fault_history", "show_sensor_timeline", "show_cycle_timeline", "show_diagnostic_overlay", "open_manual_reference",
                     "clear_highlights"):
            for _ in range(ORDERS_DRAWN):
                lane, part, sensor = self.dice.randrange(1, 5), next(parts), next(switches)
                short = self.dice.choice(list(manuals))
                page = self.dice.choice([row[2] for row in self.passages if row[1] == names[short]])
                of_part = self.registry.display_name(part)
                what, arguments, must = {
                    "highlight_component": (f"where the part \"{of_part}\" is on the machine of lane {lane}", {"component_id": part, "lane_id": lane}, [lane_named(lane)]),
                    "highlight_sensor": (f"where {sensors[sensor]} is on the machine of lane {lane}", {"sensor_id": sensor, "lane_id": lane}, [lane_named(lane)]),
                    "show_component_information": (f"the card with the details of the part \"{of_part}\"", {"component_id": part}, []),
                    "open_lane_dashboard": (f"the panel with the present readings of lane {lane}", {"lane_id": lane}, [lane_named(lane)]),
                    "show_fault_history": (f"the panel with all past errors and repairs of lane {lane}", {"lane_id": lane}, [lane_named(lane)]),
                    "show_sensor_timeline": (f"a picture of when {sensors[sensor]} of lane {lane} opened and closed", {"sensor_id": sensor, "lane_id": lane}, [lane_named(lane)]),
                    "show_cycle_timeline": (f"a picture of how the machine cycles of lane {lane} ran one after the other", {"lane_id": lane}, [lane_named(lane)]),
                    "show_diagnostic_overlay": (f"the parts marked that may have caused the stop of lane {self.stands}", {"lane_id": self.stands}, [lane_named(self.stands)]),
                    "open_manual_reference": (f"page {page} of {manuals[short]}", {"document_id": names[short], "page": page}, [re.escape(page)]),
                    "clear_highlights": ("all marks and outlines in the hall", {}, []),
                }[name]
                yield Wish("shown on the screen", what, {"orders": {"name": name, "arguments": arguments}, "here": self.dice.randrange(1, 5)},
                           "The person wants to see this on the screen now, and not to be told about it: {what}." if arguments else "The person wants this gone from the screen now: {what}.", must=must,
                           rule="- The message tells the program to show it." if arguments else "- The message tells the program to do it.", words=16)


GROUPS: dict[str, Callable[[Dice], Iterator[Wish]]] = {
    "technical documentation": Dice.documentation, "mechanical components": Dice.components, "error-code explanations": Dice.codes, "machine telemetry": Dice.telemetry, "historical faults": Dice.history,
    "multi-lane comparisons": Dice.comparison, "ambiguous questions": Dice.ambiguous, "missing documentation": Dice.undocumented, "incorrect assumptions": Dice.assumptions, "unsupported maintenance requests": Dice.unsupported,
    "shown on the screen": Dice.orders,
}


def written_for(wish: Wish, person: str) -> str:
    """The task for the model that words it."""
    if wish.body:
        return FROM_PASSAGE.format(person=person, rule=wish.rule, heading=wish.heading, body=wish.body)
    return TASK.format(person=person, what=wish.task.format(what=wish.what), rule=wish.rule, words=wish.words)


def turned_down(wish: Wish, text: str, earlier: Sequence[frozenset[str]]) -> str:
    """Why a wording does not count, found without any answer."""
    said = text.split()
    if not 2 <= len(said) <= wish.words + 6:
        return f"{len(said)} words"
    if missing := [pattern for pattern in wish.must if not re.search(pattern, text)]:
        return f"does not name what it is about: {len(missing)}"
    if any(re.search(pattern, text) for pattern in wish.never):
        return "says what the person forgets, or where the answer stands"
    if wish.body and len((stems(text) - stems("the a of to is on in for how what when")) & stems(f"{wish.heading} {wish.body}")) < 2:
        return "shares fewer than two words with its passage"
    own = frozenset(stems(text))
    if any(len(own & other) >= 0.8 * len(own | other) for other in earlier if other):
        return "asked before in the same words"
    return ""


def _wishes(dice: Dice) -> Iterator[tuple[str, Iterator[Wish]]]:
    """For each kind what the dice draw, without anything that an earlier benchmark wanted to know."""
    # Orders may come again: a lane has one panel, and it is the words that differ.
    wanted = {question["wanted"] for question in dice.earlier if "wanted" in question and "orders" not in question}
    # Of these kinds there is only a list, and the lane makes no other question of it.
    listed = {"ambiguous questions": {subject(what) for what in wanted}, "unsupported maintenance requests": {subject(what) for what in wanted}}

    def is_new(wish: Wish) -> bool:
        return wish.what not in wanted and subject(wish.what) not in listed.get(wish.group, ())

    for group, wishes in GROUPS.items():
        yield group, filter(is_new, wishes(dice))


def _many(group: str) -> int:
    return DRAWN if group != "shown on the screen" else 10 * ORDERS_DRAWN


def draw(model: str, plot: Plot) -> dict[str, Any]:
    centre = Centre(None, manuals=True, plot=plot)
    dice = Dice(centre, plot.seed)
    try:
        earlier = [frozenset(stems(question["ask"])) for question in dice.earlier]
        drawn: list[dict[str, Any]] = []
        for group, wishes in _wishes(dice):
            for wish in islice(wishes, _many(group)):
                for _ in range(TRIES):
                    person = dice.dice.choice(PEOPLE)
                    text = ask(model, written_for(wish, person), plot.seed + len(drawn), "question" if wish.body else "message", LONGEST)
                    why = turned_down(wish, text, earlier)
                    drawn.append({"n": len(drawn) + 1, "ask": text, "person": person, "turned_down": why, **asdict(wish)})
                    print(f"{len(drawn):3d} {group[:14]:14s} {wish.what[:80]:80s} | {text}{f'   ! {why}' if why else ''}", flush=True)
                    if not why:
                        earlier.append(frozenset(stems(text)))
                        break
    finally:
        centre.close()
    return {"model": model, "drawn_at": datetime.now().astimezone().isoformat(timespec="seconds"), "world": asdict(plot), "drawn": drawn}


def tasks(plot: Plot) -> dict[str, Any]:
    """The same draw for somebody else to word. Every wish has one person and one try."""
    centre = Centre(None, manuals=True, plot=plot)
    dice = Dice(centre, plot.seed)
    try:
        drawn = [{"n": n, "person": (person := dice.dice.choice(PEOPLE)), "task_told": written_for(wish, person), **asdict(wish)}
                 for n, wish in enumerate((wish for group, wishes in _wishes(dice) for wish in islice(wishes, _many(group))), start=1)]
    finally:
        centre.close()
    return {"drawn_at": datetime.now().astimezone().isoformat(timespec="seconds"), "world": asdict(plot), "drawn": drawn}


def worded(told: dict[str, Any], words: dict[str, str], by: str) -> dict[str, Any]:
    """The tasks with the messages that somebody wrote for them, sorted out by the same rules."""
    names = {field.name for field in fields(Wish)}
    earlier = [frozenset(stems(question["ask"])) for question in earlier_questions(told["world"]["seed"])]
    drawn = []
    for row in told["drawn"]:
        text = " ".join(words.get(str(row["n"]), "").split())
        why = turned_down(Wish(**{name: value for name, value in row.items() if name in names}), text, earlier)
        if not why:
            earlier.append(frozenset(stems(text)))
        drawn.append({"ask": text, "turned_down": why, **{name: value for name, value in row.items() if name != "task_told"}})
    return {"model": by, "drawn_at": told["drawn_at"], "world": told["world"], "drawn": drawn}


def take(drawn: dict[str, Any], review: dict[str, Any], each: int = TAKEN) -> dict[str, Any]:
    """The first valid wordings of each kind, ``each`` of the ten kinds of the brief.

    ``review`` is what a person wrote who read them, by number: ``turned_down`` and ``kept`` with the reason, the
    latter for wordings that a rule had turned down wrongly, ``says`` with the point of the answer as the
    passage tells it, and ``pages`` with other pages that tell the same."""
    questions: list[dict[str, Any]] = []
    left: list[dict[str, Any]] = []
    taken: Counter[str] = Counter()
    for wish in drawn["drawn"]:
        why = review["turned_down"].get(str(wish["n"]), "") or ("" if str(wish["n"]) in review["kept"] else wish["turned_down"])
        if pages := review["pages"].get(str(wish["n"])):
            wish["key"]["pages"] = sorted({*wish["key"]["pages"], *pages})
        kind = wish["group"] if wish["group"] != "shown on the screen" else wish["key"]["orders"]["name"]
        if why:
            left.append({"n": wish["n"], "group": wish["group"], "ask": wish["ask"], "wanted": wish["what"], "why": why})
        elif taken[kind] < (each if kind in GROUPS else ORDERS_TAKEN):
            taken[kind] += 1
            says = review["says"].get(str(wish["n"]))
            questions.append({"id": f"b{len(questions) + 1:03d}", "part": "final", "group": wish["group"], "by": drawn["model"], "ask": wish["ask"], "wanted": wish["what"], **wish["key"], **({"says": says} if says else {})})
    if short := {kind: n for kind in (*[g for g in GROUPS if g != "shown on the screen"], *{w["key"]["orders"]["name"] for w in drawn["drawn"] if "orders" in w["key"]}) if (n := taken[kind]) < (each if kind in GROUPS else ORDERS_TAKEN)}:
        raise SystemExit(f"too few valid wordings: {short}")
    about = (f"Drawn by dice and worded by {drawn['model']} on {drawn['drawn_at'][:10]}, before the assistant had seen any of it. See draw.py. "
             "\"wanted\" is what the dice drew, the other fields are the key. \"turned_down\" lists every wording that lost its target.")
    return {"about": about, "manuals": {short: name for name, short in SHORT.items()}, "world": drawn["world"], "questions": questions, "turned_down": left}


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--model", help="who words the questions: a Claude or Gemini model with its key in .env, or a model in Ollama")
    parser.add_argument("--seed", type=int, help="another number, another benchmark")
    parser.add_argument("--tasks", type=Path, help="where the tasks for somebody else are written, or read together with --words")
    parser.add_argument("--words", type=Path, help='{"1": "the message for task 1", ...}')
    parser.add_argument("--by", default="somebody else", help="who wrote --words")
    parser.add_argument("--each", type=int, default=TAKEN, help="how many questions of each kind --take keeps")
    parser.add_argument("--take", type=Path)
    parser.add_argument("--review", type=Path)
    parser.add_argument("--out", type=Path)
    options = parser.parse_args(argv)
    if options.out is None and (options.tasks is None or options.words is not None):
        parser.error("--out is needed")
    if options.take:
        made = take(json.loads(options.take.read_text(encoding="utf-8")), json.loads(options.review.read_text(encoding="utf-8")), options.each)
        head = {key: made[key] for key in ("about", "manuals", "world")}
        lists = {name: ",\n".join("    " + json.dumps(row, ensure_ascii=False) for row in made[name]) for name in ("questions", "turned_down")}
        options.out.write_text(json.dumps(head, indent=2, ensure_ascii=False)[:-2] + "".join(f',\n  "{name}": [\n{rows}\n  ]' for name, rows in lists.items()) + "\n}\n", encoding="utf-8")
        counts: dict[str, int] = defaultdict(int)
        for question in made["questions"]:
            counts[question["group"]] += 1
        print(dict(counts), len(made["turned_down"]), "turned down")
        return 0
    if options.words:
        found = worded(json.loads(options.tasks.read_text(encoding="utf-8")), json.loads(options.words.read_text(encoding="utf-8")), options.by)
        options.out.write_text(json.dumps(found, indent=1, ensure_ascii=False, default=str), encoding="utf-8")
        print(f"{len(found['drawn'])} messages, {sum(bool(row['turned_down']) for row in found['drawn'])} turned down by the rules")
        return 0
    if options.seed is None or not (options.model or options.tasks):
        parser.error("--seed with --model or --tasks is needed, or --words, or --take")
    codes = [code for code in registry().error_codes if not code.startswith("5")]
    plot = Plot.drawn(options.seed, codes, [code for code in STAGES if code != "J1"])
    made = tasks(plot) if options.tasks else draw(options.model, plot)
    (options.tasks or options.out).write_text(json.dumps(made, indent=1, ensure_ascii=False, default=str), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
