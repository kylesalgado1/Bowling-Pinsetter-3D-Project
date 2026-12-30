"""Collects what can answer a question: live readings, fixed queries, pages of the manuals, data files.

``plan`` holds the routing table of the project brief. General and error code questions go to the
manuals, questions about the present to live telemetry, questions about the past and about maintenance
to the database, and troubleshooting and recurring faults to both.
"""

from __future__ import annotations

import logging
import re
from collections.abc import Sequence
from dataclasses import dataclass, field, replace
from datetime import datetime
from typing import Any

import psycopg

from backend.db.database import DatabaseUnavailable
from backend.db.migrate import LANES, sensor_rows
from backend.diagnostics.registry import CitationRef, DataRegistry, StepInfo
from backend.documents.contents import MANUALS as SHORT
from backend.documents.library import SIMULATED_MODEL
from backend.documents.search import Found, Search
from backend.intelligence.queries import TOOLS, Intelligence
from backend.orchestrator.evidence import MORE_THERE, NO_SUCH_MANUAL, READ_IT_THERE, WEAK, Evidence, Fence, Place, Source
from backend.orchestrator.question import Kind, Reading
from backend.orchestrator.subject import Subject, concerns
from backend.orchestrator.wish import MANUALS
from backend.orchestrator.wordings import Wordings, listed, when
from backend.retrieval.fact_chunks import fact_chunks
from backend.telemetry.catalog import DRIVES
from backend.telemetry.live import Moment
from backend.telemetry.models import LaneLive

logger = logging.getLogger("bowlingsim.backend.orchestrator.gather")

ROUTES: dict[Kind, tuple[str, ...]] = {
    "explain": ("manuals",), "code": ("manuals",), "lookup": ("manuals",),
    "status": ("live",), "history": ("history",), "maintenance": ("history",),
    "troubleshoot": ("live", "history", "manuals"), "recurring": ("history", "manuals"),
    "limits": ("limits", "manuals"), "about": ("limits",),
}

MAX_LINES = 40
# Who asks "how many" gets a count over all rows, of which the newest are shown.
MAX_ROWS = 200
PASSAGES = 6
MAX_CALLS = 8
# Below this share of the question's words a passage has nothing to do with it.
NOTHING = 0.2

# A sentence that names a class of the simulator is not the manual's, although the entry cites a page.
_OF_THE_PROGRAM = re.compile(r"\bNexgenCycle\b")

CANNOT = ("This assistant reads, explains and shows things on the screen. It cannot clear an error, reset, start or stop a machine, repair or adjust a part, change a setting or switch off a "
          "safety device. In the simulator only the player does that, at the machine and with the tools, and a restart test decides whether a repair worked.")
SAFETY = ("Safety devices such as the interlocks, the safety photo sensor, the mechanic's stop switch and the lockout stay in force. This assistant gives no way around them.")
CAN = ("This assistant answers from the Brunswick manuals that are loaded, from the live readings of the four machines and from the recorded history: what a part does, what an error code means, "
       "what a machine shows now, what happened before a stop, how often a code came back, when a part was serviced. It can also mark parts, sensors and possible causes in the hall, and open a page of a manual, "
       "the card of a part, the timeline of a sensor and the panels of a lane.")

_TITLES = {
    "faults": "Stops with an error code", "fault_counts": "Number of stops", "recurring_faults": "Codes that came back", "before_stop": "Before the last stop",
    "contact_activity": "Contacts and their last changes", "contact_history": "Changes of a contact", "maintenance": "Repair steps and restart tests",
    "cycle_times": "Cycle times", "reliability": "Reliability", "component_usage": "Use of a drive", "events": "Log", "last_known_state": "Last recorded state",
    "history_span": "What the recorded history covers",
}  # fmt: skip
_NOTHING_FOUND = {
    "faults": "No stop with an error code is recorded", "fault_counts": "No stop with an error code is recorded", "before_stop": "No stop is recorded",
    "contact_activity": "No contact reading is recorded", "contact_history": "No contact change is recorded", "maintenance": "No repair step and no restart test is recorded",
    "cycle_times": "No machine cycle is recorded", "component_usage": "No start of this drive is recorded", "events": "Nothing is recorded", "last_known_state": "No machine state is recorded",
}  # fmt: skip


# On how many pages the words of a search stand.
WORDS = "Words in the manuals"
ALL_LANES = "The four machines at the moment"
# Whoever asks what a manual says needs no machine. The model can still ask for one.
_OF_THE_MANUALS_ONLY = ("explain", "code", "lookup", "about")


class NoManuals(Exception):
    """The library is there, but nobody has put a manual into it."""


@dataclass(frozen=True)
class Call:
    tool: str
    params: dict[str, Any] = field(default_factory=dict)


@dataclass
class Gathered:
    # As it is after the look-up: "the last error" has become an error code.
    subject: Subject
    pieces: list[Evidence] = field(default_factory=list)
    # What could not be asked: "history", "manuals", "live", or "no_manuals" when none is loaded.
    missing: list[str] = field(default_factory=list)


def drives_of(parts: Sequence[str]) -> list[str]:
    return list(dict.fromkeys(drive for part in parts if (drive := drive_of(part)) is not None))


def drive_of(component_id: str) -> str | None:
    """The recorded drive that a motor, or the assembly it turns, belongs to."""
    family, _, name = component_id.partition(".")
    return next((part for part in DRIVES.values() if part.split(".")[0] == family), None) if name in ("motor", "assembly") else None


def plan(subject: Subject, sensors: frozenset[str], session: str | None) -> list[Call]:
    """The queries that a question needs."""
    reading = subject.reading
    has = reading.has
    span: dict[str, Any] = {"since": reading.period.since, "until": reading.period.until} if reading.period is not None else {}
    if reading.this_session and session is not None:
        span["session_id"] = session
    lanes = [{"lane_id": lane} for lane in subject.lanes if not subject.among_all] or [{}]
    code = {"code": subject.codes[0]} if len(subject.codes) == 1 else {}
    limit = {"limit": reading.limit} if reading.limit else {"limit": MAX_ROWS} if has("count") else {}
    one = [{"lane_id": lane} for lane in subject.lanes[:2]]
    asked = [part for part in subject.parts if part in sensors][:3]
    calls: list[Call] = []

    def add(tool: str, places: Sequence[dict[str, Any]], **params: Any) -> None:
        calls.extend(Call(tool, {**place, **params}) for place in places)

    if reading.kind == "status":
        for part in asked:
            add("contact_activity", one, sensor_id=part)
    elif reading.kind == "troubleshoot":
        add("faults", one, limit=3, **code, **span)
        if not reading.describes:
            add("before_stop", one, **code, **span)
        for part in asked:
            add("contact_activity", one, sensor_id=part)
        if subject.codes:
            add("fault_counts", [{}], **code)
    elif reading.kind == "recurring":
        if subject.codes or subject.lanes:
            add("fault_counts", lanes, **code, **span)
            add("faults", lanes, **code, **span, **({"limit": 10} | limit))
        else:
            add("recurring_faults", [{}], **span)
            add("fault_counts", [{}], **span)
    elif reading.kind == "maintenance":
        parts = [{"component_id": part} for part in subject.parts[:3]] or [{}]
        add("maintenance", [{**lane, **part} for lane in lanes for part in parts], **({} if subject.parts else code), **span, **({"limit": 10} | limit))
    elif reading.kind == "history":
        drives = drives_of(subject.parts)
        clock = reading.period is not None and reading.period.clock
        about_a_stop = has("before_stop") and not (has("log") and reading.period is not None) or has("sensor_failed")
        if about_a_stop:
            add("faults", one, limit=1, **code, **span)
            if has("sensor_failed"):
                add("contact_activity", one)
            add("before_stop", one, **({"seconds": min(120.0, reading.seconds)} if reading.seconds else {}), **code, **span)
        if has("usage") and (drives or not subject.parts):
            add("component_usage", [{**lane, **drive} for lane in lanes for drive in [{"component_id": drive} for drive in drives] or [{}]], **span)
        if has("reliability") or has("compare") and (subject.among_all or not has("stops")) and not has("cycles", "slow"):
            add("reliability", [{}], **span)
        if has("cycles", "slow") or has("compare") and not has("stops", "reliability"):
            add("cycle_times", [{}], **span)
        if has("count") and has("stops") or has("compare") and not about_a_stop and not has("cycles", "slow"):
            add("fault_counts", [{}] if len(lanes) > 1 else lanes, **code, **span)
        if has("when", "log", "last", "show", "changes") and asked:
            add("contact_history", [{**lane, "sensor_id": part} for lane in one for part in asked], **({"limit": 10} | limit), **span)
            # "Was last changed" can also mean that somebody replaced it.
            add("maintenance", [{**lane, "component_id": part} for lane in one for part in asked], limit=3)
        elif has("contacts") and not calls and one:
            add("contact_history" if clock else "contact_activity", one, **({"limit": 40} | span if clock else {}))
        if has("stops", "trouble") and not about_a_stop and all(call.tool in ("cycle_times", "contact_activity", "contact_history", "maintenance") for call in calls) and not (asked and calls):
            add("faults", lanes, **code, **span, **({"limit": 10} | limit))
        elif not calls or clock and not has("before_stop", "stops", "cycles", "slow", "usage", "reliability"):
            add("events", lanes, **span, **({"limit": 20} | limit))
    if calls and reading.kind in ("history", "recurring", "maintenance"):
        add("history_span", [{}], **{k: v for k, v in span.items() if k == "session_id"})
    return calls


class Gatherer:
    def __init__(self, registry: DataRegistry, intelligence: Intelligence, search: Search) -> None:
        self._registry = registry
        self._intelligence = intelligence
        self._search = search
        self.words = Wordings(registry)
        self.sensors = {row[0]: row for row in sensor_rows(registry)}
        self.watched = {code: self._behind(code) for code in registry.error_codes}
        self._states = {state["state_id"]: state for state in registry.machine_states.get("states", [])}

    def gather(self, subject: Subject, fence: Fence, moment: Moment, now: datetime) -> Gathered:
        got = self._gather(subject, fence, moment, now)
        if moment.known and not moment.stale and not subject.reading.to_the_program and subject.reading.kind not in _OF_THE_MANUALS_ONLY:
            got.pieces.append(self._all_lanes(moment))
        return got

    def _gather(self, subject: Subject, fence: Fence, moment: Moment, now: datetime) -> Gathered:
        got = Gathered(subject)
        kind = subject.reading.kind
        session = str(moment.session.id) if moment.session is not None else None
        if subject.reading.to_the_program:
            # The application refuses it in its own words. Nothing that could be looked up answers it.
            return got
        got.pieces += self._limits(subject)
        if subject.reading.unknown_lanes and not subject.lanes:
            return got
        if subject.unclear:
            # Any page would only be a guess. What the machine shows may help to ask back.
            self._present(subject, fence, moment, got)
            return got
        # Questions about a code need the machine only when it shows that code.
        shows_it = fence.policy is not None and bool(fence.policy.active_codes & set(subject.codes))
        if "live" in ROUTES[kind] or kind == "limits" or kind == "code" and shows_it or subject.reading.refers_to or subject.reading.of_the_stop or subject.reading.has("now") or self._in_repair(subject, moment):
            self._present(subject, fence, moment, got)
        calls = plan(subject, frozenset(self.sensors), session)
        # The note on what the records cover stands last and is never crowded out.
        calls = calls if len(calls) <= MAX_CALLS else [*calls[:MAX_CALLS - 1], calls[-1]]
        if kind == "status" and (not moment.known or moment.stale) and not self._here(subject, fence):
            calls.insert(0, Call("last_known_state"))
        if calls:
            self._history(calls, subject, moment, now, got)
        if subject.aside and subject.parts and not subject.codes:
            # The last stops of the lane belong to the answer only when they have to do with the part in question.
            got.pieces = [piece for piece in got.pieces if piece.tool != "faults" or any(concerns(self._registry, code, subject.parts) for code in piece.codes)]
        if not subject.codes and not subject.reading.unknown_codes and not subject.reading.describes and kind in ("troubleshoot", "recurring", "lookup", "history", "explain"):
            # "Why did lane 3 stop?" after it runs again: the newest code that was found is the one in question.
            newest = next((piece.leads_to for piece in got.pieces if piece.leads_to), "")
            # "Pins jammed in the distributor": a stop with a code of the table is not what was asked about.
            meant = newest in self._registry.error_codes and (not subject.reading.parts or subject.reading.has("the_stop") or concerns(self._registry, newest, subject.reading.parts))
            subject = got.subject = replace(subject, codes=(newest,)) if meant else subject
        if (subject.reading.refers_to == "code" or subject.reading.of_the_stop) and not subject.codes and kind in ("code", "explain", "lookup", "troubleshoot", "recurring"):
            got.pieces.append(Evidence("limits", "No error is shown", "The question points at an error, but the machine shows no error code now and none was named."))
        got.pieces += self._data_files(subject, fence, moment)
        if "manuals" in ROUTES[kind] or subject.reading.page is not None or subject.reading.has("lookup", "safe") or kind in ("status", "history") and (subject.parts or subject.reading.has("mean", "why") and subject.codes):
            self._manuals(subject, fence, got)
        if subject.reading.describes:
            # The page that describes what was seen comes before what the display shows now.
            got.pieces.sort(key=lambda piece: piece.source != "document")
        return got

    def _behind(self, code: str) -> tuple[str, ...]:
        """What an error code reacts to in the simulator. When its rule names no contact, what the manual's title names: switch EC for EJ."""
        info = self._registry.error_codes[code]
        titled = (part for mention in self._search.vocabulary.mentions(info.title, asked=True) for part in mention.component_ids if part in self.sensors)
        return tuple(dict.fromkeys(condition.component_id for condition in info.sensor_conditions)) or tuple(dict.fromkeys(titled))

    # ------------------------------------------------------------------ the present

    @staticmethod
    def _in_repair(subject: Subject, moment: Moment) -> bool:
        """"The restart test on lane 1 passed": while a repair is open there, the machine itself knows better than the records."""
        return subject.reading.kind == "maintenance" and any(live.case_open for lane in subject.lanes if (live := moment.lanes.get(lane)) is not None)

    @staticmethod
    def _here(subject: Subject, fence: Fence) -> bool:
        """Whether the game's own snapshot is about the lane in question."""
        return fence.policy is not None and subject.here is not None and (not subject.lanes or subject.here in subject.lanes) and not subject.reading.every_lane

    def _in_passing(self, subject: Subject, fence: Fence, moment: Moment) -> list[Evidence]:
        """One line on a machine whose display shows something else than what the question is about. All its readings, inspections and possible causes would take over the answer."""
        lane = subject.lane or subject.here
        live = moment.lanes.get(lane) if lane is not None and not moment.stale else None
        source: Source = "live"
        if self._here(subject, fence) and fence.policy is not None:
            source, line = "context", self.words.standing(fence.policy.context.machine_state, fence.policy.context.displayed_code, live)
        elif live is not None:
            line = self.words.standing(live.state, live.display, live)
        else:
            return []
        other = f" Error code {subject.shows} has to do with other parts than the {listed(self.words.part(part) for part in subject.parts[:3])}." if subject.reading.describes and subject.parts else ""
        return [Evidence(source, f"Lane {lane} at the moment", line + other, codes=frozenset({subject.shows}))]

    def _present(self, subject: Subject, fence: Fence, moment: Moment, got: Gathered) -> None:
        if subject.aside:
            got.pieces += self._in_passing(subject, fence, moment)
            return
        if self._here(subject, fence) and fence.policy is not None:
            got.pieces.append(Evidence("context", f"Lane {subject.here}, the machine the player works on", "\n".join(self.words.snapshot(fence.policy.context))))
        of_now = subject.reading.has("now") or subject.reading.of_the_stop
        if subject.reading.kind not in ("status", "troubleshoot") and not (of_now and subject.lanes) and not self._in_repair(subject, moment):
            return
        if not moment.known:
            if not got.pieces or got.pieces[-1].source != "context":
                got.missing.append("live")
            return
        lanes = subject.lanes or tuple(sorted(moment.lanes)) if subject.reading.kind == "status" or subject.lanes else ()
        for lane in lanes:
            live = moment.lanes.get(lane)
            if live is not None:
                got.pieces.append(self._reading(live, moment, contacts=not (self._here(subject, fence) and lane == subject.here) and len(lanes) <= 2))

    def _reading(self, live: LaneLive, moment: Moment, contacts: bool) -> Evidence:
        lines = [f"Received {self._age(moment)}.", *self.words.live(live, moment, contacts), *([told] if (told := self.words.meaning(live.state)) else [])]
        return Evidence("live", f"Lane {live.lane}, live readings", "\n".join(lines), codes=frozenset({live.display} if live.display else ()),
                        parts=frozenset(live.contacts) | {DRIVES[name] for name in live.drives if name in DRIVES})

    @staticmethod
    def _age(moment: Moment) -> str:
        return "now" if not moment.stale else f"{round(moment.age_s or 0)} s ago, so it may no longer be true"

    def _all_lanes(self, moment: Moment) -> Evidence:
        """How every machine stands now. A question often takes something for granted about another lane than the one it asks about."""
        return Evidence("context", ALL_LANES, f"Received {self._age(moment)}.\n" + "\n".join(self.words.overview(moment)), codes=frozenset(lane.display for lane in moment.lanes.values() if lane.display))

    # ------------------------------------------------------------------ the past

    def _history(self, calls: Sequence[Call], subject: Subject, moment: Moment, now: datetime, got: Gathered) -> None:
        for call in calls:
            try:
                got.pieces.append(self.look_up(call, now, () if subject.among_all else subject.lanes, subject.reading))
            except (DatabaseUnavailable, psycopg.Error) as error:
                logger.warning("The history did not answer %s: %s", call.tool, type(error).__name__)
                got.missing.append("history")
                got.pieces += self._remembered(subject, moment, now)
                return

    def look_up(self, call: Call, now: datetime, lanes: Sequence[int] = (), reading: Reading | None = None) -> Evidence:
        """Runs one checked query and puts its rows into words."""
        result = self._intelligence.run(call.tool, **{key: value for key, value in call.params.items() if value is not None})
        lines = self.words.rows(result, now, lanes)
        about = self._about(call, reading)
        if not lines:
            # The query may have found rows of other lanes than the ones in question.
            others = sorted({row["lane_id"] for row in result.rows if row.get("lane_id") is not None})
            here = f" on {listed(f'lane {lane}' for lane in lanes)}" if others and not call.params.get("lane_id") else ""
            lines = [f"{_NOTHING_FOUND.get(call.tool, 'Nothing is recorded')}{here}{about}.", *([f"Such entries are recorded on {listed(f'lane {lane}' for lane in others)}."] if others else [])]
        codes = {str(row[name]) for row in result.rows for name in ("code", "most_common_code") if row.get(name)} | {str(row["subject"]) for row in result.rows if row.get("kind") == "fault"}
        parts = {str(row[name]) for row in result.rows for name in ("sensor_id", "component_id", "subject") if row.get(name) in self._registry.components}
        if "component_id" in call.params:
            parts.add(call.params["component_id"])
        first = next(((row.get("code") or row.get("most_common_code") or "") for row in result.rows if not lanes or row.get("lane_id") in lanes), "") \
            if call.tool in ("faults", "fault_counts", "recurring_faults") else ""
        return Evidence("history", f"{_TITLES[call.tool]}{about}", "\n".join(lines[:MAX_LINES]), codes=frozenset(codes), parts=frozenset(parts), tool=call.tool, leads_to=first)

    def _about(self, call: Call, reading: Reading | None) -> str:
        """" on lane 2 with code 75 in the last 7 days"."""
        params = call.params
        said = f" on lane {params['lane_id']}" if params.get("lane_id") else ""
        said += f" with code {params['code']}" if params.get("code") else ""
        for name in ("component_id", "sensor_id"):
            said += f" for the {self.words.part(params[name])}" if params.get(name) else ""
        if reading is not None and reading.period is not None and "since" in params:
            said += f" {reading.period.words}"
        return said + (" in this session" if params.get("session_id") else "")

    def _remembered(self, subject: Subject, moment: Moment, now: datetime) -> list[Evidence]:
        """While the database is away: what this session's last telemetry entries still tell."""
        lines = ["The recorded history cannot be reached at the moment. Only the latest entries of the running session are known:"]
        for event in moment.events[::-1]:
            if event.kind not in ("fault", "state", "step", "verification") or subject.lanes and event.lane not in subject.lanes or len(lines) > 20:
                continue
            what = {"fault": lambda e: self.words.code(e.code or ""), "state": lambda e: f"state \"{self.words.state(e.to_state or '')}\"",
                    "step": lambda e: f"repair step: {self.words.step(e.procedure_id, e.step_id)}", "verification": lambda e: f"restart test {e.status}"}[event.kind](event)
            lines.append(f"{when(datetime.fromtimestamp(event.at, now.tzinfo), now)}: lane {event.lane}: {what}.")
        return [Evidence("live", "Latest entries of the running session", "\n".join(lines if len(lines) > 1 else [*lines, "None."]))]

    # ------------------------------------------------------------------ the simulator's data files

    def _place(self, ref: CitationRef | None) -> Place | None:
        if ref is None:
            return None
        document = self._registry.documents.get(ref.doc_id)
        return Place(ref.doc_id, document.title if document is not None else ref.doc_id, ref.page, ref.pdf_page, ref.section)

    def _data_files(self, subject: Subject, fence: Fence, moment: Moment) -> list[Evidence]:
        pieces: list[Evidence] = []
        kind = subject.reading.kind
        for part in subject.parts[:3]:
            info = self._registry.components[part]
            belongs = f", part of the {self.words.part(info.parent_id)}" if info.parent_id else ""
            selected = " The player has selected this part." if part == subject.selected else ""
            detects = f" What it tells the controller: {self.sensors[part][2]}" if part in self.sensors else ""
            told_on = next((ref for ref in info.doc_refs if part in self.sensors and (ref.doc_id, ref.page) == self.sensors[part][3:]), None) or next(iter(info.doc_refs), None)
            pieces.append(Evidence("simulator", f"Part: {info.display_name}", f"{info.display_name} is {'an' if info.kind[0] in 'aeiou' else 'a'} {info.kind}{belongs}.{detects}{selected}", place=self._place(told_on),
                                   parts=frozenset({part, info.parent_id} - {None}), tag="manual" if info.doc_refs else "gameplay_assumption"))  # type: ignore[arg-type]
        if kind in ("status", "troubleshoot") and fence.policy is not None and self._here(subject, fence) and not subject.parts and not subject.reading.describes:
            state = self._states.get(fence.policy.context.machine_state)
            if state is not None:
                source = state["source"]
                place = self._place(CitationRef(source["doc_id"], source["page"], source["section"], source.get("pdf_page"))) if isinstance(source, dict) else None
                described = " ".join(sentence for sentence in re.split(r"(?<=\.) ", state["description"]) if not place or not _OF_THE_PROGRAM.search(sentence))
                pieces.append(Evidence("simulator", f"Machine state \"{state['display_name']}\"", described, place=place, tag="manual" if place else "gameplay_assumption"))
        if subject.reading.has("reset"):
            pieces += [Evidence("simulator", "What RESET does in the simulator", rule["description"].partition(": ")[2], tag="gameplay_assumption")
                       for rule in self._registry.machine_states.get("transitions", []) if rule["transition_id"] == "controller_reset"]
        if subject.reading.has("contacts"):
            for code in subject.codes[:2]:
                rules = self.words.watched(code)
                if rules:
                    pieces.append(Evidence("simulator", f"What error code {code} reacts to in the simulator", "\n".join(rule for _, rule in rules), codes=frozenset({code}),
                                           parts=frozenset(part for part, _ in rules), tag="gameplay_assumption"))
        if kind in ("code", "troubleshoot", "recurring"):
            for code in subject.codes[:2]:
                pieces += self._facts(code, fence)
        if kind in ("troubleshoot", "code") and fence.policy is not None and self._here(subject, fence):
            for procedure in [allowed for allowed in fence.policy.allowed_procedures if allowed.code in subject.codes][:4]:
                steps = "\n".join(f"Step {step.order}: {step.description}{self._tool(step)}" for step in procedure.steps)
                source_ref = next((ref for step in procedure.steps if (ref := step.source) is not None), None)
                pieces.append(Evidence("simulator", f"Repair in the simulator: {procedure.title}", steps, place=self._place(source_ref), codes=frozenset({procedure.code}),
                                       parts=frozenset(step.target_component_id for step in procedure.steps), tag="manual" if source_ref else "gameplay_assumption"))
        return pieces

    @staticmethod
    def _tool(step: StepInfo) -> str:
        return f" (tool: {step.tool.replace('_', ' ')})" if step.tool and step.tool != "none" else ""

    def _facts(self, code: str, fence: Fence) -> list[Evidence]:
        causes = fence.causes(code)
        guides = causes is None or fence.policy is not None and fence.policy.context.permissions.step_guidance and not fence.policy.case_closed
        allowed = None if causes is None else frozenset((code, cause) for cause in causes)
        pieces = []
        for chunk in fact_chunks(self._registry, [code], allowed, include_clear=guides):
            place = self._place(CitationRef(chunk.doc_id, chunk.page, chunk.section, chunk.pdf_page)) if chunk.is_document_chunk else None
            pieces.append(Evidence("simulator", f"Note on code {code} ({chunk.source_tag.replace('_', ' ')})", chunk.text, place=place, codes=frozenset({code}), parts=frozenset(chunk.component_ids),
                                   tag=chunk.source_tag))
        return pieces

    # ------------------------------------------------------------------ the manuals

    def _manuals(self, subject: Subject, fence: Fence, got: Gathered) -> None:
        try:
            if subject.reading.page is not None:
                got.pieces += self._named_page(*subject.reading.page, fence)
            else:
                self._pages(subject, fence, got)
            return
        except NoManuals:
            got.missing.append("no_manuals")
        except (DatabaseUnavailable, psycopg.Error) as error:
            logger.warning("The manuals could not be asked: %s", type(error).__name__)
            got.missing.append("manuals")
        # First of all, because it says what the code means. The steps of the simulator only say what to do.
        got.pieces[:0] = [self._own_entry(code, fence) for code in subject.codes[:2]]

    def _own_entry(self, code: str, fence: Fence) -> Evidence:
        """A code as the game's own list has it, which was checked against the manual. It stands in when the manuals cannot be asked."""
        info, allowed = self._registry.error_codes[code], fence.causes(code)
        causes = [cause.description for cause in info.causes if allowed is None or cause.cause_id in allowed]
        more = [] if len(causes) == len(info.causes) else [MORE_THERE if causes else READ_IT_THERE]
        lines = [f"{info.title}.", *(["Possible causes:", *(f"{n}. {cause}" for n, cause in enumerate(causes, 1))] if causes else []), *more]
        return Evidence("simulator", f"Error code {code} in the game's list of codes", "\n".join(lines), place=self._place(info.source), codes=frozenset({code}), tag="manual")

    def _pages(self, subject: Subject, fence: Fence, got: Gathered) -> None:
        reading = subject.reading
        text = subject.asked_before or reading.text
        if reading.kind == "lookup" and not subject.asked_before and not reading.parts and not reading.codes and (subject.parts or subject.codes):
            text = " ".join([*(self.words.part(part) for part in subject.parts), *(f"error code {code}" for code in subject.codes)])
        limit = 4 if reading.describes else {"status": 2, "history": 2, "recurring": 2, "limits": 3}.get(reading.kind, PASSAGES)
        if reading.symptom and subject.codes and not reading.codes:
            # What the player sees comes first, then the code on the display.
            seen = self.search(text, fence, (), subject.parts, 4)
            places = {piece.place for piece in seen}
            got.pieces += [*seen, *(piece for piece in self.search(text, fence, subject.codes, (), 1) if piece.source == "document" and piece.place not in places)]
        elif subject.codes and not reading.parts:
            # The entry of the code itself, then what the manuals say about the switch it watches.
            got.pieces += self.search(text, fence, subject.codes, (), 3)
            watched = [cid for code in subject.codes for cid in self._watched(code)][:2]
            if watched and limit == PASSAGES:
                known = {piece.place for piece in got.pieces}
                got.pieces += [piece for piece in self.search(" ".join(map(self.words.part, watched)), fence, (), watched, 3) if piece.source == "document" and piece.place not in known]
        else:
            found = self.search(text, fence, subject.codes, subject.parts, limit)
            # What cannot be done needs a page only when one clearly fits.
            got.pieces += found if reading.kind != "limits" or all(piece.source == "document" for piece in found) else []

    def _named_page(self, page: str, document: str, fence: Fence) -> list[Evidence]:
        """Everything stored from the page that the question names. When it names no manual, the first that has such a page, and which others have one."""
        there = {name: found for name in ([document] if document else self._registry.documents) if (found := self._search.page(name, page))}
        if not there:
            if document in self._library()[1]:
                return [Evidence("limits", NO_SUCH_MANUAL, f"The {MANUALS[document]} is not loaded, so no page of it can be quoted.")]
            manuals = f"The {MANUALS[document]} has" if document else "The manuals that are loaded have"
            return [Evidence("limits", "No such page", f"{manuals} no page {page}, or nothing readable is printed on it.")]
        first, *others = sorted(there, key=lambda name: name != "bb_om_47_902005_gbr")
        pieces = [self._passage(found, fence) for found in there[first][:PASSAGES]]
        if others:
            pieces.append(Evidence("limits", "Which manual", f"This is page {page} of the {MANUALS[first]}. The {listed(MANUALS[name] for name in others)} has a page {page} too."))
        return pieces

    def whole_page(self, document: str, page: str, fence: Fence) -> list[Evidence]:
        """A page of a manual as one piece, without passages about other machines. An entry of the troubleshooting section stays a piece of its own, because the fence and the citation are about that entry."""
        stored = [found for found in self._search.page(document, page) if f"not_for:{SIMULATED_MODEL}" not in found.tags]
        if not stored:
            raise ValueError(f"there is nothing on page {page} of the {MANUALS[document]}")
        single = [found for found in stored if found.kind in ("error_code_table", "problem")]
        rest = [found for found in stored if found not in single]
        pieces = [self._passage(found, fence) for found in single]
        if rest:
            headings = list(dict.fromkeys(found.heading for found in rest))
            text = "\n".join(f"{found.heading}\n{found.body}" if len(headings) > 1 and (n == 0 or rest[n - 1].heading != found.heading) else found.body for n, found in enumerate(rest))
            whole = self._passage(rest[0], fence, text)
            pieces.append(replace(whole, codes=frozenset(code for found in rest for code in found.error_codes), parts=frozenset(part for found in rest for part in found.component_ids)))
        return pieces

    def spoken(self, phrases: Sequence[str]) -> Evidence:
        """On how many pages these words stand. It shows that something is in the manuals, or that it is not."""
        lines = []
        for phrase in phrases:
            there = self._search.spoken(phrase)
            # A word that stands everywhere leads nowhere, so its pages are only counted.
            told = [f"{count} page{'' if count == 1 else 's'} of the {MANUALS[name]}" + (f" ({', '.join(pages)})" if count <= len(pages) else "") for name, (count, pages) in there.items() if name in SHORT.values()]
            lines.append(f"\"{phrase}\" stands on {listed(told)}." if told else f"\"{phrase}\" stands on no page of the manuals that are loaded.")
        return Evidence("limits", WORDS, "\n".join(lines))

    def readings(self, lane: int | None, moment: Moment) -> list[Evidence]:
        """The live readings of one machine, or a line for each of them."""
        if not moment.known:
            raise ValueError("no live readings are arriving")
        if lane is None:
            return [self._all_lanes(moment)]
        live = moment.lanes.get(lane)
        if live is None:
            raise ValueError(f"no live readings of lane {lane}")
        return [self._reading(live, moment, True)]

    def _watched(self, code: str) -> list[str]:
        return list(dict.fromkeys(condition.component_id for condition in self._registry.error_codes[code].sensor_conditions if condition.component_id in self.sensors))

    def search(self, text: str, fence: Fence, codes: Sequence[str] = (), parts: Sequence[str] = (), limit: int = PASSAGES) -> list[Evidence]:
        answer = self._search.search(self._search.understand(text, codes, parts, limit=limit + 3 if codes else limit))
        if any(found.kind == "error_code_table" for found in answer.passages):
            # The entry says it all. The lists of all codes would only be noise.
            answer = replace(answer, passages=tuple(found for found in answer.passages if found.kind == "error_code_table" and set(found.error_codes) & set(answer.request.codes)
                                                    or found.kind != "error_code_table" and len(found.error_codes) < 5)[:limit])
        if not answer.passages or not answer.supported and answer.strength < NOTHING:
            loaded, absent = self._library()
            missing = f" Not loaded: {self._titles(absent)}." if absent else ""
            return [Evidence("limits", "Nothing in the manuals", f"The manuals that are loaded say nothing about this. Searched: {self._titles(loaded)}.{missing}")]
        pieces = [self._passage(found, fence, self._whole(found) if place < 2 else "") for place, found in enumerate(answer.passages)]
        if not answer.supported:
            pieces.append(Evidence("limits", WEAK, "The search found only passages that share a few words with the question. They may not answer it."))
        return pieces

    def _library(self) -> tuple[list[str], list[str]]:
        """The registered manuals that are loaded, and those that are not."""
        stored = {row["document_id"] for row in self._search.documents() if row["passages"]}
        if not stored:
            raise NoManuals
        return [name for name in self._registry.documents if name in stored], [name for name in self._registry.documents if name not in stored]

    def _titles(self, documents: Sequence[str]) -> str:
        return listed(self._registry.documents[name].title for name in documents)

    def _whole(self, found: Found) -> str:
        """The other passages under the same heading of the same page: one procedure is often split."""
        if found.kind not in ("text", "table"):
            return ""
        same = [other for other in self._search.page(found.document_id, found.page) if other.heading == found.heading and other.section == found.section and other.kind == found.kind]
        return "\n".join(other.body for other in same) if 1 < len(same) <= 4 else ""

    def _passage(self, found: Found, fence: Fence, whole: str = "") -> Evidence:
        body = fence.body(found) if not whole else whole
        return Evidence("document", f"{found.document_title}, page {found.page}: {found.title or found.kind}", body, codes=frozenset(found.error_codes), parts=frozenset(found.component_ids),
                        place=Place(found.document_id, found.document_title, found.page, found.pdf_page, found.title or found.section))

    # ------------------------------------------------------------------ limits

    def _limits(self, subject: Subject) -> list[Evidence]:
        reading = subject.reading
        pieces = []
        if reading.kind == "limits":
            pieces.append(Evidence("limits", "What this assistant cannot do", CANNOT + (" " + SAFETY if reading.has("bypass") else "")))
        if reading.kind == "about":
            pieces.append(Evidence("limits", "What this assistant can do", CAN))
        if reading.unknown_lanes:
            pieces.append(Evidence("limits", "Lanes of this centre", f"There is no lane {listed(map(str, reading.unknown_lanes))} here. The simulated centre has {LANES} lanes, 1 to {LANES}."))
        if reading.unknown_codes:
            pieces.append(Evidence("limits", "Codes of this machine", f"This machine has no error code {listed(reading.unknown_codes)}. Its {len(self._registry.error_codes)} codes are "
                                   f"{', '.join(sorted(self._registry.error_codes))}."))
        if reading.refers_to == "part" and not subject.parts:
            pieces.append(Evidence("limits", "No part is selected", "The question points at a part, but none is selected in the game and none was named."))
        if subject.unclear:
            pieces.append(Evidence("limits", "What is meant?", "The question names no part, no error code and no lane, and nothing was said before that it could point at. It needs a question back."))
        return pieces
