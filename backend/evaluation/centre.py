"""The made-up month of world.py in a database of its own, with the whole assistant on top of it.

It needs PostgreSQL. The database belongs to this process and is dropped when it ends.
"""

from __future__ import annotations

import dataclasses
import json
from pathlib import Path
from typing import Any
from uuid import UUID

from backend.config import Settings
from backend.db.database import Database
from backend.db.migrate import sensor_rows
from backend.documents.ingest import Ingest
from backend.documents.search import Search
from backend.evaluation.world import HABITS, LATER, NOW, Plot, Reference, end_with_a_jam, end_with_a_stop, live_lanes, recordings, send, snapshot
from backend.intelligence.queries import Intelligence, Result
from backend.orchestrator.evidence import Evidence
from backend.orchestrator.memory import Memory
from backend.orchestrator.service import Assistant, Event
from backend.providers.chat import ChatModel, make_chat_model
from backend.schemas.models import AssistantContext
from backend.telemetry.live import LiveState
from backend.telemetry.models import TelemetryBatch
from backend.tests.db_support import database_settings
from backend.tests.support import offline_settings, registry

SEED = 2027
# What the game itself sent for a lane 1 that had just stopped with one of these codes.
SNAPSHOTS = Path(__file__).parents[1] / "tests" / "fixtures" / "godot_context_snapshots.json"
STAGES = {"J1": "stopped_j1", "J2": "j2_stopped", "EL": "el_stopped", "EJ": "ej_stopped", "BA": "ba_stopped"}


def writer(name: str | None) -> ChatModel | None:
    """The language model of this name. Claude and Gemini need their key in .env, and every request costs money. Any other name is a model in Ollama."""
    if name is None:
        return None
    known = Settings.from_env()
    if name.startswith("claude"):
        found = make_chat_model(dataclasses.replace(known, provider="claude", claude_model=name, local_model=None))
    elif name.startswith("gemini"):
        found = make_chat_model(dataclasses.replace(known, provider="gemini", gemini_model=name, local_model=None))
    else:
        found = make_chat_model(dataclasses.replace(offline_settings(), local_model=name))
    if found is None:
        raise SystemExit(f"There is no key for {name} in .env.")
    return found


class Centre:
    def __init__(self, model: str | None = None, jam: bool = False, manuals: bool = False, plot: Plot | None = None) -> None:
        """``jam`` lets lane 1 stand with J1 at the end. ``plot`` is another month altogether, with a stop of its own."""
        settings = database_settings()
        self.database = Database(settings)
        if manuals:
            Ingest(settings, self.database, registry()).run()
        self.made = recordings(plot.seed if plot is not None else SEED, registry(), habits=plot.habits if plot is not None else HABITS)
        # The lane that stands at the end, and its code.
        self.stands = (plot.lane, plot.code) if plot is not None else (1, "J1") if jam else None
        if plot is not None:
            end_with_a_stop(self.made[-1], plot.lane, plot.code, self._from_the_game(plot.code, "beginner")["sensor_readings"], [str(row[0]) for row in sensor_rows(registry())])
        elif jam:
            end_with_a_jam(self.made[-1])
        self.now = LATER if self.stands is not None else NOW
        self.entries = send(self.database, registry(), self.made)
        self.reference = Reference(self.made, registry())
        self.lanes = live_lanes(self.made[-1], registry())
        self.live = LiveState()
        self.ran: list[Result] = []
        self.refused: list[dict[str, str]] = []
        self.pieces: list[Evidence] = []
        self.intelligence = Intelligence(self.database, self.ran.append)
        self.search = Search(self.database, registry())
        self.assistant = Assistant(registry(), self.live, self.intelligence, self.search, Memory(self.database), writer(model), clock=lambda: self.now)
        self.assistant.watch = self._watch

    def _watch(self, what: str, seen: Any) -> None:
        if what == "refused":
            self.refused.append(seen)
        else:
            self.pieces = list(seen)

    def close(self) -> None:
        self.assistant.memory.close()
        self.database.close()

    @property
    def session(self) -> str:
        return str(self.made[-1].session["id"])

    def ask(self, question: str, chat_id: UUID | None = None, here: int = 1, level: str = "beginner", selected: str | None = None) -> list[Event]:
        self.ran.clear()
        self.refused = []
        # The readings arrive again before every question, so they are never old.
        self.live.take(TelemetryBatch.model_validate(self.made[-1].batch([], lanes=self.lanes)), [])
        return list(self.assistant.answer(question, chat_id, AssistantContext.model_validate(self._snapshot(here, level, selected))))

    @staticmethod
    def _from_the_game(code: str, level: str) -> dict[str, Any]:
        real: dict[str, Any] = next(item["context"] for item in json.loads(SNAPSHOTS.read_text(encoding="utf-8")) if item["stage"] == f"{STAGES[code]}/{level}")
        return real

    def _snapshot(self, here: int, level: str, selected: str | None) -> dict[str, Any]:
        if self.stands is not None and here == self.stands[0]:
            return self._from_the_game(self.stands[1], level) | {"lane_id": f"lane_{here:02d}", "camera_target": selected, "selected_tool": None}
        return snapshot(self.lanes[here - 1], registry(), level, selected)
