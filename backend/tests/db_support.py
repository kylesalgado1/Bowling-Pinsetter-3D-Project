"""A throwaway PostgreSQL database, and a small recorder to fill it.

The tests that need PostgreSQL are skipped when it is not running. With BOWLINGSIM_REQUIRE_DATABASE=1
they fail instead, so a report can never quietly leave them out.
"""

from __future__ import annotations

import atexit
import dataclasses
import os
import time
import unittest
from datetime import UTC, datetime, timedelta
from functools import cache
from typing import Any
from uuid import UUID, uuid4

import psycopg
from psycopg import sql
from psycopg.conninfo import make_conninfo

from backend.config import Settings
from backend.db.database import Database
from backend.db.migrate import load_reference_data, migrate, set_up_reader
from backend.documents.ingest import Ingest, file_of
from backend.documents.search import Search
from backend.telemetry.catalog import Catalog
from backend.telemetry.models import TelemetryBatch
from backend.telemetry.store import SessionMark, TelemetryStore
from backend.tests.support import DATA_DIR, offline_settings, registry


def _skip(reason: str) -> None:
    if os.environ.get("BOWLINGSIM_REQUIRE_DATABASE") == "1":
        raise AssertionError(reason)
    raise unittest.SkipTest(reason)


@cache
def _own_database(which: str) -> Settings | str:
    """Settings for a fresh, migrated database, or why there is none."""
    real = Settings.from_env()
    if real.database_url is None or real.reader_password is None:
        return "PostgreSQL is not configured (python -m backend.db.setup_env)"
    name = f"bowlingsim_test_{os.getpid()}{which}"
    try:
        with psycopg.connect(real.database_url, autocommit=True, connect_timeout=2) as admin:
            admin.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(name)))
    except psycopg.OperationalError as error:
        return f"PostgreSQL is not running (docker compose up -d database): {str(error).splitlines()[0]}"

    def drop() -> None:
        with psycopg.connect(str(real.database_url), autocommit=True, connect_timeout=2) as admin:
            admin.execute(sql.SQL("DROP DATABASE IF EXISTS {} WITH (FORCE)").format(sql.Identifier(name)))

    atexit.register(drop)
    url = make_conninfo(real.database_url, dbname=name)
    with psycopg.connect(url, autocommit=True) as connection:
        migrate(connection)
        # The role belongs to the whole server, so it keeps the password that the real database uses.
        # Another test process may be changing it at the same moment.
        for attempt in range(5):
            try:
                set_up_reader(connection, real.reader_password)
                break
            except psycopg.errors.InternalError_:
                if attempt == 4:
                    raise
                time.sleep(0.2)
        load_reference_data(connection, DATA_DIR)
    return dataclasses.replace(offline_settings(), database_url=url, reader_password=real.reader_password)


def database_settings(which: str = "") -> Settings:
    """The database of this test process, or another one beside it when ``which`` names one."""
    settings = _own_database(which)
    if isinstance(settings, str):
        _skip(settings)
    assert isinstance(settings, Settings)
    return settings


class DatabaseCase(unittest.TestCase):
    """Every test class starts with empty telemetry tables."""

    settings: Settings
    database: Database

    @classmethod
    def setUpClass(cls) -> None:
        cls.settings = database_settings()
        cls.database = Database(cls.settings)
        cls.addClassCleanup(cls.database.close)
        cls.empty()

    @classmethod
    def empty(cls) -> None:
        with cls.database.write() as connection:
            connection.execute("TRUNCATE simulation_sessions, chat_sessions CASCADE")

    def one(self, statement: str, *values: Any) -> Any:
        with self.database.write() as connection:
            row = connection.execute(statement, values).fetchone()
        return row[0] if row is not None and len(row) == 1 else row


class LibraryCase(DatabaseCase):
    """With all four manuals, which are read once for each test process."""

    search: Search
    _ready = False

    @classmethod
    def setUpClass(cls) -> None:
        absent = [doc.local_filename for doc in registry().documents.values() if not file_of(doc, offline_settings()).is_file()]
        if absent:
            raise unittest.SkipTest(f"not in data/documentation: {', '.join(absent)}")
        super().setUpClass()
        if not LibraryCase._ready:
            outcomes = Ingest(cls.settings, cls.database, registry()).run()
            assert [outcome.state for outcome in outcomes] == ["stored"] * 4, outcomes
            LibraryCase._ready = True
        cls.search = Search(cls.database, registry())


class Recording:
    """Writes entries the way godot/scripts/telemetry/telemetry_recorder.gd does."""

    def __init__(self, start: datetime | None = None, mode: str = "sandbox", level: str = "beginner", first_id: int = 1) -> None:
        self.start = start or datetime.now(UTC) - timedelta(minutes=10)
        self.session: dict[str, Any] = {"id": str(uuid4()), "mode": mode, "level": level, "seed": 7, "at": self.start.timestamp()}
        self.events: list[dict[str, Any]] = []
        self.last_ms = 0
        self._next = first_id

    @property
    def id(self) -> UUID:
        return UUID(self.session["id"])

    def add(self, seconds: float, lane: int, kind: str, **data: Any) -> dict[str, Any]:
        ms = round(seconds * 1000)
        self.last_ms = max(self.last_ms, ms)
        event = {"id": self._next, "session_id": self.session["id"], "ms": ms, "at": self.start.timestamp() + seconds, "lane": lane, "kind": kind, **data}
        self._next += 1
        self.events.append(event)
        return event

    def batch(self, events: list[dict[str, Any]] | None = None, **fields: Any) -> dict[str, Any]:
        return {"session": self.session, "sent_at": self.start.timestamp() + self.last_ms / 1000.0, "sim_ms": self.last_ms,
                "events": self.events if events is None else events, **fields}


def store_all(database: Database, *recordings: Recording) -> TelemetryStore:
    """Sends recordings through the same models, checks and writer as the service does."""
    catalog = Catalog(registry())
    store = TelemetryStore(database, retention_days=0)
    store.start()
    for recording in recordings:
        batch = TelemetryBatch.model_validate(recording.batch())
        rows = [row for raw in batch.events for row in catalog.rows(catalog.read(raw))]
        store.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, batch.dropped), rows)
    if not store.flush():
        raise AssertionError("the telemetry was not written in time")
    store.stop()
    return store


def first_step() -> tuple[str, str, str]:
    """Any real step, so that the test does not depend on one procedure's name."""
    procedure = next(iter(registry().procedures.values()))
    step = procedure.steps[0]
    return step.procedure_id, step.step_id, step.target_component_id


RUN = "running"
STOP = "stopped_fault"


def two_shifts() -> tuple[Recording, Recording]:
    """Two sessions: 1000 simulated seconds two days ago, 600 simulated seconds just now."""
    now = datetime.now(UTC)
    a = Recording(start=now - timedelta(days=2))
    for lane, durations in ((1, (8000, 9000, 10000, 9000)), (2, (12000, 12000)), (3, (8000,) * 10), (4, (8500,) * 5)):
        for n, ms in enumerate(durations):
            a.add(20 + 15 * n, lane, "cycle", cycle="full", duration_ms=ms, result="")
    # Lane 4 stops with J1 at 100 s and 600 s. Both repairs are proven.
    for start, proven, end in ((100, 140, 150), (600, 690, 700)):
        a.add(start, 4, "state", **{"from": RUN, "to": STOP})
        a.add(start, 4, "fault", code="J1")
        a.add(proven, 4, "verification", code="J1", status="passed")
        a.add(end, 4, "state", **{"from": STOP, "to": RUN})
    # Lane 1 loses a cycle to J1 at 300 s and is back at 400 s.
    a.add(300, 1, "cycle_stopped", cycle="full", duration_ms=1500, result="J1")
    a.add(300, 1, "state", **{"from": RUN, "to": STOP})
    a.add(300, 1, "fault", code="J1")
    procedure, step, _ = first_step()
    a.add(350, 1, "step", code="J1", procedure_id=procedure, step_id=step)
    a.add(390, 1, "verification", code="J1", status="passed")
    a.add(400, 1, "state", **{"from": STOP, "to": RUN})
    # Lane 2 stops with code 01 at 500 s and is never repaired.
    a.add(500, 2, "state", **{"from": RUN, "to": STOP})
    a.add(500, 2, "fault", code="01")
    a.add(1000, 0, "clock", paused=True, rate=1.0)

    b = Recording(start=now - timedelta(seconds=600))
    b.add(0, 1, "snapshot", contacts={"table.switch_ts1": False, "table.switch_a": True, "sweep.switch_g": False})
    b.add(180, 1, "contact", component_id="table.switch_a", closed=False)
    b.add(195, 1, "contact", component_id="sweep.switch_g", closed=True)
    b.add(196, 1, "drive", drive="sweep", running=True)
    b.add(199, 1, "drive", drive="sweep", running=False)
    b.add(200, 1, "contact", component_id="table.switch_ts1", closed=True)
    b.add(200, 1, "state", **{"from": RUN, "to": STOP})
    b.add(200, 1, "fault", code="J1")
    b.add(320, 1, "contact", component_id="table.switch_ts1", closed=False)
    b.add(600, 0, "clock", paused=False, rate=1.0)
    return a, b
