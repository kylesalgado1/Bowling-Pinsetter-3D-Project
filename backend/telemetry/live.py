"""The newest state of every machine, kept in memory.

It is what /lanes and /lanes/{id}/status answer from, so they work without PostgreSQL. Every answer
says how old it is: telemetry older than ``STALE_AFTER_S`` is reported as stale and never as the
present state of a machine.

Two games may send to one backend. Each session keeps its own state, and a question that names its
session is only ever answered with the readings of that session.
"""

from __future__ import annotations

import threading
import time
from collections import deque
from dataclasses import dataclass, field
from uuid import UUID

from backend.telemetry.models import Event, LaneLive, Session, TelemetryBatch

STALE_AFTER_S = 5.0
KEEP_EVENTS = 400
KEEP_SESSIONS = 4


@dataclass(frozen=True)
class Moment:
    """A copy of the live state, safe to read while new telemetry arrives."""

    session: Session | None = None
    sim_ms: int = 0
    paused: bool = False
    rate: float = 1.0
    age_s: float | None = None
    lanes: dict[int, LaneLive] = field(default_factory=dict)
    events: tuple[Event, ...] = ()

    @property
    def known(self) -> bool:
        return self.session is not None

    @property
    def stale(self) -> bool:
        return self.age_s is None or self.age_s > STALE_AFTER_S


@dataclass
class _Game:
    session: Session
    sim_ms: int = 0
    paused: bool = False
    rate: float = 1.0
    heard: float = 0.0
    lanes: dict[int, LaneLive] = field(default_factory=dict)
    events: deque[Event] = field(default_factory=lambda: deque(maxlen=KEEP_EVENTS))


class LiveState:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._games: dict[UUID, _Game] = {}

    def take(self, batch: TelemetryBatch, events: list[Event]) -> None:
        with self._lock:
            game = self._games.setdefault(batch.session.id, _Game(batch.session))
            game.session = batch.session
            game.sim_ms = batch.sim_ms
            game.paused = batch.paused
            game.rate = batch.rate
            game.heard = time.monotonic()
            for lane in batch.lanes:
                game.lanes[lane.lane] = lane
            game.events.extend(events)
            while len(self._games) > KEEP_SESSIONS:
                del self._games[min(self._games.values(), key=lambda one: one.heard).session.id]

    def now(self, session_id: UUID | None = None) -> Moment:
        """The state of one session, unknown when nothing was heard of it. Without a name it is the running session that began last."""
        with self._lock:
            clock = time.monotonic()
            if session_id is not None:
                game = self._games.get(session_id)
            else:
                # The tail of an earlier session may arrive after the first batch of the next one.
                game = max(self._games.values(), key=lambda one: (clock - one.heard <= STALE_AFTER_S, one.session.at), default=None)
            if game is None:
                return Moment()
            return Moment(session=game.session, sim_ms=game.sim_ms, paused=game.paused, rate=game.rate, age_s=clock - game.heard,
                          lanes=dict(game.lanes), events=tuple(game.events))
