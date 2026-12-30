"""Telemetry: what is accepted, how it reaches PostgreSQL, and what happens when PostgreSQL is away."""

from __future__ import annotations

import threading
import time
import unittest
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import timedelta
from typing import Any
from uuid import uuid4

from pydantic import ValidationError

from backend.config import Settings
from backend.db.database import Database, DatabaseUnavailable
from backend.telemetry.catalog import Catalog, Rejected, Row
from backend.telemetry.live import KEEP_SESSIONS, LiveState
from backend.telemetry.models import TelemetryBatch
from backend.telemetry.store import SessionMark, TelemetryStore
from backend.tests.db_support import DatabaseCase, Recording, first_step, store_all
from backend.tests.support import registry


class CatalogTest(unittest.TestCase):
    catalog: Catalog

    @classmethod
    def setUpClass(cls) -> None:
        cls.catalog = Catalog(registry())

    def rows(self, kind: str, lane: int = 1, **data: Any) -> list[Row]:
        return self.catalog.rows(self.catalog.read(Recording().add(1.0, lane, kind, **data)))

    def test_every_kind_the_recorder_writes_is_understood(self) -> None:
        procedure, step, part = first_step()
        contact = next(iter(sorted(self.catalog.sensors)))
        expected: list[tuple[str, int, dict[str, Any], list[str]]] = [
            ("session", 0, {"mode": "sandbox", "level": "expert", "seed": 1}, []),
            ("clock", 0, {"paused": True, "rate": 2.0}, ["clock_changes"]),
            ("contact", 2, {"component_id": contact, "closed": True}, ["sensor_readings"]),
            ("snapshot", 2, {"contacts": dict.fromkeys(sorted(self.catalog.sensors), False)}, ["sensor_readings"] * len(self.catalog.sensors)),
            ("state", 3, {"from": "idle_ready", "to": "stopped_fault"}, ["machine_states"]),
            ("fault", 4, {"code": "J1"}, ["fault_events"]),
            ("step", 1, {"code": "J1", "procedure_id": procedure, "step_id": step}, ["maintenance_records"]),
            ("verification", 1, {"code": "J1", "status": "pending"}, ["maintenance_records"]),
            ("verification", 1, {"code": "J1", "status": "passed"}, ["maintenance_records", "resolve"]),
            ("cycle", 1, {"cycle": "full", "duration_ms": 8400, "result": ""}, ["machine_cycles"]),
            ("cycle_stopped", 1, {"cycle": "full", "duration_ms": 1200, "result": "J1"}, ["machine_cycles"]),
            ("drive", 1, {"drive": "sweep", "running": True}, ["drive_changes"]),
        ]
        states = self.catalog.states
        self.assertIn("stopped_fault", states)
        for kind, lane, data, tables in expected:
            if kind == "state":
                data["from"] = next(s for s in sorted(states) if s != "stopped_fault")
            with self.subTest(kind=kind):
                self.assertEqual([row.table for row in self.rows(kind, lane, **data)], tables)
        self.assertIn(part, self.rows("step", 1, code="J1", procedure_id=procedure, step_id=step)[0].values)

    def test_hidden_or_unknown_things_are_refused(self) -> None:
        for kind, lane, data in (
            ("contact", 1, {"component_id": "table.swing_shaft", "closed": True}),
            ("contact", 1, {"component_id": "table.no_such_switch", "closed": True}),
            ("contact", 9, {"component_id": next(iter(self.catalog.sensors)), "closed": True}),
            ("state", 1, {"from": "idle", "to": "exploded"}),
            ("fault", 1, {"code": "ZZ"}),
            ("fault", 1, {"code": "J1", "cause_id": "foreign_object"}),
            ("fault", 1, {"code": "J1", "obstruction": "pin"}),
            ("drive", 1, {"drive": "warp", "running": True}),
            ("step", 1, {"code": "J1", "procedure_id": "x", "step_id": "y"}),
            ("wear", 1, {}),
        ):
            with self.subTest(kind=kind, data=data), self.assertRaises(Rejected):
                self.rows(kind, lane, **data)

    def test_a_batch_has_no_field_for_hidden_data(self) -> None:
        recording = Recording()
        lane = {"lane": 1, "state": "idle", "status": "operational"}
        TelemetryBatch.model_validate(recording.batch(lanes=[lane]))
        hidden: tuple[dict[str, Any], ...] = ({"actual_fault": "J1"}, {"drive_condition": 0.4}, {"suspects": []})
        for extra in hidden:
            with self.subTest(extra=extra), self.assertRaises(ValidationError):
                TelemetryBatch.model_validate(recording.batch(lanes=[lane | extra]))
        with self.assertRaises(ValidationError):
            TelemetryBatch.model_validate(recording.batch([recording.add(1, 1, "fault", code="J1")] * 501))


class StoreTest(DatabaseCase):
    def setUp(self) -> None:
        self.empty()

    def test_a_repair_closes_the_fault_it_proved(self) -> None:
        r = Recording()
        r.add(5, 2, "fault", code="J1")
        r.add(8, 2, "fault", code="01")
        r.add(30, 2, "verification", code="J1", status="failed")
        r.add(60, 2, "verification", code="J1", status="passed")
        r.add(90, 2, "fault", code="J1")
        store_all(self.database, r)
        with self.database.write() as connection:
            rows = connection.execute("SELECT code, sim_ms, resolved_sim_ms FROM fault_events ORDER BY sim_ms").fetchall()
        # The earlier J1 is closed at 60 s. The other code and the later J1 stay open.
        self.assertEqual(rows, [("J1", 5000, 60000), ("01", 8000, None), ("J1", 90000, None)])

    def test_sending_a_batch_twice_changes_nothing(self) -> None:
        r = Recording()
        r.add(5, 2, "fault", code="J1")
        r.add(6, 2, "cycle", cycle="full", duration_ms=8400, result="")
        store_all(self.database, r, r)
        self.assertEqual(self.one("SELECT count(*) FROM fault_events"), 1)
        self.assertEqual(self.one("SELECT count(*) FROM machine_cycles"), 1)

    def test_both_clocks_are_kept(self) -> None:
        r = Recording()
        r.add(5, 0, "clock", paused=True, rate=1.0)
        r.add(5, 0, "clock", paused=False, rate=4.0)
        r.add(9, 1, "fault", code="J1")
        store_all(self.database, r)
        ms, seconds = self.one("SELECT sim_ms, extract(epoch FROM recorded_at)::float8 FROM fault_events")
        self.assertEqual(ms, 9000)
        self.assertAlmostEqual(seconds, r.start.timestamp() + 9, places=3)
        self.assertEqual(self.one("SELECT array_agg(paused ORDER BY event_id) FROM clock_changes"), [True, False])

    def test_a_reset_in_the_middle_starts_a_new_session(self) -> None:
        first = Recording()
        first.add(400, 1, "fault", code="J1")
        # The game keeps counting its entries, but the simulation clock starts again.
        second = Recording(first_id=first.events[-1]["id"] + 1)
        second.add(2, 1, "fault", code="J1")
        store_all(self.database, first, second)
        self.assertEqual(self.one("SELECT count(*) FROM simulation_sessions"), 2)
        self.assertEqual(self.one("SELECT array_agg(sim_ms ORDER BY event_id) FROM fault_events"), [400000, 2000])

    def test_one_bad_row_does_not_cost_the_others(self) -> None:
        r = Recording()
        good = r.add(5, 2, "fault", code="J1")
        batch = TelemetryBatch.model_validate(r.batch())
        catalog = Catalog(registry())
        rows = catalog.rows(catalog.read(good))
        # Past the checks on purpose: a code that PostgreSQL does not know.
        rows.append(Row("fault_events", (r.id, 99, 2, "ZZ", 6000, batch.session.at and rows[0].values[-1])))
        store = TelemetryStore(self.database, 0)
        store.start()
        self.addCleanup(store.stop)
        with self.assertLogs("bowlingsim.backend.telemetry", "WARNING"):
            store.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, 0), rows)
            self.assertTrue(store.flush())
            store.stop()
        self.assertEqual(self.one("SELECT count(*) FROM fault_events"), 1)
        self.assertEqual((store.counts.written, store.counts.refused), (1, 1))

    def test_an_outage_is_waited_out(self) -> None:
        flaky = _FlakyDatabase(self.settings)
        self.addCleanup(flaky.close)
        store = TelemetryStore(flaky, 0)
        store.start()
        self.addCleanup(store.stop)
        catalog = Catalog(registry())
        r = Recording()
        flaky.away = True
        for second in range(1, 41):
            event = r.add(second, 1 + second % 4, "fault", code="J1")
            batch = TelemetryBatch.model_validate(r.batch([event]))
            begin = time.perf_counter()
            self.assertTrue(store.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, 0), catalog.rows(catalog.read(event))))
            self.assertLess(time.perf_counter() - begin, 0.05, "a request must never wait for the database")
        time.sleep(0.3)
        self.assertEqual(self.one("SELECT count(*) FROM fault_events"), 0)
        flaky.away = False
        self.assertTrue(store.flush())
        store.stop()
        self.assertEqual(self.one("SELECT array_agg(sim_ms ORDER BY event_id) FROM fault_events"), [1000 * s for s in range(1, 41)])
        self.assertEqual(store.counts.dropped, 0)


class _FlakyDatabase(Database):
    away = False

    @contextmanager
    def _gate(self) -> Iterator[Any]:
        if self.away:
            raise DatabaseUnavailable("switched off by the test")
        with super().write() as connection:
            yield connection

    def write(self) -> Any:
        return self._gate()


class BoundedQueueTest(unittest.TestCase):
    def test_a_full_queue_drops_the_oldest_and_says_so(self) -> None:
        database = Database(Settings(database_url="postgresql://nobody@127.0.0.1:1/none"))
        store = TelemetryStore(database, 0, max_rows=10)  # never started
        catalog = Catalog(registry())
        r = Recording()
        for second in range(1, 26):
            r.add(second, 1, "fault", code="J1")
        batch = TelemetryBatch.model_validate(r.batch())
        store.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, 0), [row for e in batch.events for row in catalog.rows(catalog.read(e))])
        self.assertEqual((store.counts.queued, store.counts.dropped), (10, 15))
        kept = [row.values[4] for _, row in store._rows]
        self.assertEqual(kept, [1000 * s for s in range(16, 26)])

    def test_without_a_database_nothing_is_queued(self) -> None:
        store = TelemetryStore(Database(Settings()), 0)
        batch = TelemetryBatch.model_validate(Recording().batch())
        self.assertFalse(store.offer(SessionMark(batch.session, batch.sent_at, 0, 0), []))


class LiveStateTest(unittest.TestCase):
    def test_a_late_batch_of_an_older_session_does_not_come_back(self) -> None:
        old = Recording()
        new = Recording(start=old.start + timedelta(seconds=60))
        live = LiveState()
        lane = {"lane": 1, "state": "idle", "status": "operational"}
        live.take(TelemetryBatch.model_validate(old.batch(lanes=[lane])), [])
        live.take(TelemetryBatch.model_validate(new.batch(lanes=[lane | {"status": "fault"}])), [])
        live.take(TelemetryBatch.model_validate(old.batch(lanes=[lane])), [])
        now = live.now()
        assert now.session is not None
        self.assertEqual(now.session.id, new.id)
        self.assertEqual(now.lanes[1].status, "fault")

    def test_two_games_keep_their_own_readings(self) -> None:
        first = Recording()
        second = Recording(start=first.start + timedelta(seconds=60))
        live = LiveState()
        for game, status in ((first, "fault"), (second, "operational")):
            live.take(TelemetryBatch.model_validate(game.batch(lanes=[{"lane": 1, "state": "idle", "status": status}])), [])
        self.assertEqual([live.now(game.id).lanes[1].status for game in (first, second)], ["fault", "operational"])
        self.assertFalse(live.now(uuid4()).known, "nobody else's readings stand in for a game that sent none")
        # The later game is closed, the earlier one goes on.
        live._games[second.id].heard -= 6.0
        newest = live.now().session
        assert newest is not None
        self.assertEqual(newest.id, first.id)
        for _ in range(8):
            live.take(TelemetryBatch.model_validate(Recording().batch()), [])
        self.assertLessEqual(len(live._games), KEEP_SESSIONS)

    def test_silence_turns_it_stale(self) -> None:
        live = LiveState()
        self.assertFalse(live.now().known)
        game = Recording()
        live.take(TelemetryBatch.model_validate(game.batch()), [])
        self.assertFalse(live.now().stale)
        live._games[game.id].heard -= 6.0
        self.assertTrue(live.now().stale)

    def test_readers_and_writers_do_not_meet(self) -> None:
        live = LiveState()
        batch = TelemetryBatch.model_validate(Recording().batch(lanes=[{"lane": n, "state": "idle", "status": "operational"} for n in range(1, 5)]))
        stop = threading.Event()
        seen: list[int] = []

        def read() -> None:
            while not stop.is_set():
                seen.append(len(live.now().lanes))

        thread = threading.Thread(target=read)
        thread.start()
        for _ in range(500):
            live.take(batch, [])
        stop.set()
        thread.join()
        self.assertLessEqual(set(seen), {0, 4})


if __name__ == "__main__":
    unittest.main()
