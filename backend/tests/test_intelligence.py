"""Each fixed query against a small history whose answers were worked out by hand."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import uuid4

from backend.intelligence.queries import MAX_ROWS, TOOLS, BadParameters, Intelligence, Result, UnknownTool
from backend.tests.db_support import RUN, STOP, DatabaseCase, Recording, first_step, store_all, two_shifts

class QueryTest(DatabaseCase):
    a: Recording
    b: Recording
    ask: Intelligence

    @classmethod
    def setUpClass(cls) -> None:
        super().setUpClass()
        cls.a, cls.b = two_shifts()
        store_all(cls.database, cls.a, cls.b)
        cls.ask = Intelligence(cls.database)

    def column(self, result: Result, *names: str) -> list[Any]:
        return [tuple(row[n] for n in names) if len(names) > 1 else row[names[0]] for row in result.rows]

    def test_newest_faults_first(self) -> None:
        result = self.ask.run("faults", limit=10)
        self.assertEqual(self.column(result, "lane_id", "code", "sim_ms"),
                         [(1, "J1", 200000), (4, "J1", 600000), (2, "01", 500000), (1, "J1", 300000), (4, "J1", 100000)])
        self.assertEqual(self.column(self.ask.run("faults", open_only=True), "lane_id", "code"), [(1, "J1"), (2, "01")])
        self.assertEqual(self.column(self.ask.run("faults", lane_id=1, code="J1"), "resolved_sim_ms"), [None, 390000])
        # Every fault carries the page that defines its code.
        self.assertEqual({row["document_id"] for row in result.rows}, {"GS-TS-47-902739-000"})
        self.assertTrue(all(row["page"] for row in result.rows))
        self.assertTrue(self.ask.run("faults", limit=2).truncated)

    def test_counts_and_repeats(self) -> None:
        self.assertEqual(self.column(self.ask.run("fault_counts"), "lane_id", "code", "stops", "still_open"),
                         [(1, "J1", 2, 1), (4, "J1", 2, 0), (2, "01", 1, 1)])
        self.assertEqual(self.column(self.ask.run("recurring_faults"), "lane_id", "stops", "repeats", "most_common_code"),
                         [(1, 2, 1, "J1"), (4, 2, 1, "J1"), (2, 1, 0, "01"), (3, 0, 0, None)])

    def test_period_and_session_narrow_the_history(self) -> None:
        self.assertEqual(self.column(self.ask.run("faults", since=datetime.now(UTC) - timedelta(days=1)), "lane_id"), [1])
        self.assertEqual(self.column(self.ask.run("faults", session_id=str(self.a.id), lane_id=1), "sim_ms"), [300000])
        self.assertEqual(self.ask.run("faults", session_id=str(uuid4())).rows, [])

    def test_only_the_times_when_a_machine_was_stopped(self) -> None:
        whole, stopped = self.ask.run("events", limit=100), self.ask.run("events", limit=100, stopped_only=True)
        wanted = {name for name in ("stopped_fault", "stopped_by_operator")}
        self.assertTrue(stopped.rows)
        self.assertEqual(stopped.rows, [row for row in whole.rows if row["kind"] == "state" and row["subject"] in wanted])

    def test_what_happened_before_the_last_stop(self) -> None:
        rows = self.ask.run("before_stop", lane_id=1).rows
        self.assertEqual([(r["kind"], r["subject"], r["what"], float(r["seconds_from_stop"])) for r in rows], [
            ("contact", "sweep.switch_g", "closed", -5.0), ("drive", "sweep.assembly", "started", -4.0), ("drive", "sweep.assembly", "stopped", -1.0),
            ("contact", "table.switch_ts1", "closed", 0.0), ("state", STOP, "entered", 0.0), ("fault", "J1", "displayed", 0.0)])
        self.assertEqual(self.ask.run("before_stop", lane_id=3).rows, [], "lane 3 never stopped")
        self.assertEqual(self.ask.run("before_stop", lane_id=1, code="J1").rows, rows)
        self.assertEqual(self.ask.run("before_stop", lane_id=1, code="75").rows, [], "lane 1 never stopped with that code")

    def test_which_contacts_were_quiet(self) -> None:
        rows = {r["sensor_id"]: r for r in self.ask.run("contact_activity", lane_id=1).rows}
        self.assertEqual({k: (r["closed"], r["changes"], float(r["seconds_quiet_before_stop"]), r["closed_at_stop"]) for k, r in rows.items()}, {
            "table.switch_a": (False, 1, 20.0, False), "sweep.switch_g": (True, 1, 5.0, True), "table.switch_ts1": (False, 2, 0.0, True)})

    def test_cycle_times(self) -> None:
        self.assertEqual(self.column(self.ask.run("cycle_times"), "lane_id", "cycles", "mean_ms", "median_ms", "longest_ms", "cut_short"), [
            (2, 2, 12000, 12000, 12000, 0), (1, 4, 9000, 9000, 10000, 1), (4, 5, 8500, 8500, 8500, 0), (3, 10, 8000, 8000, 8000, 0)])
        newest = self.one("SELECT duration_ms FROM machine_cycles WHERE lane_id = 1 AND completed ORDER BY recorded_at DESC LIMIT 1")
        self.assertEqual(self.column(self.ask.run("cycle_times", lane_id=1), "last_ms"), [newest])

    def test_reliability(self) -> None:
        rows = {r["lane_id"]: r for r in self.ask.run("reliability").rows}
        # 1600 simulated seconds: lane 1 was down 100 + 400, lane 2 for 500, lane 4 for 50 + 100.
        self.assertEqual({n: float(r["percent_in_service"]) for n, r in rows.items()}, {1: 68.8, 2: 68.8, 3: 100.0, 4: 90.6})
        self.assertEqual({n: float(r["stops_per_100_cycles"]) for n, r in rows.items()}, {1: 50.0, 2: 50.0, 3: 0.0, 4: 40.0})
        self.assertEqual({n: r["mean_repair_s"] and float(r["mean_repair_s"]) for n, r in rows.items()}, {1: 90.0, 2: None, 3: None, 4: 65.0})
        self.assertEqual({n: (r["timed_repairs"], r["longest_repair_s"] and float(r["longest_repair_s"]), r["longest_repair_code"]) for n, r in rows.items()},
                         {1: (1, 90.0, "J1"), 2: (0, None, None), 3: (0, None, None), 4: (2, 90.0, "J1")})
        self.assertEqual(float(rows[1]["simulated_hours"]), 0.44)

    def test_maintenance_and_usage(self) -> None:
        _, _, part = first_step()
        rows = self.ask.run("maintenance", component_id=part).rows
        self.assertEqual([(r["lane_id"], r["kind"], r["sim_ms"], r["next_test"], r["next_test_ms"]) for r in rows], [(1, "step", 350000, "passed", 390000)])
        self.assertEqual(self.column(self.ask.run("maintenance", lane_id=4, kind="restart_test"), "result"), ["passed", "passed"])
        usage = self.ask.run("component_usage", component_id="sweep.assembly").rows
        self.assertEqual([(r["lane_id"], r["starts"], float(r["minutes_running"])) for r in usage], [(1, 1, 0.1)])
        self.assertEqual(usage[0]["open_runs"], 0)
        self.assertEqual(round((usage[0]["last_stopped_at"] - usage[0]["last_started_at"]).total_seconds()), 3)
        self.assertEqual(self.ask.run("component_usage").rows, usage, "the only drive that ran, also when none is named")

    def test_last_known_state_and_span(self) -> None:
        self.assertEqual(self.column(self.ask.run("last_known_state"), "lane_id", "state"), [(1, STOP), (2, STOP), (4, RUN)])
        span = self.ask.run("history_span").rows[0]
        self.assertEqual((span["sessions"], float(span["simulated_hours"])), (2, 0.44))
        self.assertEqual(span["newest_began"].timestamp(), self.b.start.timestamp())

    def test_parameters_are_checked_before_anything_runs(self) -> None:
        for tool, params in (
            ("faults", {"lane_id": "1; DROP TABLE lanes"}), ("faults", {"limit": MAX_ROWS + 1}), ("faults", {"limit": 0}), ("faults", {"code": "' OR 1=1 --"}),
            ("faults", {"where": "true"}), ("before_stop", {}), ("before_stop", {"lane_id": 1, "seconds": 9999}), ("component_usage", {"component_id": "x'); --"}),
            ("contact_history", {"lane_id": 1, "session_id": "not-a-session"}),
        ):
            with self.subTest(tool=tool, params=params), self.assertRaises(BadParameters):
                self.ask.run(tool, **params)
        with self.assertRaises(UnknownTool):
            self.ask.run("select * from lanes")

    def test_every_tool_reads_and_answers_in_plain_json(self) -> None:
        needs: dict[str, dict[str, Any]] = {"before_stop": {"lane_id": 1}, "contact_activity": {"lane_id": 1}, "contact_history": {"lane_id": 1},
                                            "component_usage": {"component_id": "sweep.assembly"}}
        for name, tool in TOOLS.items():
            with self.subTest(tool=name):
                self.assertNotRegex(tool.sql.upper(), r"\b(INSERT|UPDATE|DELETE|DROP|ALTER|CREATE|GRANT|COPY|CALL|DO)\b")
                self.assertIn("LIMIT", tool.sql)
                self.assertNotIn("public.", tool.sql)
                result = self.ask.run(name, **needs.get(name, {}))
                self.assertGreater(len(result.rows), 0)
                json.dumps(result.plain())


class OverlapTest(DatabaseCase):
    """A shift in which one thing runs into the next: a lane stops with a second code before the first repair is proven."""

    @classmethod
    def setUpClass(cls) -> None:
        super().setUpClass()
        procedure, step, _ = first_step()
        shift = Recording()
        # J1 stops lane 1 at 100 s and is worked on at 110 s. The lane stops with 75 at 150 s. The test of 75 passes at 170 s, that of J1 only at 200 s.
        shift.add(100, 1, "fault", code="J1")
        shift.add(110, 1, "step", code="J1", procedure_id=procedure, step_id=step)
        shift.add(150, 1, "fault", code="75")
        shift.add(170, 1, "verification", code="75", status="passed")
        shift.add(200, 1, "verification", code="J1", status="passed")
        # Worked on once more, and never tested again.
        shift.add(300, 1, "step", code="J1", procedure_id=procedure, step_id=step)
        # The same moment on another lane has nothing to do with it.
        shift.add(120, 2, "verification", code="J1", status="failed")
        store_all(cls.database, shift)
        cls.ask = Intelligence(cls.database)

    ask: Intelligence

    def test_a_stop_in_between_is_told(self) -> None:
        self.assertEqual([(row["code"], row["resolved_sim_ms"], row["stopped_between"]) for row in self.ask.run("faults", lane_id=1).rows], [("75", 170000, False), ("J1", 200000, True)])

    def test_and_does_not_count_as_a_slow_repair(self) -> None:
        row = self.ask.run("reliability", lane_id=1).rows[0]
        self.assertEqual((row["repaired"], row["timed_repairs"], float(row["mean_repair_s"]), float(row["longest_repair_s"]), row["longest_repair_code"]), (2, 1, 20.0, 20.0, "75"))

    def test_a_step_belongs_to_the_next_test_of_its_own_code(self) -> None:
        self.assertEqual([(row["sim_ms"], row["next_test"], row["next_test_ms"]) for row in self.ask.run("maintenance", lane_id=1, kind="step").rows], [(300000, None, None), (110000, "passed", 200000)])
        self.assertEqual({row["next_test"] for row in self.ask.run("maintenance", kind="restart_test").rows}, {None}, "a test has none of its own")
