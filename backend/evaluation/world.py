"""A made-up month in the bowling centre, and a second way to answer every fixed query about it.

The history is drawn by a seeded random number generator and sent through the same models, checks and
writer as the game's telemetry. ``Reference`` then works out what each query should return from the plain
list of events, in Python and without SQL. Where both agree, a mistake would have to be made twice, in
two languages and in two ways of thinking.

Nothing here is a fact about a real machine: the codes, times and repairs only fill the tables.
"""

from __future__ import annotations

import random
from collections import Counter, defaultdict
from collections.abc import Iterable, Iterator, Mapping, Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal
from fractions import Fraction
from typing import Any
from uuid import UUID

from backend.db.database import Database
from backend.db.migrate import LANES
from backend.diagnostics.registry import DataRegistry
from backend.telemetry.catalog import DRIVES, Catalog
from backend.telemetry.models import TelemetryBatch
from backend.telemetry.store import SessionMark, TelemetryStore
from backend.tests.db_support import Recording
from backend.tests.support import make_context

# The evaluation always takes place on this afternoon, so that "yesterday" means the same every time.
NOW = datetime(2026, 12, 23, 15, 30).astimezone()
CONTACTS = ("table.switch_a", "sweep.switch_sm", "sweep.switch_g", "table.switch_st", "table.switch_ts1", "elevator.switch_ec")
# The same afternoon after end_with_a_jam.
LATER = NOW + timedelta(minutes=1)
# How often a lane stops, and with what. Lane 4 is the good one, lane 2 keeps coming back to 75.
Habits = Mapping[int, tuple[float, int, Mapping[str, int]]]
HABITS: Habits = {
    1: (0.10, 9200, {"J1": 5, "75": 1, "EL": 1}), 2: (0.12, 9900, {"75": 6, "01": 1}), 3: (0.05, 8700, {"EJ": 2, "J2": 1, "70": 1}), 4: (0.015, 8400, {"J1": 1, "BA": 1}),
}
SESSIONS_AGO = (timedelta(days=26), timedelta(days=12), timedelta(days=6), timedelta(days=3), timedelta(days=1), timedelta(hours=4), timedelta(minutes=50))
MINUTES = (45, 40, 35, 30, 40, 30, 50)


@dataclass(frozen=True)
class Plot:
    """What one made-up month is about: the dice, the habits of the lanes, and which lane stands at the end with which code."""

    seed: int
    habits: Habits
    lane: int
    code: str

    @classmethod
    def read(cls, plain: Mapping[str, Any]) -> Plot:
        return cls(plain["seed"], {int(lane): (risk, ms, codes) for lane, (risk, ms, codes) in plain["habits"].items()}, plain["lane"], plain["code"])

    @classmethod
    def drawn(cls, seed: int, codes: Sequence[str], ends: Sequence[str]) -> Plot:
        """A month that nobody has worked with: which lane is the bad one, and with what, is up to the dice. Lane 1 is not the one that stands, because everything was developed with lane 1 standing."""
        dice = random.Random(seed)
        kinds = [(0.12, 9800), (0.08, 9200), (0.05, 8900), (0.015, 8500)]
        dice.shuffle(kinds)
        habits = {lane: (risk, ms, dict(zip(dice.sample(list(codes), 3), (6, 2, 1), strict=True))) for lane, (risk, ms) in enumerate(kinds, start=1)}
        return cls(seed, habits, dice.randrange(2, LANES + 1), dice.choice(list(ends)))


def _shift(dice: random.Random, minutes: int, registry: DataRegistry, habits: Habits) -> list[tuple[int, int, str, dict[str, Any]]]:
    """What four lanes report in one session: (ms, lane, kind, data)."""
    found: list[tuple[int, int, str, dict[str, Any]]] = []
    end = minutes * 60_000
    for lane, (risk, usual_ms, codes) in habits.items():
        at = dice.randrange(0, 4000)
        closed = {name: dice.random() < 0.5 for name in CONTACTS}
        found.append((at, lane, "snapshot", {"contacts": dict(closed)}))
        state = "waiting_for_ball"

        def enter(ms: int, new: str, lane: int = lane) -> None:
            nonlocal state
            found.append((ms, lane, "state", {"from": state, "to": new}))
            state = new

        def flip(ms: int, name: str, lane: int = lane, closed: dict[str, bool] = closed) -> None:
            closed[name] = not closed[name]
            found.append((ms, lane, "contact", {"component_id": name, "closed": closed[name]}))

        while at < end:
            begin, length = at + dice.randrange(200, 900), max(5000, round(dice.gauss(usual_ms, 600)))
            if begin + length > end:
                break
            enter(begin, "running")
            kind = dice.choice(("full", "full", "full", "strike"))
            for drive, first, last in (("sweep", 300, 2600), ("table", 1500, 5200), ("sweep", 5600, 7000)):
                found.append((begin + first, lane, "drive", {"drive": drive, "running": True}))
                if dice.random() < 0.97:
                    found.append((begin + min(last, length - 1), lane, "drive", {"drive": drive, "running": False}))
            for name in dice.sample(CONTACTS, 3):
                flip(begin + dice.randrange(400, length), name)
            if dice.random() < risk:
                stop = begin + dice.randrange(2000, length)
                code = dice.choices(list(codes), list(codes.values()))[0]
                found.append((stop, lane, "cycle_stopped", {"cycle": kind, "duration_ms": stop - begin, "result": code}))
                enter(stop, "stopped_fault")
                found.append((stop, lane, "fault", {"code": code}))
                at = stop + dice.randrange(20_000, 90_000)
                if dice.random() < 0.15:
                    # Nobody proves this repair: the machine is only started again.
                    enter(at, "running")
                    continue
                procedures = registry.procedures_for_code(code)
                steps = list(dice.choice(procedures).steps) if procedures else []
                for step in steps[: dice.randrange(1, 6)]:
                    found.append((at, lane, "step", {"code": code, "procedure_id": step.procedure_id, "step_id": step.step_id}))
                    at += dice.randrange(8000, 40_000)
                if dice.random() < 0.2:
                    found.append((at, lane, "verification", {"code": code, "status": "failed"}))
                    at += dice.randrange(20_000, 60_000)
                found.append((at, lane, "verification", {"code": code, "status": "passed"}))
                enter(at + 1500, "clearing")
                enter(at + 4000, "running")
                at += 5000
                continue
            if dice.random() < 0.02:
                stop = begin + dice.randrange(2000, length)
                found.append((stop, lane, "cycle_stopped", {"cycle": kind, "duration_ms": stop - begin, "result": ""}))
                enter(stop, "stopped_by_operator")
                at = stop + dice.randrange(10_000, 60_000)
                continue
            found.append((begin + length, lane, "cycle", {"cycle": kind, "duration_ms": length, "result": ""}))
            at = begin + length
            if dice.random() < 0.8:
                enter(at, "waiting_for_ball")
                at += dice.randrange(4000, 30_000)
    return sorted((entry for entry in found if entry[0] <= end), key=lambda entry: entry[0])


def recordings(seed: int, registry: DataRegistry, now: datetime = NOW, habits: Habits = HABITS) -> list[Recording]:
    dice = random.Random(seed)
    made = []
    for ago, minutes in zip(SESSIONS_AGO, MINUTES, strict=True):
        recording = Recording(start=(now - ago).astimezone(UTC), level=dice.choice(("beginner", "intermediate", "expert")))
        # Ids that depend on the seed only, so two runs write the same.
        recording.session["id"] = str(UUID(int=dice.getrandbits(128), version=4))
        for ms, lane, kind, data in _shift(dice, minutes, registry, habits):
            recording.add(ms / 1000.0, lane, kind, **data)
        recording.add(minutes * 60, 0, "clock", paused=False, rate=1.0)
        made.append(recording)
    return made


def _runs_again(recording: Recording, stops: int) -> dict[str, bool]:
    """Whatever still stood runs again. The contacts of the lane that is going to stop."""
    end = recording.last_ms / 1000.0
    state: dict[int, str] = {}
    code: dict[int, str] = {}
    closed: dict[str, bool] = {}
    for e in recording.events:
        if e["kind"] == "state":
            state[e["lane"]] = e["to"]
        elif e["kind"] == "fault":
            code[e["lane"]] = e["code"]
        elif e["lane"] == stops and e["kind"] == "snapshot":
            closed |= e["contacts"]
        elif e["lane"] == stops and e["kind"] == "contact":
            closed[e["component_id"]] = e["closed"]
    for lane, now in sorted(state.items()):
        if now == "stopped_fault":
            recording.add(end + 5, lane, "verification", code=code[lane], status="passed")
            recording.add(end + 6.5, lane, "state", **{"from": now, "to": "clearing"})
        if now not in ("running", "waiting_for_ball"):
            recording.add(end + 9, lane, "state", **{"from": now, "to": "running"})
            state[lane] = "running"
    if state[stops] != "running":
        recording.add(end + 30, stops, "state", **{"from": state[stops], "to": "running"})
    return closed


def _stop(recording: Recording, end: float, lane: int, code: str) -> None:
    recording.add(end + 36, lane, "cycle_stopped", cycle="full", duration_ms=6000, result=code)
    recording.add(end + 36, lane, "state", **{"from": "running", "to": "stopped_fault"})
    recording.add(end + 36, lane, "fault", code=code)
    recording.add(end + 60, 0, "clock", paused=False, rate=1.0)


def end_with_a_stop(recording: Recording, lane: int, code: str, readings: Mapping[str, str], known: Iterable[str]) -> None:
    """One more minute, and then this lane stops with this code. ``readings`` are those of the game's own snapshot of such a stop, ``known`` the contacts that telemetry reports."""
    end = recording.last_ms / 1000.0
    closed = _runs_again(recording, lane)
    changed = [name for name in sorted(known) if name in readings and closed.get(name, False) != (readings[name] == "closed")]
    for n, name in enumerate(changed):
        recording.add(end + 31 + n * 0.1, lane, "contact", component_id=name, closed=readings[name] == "closed")
    for drive, first, last in (("sweep", 30.5, 32.8), ("table", 33.0, 36.0)):
        recording.add(end + first, lane, "drive", drive=drive, running=True)
        recording.add(end + last, lane, "drive", drive=drive, running=False)
    _stop(recording, end, lane, code)


def end_with_a_jam(recording: Recording) -> None:
    """One more minute: whatever still stood runs again, then lane 1 stops with J1.

    The contacts end as in the game's own snapshot of such a stop (godot_context_snapshots.json).
    """
    end = recording.last_ms / 1000.0
    closed = _runs_again(recording, 1)
    at = {"table.switch_a": 33.6, "table.switch_st": 32.1, "sweep.switch_sm": 32.8, "sweep.switch_g": 32.4, "elevator.switch_ec": 34.2}
    for name, seconds in sorted(at.items(), key=lambda row: row[1]):
        if closed[name] != (name != "elevator.switch_ec"):
            recording.add(end + seconds, 1, "contact", component_id=name, closed=not closed[name])
    if closed["table.switch_ts1"]:
        recording.add(end + 31, 1, "contact", component_id="table.switch_ts1", closed=False)
    for drive, first, last in (("sweep", 30.5, 32.8), ("table", 33.0, 36.0)):
        recording.add(end + first, 1, "drive", drive=drive, running=True)
        recording.add(end + last, 1, "drive", drive=drive, running=False)
    recording.add(end + 36, 1, "contact", component_id="table.switch_ts1", closed=True)
    _stop(recording, end, 1, "J1")


def live_lanes(recording: Recording, registry: DataRegistry) -> list[dict[str, Any]]:
    """What the game reports about its lanes at the end of a recording."""
    stops = {state["state_id"] for state in registry.machine_states["states"] if state["kind"] == "stopped"} | {"clearing"}
    lanes = []
    for lane in range(1, LANES + 1):
        contacts: dict[str, bool] = {}
        drives = dict.fromkeys(DRIVES, False)
        state, since, down, code, tested, faults = "running", 0, 0, "", "none", 0
        cycles = []
        for e in recording.events:
            if e["lane"] != lane:
                continue
            if e["kind"] == "snapshot":
                contacts |= e["contacts"]
            elif e["kind"] == "contact":
                contacts[e["component_id"]] = e["closed"]
            elif e["kind"] == "drive":
                drives[e["drive"]] = e["running"]
            elif e["kind"] == "cycle":
                cycles.append(e["duration_ms"])
            elif e["kind"] == "fault":
                code, tested, faults = e["code"], "none", faults + 1
            elif e["kind"] == "verification":
                tested = e["status"]
            elif e["kind"] == "state":
                down += e["ms"] - since if state in stops else 0
                state, since = e["to"], e["ms"]
        down += recording.last_ms - since if state in stops else 0
        stands = state == "stopped_fault"
        lanes.append({"lane": lane, "state": state, "status": "fault" if stands else "operational", "display": code if stands else "", "case_open": stands, "case_code": code if stands else "",
                      "verification": tested if stands else "none", "contacts": contacts, "drives": drives, "cycles": len(cycles), "mean_cycle_ms": round(sum(cycles) / len(cycles)) if cycles else -1,
                      "stops": faults, "availability": round(1 - down / recording.last_ms, 4)})
    return lanes


# How the game reports the switches of a machine that nobody works on, in agreement with "isolated" of the live readings.
IN_SERVICE = dict.fromkeys(("mechanic_stop_switch_off", "stop_run_at_stop", "main_power_off", "main_power_locked_out", "nexgen_power_off", "isolated"), False)


def snapshot(lane: dict[str, Any], registry: DataRegistry, level: str = "beginner", selected: str | None = None) -> dict[str, Any]:
    """What the game sends along when the player stands at this lane. An expert gets no list of possible causes."""
    code = lane["display"]
    causes = registry.error_codes[code].causes if code in registry.error_codes else ()
    return make_context(
        level, lane_id=f"lane_{lane['lane']:02d}", machine_state=lane["state"], displayed_code=code, trouble_light=bool(code), camera_target=selected, verification_status=lane["verification"], safety=dict(IN_SERVICE),
        suspected_causes=[] if level == "expert" else [{"code": code, "cause_id": cause.cause_id, "component_ids": list(cause.component_ids)} for cause in causes],
        repair_progress=[{"procedure_id": procedure.procedure_id, "completed": 0, "total": len(procedure.steps)} for procedure in registry.procedures_for_code(code)] if code else [],
        sensor_readings={name: "closed" if closed else "open" for name, closed in lane["contacts"].items()}, selected_tool=None)


def send(database: Database, registry: DataRegistry, made: Sequence[Recording]) -> int:
    """Through the models, the catalog and the writer, 500 entries at a time as the game does it."""
    catalog = Catalog(registry)
    store = TelemetryStore(database, retention_days=0)
    store.start()
    for recording in made:
        for first in range(0, len(recording.events), 500):
            batch = TelemetryBatch.model_validate(recording.batch(recording.events[first:first + 500]))
            store.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, batch.dropped), [row for raw in batch.events for row in catalog.rows(catalog.read(raw))])
            if not store.flush():
                raise RuntimeError("the history was not written in time")
    store.stop()
    return sum(len(recording.events) for recording in made)


# ---------------------------------------------------------------------- the second way


@dataclass(frozen=True)
class Entry:
    session: str
    id: int
    ms: int
    at: datetime
    lane: int
    kind: str
    data: dict[str, Any]


def rounded(value: Fraction | int, digits: int = 0) -> Decimal:
    exact = Fraction(value)
    return (Decimal(exact.numerator) / Decimal(exact.denominator)).quantize(Decimal(1).scaleb(-digits), ROUND_HALF_UP)


class Reference:
    """Answers each query by going through the events one after the other."""

    def __init__(self, made: Sequence[Recording], registry: DataRegistry) -> None:
        self.sessions = {recording.session["id"]: (recording.start, recording.last_ms) for recording in made}
        self.entries = [Entry(e["session_id"], e["id"], e["ms"], recording.start + timedelta(milliseconds=e["ms"]), e["lane"], e["kind"],
                              {k: v for k, v in e.items() if k not in ("id", "session_id", "ms", "at", "lane", "kind")}) for recording in made for e in recording.events]
        self.stopped = {state["state_id"] for state in registry.machine_states["states"] if state["kind"] == "stopped"}
        self.parts = {(step.procedure_id, step.step_id): step.target_component_id for procedure in registry.procedures.values() for step in procedure.steps}
        self.fixed: dict[tuple[str, int], int] = {}
        for test in self._of("verification"):
            for fault in self._of("fault"):
                if test.data["status"] == "passed" and (fault.session, fault.lane, fault.data["code"]) == (test.session, test.lane, test.data["code"]) and fault.ms <= test.ms:
                    self.fixed.setdefault((fault.session, fault.id), test.ms)

    def _of(self, *kinds: str) -> Iterator[Entry]:
        return (entry for entry in self.entries if entry.kind in kinds)

    @staticmethod
    def _in(entry: Entry, p: dict[str, Any]) -> bool:
        return (p.get("lane_id") in (None, entry.lane) and str(p.get("session_id") or entry.session) == entry.session
                and (p.get("since") is None or entry.at >= p["since"]) and (p.get("until") is None or entry.at < p["until"]))

    @staticmethod
    def _newest(entries: Iterable[Entry], limit: int) -> list[Entry]:
        return sorted(entries, key=lambda e: (e.at, e.id), reverse=True)[:limit]

    def _chosen(self, p: dict[str, Any]) -> dict[str, tuple[datetime, int]]:
        """The sessions that ran in a period."""
        return {name: (start, ms) for name, (start, ms) in self.sessions.items() if str(p.get("session_id") or name) == name
                and (p.get("since") is None or start + timedelta(milliseconds=ms) >= p["since"]) and (p.get("until") is None or start < p["until"])}

    def rows(self, tool: str, params: dict[str, Any]) -> list[tuple[Any, ...]]:
        answer: list[tuple[Any, ...]] = getattr(self, f"_{tool}")(params)
        return answer

    def _faults(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        chosen = (f for f in self._of("fault") if self._in(f, p) and p.get("code") in (None, f.data["code"]) and not (p.get("open_only") and (f.session, f.id) in self.fixed))
        return [(f.session, f.lane, f.data["code"], f.ms, (done := self.fixed.get((f.session, f.id))), done is not None and self._stops_again(f, done)) for f in self._newest(chosen, p["limit"])]

    def _stops_again(self, fault: Entry, before: int) -> bool:
        """Whether the lane stopped once more before that moment of the same session."""
        return any(other.session == fault.session and other.lane == fault.lane and fault.ms < other.ms < before for other in self._of("fault"))

    def _fault_counts(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        groups: dict[tuple[int, str], list[Entry]] = defaultdict(list)
        for f in self._of("fault"):
            if self._in(f, p) and p.get("code") in (None, f.data["code"]):
                groups[f.lane, f.data["code"]].append(f)
        rows = [(lane, code, len(found), sum((f.session, f.id) not in self.fixed for f in found), min(f.at for f in found), max(f.at for f in found), len({f.session for f in found}))
                for (lane, code), found in groups.items()]
        return sorted(rows, key=lambda row: (-row[2], row[0], row[1]))

    def _recurring_faults(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        rows = []
        for lane in range(1, LANES + 1):
            if p.get("lane_id") in (None, lane):
                counts = Counter(f.data["code"] for f in self._of("fault") if f.lane == lane and self._in(f, p))
                first = min(counts, key=lambda code: (-counts[code], code)) if counts else None
                rows.append((lane, sum(counts.values()), len(counts), sum(counts.values()) - len(counts), first, max(counts.values(), default=0)))
        return sorted(rows, key=lambda row: (-row[3], -row[1], row[0]))

    def _last_stop(self, p: dict[str, Any]) -> Entry | None:
        stops = [s for s in self._of("state") if self._in(s, p) and s.data["to"] in self.stopped]
        if p.get("code") is not None:
            shown = [f for f in self._of("fault") if f.data["code"] == p["code"]]
            stops = [s for s in stops if any(f.session == s.session and f.lane == s.lane and abs(f.ms - s.ms) <= 250 for f in shown)]
        return max(stops, key=lambda s: (s.at, s.id)) if stops else None

    def _before_stop(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        stop = self._last_stop(p)
        if stop is None:
            return []
        rows: list[tuple[int, int, tuple[Any, ...]]] = []
        for e in self.entries:
            if e.session != stop.session or e.lane != stop.lane or not stop.ms - int(p["seconds"] * 1000) <= e.ms <= stop.ms + 250:
                continue
            said: list[tuple[str, str, str]] = []
            if e.kind == "contact":
                said = [("contact", e.data["component_id"], "closed" if e.data["closed"] else "opened")]
            elif e.kind == "snapshot":
                said = [("contact", name, "closed" if closed else "opened") for name, closed in e.data["contacts"].items()]
            elif e.kind == "drive":
                said = [("drive", DRIVES[e.data["drive"]], "started" if e.data["running"] else "stopped")]
            elif e.kind == "state":
                said = [("state", e.data["to"], "entered")]
            elif e.kind == "fault":
                said = [("fault", e.data["code"], "displayed")]
            rows += [(e.ms, e.id, (*what, rounded(Fraction(e.ms - stop.ms, 1000), 2))) for what in said]
        rows.sort(key=lambda row: row[:2])
        return [row[2] for row in rows[-p["limit"]:]]

    def _contacts(self, lane: int, p: dict[str, Any]) -> list[tuple[Entry, str, bool]]:
        """Every reading: an opening snapshot counts as one for each contact in it."""
        found = []
        for e in self._of("contact", "snapshot"):
            if e.lane == lane and str(p.get("session_id") or e.session) == e.session:
                found += [(e, e.data["component_id"], e.data["closed"])] if e.kind == "contact" else [(e, name, closed) for name, closed in e.data["contacts"].items()]
        return found

    def _contact_activity(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        read = self._contacts(p["lane_id"], p)
        if not read:
            return []
        session = max({e.session for e, _, _ in read}, key=lambda name: self.sessions[name][0] + timedelta(milliseconds=self.sessions[name][1]))
        stop = self._last_stop({"lane_id": p["lane_id"], "session_id": session})
        rows = []
        for sensor in sorted({name for e, name, _ in read if e.session == session}):
            own = sorted(((e.ms, e.id, closed) for e, name, closed in read if e.session == session and name == sensor), key=lambda row: row[:2])
            before = [(ms, closed) for ms, _, closed in own if stop is None or ms <= stop.ms]
            quiet = rounded(Fraction(stop.ms - before[-1][0], 1000), 2) if stop is not None and before else None
            if p.get("sensor_id") in (None, sensor):
                rows.append((sensor, own[-1][2], own[-1][0], len(own) - 1, stop.ms if stop is not None else None, quiet, before[-1][1] if stop is not None and before else None))
        return rows[: p["limit"]]

    def _contact_history(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        read = [(e, name, closed) for e, name, closed in self._contacts(p["lane_id"], p) if self._in(e, p) and p.get("sensor_id") in (None, name)]
        read.sort(key=lambda row: (row[0].at, row[0].id), reverse=True)
        return [(e.session, name, closed, e.ms) for e, name, closed in read[: p["limit"]]]

    def _maintenance(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        def row(e: Entry) -> tuple[Any, ...]:
            step = (e.data.get("procedure_id"), e.data.get("step_id"))
            after = sorted((t for t in self._of("verification") if e.kind == "step" and (t.session, t.lane, t.data["code"]) == (e.session, e.lane, e.data["code"]) and t.ms >= e.ms), key=lambda t: (t.ms, t.id))
            return (e.session, e.lane, "step" if e.kind == "step" else "restart_test", e.data["code"], *step, self.parts.get(step), "done" if e.kind == "step" else e.data["status"], e.ms,  # type: ignore[arg-type]
                    *((after[0].data["status"], after[0].ms) if after else (None, None)))
        chosen = [e for e in self._of("step", "verification") if self._in(e, p) and p.get("code") in (None, e.data["code"]) and p.get("kind") in (None, row(e)[2]) and p.get("component_id") in (None, row(e)[6])]
        return [row(e) for e in self._newest(chosen, p["limit"])]

    def _cycle_times(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        rows = []
        for lane in range(1, LANES + 1):
            done = [e for e in self._of("cycle") if e.lane == lane and self._in(e, p)]
            whole = sorted(e.data["duration_ms"] for e in done)
            cut = sum(e.lane == lane and self._in(e, p) for e in self._of("cycle_stopped"))
            if whole or cut:
                n = len(whole)
                rows.append((lane, n, rounded(Fraction(sum(whole), n)) if n else None, rounded(Fraction(whole[(n - 1) // 2] + whole[n // 2], 2)) if n else None, whole[-1] if n else None, cut,
                             *((last.data["duration_ms"], last.at) if (last := next(iter(self._newest(done, 1)), None)) is not None else (None, None))))
        return sorted(rows, key=lambda row: (row[2] is None, -(row[2] or 0), row[0]))

    def _reliability(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        chosen = self._chosen(p)
        total = sum(ms for _, ms in chosen.values())
        rows = []
        for lane in range(1, LANES + 1):
            if p.get("lane_id") not in (None, lane):
                continue
            down = times = 0
            for name, (_, end) in chosen.items():
                since: int | None = None
                for change in sorted((e for e in self._of("state") if e.lane == lane and e.session == name), key=lambda e: (e.ms, e.id)):
                    # A machine is not back in service before it has cleared.
                    stops = change.data["to"] in self.stopped or change.data["to"] == "clearing"
                    if stops and since is None:
                        since, times = change.ms, times + 1
                    elif not stops and since is not None:
                        down, since = down + change.ms - since, None
                down += end - since if since is not None else 0
            cycles = sum(e.lane == lane and e.session in chosen for e in self._of("cycle"))
            faults = [f for f in self._of("fault") if f.lane == lane and f.session in chosen]
            repaired = [(f, self.fixed[f.session, f.id]) for f in faults if (f.session, f.id) in self.fixed]
            timed = [(done - f.ms, f) for f, done in repaired if not self._stops_again(f, done)]
            slowest = max(timed, key=lambda pair: (pair[0], pair[1].at, pair[1].id)) if timed else None
            rows.append((lane, len(chosen), cycles, len(faults), len(repaired), rounded(Fraction(100 * len(faults), cycles), 1) if cycles else None, rounded(Fraction(total, 3_600_000), 2), times,
                         rounded(100 * (1 - Fraction(down, total)), 1) if total else None, len(timed), rounded(Fraction(sum(ms for ms, _ in timed), 1000 * len(timed)), 1) if timed else None,
                         *((rounded(Fraction(slowest[0], 1000), 1), slowest[1].data["code"], slowest[1].at) if slowest is not None else (None, None, None))))
        return sorted(rows, key=lambda row: (row[5] is not None, row[5] or 0, row[0]))

    def _component_usage(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        groups: dict[tuple[int, str], dict[str, list[Entry]]] = defaultdict(lambda: defaultdict(list))
        for e in self._of("drive"):
            if self._in(e, p) and p.get("component_id") in (None, DRIVES[e.data["drive"]]):
                groups[e.lane, DRIVES[e.data["drive"]]][e.session].append(e)
        rows = []
        for (lane, drive), by_session in sorted(groups.items()):
            starts, ran, unended = 0, 0, 0
            for name, own in by_session.items():
                own.sort(key=lambda e: (e.ms, e.id))
                for n, e in enumerate(own):
                    if e.data["running"]:
                        starts += 1
                        if n + 1 < len(own) and own[n + 1].data["running"]:
                            unended += 1
                            continue
                        ran += (own[n + 1].ms if n + 1 < len(own) else self.sessions[name][1]) - e.ms
            every = [e for own in by_session.values() for e in own]
            rows.append((lane, drive, starts, rounded(Fraction(ran, 60_000), 1) if starts > unended else None, unended,
                         max((e.at for e in every if e.data["running"]), default=None), max((e.at for e in every if not e.data["running"]), default=None)))
        return rows

    def _events(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        def row(e: Entry) -> tuple[Any, ...]:
            if e.kind == "state":
                return (e.lane, "state", e.data["to"], e.ms)
            if e.kind == "fault":
                return (e.lane, "fault", e.data["code"], e.ms)
            part = self.parts.get((e.data.get("procedure_id"), e.data.get("step_id")))  # type: ignore[arg-type]
            return (e.lane, "step" if e.kind == "step" else "restart_test", part or e.data["code"], e.ms)
        return [row(e) for e in self._newest((e for e in self._of("state", "fault", "step", "verification") if self._in(e, p) and (not p.get("stopped_only") or e.kind == "state" and e.data["to"] in self.stopped)), p["limit"])]

    def _last_known_state(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        rows = []
        for lane in range(1, LANES + 1):
            found = self._newest((e for e in self._of("state") if e.lane == lane and self._in(e, p)), 1)
            rows += [(lane, found[0].data["to"], found[0].ms)] if found else []
        return rows

    def _history_span(self, p: dict[str, Any]) -> list[tuple[Any, ...]]:
        chosen = self._chosen(p)
        if not chosen:
            return [(0, None, None, None, None)]
        return [(len(chosen), min(start for start, _ in chosen.values()), max(start + timedelta(milliseconds=ms) for start, ms in chosen.values()), max(start for start, _ in chosen.values()), rounded(Fraction(sum(ms for _, ms in chosen.values()), 3_600_000), 2))]


# The columns of each query that ``Reference`` works out, in its order.
COLUMNS: dict[str, tuple[str, ...]] = {
    "faults": ("session_id", "lane_id", "code", "sim_ms", "resolved_sim_ms", "stopped_between"),
    "fault_counts": ("lane_id", "code", "stops", "still_open", "first_at", "last_at", "sessions"),
    "recurring_faults": ("lane_id", "stops", "different_codes", "repeats", "most_common_code", "most_common_stops"),
    "before_stop": ("kind", "subject", "what", "seconds_from_stop"),
    "contact_activity": ("sensor_id", "closed", "changed_ms", "changes", "stop_ms", "seconds_quiet_before_stop", "closed_at_stop"),
    "contact_history": ("session_id", "sensor_id", "closed", "sim_ms"),
    "maintenance": ("session_id", "lane_id", "kind", "code", "procedure_id", "step_id", "component_id", "result", "sim_ms", "next_test", "next_test_ms"),
    "cycle_times": ("lane_id", "cycles", "mean_ms", "median_ms", "longest_ms", "cut_short", "last_ms", "last_at"),
    "reliability": ("lane_id", "sessions", "cycles", "stops_with_code", "repaired", "stops_per_100_cycles", "simulated_hours", "times_out_of_service", "percent_in_service", "timed_repairs", "mean_repair_s",
                    "longest_repair_s", "longest_repair_code", "longest_repair_at"),
    "component_usage": ("lane_id", "component_id", "starts", "minutes_running", "open_runs", "last_started_at", "last_stopped_at"),
    "events": ("lane_id", "kind", "subject", "sim_ms"),
    "last_known_state": ("lane_id", "state", "sim_ms"),
    "history_span": ("sessions", "first_at", "last_at", "newest_began", "simulated_hours"),
}


def same(tool: str, rows: Sequence[dict[str, Any]], expected: Sequence[tuple[Any, ...]]) -> bool:
    """Whether the database returned what the reference worked out, in the same order."""
    def alike(one: Any, other: Any) -> bool:
        if isinstance(one, datetime) and isinstance(other, datetime):
            return abs((one - other).total_seconds()) < 0.002
        if isinstance(one, Decimal | int | float) and isinstance(other, Decimal | int | float) and not isinstance(one, bool):
            return Decimal(str(one)) == Decimal(str(other))
        return one == other or str(one) == str(other)
    return len(rows) == len(expected) and all(alike(row[name], value) for row, values in zip(rows, expected, strict=True) for name, value in zip(COLUMNS[tool], values, strict=True))
