"""The only things an answer can make the game show.

The model asks for one by name. It is built and checked here, and the game checks it again before it
does anything. All of them change what is on the screen and nothing else: no action starts, stops,
moves, repairs or resets anything, and ``clear_highlights`` takes the marks away again.

What the question itself orders ("show me where the affected sensor is") is built here from its wishes
and shown at once. An order that cannot be carried out is told in words and never dropped in silence.
"""

from __future__ import annotations

import re
from collections.abc import Callable, Collection, Iterable, Mapping, Sequence
from dataclasses import dataclass
from typing import Annotated, Any

from pydantic import BaseModel, ConfigDict, Field, ValidationError

from backend.db.migrate import LANES
from backend.diagnostics.registry import DataRegistry
from backend.orchestrator.evidence import NO_SUCH_MANUAL, WEAK, Evidence, Fence, Place
from backend.orchestrator.subject import Subject
from backend.orchestrator.wish import MANUALS, Wish
from backend.schemas.models import ComponentId, PageLabel

# What a model may propose in one answer, and what one wish may order: "the pin holders" are ten.
MAX_ACTIONS = 4
MAX_ORDERED = 10
# So many parts an answer can speak of and still have a button for each.
MAX_AT_HAND = 2

LaneId = Annotated[int, Field(ge=1, le=LANES)]


class _Arguments(BaseModel):
    """What is not required is filled in here: the lane that the question is about."""

    model_config = ConfigDict(extra="forbid")


class NoArguments(_Arguments):
    pass


class OfComponent(_Arguments):
    component_id: ComponentId
    lane_id: LaneId | None = None


class OfSensor(_Arguments):
    sensor_id: ComponentId
    lane_id: LaneId | None = None


class OfLane(_Arguments):
    lane_id: LaneId


class OfPage(_Arguments):
    document_id: Annotated[str, Field(min_length=1, max_length=64)]
    page: PageLabel


ACTIONS: dict[str, tuple[type[_Arguments], str]] = {
    "highlight_component": (OfComponent, "outline a part and name it in the hall"),
    "highlight_sensor": (OfSensor, "outline a sensor and name it in the hall"),
    "show_component_information": (OfComponent, "open the information card of a part"),
    "open_lane_dashboard": (OfLane, "open the panel with a lane's live readings"),
    "show_fault_history": (OfLane, "open the panel with a lane's stops and repairs"),
    "show_sensor_timeline": (OfSensor, "open the timeline of a sensor"),
    "show_cycle_timeline": (OfLane, "open the timeline of a lane's machine cycles"),
    "show_diagnostic_overlay": (OfLane, "outline the parts that may have caused the stop of a lane"),
    "open_manual_reference": (OfPage, "open a page of a manual"),
    "clear_highlights": (NoArguments, "take all marks away"),
}


class RefusedAction(ValueError):
    """``told`` is the reason in words for the player, empty when it only concerns the log."""

    def __init__(self, why: str, told: str = "") -> None:
        super().__init__(why)
        self.told = told


@dataclass(frozen=True)
class Action:
    name: str
    arguments: dict[str, Any]
    # What the button says. It is written here and never by the model.
    label: str
    # The player asked for it in so many words, so the game may do it at once.
    asked: bool = False

    def plain(self) -> dict[str, Any]:
        return {"name": self.name, "arguments": self.arguments, "label": self.label, "asked": self.asked}


@dataclass(frozen=True)
class Ordered:
    """What a question orders, and why something of it is not shown."""

    actions: tuple[Action, ...] = ()
    refused: tuple[str, ...] = ()

    def words(self) -> str:
        """For the language model, so that its answer goes with what the technician sees."""
        shown = [action.label for action in self.actions]
        more = f" and {len(shown) - 4} more" if len(shown) > 5 else ""
        said = f"On the technician's order the game does this now: {'; '.join(shown[:4] if more else shown)}{more}. Say what that is. Do not explain why it is the one that was meant, unless it could have been another one: then say which you took." if shown else ""
        return " ".join(part for part in (said, f"The technician has already been told: {' '.join(self.refused)}" if self.refused else "") if part)


_CALL = re.compile(r"^\s*([a-z_]+)\s*\((.*)\)\s*;?\s*$", re.DOTALL)
_ARGUMENT = re.compile(r"""([a-z_]+)\s*[=:]\s*("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[^,]+)""")


def read_call(text: str) -> tuple[str, dict[str, Any]] | None:
    """"faults(lane_id=2, code="75")" as a name and its arguments. Nothing is evaluated."""
    match = _CALL.match(text)
    if match is None:
        return None
    arguments: dict[str, Any] = {}
    for name, raw in _ARGUMENT.findall(match.group(2)):
        value = raw.strip()
        if value[:1] in "\"'":
            arguments[name] = value[1:-1]
        elif value.lower() in ("none", "null"):
            continue
        elif value.lower() in ("true", "false"):
            arguments[name] = value.lower() == "true"
        else:
            arguments[name] = int(value) if re.fullmatch(r"\d+", value) and not (len(value) > 1 and value[0] == "0") and name not in ("code", "page") else value
    return match.group(1), arguments


class Actions:
    def __init__(self, registry: DataRegistry, sensors: Collection[str]) -> None:
        self._registry = registry
        self._sensors = frozenset(sensors)
        self._labels: dict[str, Callable[[dict[str, Any]], str]] = {
            "highlight_component": lambda a: f"Highlight the {self._name(a['component_id'])}",
            "highlight_sensor": lambda a: f"Highlight the {self._name(a['sensor_id'])}",
            "show_component_information": lambda a: f"Information on the {self._name(a['component_id'])}",
            "open_lane_dashboard": lambda a: f"Live readings of lane {a['lane_id']}",
            "show_fault_history": lambda a: f"Stops and repairs of lane {a['lane_id']}",
            "show_sensor_timeline": lambda a: f"Timeline of the {self._name(a['sensor_id'])}",
            "show_cycle_timeline": lambda a: f"Cycles of lane {a['lane_id']}",
            "show_diagnostic_overlay": lambda a: f"Possible causes on lane {a['lane_id']}",
            "open_manual_reference": lambda a: f"Open page {a['page']}" + (f" of the {MANUALS[a['document_id']]}" if a["document_id"] in MANUALS else ""),
            "clear_highlights": lambda a: "Remove the highlights",
        }

    def _name(self, component_id: str) -> str:
        return self._registry.display_name(component_id)

    def _label(self, name: str, arguments: dict[str, Any], subject: Subject) -> str:
        """The lane is said when it is not the one where the player stands."""
        elsewhere = "lane_id" in arguments and ("component_id" in arguments or "sensor_id" in arguments) and arguments["lane_id"] != subject.here
        return self._labels[name](arguments) + (f" on lane {arguments['lane_id']}" if elsewhere else "")

    def build(self, name: str, arguments: dict[str, Any], subject: Subject, fence: Fence, evidence: Iterable[Evidence], asked: bool = False) -> Action:
        """The checked action, or RefusedAction with the reason."""
        if name not in ACTIONS:
            raise RefusedAction(f"{name!r} is not an approved action")
        try:
            checked = ACTIONS[name][0].model_validate(arguments).model_dump(exclude_none=True)
        except ValidationError as error:
            raise RefusedAction(f"{name}: {error.errors()[0]['msg']}") from error
        evidence = list(evidence)
        part = checked.get("component_id") or checked.get("sensor_id")
        if name == "highlight_component" and part in self._sensors:
            # Two names for the same mark would be two buttons.
            name, checked = "highlight_sensor", {"sensor_id": part, **{key: value for key, value in checked.items() if key != "component_id"}}
        if part is not None:
            self._check_part(part, "sensor_id" in checked, subject, fence, evidence)
            lane = subject.lane or checked.get("lane_id") or subject.here
            if lane is not None:
                checked["lane_id"] = lane
            elif name == "show_sensor_timeline":
                raise RefusedAction("show_sensor_timeline needs a lane")
        if name == "show_diagnostic_overlay":
            self._check_suspects(checked["lane_id"], subject, fence)
        if name == "open_manual_reference":
            if not any(piece.place is not None and (piece.place.document_id, piece.place.page) == (checked["document_id"], checked["page"]) for piece in evidence):
                raise RefusedAction(f"page {checked['page']} of {checked['document_id']} is not among the evidence")
        return Action(name, checked, self._label(name, checked, subject), asked)

    def _check_part(self, part: str, as_sensor: bool, subject: Subject, fence: Fence, evidence: Iterable[Evidence]) -> None:
        if not self._registry.has_component(part):
            raise RefusedAction(f"there is no part {part!r}")
        if as_sensor and part not in self._sensors:
            raise RefusedAction(f"{part} is not a recorded sensor")
        # "The affected sensor" describes a part and does not name it.
        named = {*subject.parts} - {*subject.described} | {subject.selected}
        if part not in named and part not in subject.described and not any(part in piece.parts for piece in evidence):
            raise RefusedAction(f"{part} has nothing to do with this answer")
        if fence.policy is not None and part not in named and not fence.policy.may_point_at(part) and part not in self._on_display(subject):
            raise RefusedAction(f"at this assistance level the assistant points only at parts the player named: {part}",
                                f"At the {fence.level.capitalize()} level only parts that you name yourself are marked.")

    def _on_display(self, subject: Subject) -> set[str]:
        """The parts that the code on the display itself names. Pointing at them gives nothing away, on no level."""
        info = self._registry.error_codes.get(subject.shows)
        return {condition.component_id for condition in info.sensor_conditions} if info is not None else set()

    def _check_suspects(self, lane: int, subject: Subject, fence: Fence) -> None:
        if fence.policy is not None and not fence.guides:
            raise RefusedAction("no suspects at this assistance level", f"At the {fence.level.capitalize()} level the assistant does not point at possible causes.")
        if lane in (subject.lane, subject.here) and subject.shows not in self._registry.error_codes:
            raise RefusedAction("no code, no suspects", f"Lane {lane} shows no error code, so there are no possible causes to mark.")

    # ------------------------------------------------------------------ what the question orders

    def asked_for(self, subject: Subject, fence: Fence, evidence: Sequence[Evidence], manuals: bool = True) -> Ordered:
        """"Highlight the sweep motor", "show me the page": the wishes of a question as checked actions.
        ``manuals`` is False when nobody could look into them. That alone is told then, and not that a page is missing."""
        actions: list[Action] = []
        refused: list[str] = []
        for wish in subject.reading.wishes:
            try:
                if wish.thing == "page" and not manuals:
                    raise RefusedAction("the manuals could not be asked")
                meant = self._meant(wish, subject, evidence)
                if len(meant) > MAX_ORDERED:
                    refused.append(f"{len(meant)} places are too many to mark at once. These are the first {MAX_ORDERED}.")
                for name, arguments in meant[:MAX_ORDERED]:
                    action = self.build(name, arguments, subject, fence, evidence, asked=True)
                    if all((action.name, action.arguments) != (other.name, other.arguments) for other in actions):
                        actions.append(action)
            except RefusedAction as reason:
                if reason.told and reason.told not in refused:
                    refused.append(reason.told)
        return Ordered(tuple(actions), tuple(refused))

    def at_hand(self, subject: Subject, fence: Fence, evidence: Sequence[Evidence], watched: Mapping[str, tuple[str, ...]]) -> list[Action]:
        """The button that shows what an answer speaks of, when the question has ordered nothing:
        "Sweep release on lane 1" or "Why did lane 1 stop?". Whoever does not press it sees no change.
        An expert gets one for a part that they name themselves, and none that points somewhere else."""
        reading = subject.reading
        if reading.wishes or reading.operates or subject.unclear or reading.kind in ("limits", "about", "lookup"):
            return []
        built: list[Action] = []
        for name, arguments in self._at_hand(subject, watched if fence.policy is None or fence.guides else {}):
            try:
                built.append(self.build(name, arguments, subject, fence, evidence))
            except RefusedAction:
                continue
        return built

    def _at_hand(self, subject: Subject, watched: Mapping[str, tuple[str, ...]]) -> list[tuple[str, dict[str, Any]]]:
        reading, lane = subject.reading, subject.lane
        looks_back = reading.kind in ("history", "recurring", "maintenance")
        parts = subject.parts if len(subject.parts) <= MAX_AT_HAND else ()
        if parts:
            if looks_back and lane is not None and parts[0] in self._sensors:
                return [("show_sensor_timeline", {"sensor_id": parts[0]})]
            return [("highlight_component", {"component_id": part}) for part in parts]
        if lane is not None and looks_back:
            return [("show_cycle_timeline" if reading.has("cycles") else "show_fault_history", {"lane_id": lane})]
        if lane is not None and reading.kind == "status":
            return [("open_lane_dashboard", {"lane_id": lane})]
        if lane is not None and reading.kind == "troubleshoot" and subject.shows in subject.codes:
            return [("show_diagnostic_overlay", {"lane_id": lane})]
        if reading.kind in ("code", "explain") and len(subject.codes) == 1:
            return [("highlight_component", {"component_id": part}) for part in watched.get(subject.codes[0], ())[:MAX_AT_HAND]]
        return []

    def _meant(self, wish: Wish, subject: Subject, evidence: Sequence[Evidence]) -> list[tuple[str, dict[str, Any]]]:
        reading = subject.reading
        if wish.thing == "away":
            return [("clear_highlights", {})]
        if wish.thing == "page":
            place = self._page(subject, evidence)
            return [("open_manual_reference", {"document_id": place.document_id, "page": place.page})]
        if reading.unknown_lanes and not reading.lanes:
            # That there is no lane 7 stands in the answer.
            return []
        lanes = tuple(n for n in wish.lanes if 1 <= n <= LANES)
        if wish.lanes and not lanes:
            raise RefusedAction("no such lane", f"There is no lane {wish.lanes[0]} here.")
        lanes = lanes or subject.lanes
        # A panel shows one lane, a mark can be set on each.
        lane = lanes[0] if len(lanes) == 1 else subject.here if not lanes and not reading.every_lane else None
        parts = wish.parts or subject.parts
        if wish.thing in ("contact", "card", "sensor", "part"):
            if not parts:
                raise RefusedAction("no part", self._no_part(wish, subject))
            if wish.thing == "contact":
                contact = next((part for part in parts if part in self._sensors), None)
                return [("show_sensor_timeline", {"sensor_id": contact, "lane_id": self._one(lane, subject)})] if contact is not None else []
            if wish.thing == "card":
                return [("show_component_information", {"component_id": parts[0], "lane_id": lane})]
            places = lanes or (tuple(range(1, LANES + 1)) if reading.every_lane else (lane,))
            return [("highlight_sensor", {"sensor_id": part, "lane_id": n}) if part in self._sensors else ("highlight_component", {"component_id": part, "lane_id": n}) for n in places for part in parts]
        lane = self._one(lane, subject)
        return [({"suspects": "show_diagnostic_overlay", "stops": "show_fault_history", "cycles": "show_cycle_timeline"}.get(wish.thing, "open_lane_dashboard"), {"lane_id": lane})]

    @staticmethod
    def _one(lane: int | None, subject: Subject) -> int:
        """An instrument shows one lane. Which one is not guessed."""
        if lane is None:
            several = bool(subject.lanes or subject.reading.every_lane)
            raise RefusedAction("which lane", "An instrument shows one lane at a time, so none is opened. Name one lane." if several else "It is not clear which lane is meant. Name one.")
        return lane

    @staticmethod
    def _page(subject: Subject, evidence: Sequence[Evidence]) -> Place:
        """The page to open: the one that the question names, else the first that was found. When the whole
        search was a weak match, only a page that names the part or the code will do."""
        named = subject.reading.page
        found = [piece for piece in evidence if piece.source == "document" and piece.place is not None]
        if named is not None:
            found = [piece for piece in found if piece.place is not None and piece.place.page == named[0]]
        elif any(piece.title == WEAK for piece in evidence):
            found = [piece for piece in found if piece.parts & {*subject.parts} or piece.codes & {*subject.codes}]
        if found and (page := found[0].place) is not None:
            return page
        if named is not None and any(piece.title == NO_SUCH_MANUAL for piece in evidence):
            raise RefusedAction("no such manual", f"The {MANUALS[named[1]]} is not loaded, so none of its pages can be opened.")
        if named is not None:
            raise RefusedAction("no such page", f"There is no page {named[0]} in the {MANUALS[named[1]]}." if named[1] else f"There is no page {named[0]} in the manuals.")
        raise RefusedAction("no page fits", "No page of the manuals clearly fits, so none is opened.")

    def _no_part(self, wish: Wish, subject: Subject) -> str:
        """Why "the affected sensor" or "this part" is none."""
        if wish.called:
            return f"No part here is known as \"{wish.called[:60]}\", so nothing is shown. Use another name, or select the part in the hall."
        if not wish.affected:
            return "It is not clear which part is meant. Name it, or select it in the hall."
        lane = subject.lane or subject.here
        where = f"Lane {lane}" if lane is not None else "The machine"
        if subject.shows in self._registry.error_codes or subject.codes:
            return f"The manuals name no sensor for error code {(subject.codes or (subject.shows,))[0]}, so none is marked."
        return f"{where} shows {subject.shows}, which is no error code. There is no affected sensor to mark." if subject.shows else f"{where} shows no error code, so there is no affected sensor to mark."
