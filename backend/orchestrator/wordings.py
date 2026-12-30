"""Turns database rows, live readings and the game's snapshot into sentences.

The language model reads these lines and so does the check of its answer, which compares every number
with them. Sums are worked out here, because a model that adds up rows gets it wrong now and then.
Times are those of the computer the service runs on.
"""

from __future__ import annotations

import re
from collections import Counter
from collections.abc import Callable, Iterable, Mapping, Sequence
from datetime import datetime
from typing import Any

from backend.db.migrate import LANES
from backend.diagnostics.registry import DataRegistry
from backend.intelligence.queries import Result
from backend.schemas.models import AssistantContext
from backend.telemetry.catalog import DRIVES
from backend.telemetry.live import Moment
from backend.telemetry.models import LaneLive

Row = Mapping[str, Any]
# A sentence that names a class of the simulator explains nothing to a player.
_OF_THE_PROGRAM = re.compile(r"\bNexgenCycle\b")


def when(at: datetime, now: datetime) -> str:
    """"2026-12-23 22:10:05 (12 min ago)"."""
    local = at.astimezone(now.tzinfo)
    return f"{local:%Y-%m-%d %H:%M:%S} ({ago((now - local).total_seconds())})"


def ago(seconds: float) -> str:
    if seconds < 90:
        return f"{max(0, round(seconds))} s ago"
    for size, name in ((86400, "day"), (3600, "h"), (60, "min")):
        if seconds >= 2 * size or name == "min":
            count = round(seconds / size)
            return f"{count} {name}{'s' if name == 'day' else ''} ago"
    return ""


def span(ms: float) -> str:
    """A length of time: "4.2 s", "2 min 14 s", "3 h 5 min"."""
    seconds = ms / 1000.0
    if seconds < 60:
        return f"{seconds:.1f} s"
    whole = round(seconds)
    return f"{whole // 60} min {whole % 60} s" if whole < 3600 else f"{whole // 3600} h {whole % 3600 // 60} min"


def count(n: int, one: str, many: str = "") -> str:
    return f"{n} {one if n == 1 else many or one + 's'}"


def listed(names: Iterable[str]) -> str:
    *most, last = list(names) or ["none"]
    return f"{', '.join(most)} and {last}" if most else last


def in_order(what: str, ends: str, values: Mapping[int | str, float], unit: str = "") -> list[str]:
    """"Stops per 100 cycles, from most to fewest: lane 2 (13.7), lane 1 (9.7)."

    A model reads an order off a table wrongly now and then. checks.py compares every ranking in an answer with these lines.
    """
    if len(values) < 2:
        return []
    shown = sorted(values.items(), key=lambda pair: (-pair[1], str(pair[0])))
    return [f"{what}, from {ends}: {', '.join(f'{name if isinstance(name, str) else f"lane {name}"} ({round(value, 2):.10g}{unit})' for name, value in shown)}."]


def apart(what: str, values: Mapping[int | str, float], unit: str = "") -> list[str]:
    """"Stops with an error code: lane 4 has 26 more than lane 3." Who compares two lanes wants the difference, and a model must not work it out itself."""
    if len(values) != 2:
        return []
    (first, most), (last, least) = sorted(values.items(), key=lambda pair: -pair[1])
    return [f"{what}: lane {first} has {round(most - least, 2):.10g}{unit} more than lane {last}." if round(most - least, 2) else f"{what}: lane {first} and lane {last} have the same."]


# As a session begins every contact is read once. That is no change.
BEGINS_MS = 1000


class Wordings:
    def __init__(self, registry: DataRegistry) -> None:
        self._registry = registry
        self._states = {state["state_id"]: state for state in registry.machine_states.get("states", [])}
        self._short = {switch["component_id"]: str(switch["switch_id"]).upper() if len(str(switch["switch_id"])) <= 3 else "" for switch in registry.machine_states.get("switches", [])}

    # ------------------------------------------------------------------ names

    def part(self, component_id: str) -> str:
        return self._registry.display_name(component_id)

    def contact(self, component_id: str) -> str:
        short = self._short.get(component_id, "")
        name = self.part(component_id)
        return f"switch {short} ({name})" if short and f"{short}" not in name.replace("(", " ").replace(")", " ").split() else name

    def state(self, state_id: str) -> str:
        return str(self._states[state_id]["display_name"]) if state_id in self._states else state_id.replace("_", " ")

    def meaning(self, state_id: str) -> str:
        """What a machine state stands for in the simulator, in the simulator's own words. No manual describes these states so."""
        described = str(self._states[state_id]["description"]) if state_id in self._states else ""
        told = " ".join(sentence for sentence in re.split(r"(?<=\.) ", described) if not _OF_THE_PROGRAM.search(sentence))
        return f"\"{self.state(state_id)}\": {told}" if told else ""

    def code(self, code: str) -> str:
        info = self._registry.error_codes.get(code)
        return f"error code {code} ({self.title(code)})" if info is not None else f"{code} on the display"

    def title(self, code: str) -> str:
        """The code's name without the explanation that follows it in the registry."""
        title = self._registry.error_codes[code].title.partition(":")[0]
        return title if title.count("(") == title.count(")") else title.rpartition(" (")[0]

    def watched(self, code: str) -> list[tuple[str, str]]:
        """The contacts that a code reacts to in the simulator, each with a sentence. This is a rule of the simulator, not a reading."""
        return [(on.component_id, f"In the simulator, {self.code(code)} comes when {self.contact(on.component_id)} is {on.value}.")
                for on in self._registry.error_codes[code].sensor_conditions if on.field == "sensor_state"]

    def step(self, procedure_id: str | None, step_id: str | None) -> str:
        procedure = self._registry.procedures.get(procedure_id or "")
        return next((step.description for step in procedure.steps if step.step_id == step_id), "") if procedure is not None else ""

    # ------------------------------------------------------------------ rows of the history

    def rows(self, result: Result, now: datetime, lanes: Sequence[int] = ()) -> list[str]:
        """The rows as sentences, only those of ``lanes`` when given."""
        rows = [row for row in result.rows if not lanes or row.get("lane_id") in (None, *lanes)]
        writer: Callable[[list[dict[str, Any]], datetime], list[str]] = getattr(self, f"_{result.tool}")
        lines = writer(rows, now)
        if len(lanes) == 2:
            lines += self._apart(result.tool, rows, lanes, str(result.params.get("code") or ""))
        if result.tool == "fault_counts":
            # Every one of these lanes was counted, so one without a row had no stop.
            counted = [result.params["lane_id"]] if result.params.get("lane_id") else list(lanes) or list(range(1, LANES + 1))
            lines = self._codes_in_order(rows, counted, bool(result.params.get("code"))) + lines
        if result.truncated and "limit" in result.params:
            # checks.py lets nobody tell these counts as a total.
            newest = f"among the newest {result.params['limit']} entries:"
            lines = [line.replace("all entries found:", newest, 1).replace("All entries found:", newest.capitalize(), 1) for line in lines]
            lines.insert(0, f"Only the newest {result.params['limit']} entries were looked at. There may be more, so nothing here is a total.")
        return lines

    @staticmethod
    def _apart(tool: str, rows: list[dict[str, Any]], lanes: Sequence[int], code: str) -> list[str]:
        """How far the two lanes in question are apart."""
        def column(name: str, of: float = 1.0) -> dict[int | str, float]:
            return {row["lane_id"]: float(row[name]) / of for row in rows if row[name] is not None}

        if tool == "fault_counts":
            return apart(f"Stops with {f'error code {code}' if code else 'an error code'}", {lane: float(sum(row["stops"] for row in rows if row["lane_id"] == lane)) for lane in lanes})
        if tool == "cycle_times":
            return [*apart("Average cycle time", column("mean_ms", 1000.0), " s"), *apart("Completed cycles", column("cycles"))]
        if tool == "reliability":
            return [*apart("Stops with an error code", column("stops_with_code")), *apart("Stops per 100 cycles", column("stops_per_100_cycles")), *apart("Time in service", column("percent_in_service"), " percentage points")]
        return []

    @staticmethod
    def _summed(rows: list[dict[str, Any]], told: Callable[[list[dict[str, Any]]], str]) -> list[str]:
        """How many of each kind were found. It stands first, so that nobody has to count."""
        lanes = sorted({row["lane_id"] for row in rows}) if len(rows) > 1 else []
        return [f"Lane {lane}, all entries found: {told([row for row in rows if row['lane_id'] == lane])}." for lane in lanes]

    def _faults(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = self._summed(rows, lambda own: f"{count(len(own), 'stop')}, {listed(f'{n} with error code {code}' for code, n in Counter(row['code'] for row in own).items())}")
        for row in rows:
            mended = f"proven repaired after {span(row['resolved_sim_ms'] - row['sim_ms'])}{', with another stop of the lane in between' if row['stopped_between'] else ''}" \
                if row["resolved_sim_ms"] is not None else "not proven repaired"
            lines.append(f"{when(row['recorded_at'], now)}: lane {row['lane_id']} stopped with {self.code(row['code'])}; {mended}.")
        return lines

    def _fault_counts(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        if not rows:
            return []
        lines = [f"Lane {row['lane_id']}: {count(row['stops'], 'stop')} with {self.code(row['code'])}, {row['still_open']} not proven repaired, last {when(row['last_at'], now)}."
                 for row in rows]
        by_lane: dict[int, int] = {}
        for row in rows:
            by_lane[row["lane_id"]] = by_lane.get(row["lane_id"], 0) + row["stops"]
        for lane, stops in sorted(by_lane.items()):
            here = [row for row in rows if row["lane_id"] == lane]
            if len(here) > 1:
                newest = max(here, key=lambda row: row["last_at"])
                lines += [f"Lane {lane} together: {count(stops, 'stop')} with an error code.", f"The last of them on lane {lane} was {self.code(newest['code'])}, {when(newest['last_at'], now)}."]
        if len(by_lane) > 1:
            lines.append(f"All these lanes together: {count(sum(by_lane.values()), 'stop')}.")
        return lines

    @staticmethod
    def _codes_in_order(rows: list[dict[str, Any]], lanes: Sequence[int], one_code: bool) -> list[str]:
        """Which lane and which code comes first."""
        if not rows:
            return []
        stops: Counter[tuple[int, str]] = Counter({(row["lane_id"], row["code"]): row["stops"] for row in rows})
        codes = list(dict.fromkeys(row["code"] for row in rows))
        lines = [] if one_code else in_order("Stops with an error code", "most to fewest", {lane: sum(stops[lane, code] for code in codes) for lane in lanes})
        for code in codes:
            if one_code or sum(stops[lane, code] > 0 for lane in lanes) > 1:
                lines += in_order(f"Stops with error code {code}", "most to fewest", {lane: stops[lane, code] for lane in lanes})
        for lane in lanes:
            lines += in_order(f"Error codes on lane {lane}", "most to fewest stops", {code: stops[lane, code] for code in codes if stops[lane, code]})
        if len(lanes) > 1 and not one_code:
            lines += in_order("Error codes on all these lanes together", "most to fewest stops", {code: sum(stops[lane, code] for lane in lanes) for code in codes})
        return lines

    def _recurring_faults(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = []
        for row in rows:
            if not row["stops"]:
                lines.append(f"Lane {row['lane_id']}: no stop with an error code.")
                continue
            lines.append(f"Lane {row['lane_id']}: {count(row['stops'], 'stop')} with {count(row['different_codes'], 'different code')}, {count(row['repeats'], 'repeat')} of a code seen before; "
                         f"most often {self.code(row['most_common_code'])}, {count(row['most_common_stops'], 'time')}.")
        return in_order("Repeats of a code seen before", "most to fewest", {row["lane_id"]: row["repeats"] for row in rows}) + lines

    def _before_stop(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        if not rows:
            return []
        lines = [f"The last stop was at {when(rows[0]['stop_at'], now)}, state \"{rows[0]['stop_state']}\". What was recorded around it, oldest first:"]
        for row in rows:
            seconds = float(row["seconds_from_stop"])
            at = "at the stop" if seconds == 0 else f"{abs(seconds):.2f} s {'before' if seconds < 0 else 'after'}"
            name = {"contact": self.contact(row["subject"]), "drive": f"drive {self.part(row['subject'])}", "state": f"machine state \"{row['name']}\"",
                    "fault": self.code(row["subject"])}[row["kind"]]
            lines.append(f"{at}: {name} {row['what']}.")
        return lines

    def _contact_activity(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = []
        for row in rows:
            changed = f"{count(row['changes'], 'change')} recorded in this session, the last one {when(row['changed_at'], now)}" if row["changes"] \
                else "it never changed in this session" if row["changed_ms"] < BEGINS_MS else f"it {'closed' if row['closed'] else 'opened'} {when(row['changed_at'], now)}, its only change in this session"
            quiet, name, now_is, then = row["seconds_quiet_before_stop"], self.contact(row["sensor_id"]), "closed" if row["closed"] else "open", row["closed_at_stop"]
            still = "" if quiet is None or not row["changes"] else f"it had not changed for {f'{float(quiet):.2f} s' if quiet < 10 else span(float(quiet) * 1000.0)}"
            if then is None or then == row["closed"]:
                lines.append(f"{name}: {now_is} at its last reading{'' if then is None else ' and at the last stop'}; {changed}{f'; at the last stop {still}' if still else ''}.")
            else:
                lines += [f"{name}: {now_is} at its last reading; {changed}.", f"{name}, at the last stop: {'closed' if then else 'open'}{f', and {still}' if still else ''}."]
        return lines

    def _contact_history(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        changes = Counter((row["sensor_id"], row["closed"]) for row in rows)
        parts = dict.fromkeys(row["sensor_id"] for row in rows)
        summed = [f"All entries found: {'; '.join(f'{self.contact(part)} closed {count(changes[part, True], "time")} and opened {count(changes[part, False], "time")}' for part in parts)}."] if len(rows) > 1 else []
        return summed + [f"{when(row['recorded_at'], now)}: {self.contact(row['sensor_id'])} {'closed' if row['closed'] else 'opened'}." for row in rows]

    def _maintenance(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        def told(own: list[dict[str, Any]]) -> str:
            results = Counter(row["result"] for row in own if row["kind"] == "restart_test")
            tests = [f"{count(results.total(), 'restart test')} ({listed(f'{n} {result}' for result, n in results.items())})"] if results else []
            return listed([*tests, *([count(len(own) - results.total(), "repair step")] if len(own) > results.total() else [])])

        lines = self._summed(rows, told)
        for row in rows:
            about = f" for {self.code(row['code'])}" if row["code"] else ""
            if row["kind"] == "restart_test":
                lines.append(f"{when(row['recorded_at'], now)}: lane {row['lane_id']}, restart test{about}: {row['result']}.")
            else:
                did = self.step(row["procedure_id"], row["step_id"])
                then = f"The next restart test for it {row['next_test']} at {when(row['next_test_at'], now)}." if row["next_test"] else "No restart test for it followed."
                lines.append(f"{when(row['recorded_at'], now)}: lane {row['lane_id']}, repair step on the {self.part(row['component_id'])}{about}: {did or 'done.'} {then}")
        return lines

    def _cycle_times(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = []
        for row in rows:
            if row["cycles"]:
                lines.append(f"Lane {row['lane_id']}: {count(row['cycles'], 'completed cycle')}, on average {float(row['mean_ms']) / 1000:.2f} s, median {float(row['median_ms']) / 1000:.2f} s, "
                             f"longest {row['longest_ms'] / 1000:.2f} s, which ended {when(row['longest_at'], now)}; {count(row['cut_short'], 'cycle')} cut short by a stop. The last completed cycle took {row['last_ms'] / 1000:.2f} s and ended {when(row['last_at'], now)}.")
            else:
                lines.append(f"Lane {row['lane_id']}: no completed cycle; {count(row['cut_short'], 'cycle')} cut short by a stop.")
        done = [row for row in rows if row["cycles"]]
        if len(done) > 1:
            lines.append(f"All these lanes together: {count(sum(row['cycles'] for row in done), 'completed cycle')}.")
        return [*in_order("Average cycle time", "longest to shortest", {row["lane_id"]: round(float(row["mean_ms"]) / 1000, 2) for row in done}, " s"),
                *in_order("Longest single cycle", "longest to shortest", {row["lane_id"]: round(row["longest_ms"] / 1000, 2) for row in done}, " s"),
                *in_order("Completed cycles", "most to fewest", {row["lane_id"]: row["cycles"] for row in done}), *lines]

    def _reliability(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = []
        for row in rows:
            rate = f"{float(row['stops_per_100_cycles']):g} stops per 100 cycles" if row["stops_per_100_cycles"] is not None else "no completed cycle to compare with"
            repair = f"; a proven repair took {float(row['mean_repair_s']):g} s on average and {float(row['longest_repair_s']):g} s at the longest ({self.code(row['longest_repair_code'])}, stopped at " \
                     f"{when(row['longest_repair_at'], now)})" if row["mean_repair_s"] is not None else ""
            service = f", in service {float(row['percent_in_service']):g} % of the time" if row["percent_in_service"] is not None else ""
            lines.append(f"Lane {row['lane_id']}: {count(row['cycles'], 'cycle')}, {count(row['stops_with_code'], 'stop')} with an error code ({rate}), {row['repaired']} proven repaired, "
                         f"{count(row['times_out_of_service'], 'time')} out of service{service}{repair}.")
        if rows:
            lines.append(f"Based on {count(rows[0]['sessions'], 'recorded session')} with {float(rows[0]['simulated_hours']):g} simulated hours.")
            if left_out := sum(row["repaired"] - row["timed_repairs"] for row in rows):
                lines.append(f"The time of a repair runs from the stop to the restart test that passed. {count(left_out, 'proven repair')} with another stop of the lane in between {'is' if left_out == 1 else 'are'} left out of these times.")

        def column(name: str) -> dict[int | str, float]:
            return {row["lane_id"]: float(row[name]) for row in rows if row[name] is not None}

        rates = column("stops_per_100_cycles")
        first = in_order("Stops per 100 cycles", "most to fewest", rates)
        if first and len(set(rates.values())) == len(rates):
            first.append(f"By that, lane {min(rates, key=lambda lane: rates[lane])} is the most reliable and lane {max(rates, key=lambda lane: rates[lane])} the least reliable.")
        return [*first, *in_order("Stops with an error code", "most to fewest", column("stops_with_code")), *in_order("Time in service", "most to least", column("percent_in_service"), " %"),
                *in_order("Average time until a repair was proven", "longest to shortest", column("mean_repair_s"), " s"),
                *in_order("Longest single repair", "longest to shortest", column("longest_repair_s"), " s"), *in_order("Proven repairs", "most to fewest", column("repaired")), *lines]

    def _component_usage(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        lines = []
        for row in rows:
            last = [f"last {what} {when(row[name], now)}" for what, name in (("started", "last_started_at"), ("stopped", "last_stopped_at")) if row[name] is not None]
            lines.append(f"Lane {row['lane_id']}: the {self.part(row['component_id'])} drive started {count(row['starts'], 'time')} and ran {'at least ' if row.get('open_runs') else ''}{float(row['minutes_running'] or 0):g} minutes; {', '.join(last)}.")
            if row.get("open_runs"):
                lines.append(f"The end of {count(row['open_runs'], 'run')} of these is not recorded on lane {row['lane_id']}, so that time is not in the minutes and the total is a little higher.")
        if rows:
            lines.append(f"Runs are recorded for five drives only: {listed(self.part(part) for part in DRIVES.values())}. They tell how often and how long a drive ran, and nothing about its condition.")
        if len(rows) > 1 and len({row["component_id"] for row in rows}) == 1:
            lines.append(f"All these lanes together: {count(sum(row['starts'] for row in rows), 'start')}.")
            return [*in_order("Starts", "most to fewest", {row["lane_id"]: row["starts"] for row in rows}),
                    *in_order("Minutes running", "most to fewest", {row["lane_id"]: float(row["minutes_running"] or 0) for row in rows}), *lines]
        return lines

    def _events(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        def told(own: list[dict[str, Any]]) -> str:
            return listed(f"state \"{name}\" {count(times, 'time')}" for name, times in Counter(row["name"] for row in own).most_common())

        # States alone come when only the stops were asked for. In the whole log their number tells nothing.
        lines = self._summed(rows, told) if rows and all(row["kind"] == "state" for row in rows) else []
        for row in rows:
            what = {"state": f"state \"{row['name']}\"", "fault": self.code(row["subject"]), "step": f"repair step on the {row['name']}",
                    "restart_test": f"restart test {row['name']}"}.get(row["kind"], row["kind"])
            lines.append(f"{when(row['recorded_at'], now)}: lane {row['lane_id']}: {what}.")
        return lines

    def _last_known_state(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        return [f"Lane {row['lane_id']} was last recorded as \"{row['state_name']}\" at {when(row['recorded_at'], now)}. No later change of its state is recorded." for row in rows]

    def _history_span(self, rows: list[dict[str, Any]], now: datetime) -> list[str]:
        if not rows or not rows[0]["sessions"]:
            return ["Nothing is recorded for this."]
        row = rows[0]
        return [f"The recorded history covers {count(row['sessions'], 'session')} with {float(row['simulated_hours']):g} simulated hours, from {when(row['first_at'], now)} to {when(row['last_at'], now)}.",
                f"The newest session began at {when(row['newest_began'], now)}. Nothing is recorded between two sessions."]

    # ------------------------------------------------------------------ live telemetry

    def live(self, lane: LaneLive, moment: Moment, contacts: bool = True) -> list[str]:
        lines = [f"Lane {lane.lane}: state \"{self.state(lane.state)}\"; the display {self._display(lane.display)}.{self._light(lane.state, lane.display, lane.case_open)}"]
        if lane.drives:
            lines += [f"Drives {'running' if wanted else 'at rest'}: {listed(self.part_of_drive(name) for name, on in lane.drives.items() if on == wanted)}." for wanted in (True, False)]
            if not any(lane.drives.values()):
                lines.append("So nothing is driven at this moment, whatever the name of the state says.")
        if contacts and lane.contacts:
            lines += self.contacts(lane.contacts)
        lines.append(f"The pinsetter is {'isolated' if lane.isolated else 'not isolated'}.")
        if lane.case_open:
            lines.append(f"A repair case is open{f' for {self.code(lane.case_code)}' if lane.case_code else ''}; restart test: {self._tested(lane.verification)}.")
        mean = f", on average {lane.mean_cycle_ms / 1000:.2f} s each" if lane.mean_cycle_ms > 0 else ""
        lines.append(f"In this session so far: {count(lane.cycles, 'completed cycle')}{mean}, {count(lane.stops, 'stop')} with an error code, in service {lane.availability * 100:.1f} % of the time.")
        if moment.paused:
            lines.append("The simulation is paused.")
        elif moment.rate != 1.0:
            lines.append(f"The simulation runs at {moment.rate:g} times normal speed.")
        return lines

    def overview(self, moment: Moment) -> list[str]:
        """How every machine stands now, a line for each lane."""
        return [f"Lane {number}: {self.standing(lane.state, lane.display, lane)}{' A repair is open there.' if lane.case_open else ''}" for number, lane in sorted(moment.lanes.items())]

    def standing(self, state: str, display: str, lane: LaneLive | None = None) -> str:
        """In one line how a machine stands, for an answer that is about something else."""
        running = listed(self.part_of_drive(name) for name, on in lane.drives.items() if on) if lane is not None else ""
        drives = "" if lane is None or not lane.drives else f" Drives running: {running}." if running else " No drive is running."
        return f"State \"{self.state(state)}\"; the display {self._display(display)}.{drives}"

    def part_of_drive(self, drive: str) -> str:
        return self.part(DRIVES[drive]) if drive in DRIVES else drive

    def contacts(self, readings: Mapping[str, Any]) -> list[str]:
        closed = [self.contact(cid) for cid, state in readings.items() if state in (True, "closed")]
        opened = [self.contact(cid) for cid, state in readings.items() if state in (False, "open")]
        return [f"Closed contacts: {listed(closed)}.", f"Open contacts: {listed(opened)}."]

    @staticmethod
    def _tested(status: str) -> str:
        return {"none": "not made yet", "pending": "running, no result yet", "passed": "passed", "failed": "failed"}.get(status, status)

    @staticmethod
    def _light(state: str, shown: str, open_case: bool = False) -> str:
        """The CPU stop turns the red trouble light on, and it goes off once the machine runs without a code (lane_simulation.gd). Nothing is said where that does not settle it."""
        return " The red trouble light is on." if state == "stopped_fault" and shown else " The red trouble light is off." if not shown and not open_case and state != "stopped_fault" else ""

    def _display(self, shown: str) -> str:
        if not shown:
            return "is blank"
        return f"shows {shown} ({self.title(shown)})" if shown in self._registry.error_codes else f"shows {shown}"

    # ------------------------------------------------------------------ the game's snapshot

    def snapshot(self, context: AssistantContext) -> list[str]:
        """What the player can see and has done at the machine. Causes only as far as the snapshot names them."""
        safety = context.safety
        lines = [f"Machine state: \"{self.state(context.machine_state)}\". The display {self._display(context.displayed_code)}. The trouble light is {'on' if context.trouble_light else 'off'}."]
        lines += self.contacts(context.sensor_readings)
        power = "the main power switch is off" + (" and locked out" if safety.main_power_locked_out else ", not locked out") if safety.main_power_off else "the main power switch is on"
        lines.append(f"The pinsetter is {'isolated' if safety.isolated else 'not isolated'}: the mechanic's stop switch is {'off' if safety.mechanic_stop_switch_off else 'on'}, STOP/RUN is at "
                     f"{'STOP' if safety.stop_run_at_stop else 'RUN'}, {power}, the Nexgen box has {'no power' if safety.nexgen_power_off else 'power'}.")
        for seen in context.inspected_components:
            found = [f"{name.replace('_', ' ')}: {value}" for name, value in seen.observed.model_dump(exclude_none=True).items()]
            lines.append(f"The player inspected the {self.part(seen.component_id)}: {', '.join(found).replace('_', ' ') or 'nothing found'}.")
        for ref, words in ((context.confirmed_root_cause, "The game has confirmed the cause"), (context.revealed_fault, "The player let the game reveal the fault")):
            cause = self._registry.cause(ref.code, ref.cause_id) if ref is not None else None
            if cause is not None and ref is not None:
                lines.append(f"{words}: {cause.description}")
        if context.confirmed_root_cause is None and context.suspected_causes:
            lines.append("Causes that are still possible after the inspections so far:")
            for suspect in context.suspected_causes:
                cause = self._registry.cause(suspect.code, suspect.cause_id)
                if cause is not None:
                    lines.append(f"- {cause.description} (parts: {listed(self.part(cid) for cid in suspect.component_ids)})")
        done = [self.step(step.procedure_id, step.step_id) for step in context.completed_steps]
        if done:
            lines.append("Repair steps the player has completed: " + " ".join(done))
        if context.displayed_code or context.verification_status != "none" or done or context.inspected_components:
            # On a machine that runs, "not made yet" would read as if its last repair had never been proven.
            lines.append(f"Restart test: {self._tested(context.verification_status)}.")
        if context.selected_tool:
            lines.append(f"The player holds the {context.selected_tool.replace('_', ' ')}.")
        return lines
