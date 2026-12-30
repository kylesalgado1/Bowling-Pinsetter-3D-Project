"""What a question is about, once "it", "this error" and "lane 2" are settled.

The order is always the same: what the question names, then what it points at in the conversation,
then what the player has selected or stands at.
"""

from __future__ import annotations

import re
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, replace

from backend.diagnostics.registry import DataRegistry
from backend.documents.vocabulary import words_of
from backend.orchestrator.question import Reading
from backend.schemas.models import AssistantContext
from backend.telemetry.live import Moment

# Kinds of question that make no sense without one machine in mind.
_ONE_LANE = ("status", "troubleshoot", "limits")


@dataclass(frozen=True)
class Subject:
    reading: Reading
    # Empty means every lane.
    lanes: tuple[int, ...] = ()
    codes: tuple[str, ...] = ()
    parts: tuple[str, ...] = ()
    # The part the player has selected in the game, and the lane they are at.
    selected: str | None = None
    here: int | None = None
    # The question to search the manuals with, when the words of this one say too little.
    asked_before: str = ""
    # "The affected sensor": the parts that a code watches, which the player has described and not named.
    described: tuple[str, ...] = ()
    # The code that the lane in question shows now, or that of its open repair case.
    shows: str = ""
    # That code is not what the question is about: it names another one, or a part that this code has nothing to do with.
    aside: bool = False

    @property
    def among_all(self) -> bool:
        """"Lane 3 stops more often than the others": one lane is named, but all of them have to be looked at."""
        return self.reading.every_lane and self.reading.has("compare")

    @property
    def unclear(self) -> bool:
        """Nothing in the question, in the conversation or in the player's hands says what it is about."""
        return self.reading.vague and not (self.codes or self.parts or self.lanes)

    @property
    def lane(self) -> int | None:
        """The one lane it is about, if there is one."""
        return self.lanes[0] if len(self.lanes) == 1 else None


def lane_number(lane_id: str) -> int | None:
    digits = lane_id.removeprefix("lane_")
    return int(digits) if digits.isdigit() else None


def code_shown(lane: int | None, context: AssistantContext | None, moment: Moment) -> str:
    """The code one machine shows, or that of its open repair case when the display is blank."""
    if context is not None and lane_number(context.lane_id) == lane and context.displayed_code:
        return context.displayed_code
    live = moment.lanes.get(lane) if lane is not None and not moment.stale else None
    return (live.display or live.case_code) if live is not None else ""


def concerns(registry: DataRegistry, code: str, parts: Iterable[str]) -> bool:
    """Whether an error code has to do with one of these parts: J1 with switch TS1 and with the setting table it sits on, but not with the elevator."""
    info = registry.error_codes.get(code)
    if info is None:
        return False
    own = {condition.component_id for condition in info.sensor_conditions} | {part for cause in info.causes for part in cause.component_ids}
    above = set(own)
    for part in own:
        parent = registry.components[part].parent_id if part in registry.components else None
        while parent is not None and parent not in above:
            above.add(parent)
            parent = registry.components[parent].parent_id
    return bool(above & set(parts))


def may_mean(registry: DataRegistry, name: str, parts: Iterable[str]) -> bool:
    """"Highlight the motor" may mean the sweep motor that was just spoken of. "Highlight the flux capacitor" does not."""
    names = {word for part in parts if part in registry.components for word in words_of(f"{registry.components[part].display_name} {re.sub('[._]', ' ', part)}")}
    return names.issuperset(words_of(name))


def settle(reading: Reading, context: AssistantContext | None, moment: Moment, before: Subject | None, registry: DataRegistry, watched: Mapping[str, tuple[str, ...]] | None = None) -> Subject:
    """``watched`` names for every error code the parts it reacts to."""
    here = lane_number(context.lane_id) if context is not None else None
    selected = context.camera_target if context is not None else None
    if before is not None and reading.kind == "explain" and (reading.continues and (reading.lanes or reading.every_lane or reading.codes) and not reading.has("mean", "how", "show") or reading.fragment and not reading.parts):
        # "And lane 4?" and "With which code?" ask the last question again.
        reading = replace(reading, kind=before.reading.kind, topics=reading.topics | before.reading.topics, period=reading.period or before.reading.period,
                          limit=reading.limit or before.reading.limit)
    elif before is not None and reading.kind == "code" and reading.continues and not reading.has("mean", "how", "show") and before.reading.kind in ("history", "recurring"):
        reading = replace(reading, kind=before.reading.kind, topics=reading.topics | before.reading.topics, period=reading.period or before.reading.period)
    # "What changed in the 2026 edition of the manual?" looks up something of its own, "Show me the page" what the talk is about.
    looks_elsewhere = reading.kind == "lookup" and not reading.bare_lookup and not reading.refers
    points_back = before is not None and (reading.refers or reading.continues or reading.names_nothing) and not looks_elsewhere

    lanes = reading.lanes
    if lanes and before is not None and before.lanes and reading.refers and reading.has("compare"):
        # "Is that faster than lane 2?" is also about the lane before.
        lanes = tuple(dict.fromkeys((*before.lanes, *lanes)))
    if not lanes and not reading.every_lane and not reading.unknown_lanes:
        if here is not None and (reading.this_lane or reading.refers_to == "part" and selected is not None):
            # "This part" is the one in front of the player, on the machine where they stand.
            lanes = (here,)
        elif points_back and before is not None and before.lanes and not reading.codes:
            lanes = before.lanes
        elif here is not None and any(wish.thing in ("contact", "cycles") for wish in reading.wishes):
            # The timeline that opens is the one of the machine at hand.
            lanes = (here,)
        elif reading.kind in _ONE_LANE or reading.has("before_stop", "sensor_failed") or reading.kind == "history" and reading.refers_to == "" or reading.of_the_stop:
            lanes = _likely_lane(reading, here, moment, registry)

    codes = tuple(code for code in reading.codes if code in registry.error_codes)
    shown = code_shown(lanes[0] if len(lanes) == 1 else here, context, moment)
    if reading.kind == "troubleshoot" and reading.parts and not reading.codes and not reading.unknown_codes and not reading.has("the_stop" if shown else "stops", "guide") and not concerns(registry, shown, reading.parts):
        # "Why is the elevator stuck?" while the display shows a jam of the table: something else is wrong as well.
        reading = replace(reading, symptom=True)
    elif reading.supposed and concerns(registry, shown, reading.parts):
        # "What do I do if a pin keeps the table from going down?" while it shows just that: no supposition.
        reading = replace(reading, supposed=False, symptom=not reading.has("stops", "why", "trouble", "guide"))
    if not codes and not reading.unknown_codes:
        one_machine = len(lanes) == 1 and not reading.every_lane
        if points_back and before is not None and before.codes and (reading.refers_to == "code" or not reading.parts and reading.kind in ("code", "recurring", "troubleshoot", "lookup")):
            codes = before.codes
        elif shown in registry.error_codes and (reading.refers_to == "code" or reading.of_the_stop or one_machine and reading.kind == "troubleshoot" and not reading.parts and not reading.symptom or reading.bare_lookup and not selected):
            codes = (shown,)

    parts = reading.parts
    if not parts and not reading.codes:
        # "What does it do?" is about the part that is selected now, else about the one just spoken of.
        about_part = reading.refers_to == "part" or reading.refers and reading.kind in ("explain", "status", "maintenance", "troubleshoot", "history") and reading.refers_to == ""
        if selected is not None and (about_part or reading.bare_lookup):
            parts = (selected,)
        elif points_back and before is not None and before.parts and (reading.refers or reading.kind in ("explain", "lookup")):
            parts = before.parts
        if any(wish.called and not may_mean(registry, wish.called, parts) for wish in reading.wishes):
            # A name that nobody knows here is no other word for the part before, and nothing is marked in its place.
            parts = ()
    described: tuple[str, ...] = ()
    if any(wish.affected for wish in reading.wishes) and not reading.parts and codes and not (reading.refers_to == "part" and parts):
        parts = described = (watched or {}).get(codes[0], ())
    asked_before = before.reading.text if before is not None and points_back and reading.names_nothing and not reading.refers_to and reading.kind == "lookup" else ""
    another = bool(codes or reading.unknown_codes) or reading.describes and (not concerns(registry, shown, parts) if parts else reading.supposed)
    aside = another and shown in registry.error_codes and shown not in codes and not reading.of_the_stop and reading.kind not in ("status", "history", "maintenance")
    return Subject(reading, lanes, codes, parts, selected, here, asked_before, described, shown, aside)


def _likely_lane(reading: Reading, here: int | None, moment: Moment, registry: DataRegistry) -> tuple[int, ...]:
    """Where the player stands, unless that machine runs and just one other has stopped."""
    about_a_stop = reading.of_the_stop or reading.has("before_stop", "sensor_failed") or reading.kind == "troubleshoot" and reading.has("stops", "why")
    if reading.kind == "history" and not about_a_stop:
        return ()
    if not moment.stale and about_a_stop or here is None:
        stopped = [n for n, live in moment.lanes.items() if registry.state_kind(live.state) in ("stopped", "clearing", "invalid")]
        if len(stopped) == 1 and here not in stopped:
            return (stopped[0],)
    return (here,) if here is not None else ()
