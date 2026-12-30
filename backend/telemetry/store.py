"""Writes telemetry to PostgreSQL from one background thread.

``offer`` only appends to a bounded queue, so a request never waits for the database. The thread
takes what has gathered, writes it in one transaction and goes back to sleep. While PostgreSQL is
away the queue fills up, then the oldest rows go first and are counted. The game never notices.
"""

from __future__ import annotations

import logging
import threading
import time
from collections import deque
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Any

import psycopg

from backend.db.database import Connection, Database, DatabaseUnavailable
from backend.telemetry.catalog import Row
from backend.telemetry.models import Session, moment

logger = logging.getLogger("bowlingsim.backend.telemetry")

MAX_ROWS = 20_000
WRITE_EVERY_S = 0.5
BATCH_ROWS = 2_000
PRUNE_EVERY_S = 6 * 3600.0

_COLUMNS: dict[str, str] = {
    "sensor_readings": "session_id, event_id, lane_id, sensor_id, closed, sim_ms, recorded_at",
    "machine_states": "session_id, event_id, lane_id, from_state, to_state, sim_ms, recorded_at",
    "fault_events": "session_id, event_id, lane_id, code, sim_ms, recorded_at",
    "maintenance_records": "session_id, event_id, lane_id, kind, code, procedure_id, step_id, component_id, result, sim_ms, recorded_at",
    "machine_cycles": "session_id, event_id, lane_id, kind, completed, stopped_code, duration_ms, sim_ms, recorded_at",
    "drive_changes": "session_id, event_id, lane_id, component_id, running, sim_ms, recorded_at",
    "clock_changes": "session_id, event_id, paused, rate, sim_ms, recorded_at",
}
STATEMENTS: dict[str, str] = {
    table: f"INSERT INTO {table} ({columns}) VALUES ({', '.join(['%s'] * len(columns.split(', ')))}) ON CONFLICT DO NOTHING"
    for table, columns in _COLUMNS.items()
}
# A passed restart test closes every open fault of that code on that machine in that session.
STATEMENTS["resolve"] = (
    "UPDATE fault_events SET resolved_sim_ms = %s, resolved_at = %s "
    "WHERE session_id = %s AND lane_id = %s AND code = %s AND resolved_at IS NULL AND sim_ms <= %s"
)
SESSION = (
    "INSERT INTO simulation_sessions (session_id, mode, level, seed, started_at, last_seen, last_sim_ms, dropped) "
    "VALUES (%s, %s, %s, %s, %s, %s, %s, %s) ON CONFLICT (session_id) DO UPDATE SET "
    "last_seen = greatest(simulation_sessions.last_seen, EXCLUDED.last_seen), "
    "last_sim_ms = greatest(simulation_sessions.last_sim_ms, EXCLUDED.last_sim_ms), "
    "dropped = greatest(simulation_sessions.dropped, EXCLUDED.dropped)"
)


@dataclass(frozen=True)
class SessionMark:
    """How far a session has come. It is written before the rows that point at it."""

    session: Session
    seen: float
    sim_ms: int
    dropped: int


@dataclass
class Counts:
    queued: int = 0
    written: int = 0
    dropped: int = 0
    refused: int = 0
    batches: int = 0
    last_write_ms: float = 0.0


class TelemetryStore:
    def __init__(self, database: Database, retention_days: int, max_rows: int = MAX_ROWS) -> None:
        self._database = database
        self._retention_days = retention_days
        self._max_rows = max_rows
        self._rows: deque[tuple[str, Row]] = deque()
        self._marks: dict[str, SessionMark] = {}
        self._lock = threading.Lock()
        self._wake = threading.Event()
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._next_prune = 0.0
        self.counts = Counts()

    def start(self) -> None:
        if self._thread is None and self._database.configured:
            self._thread = threading.Thread(target=self._run, name="telemetry-writer", daemon=True)
            self._thread.start()

    def stop(self) -> None:
        """Writes what is waiting, if the database answers, and ends the thread."""
        self._stop.set()
        self._wake.set()
        if self._thread is not None:
            self._thread.join(5.0)
            self._thread = None

    def offer(self, mark: SessionMark, rows: Sequence[Row]) -> bool:
        """False when there is no database to write to. Never blocks on one."""
        if not self._database.configured:
            return False
        session = str(mark.session.id)
        with self._lock:
            self._marks[session] = mark
            for row in rows:
                if len(self._rows) >= self._max_rows:
                    self._rows.popleft()
                    self.counts.dropped += 1
                self._rows.append((session, row))
            self.counts.queued = len(self._rows)
        self._wake.set()
        return True

    def flush(self, timeout: float = 5.0) -> bool:
        """For tests and the command line: waits until the queue is empty."""
        until = time.monotonic() + timeout
        while time.monotonic() < until:
            with self._lock:
                if not self._rows and not self._marks:
                    return True
            self._wake.set()
            time.sleep(0.02)
        return False

    # ------------------------------------------------------------------ the thread

    def _run(self) -> None:
        while not self._stop.is_set():
            self._wake.wait(WRITE_EVERY_S)
            self._wake.clear()
            if self._write_waiting():
                self._prune()
            # Let a burst gather, so that it becomes one transaction.
            self._stop.wait(0.05)
        self._write_waiting()

    def _write_waiting(self) -> bool:
        """Takes one batch. A batch the database could not take goes back to the front."""
        while True:
            with self._lock:
                marks = dict(self._marks)
                batch = [self._rows.popleft() for _ in range(min(BATCH_ROWS, len(self._rows)))]
                self._marks.clear()
            if not batch and not marks:
                return self._database.configured
            begin = time.perf_counter()
            try:
                refused = self._write(marks, batch)
            except DatabaseUnavailable:
                self._put_back(marks, batch)
                return False
            except psycopg.Error as error:
                logger.error("A telemetry batch was lost: %s", error)
                refused = len(batch)
            self.counts.refused += refused
            self.counts.written += len(batch) - refused
            self.counts.batches += 1
            self.counts.last_write_ms = (time.perf_counter() - begin) * 1000.0
            with self._lock:
                self.counts.queued = len(self._rows)

    def _put_back(self, marks: dict[str, SessionMark], batch: list[tuple[str, Row]]) -> None:
        with self._lock:
            self._marks = marks | self._marks
            room = max(0, self._max_rows - len(self._rows))
            self.counts.dropped += max(0, len(batch) - room)
            self._rows.extendleft(reversed(batch[len(batch) - room :] if room < len(batch) else batch))
            self.counts.queued = len(self._rows)

    def _write(self, marks: dict[str, SessionMark], batch: list[tuple[str, Row]]) -> int:
        try:
            with self._database.write() as connection:
                self._write_marks(connection, marks)
                for table, rows in _runs(batch):
                    with connection.cursor() as cursor:
                        cursor.executemany(STATEMENTS[table], rows)
            return 0
        except (psycopg.DataError, psycopg.IntegrityError) as error:
            logger.warning("A telemetry batch was refused, writing its rows one by one: %s", str(error).splitlines()[0])
        refused = 0
        with self._database.write() as connection:
            self._write_marks(connection, marks)
            for _, row in batch:
                try:
                    with connection.transaction():
                        connection.execute(STATEMENTS[row.table], row.values)
                except (psycopg.DataError, psycopg.IntegrityError):
                    refused += 1
        return refused

    @staticmethod
    def _write_marks(connection: Connection, marks: dict[str, SessionMark]) -> None:
        for mark in marks.values():
            s = mark.session
            connection.execute(SESSION, (s.id, s.mode, s.level, s.seed, moment(s.at), moment(mark.seen), mark.sim_ms, mark.dropped))

    def _prune(self) -> None:
        if self._retention_days <= 0 or time.monotonic() < self._next_prune:
            return
        self._next_prune = time.monotonic() + PRUNE_EVERY_S
        try:
            removed = prune(self._database, self._retention_days)
        except (DatabaseUnavailable, psycopg.Error) as error:
            logger.warning("Old telemetry was not removed: %s", error)
            return
        if removed:
            logger.info("Removed %d session(s) older than %d days", removed, self._retention_days)


def prune(database: Database, days: int) -> int:
    """Deletes sessions not seen for `days` days, with everything recorded in them, and old chats."""
    with database.write() as connection:
        old = connection.execute("DELETE FROM simulation_sessions WHERE last_seen < now() - make_interval(days => %s)", (days,))
        connection.execute("DELETE FROM chat_sessions WHERE updated_at < now() - make_interval(days => %s)", (days,))
        return int(old.rowcount)


def _runs(batch: list[tuple[str, Row]]) -> list[tuple[str, list[tuple[Any, ...]]]]:
    """Neighbouring rows of the same table together. The order stays, because a repair closes a fault
    that has to be in the table first."""
    runs: list[tuple[str, list[tuple[Any, ...]]]] = []
    waiting: dict[str, list[tuple[Any, ...]]] = {}
    for _, row in batch:
        if row.table == "resolve":
            runs.extend(waiting.items())
            waiting = {}
            runs.append(("resolve", [row.values]))
        else:
            waiting.setdefault(row.table, []).append(row.values)
    runs.extend(waiting.items())
    return runs
