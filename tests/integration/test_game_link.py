"""The game, the backend and PostgreSQL together: a scripted shift has to arrive whole, and the
physics has to be the same whatever the backend does.

    .venv/bin/python -m unittest tests.integration.test_game_link -v

About two minutes. Needs Godot, and PostgreSQL for the first class (docker compose up -d database).
"""

from __future__ import annotations

import json
import tempfile
import time
import unittest
from pathlib import Path
from typing import Any

from backend.db.database import Database
from backend.intelligence.queries import Intelligence
from backend.tests.db_support import database_settings
from tests.integration.support import REPO, Backend, Game, Relay, SilentServer, fetch, free_port, need_godot

SHIFT = "res://tools/record_telemetry.tscn"
TRACE = "res://tools/trace_simulation.tscn"
TRACE_S = 40


class TheShiftArrives(unittest.TestCase):
    truth: dict[str, Any]
    events: list[dict[str, Any]]
    backend: Backend
    database: Database
    sql: Intelligence

    @classmethod
    def setUpClass(cls) -> None:
        need_godot()
        settings = database_settings()
        cls.backend = Backend(BOWLINGSIM_DATABASE_URL=str(settings.database_url), BOWLINGSIM_READER_PASSWORD=str(settings.reader_password)).start()
        cls.addClassCleanup(cls.backend.stop)
        cls.database = Database(settings)
        cls.addClassCleanup(cls.database.close)
        cls.sql = Intelligence(cls.database)
        folder = tempfile.TemporaryDirectory(prefix="shift-")
        cls.addClassCleanup(folder.cleanup)
        truth, events = Path(folder.name) / "truth.json", Path(folder.name) / "events.jsonl"
        Game(SHIFT, f"--url={cls.backend.url}", f"--truth={truth}", f"--events={events}").wait(240)
        cls.truth = json.loads(truth.read_text())
        cls.events = [json.loads(line) for line in events.read_text().splitlines()]
        cls.live = fetch(cls.backend.url + "/api/v1/lanes/1/status")[1]
        until = time.monotonic() + 10
        while time.monotonic() < until and fetch(cls.backend.url + "/health")[1]["telemetry"]["queued"] > 0:
            time.sleep(0.1)

    def run_tool(self, tool: str, **params: Any) -> list[dict[str, Any]]:
        return self.sql.run(tool, session_id=self.truth["session"]["id"], **params).rows

    def test_the_script_went_as_written(self) -> None:
        self.assertEqual(self.truth["problems"], [])
        self.assertEqual(self.truth["lanes"]["1"]["stops"], {"J1": 2})

    def test_nothing_was_lost_or_refused(self) -> None:
        client = self.truth["client"]
        self.assertEqual((client["dropped"], client["refused"], client["waiting"], client["error"]), (0, 0, 0, ""))
        self.assertGreaterEqual(client["sent"], len(self.events))
        with self.database.write() as connection:
            stored = {
                kind: connection.execute(f"SELECT count(*) FROM {table} WHERE session_id = %s", [self.truth["session"]["id"]]).fetchone()[0]  # noqa: S608 - names from the literal below
                for kind, table in (("fault", "fault_events"), ("state", "machine_states"), ("drive", "drive_changes"), ("clock", "clock_changes"))
            }
        for kind, count in stored.items():
            self.assertEqual(count, sum(event["kind"] == kind for event in self.events), kind)

    def test_cycles_match_the_recorder(self) -> None:
        rows = {row["lane_id"]: row for row in self.run_tool("cycle_times")}
        for number, lane in self.truth["lanes"].items():
            row = rows[int(number)]
            self.assertEqual(row["cycles"], lane["full_cycles"], number)
            self.assertAlmostEqual(float(row["mean_ms"]), lane["mean_cycle_ms"], delta=1.0)

    def test_the_first_stop_is_resolved_and_the_second_open(self) -> None:
        faults = self.run_tool("faults", lane_id=1)
        self.assertEqual([fault["code"] for fault in faults], ["J1", "J1"])
        self.assertEqual([fault["resolved_at"] is None for fault in faults], [True, False], "newest first")
        done = self.run_tool("maintenance", lane_id=1)
        self.assertIn("table.switch_ts1", [row["component_id"] for row in done])
        self.assertIn("passed", [row["result"] for row in done])

    def test_the_service_shows_the_machine_as_it_was_left(self) -> None:
        now = self.live["lane"]["now"]
        lane = self.truth["lanes"]["1"]
        self.assertEqual((now["state"], now["display"], now["case_open"], now["status"]), (lane["state"], "J1", True, "fault"))
        self.assertEqual(now["contacts"], lane["contacts"])
        self.assertEqual(self.live["freshness"]["source"], "live")

    def test_contacts_in_the_database_end_where_the_machine_does(self) -> None:
        with self.database.write() as connection:
            rows = connection.execute(
                "SELECT DISTINCT ON (lane_id, sensor_id) lane_id, sensor_id, closed FROM sensor_readings WHERE session_id = %s "
                "ORDER BY lane_id, sensor_id, sim_ms DESC, event_id DESC", [self.truth["session"]["id"]]).fetchall()
        stored = {(lane, sensor): closed for lane, sensor, closed in rows}
        for number, lane in self.truth["lanes"].items():
            for sensor, closed in lane["contacts"].items():
                self.assertEqual(stored[int(number), sensor], closed, f"lane {number} {sensor}")


class PostgresGoesAway(unittest.TestCase):
    def test_the_service_keeps_answering_and_catches_up(self) -> None:
        settings = database_settings()
        from psycopg.conninfo import conninfo_to_dict, make_conninfo

        parts = conninfo_to_dict(str(settings.database_url))
        relay = Relay(str(parts["host"]), int(str(parts["port"])))
        self.addCleanup(relay.stop)
        url = make_conninfo(str(settings.database_url), host="127.0.0.1", port=relay.port)
        backend = Backend(BOWLINGSIM_DATABASE_URL=url, BOWLINGSIM_READER_PASSWORD=str(settings.reader_password)).start()
        self.addCleanup(backend.stop)
        from backend.tests.db_support import Recording

        shift = Recording()
        shift.add(1, 1, "fault", code="J1")
        self.assertEqual(fetch(backend.url + "/api/v1/telemetry", shift.batch())[1]["accepted"], 1)
        self._until(lambda: fetch(backend.url + "/health")[1]["telemetry"]["queued"] == 0)
        relay.cut()
        shift.add(2, 1, "fault", code="J2")
        slowest = 0.0
        for _ in range(20):
            began = time.monotonic()
            status, receipt = fetch(backend.url + "/api/v1/telemetry", shift.batch())
            slowest = max(slowest, time.monotonic() - began)
            self.assertEqual((status, receipt["rejected"]), (200, 0))
            self.assertEqual(fetch(backend.url + "/api/v1/lanes/1/status")[0], 200)
        self.assertLess(slowest, 0.5, "telemetry never waits for the database")
        status, answer = fetch(backend.url + "/api/v1/lanes/1/faults")
        self.assertEqual(status, 503, "history says it is away instead of answering without it")
        self.assertEqual(fetch(backend.url + "/health")[1]["status"], "degraded")
        relay.join()
        self._until(lambda: fetch(backend.url + "/api/v1/lanes/1/faults")[0] == 200, 20.0)
        self._until(lambda: len(fetch(backend.url + f"/api/v1/lanes/1/faults?session_id={shift.id}")[1]["faults"]) == 2, 20.0)

    def _until(self, done: Any, limit_s: float = 10.0) -> None:
        until = time.monotonic() + limit_s
        while not done():
            self.assertLess(time.monotonic(), until, "it did not happen in time")
            time.sleep(0.1)


class ThePhysicsIsTheSame(unittest.TestCase):
    """The same seeded run with the telemetry off, stored, refused and left without an answer."""

    def test_whatever_the_backend_does(self) -> None:
        need_godot()
        backend = Backend().start()
        self.addCleanup(backend.stop)
        silent = SilentServer()
        self.addCleanup(silent.stop)
        folder = tempfile.TemporaryDirectory(prefix="trace-")
        self.addCleanup(folder.cleanup)
        ways = {"off": "", "working": backend.url, "refused": f"http://127.0.0.1:{free_port()}", "silent": silent.url}
        games = {
            way: Game(TRACE, f"--out={folder.name}/{way}.json", f"--seconds={TRACE_S}", BOWLINGSIM_TELEMETRY="1" if url else "0", BOWLINGSIM_BACKEND_URL=url or "http://127.0.0.1:1")
            for way, url in ways.items()
        }
        for game in games.values():
            game.wait(240)
        traces = {way: json.loads((Path(folder.name) / f"{way}.json").read_text()) for way in ways}
        import sys

        sys.path.insert(0, str(REPO / "godot" / "tools"))
        from compare_traces import compare

        for way in ("working", "refused", "silent"):
            self.assertEqual(compare(traces["off"], traces[way]), [], way)
        self.assertGreater(silent.connections, 0, "the silent server was really tried")
        self.assertIsNotNone(fetch(backend.url + "/health")[1]["telemetry"], "and the working one was really used")


if __name__ == "__main__":
    unittest.main()
