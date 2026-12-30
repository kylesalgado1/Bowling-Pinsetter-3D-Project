"""The names telemetry may use, and how one recorder entry becomes database rows.

PostgreSQL refuses a row that points at an unknown component, state or code, and one refused row
would undo its whole batch. So every entry is checked here first, against the same data files the
reference tables are loaded from.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from pydantic import ValidationError

from backend.db.migrate import LANES, sensor_rows
from backend.diagnostics.registry import DataRegistry
from backend.telemetry.models import Event, moment

# The five drives the game's recorder names (telemetry_recorder.gd) and the parts that turn.
DRIVES: dict[str, str] = {
    "table": "table.assembly",
    "sweep": "sweep.assembly",
    "elevator": "elevator.assembly",
    "distributor": "distributor.motor",
    "accelerator": "ball_accelerator.motor",
}


class Rejected(ValueError):
    """An entry that names something the data files do not have, or misses a field."""


@dataclass(frozen=True)
class Row:
    """One insert. `table` picks the statement in store.py and `values` fills it."""

    table: str
    values: tuple[Any, ...]


class Catalog:
    def __init__(self, registry: DataRegistry) -> None:
        self.sensors: frozenset[str] = frozenset(row[0] for row in sensor_rows(registry))
        self.states: frozenset[str] = frozenset(s["state_id"] for s in registry.machine_states["states"])
        self.codes: frozenset[str] = frozenset(registry.error_codes)
        self.components: frozenset[str] = frozenset(registry.components)
        self.step_parts: dict[tuple[str, str], str] = {
            (step.procedure_id, step.step_id): step.target_component_id for procedure in registry.procedures.values() for step in procedure.steps
        }

    def read(self, raw: dict[str, Any]) -> Event:
        try:
            return Event.model_validate(raw)
        except ValidationError as error:
            first = error.errors()[0]
            raise Rejected(f"{'.'.join(map(str, first['loc']))}: {first['msg']}") from error

    def rows(self, event: Event) -> list[Row]:
        """The rows an entry becomes. An entry that only matters live (a session's opening) gives none."""
        key = (event.session_id, event.id)
        when = (event.ms, moment(event.at))
        if event.kind == "session":
            return []
        if event.kind == "clock":
            return [Row("clock_changes", (*key, self._need(event.paused, "paused"), self._need(event.rate, "rate"), *when))]
        if not 1 <= event.lane <= LANES:
            raise Rejected(f"lane {event.lane}")
        at_lane = (*key, event.lane)
        match event.kind:
            case "contact":
                sensor = self._known(event.component_id, self.sensors, "sensor")
                return [Row("sensor_readings", (*at_lane, sensor, self._need(event.closed, "closed"), *when))]
            case "snapshot":
                readings = self._need(event.contacts, "contacts")
                return [Row("sensor_readings", (*at_lane, self._known(name, self.sensors, "sensor"), closed, *when)) for name, closed in readings.items()]
            case "state":
                before = self._known(event.from_state, self.states, "state")
                after = self._known(event.to_state, self.states, "state")
                return [Row("machine_states", (*at_lane, before, after, *when))]
            case "fault":
                return [Row("fault_events", (*at_lane, self._known(event.code, self.codes, "code"), *when))]
            case "step":
                code = self._known(event.code, self.codes, "code") if event.code else None
                step = (self._need(event.procedure_id, "procedure_id"), self._need(event.step_id, "step_id"))
                part = self.step_parts.get(step)
                if part is None:
                    raise Rejected(f"step {step[0]}/{step[1]}")
                return [Row("maintenance_records", (*at_lane, "step", code, *step, part, "done", *when))]
            case "verification":
                code = self._known(event.code, self.codes, "code")
                status = self._need(event.status, "status")
                rows = [Row("maintenance_records", (*at_lane, "restart_test", code, None, None, None, status, *when))]
                if status == "passed":
                    rows.append(Row("resolve", (*when, event.session_id, event.lane, code, event.ms)))
                return rows
            case "cycle" | "cycle_stopped":
                whole = event.kind == "cycle"
                stopped = None if whole else (event.result or "")
                return [Row("machine_cycles", (*at_lane, self._need(event.cycle, "cycle"), whole, stopped, self._need(event.duration_ms, "duration_ms"), *when))]
            case "drive":
                part = DRIVES.get(event.drive or "")
                if part is None:
                    raise Rejected(f"drive {event.drive}")
                return [Row("drive_changes", (*at_lane, part, self._need(event.running, "running"), *when))]
        raise Rejected(f"kind {event.kind}")

    @staticmethod
    def _need(value: Any, name: str) -> Any:
        if value is None:
            raise Rejected(f"no {name}")
        return value

    @staticmethod
    def _known(value: str | None, names: frozenset[str], what: str) -> str:
        if value is None or value not in names:
            raise Rejected(f"{what} {value}")
        return value
