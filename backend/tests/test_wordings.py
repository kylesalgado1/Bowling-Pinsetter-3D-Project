"""Rows of the history as sentences: the totals and the order are worked out here, never by a language model."""

from __future__ import annotations

import unittest
from datetime import datetime, timedelta
from typing import Any

from backend.intelligence.queries import Result
from backend.orchestrator.wordings import Wordings, apart, in_order, when
from backend.schemas.models import AssistantContext
from backend.tests.support import make_context, registry
from backend.tests.test_questions import NOW

WORDS = Wordings(registry())


def rows(tool: str, *found: dict[str, Any], lanes: tuple[int, ...] = (), truncated: bool = False, **params: Any) -> list[str]:
    return WORDS.rows(Result(tool, params, list(found), truncated), NOW, lanes)


def stops(lane: int, code: str, n: int, still_open: int = 0) -> dict[str, Any]:
    return {"lane_id": lane, "code": code, "stops": n, "still_open": still_open, "first_at": NOW - timedelta(days=2), "last_at": NOW - timedelta(minutes=5), "sessions": 1}


def lane(number: int, rate: float | None, cycles: int = 100, service: float = 90.0, repair: float | None = 60.0, longest: float = 60.0, timed: int = 1) -> dict[str, Any]:
    return {"lane_id": number, "sessions": 2, "cycles": cycles, "stops_with_code": round((rate or 0) * cycles / 100), "repaired": 1, "stops_per_100_cycles": rate, "simulated_hours": 1.5, "times_out_of_service": 3,
            "percent_in_service": service, "timed_repairs": timed if repair is not None else 0, "mean_repair_s": repair, "longest_repair_s": longest if repair is not None else None,
            "longest_repair_code": "J1" if repair is not None else None, "longest_repair_at": NOW if repair is not None else None}


def cycles(number: int, mean: float, longest: int, done: int = 40) -> dict[str, Any]:
    return {"lane_id": number, "cycles": done, "mean_ms": mean, "median_ms": mean, "longest_ms": longest, "cut_short": 0, "last_ms": 9000, "last_at": NOW, "longest_at": NOW}


class OrderTest(unittest.TestCase):
    def test_one_line_for_one_column(self) -> None:
        self.assertEqual(in_order("Starts", "most to fewest", {1: 3, 4: 1234567, 2: 3}), ["Starts, from most to fewest: lane 4 (1234567), lane 1 (3), lane 2 (3)."])
        self.assertEqual(in_order("Average cycle time", "longest to shortest", {1: 9.1949, 2: 9.9}, " s"), ["Average cycle time, from longest to shortest: lane 2 (9.9 s), lane 1 (9.19 s)."])
        self.assertEqual(in_order("Error codes on lane 1", "most to fewest stops", {"J1": 3, "01": 7}), ["Error codes on lane 1, from most to fewest stops: 01 (7), J1 (3)."])
        self.assertEqual(in_order("Starts", "most to fewest", {1: 3}), [], "one lane has no order")

    def test_reliability(self) -> None:
        lines = rows("reliability", lane(1, 9.7), lane(2, 13.7, service=67.7), lane(3, None, repair=None), lane(4, 1.1))
        self.assertEqual(lines[:2], ["Stops per 100 cycles, from most to fewest: lane 2 (13.7), lane 1 (9.7), lane 4 (1.1).", "By that, lane 4 is the most reliable and lane 2 the least reliable."])
        self.assertIn("Time in service, from most to least: lane 1 (90 %), lane 3 (90 %), lane 4 (90 %), lane 2 (67.7 %).", lines)
        self.assertIn("Average time until a repair was proven, from longest to shortest: lane 1 (60 s), lane 2 (60 s), lane 4 (60 s).", lines)
        # Nobody is the most reliable when two lanes are.
        self.assertFalse([line for line in rows("reliability", lane(1, 2.0), lane(2, 2.0)) if "most reliable" in line])
        self.assertFalse([line for line in rows("reliability", lane(1, 2.0)) if "from most" in line])

    def test_the_longest_repair(self) -> None:
        lines = rows("reliability", lane(1, 9.7, longest=139.5), lane(2, 13.7, longest=157.5, timed=0))
        self.assertIn("Longest single repair, from longest to shortest: lane 2 (157.5 s), lane 1 (139.5 s).", lines)
        self.assertIn(f"a proven repair took 60 s on average and 139.5 s at the longest (error code J1 (Jam switch TS1), stopped at {when(NOW, NOW)}).", next(line for line in lines if line.startswith("Lane 1:")))
        self.assertIn("1 proven repair with another stop of the lane in between is left out of these times.", " ".join(lines))
        self.assertNotIn("left out", " ".join(rows("reliability", lane(1, 9.7))))

    def test_how_far_two_lanes_are_apart(self) -> None:
        """A model must not calculate, so the difference that the question asks for is worked out here."""
        self.assertEqual(apart("Starts", {3: 33, 4: 59}), ["Starts: lane 4 has 26 more than lane 3."])
        self.assertEqual(apart("Starts", {3: 33, 4: 33}), ["Starts: lane 3 and lane 4 have the same."])
        self.assertEqual((apart("Starts", {3: 33}), apart("Starts", {1: 1, 3: 33, 4: 59})), ([], []))
        found = (stops(3, "03", 30), stops(3, "EL", 3), stops(4, "J2", 59), stops(1, "J1", 7))
        self.assertIn("Stops with an error code: lane 4 has 26 more than lane 3.", rows("fault_counts", *found, lanes=(3, 4)))
        self.assertIn("Stops with error code 03: lane 3 has 30 more than lane 4.", rows("fault_counts", stops(3, "03", 30), code="03", lanes=(3, 4)))
        self.assertFalse([line for line in rows("fault_counts", *found) if " more than " in line], "four lanes have an order")
        self.assertIn("Average cycle time: lane 2 has 0.71 s more than lane 1.", rows("cycle_times", cycles(1, 9190, 14000), cycles(2, 9900, 11000), lanes=(1, 2)))
        self.assertIn("Stops per 100 cycles: lane 2 has 4 more than lane 1.", rows("reliability", lane(1, 9.7), lane(2, 13.7), lanes=(1, 2)))

    def test_cycle_times(self) -> None:
        lines = rows("cycle_times", cycles(1, 9190, 14000), cycles(2, 9900, 11000), cycles(3, 0, 0, done=0))
        self.assertEqual(lines[:2], ["Average cycle time, from longest to shortest: lane 2 (9.9 s), lane 1 (9.19 s).", "Longest single cycle, from longest to shortest: lane 1 (14 s), lane 2 (11 s)."])
        self.assertIn("All these lanes together: 80 completed cycles.", lines)

    def test_stops_of_every_lane_that_was_counted(self) -> None:
        found = (stops(2, "75", 54, 1), stops(1, "J1", 33), stops(1, "75", 5), stops(4, "J1", 3))
        lines = rows("fault_counts", *found)
        for line in ("Stops with an error code, from most to fewest: lane 2 (54), lane 1 (38), lane 4 (3), lane 3 (0).", "Stops with error code J1, from most to fewest: lane 1 (33), lane 4 (3), lane 2 (0), lane 3 (0).",
                     "Error codes on lane 1, from most to fewest stops: J1 (33), 75 (5).", "Error codes on all these lanes together, from most to fewest stops: 75 (59), J1 (36).",
                     "Lane 1 together: 38 stops with an error code.", "All these lanes together: 95 stops."):
            self.assertIn(line, lines)
        newest = {**stops(1, "75", 5), "last_at": NOW - timedelta(minutes=1)}
        self.assertIn(f"The last of them on lane 1 was error code 75 (Switch G expected but not found), {when(newest['last_at'], NOW)}.", rows("fault_counts", stops(1, "J1", 33), newest))
        self.assertFalse([line for line in rows("fault_counts", stops(1, "J1", 33)) if line.startswith("The last of them")], "one line tells it already")
        self.assertEqual(rows("fault_counts", stops(2, "75", 54), code="75", lanes=(1, 2))[0], "Stops with error code 75, from most to fewest: lane 2 (54), lane 1 (0).")
        self.assertFalse([line for line in rows("fault_counts", stops(2, "75", 54), lane_id=2, code="75") if "from most" in line])
        self.assertEqual(rows("fault_counts"), [])

    def test_a_contact_now_and_at_the_last_stop(self) -> None:
        def contact(closed: bool, then: bool | None) -> list[str]:
            return rows("contact_activity", {"sensor_id": "table.switch_st", "closed": closed, "changes": 5, "changed_at": NOW, "seconds_quiet_before_stop": None if then is None else 39.3, "closed_at_stop": then})
        name = 'switch ST (Spotting tong switch "ST")'
        self.assertTrue(contact(True, None)[0].startswith(f"{name}: closed at its last reading; 5 changes recorded in this session, the last one"))
        self.assertTrue(contact(True, True)[0].startswith(f"{name}: closed at its last reading and at the last stop; 5 changes") and contact(True, True)[0].endswith("; at the last stop it had not changed for 39.3 s."))
        self.assertEqual(contact(True, False)[1:], [f"{name}, at the last stop: open, and it had not changed for 39.3 s."], "it closed again after the stop")

    def test_a_contact_that_changed_once_or_never(self) -> None:
        def contact(changed_ms: int) -> str:
            return rows("contact_activity", {"sensor_id": "table.switch_st", "closed": True, "changes": 0, "changed_ms": changed_ms, "changed_at": NOW, "seconds_quiet_before_stop": None, "closed_at_stop": None})[0]
        self.assertIn("it never changed in this session", contact(0))
        self.assertIn("it closed ", contact(3_031_300))
        self.assertIn("its only change in this session", contact(3_031_300))

    def test_what_a_code_looks_at(self) -> None:
        self.assertEqual(WORDS.watched("01"), [("table.pinholder_switch.01", "In the simulator, error code 01 (Pin loading time out) comes when Pin holder switch 1 is open.")])
        self.assertEqual(WORDS.watched("J1"), [("table.switch_ts1", "In the simulator, error code J1 (Jam switch TS1) comes when Jam switch TS1 is closed.")])
        self.assertEqual(WORDS.watched("BA"), [], "no switch belongs to it")

    def test_the_rest(self) -> None:
        repeats = [{"lane_id": n, "stops": 9, "different_codes": 2, "repeats": n, "most_common_code": "75", "most_common_stops": 5} for n in (1, 2)]
        self.assertEqual(rows("recurring_faults", *repeats)[0], "Repeats of a code seen before, from most to fewest: lane 2 (2), lane 1 (1).")
        used = [{"lane_id": n, "component_id": "sweep.assembly", "starts": 10 * n, "minutes_running": 5 - n, "last_started_at": NOW, "last_stopped_at": None} for n in (1, 2)]
        self.assertEqual(rows("component_usage", *used)[:2], ["Starts, from most to fewest: lane 2 (20), lane 1 (10).", "Minutes running, from most to fewest: lane 1 (4), lane 2 (3)."])
        self.assertTrue([line for line in rows("component_usage", used[0]) if line.startswith("Runs are recorded for five drives only: ")])
        self.assertIn("ran at least 4 minutes", rows("component_usage", used[0] | {"open_runs": 8})[0])
        self.assertIn("The end of 8 runs", rows("component_usage", used[0] | {"open_runs": 8})[1])
        self.assertEqual([WORDS._light(*lane) for lane in (("running_ready", ""), ("stopped_fault", "J1"), ("stopped_fault", ""), ("running_ready", "", True))], [" The red trouble light is off.", " The red trouble light is on.", "", ""])
        used[1]["component_id"] = "table.assembly"
        self.assertFalse([line for line in rows("component_usage", *used) if "from most" in line], "different drives are not compared")


class TotalsTest(unittest.TestCase):
    """How many of each kind were found stands first, so that nobody has to count lines."""

    @staticmethod
    def stop(number: int, code: str, minutes: int, repaired: bool = True) -> dict[str, Any]:
        at: datetime = NOW - timedelta(minutes=minutes)
        return {"lane_id": number, "code": code, "recorded_at": at, "sim_ms": 1000, "resolved_sim_ms": 61_000 if repaired else None, "stopped_between": False}

    def test_stops(self) -> None:
        found = [self.stop(1, "J1", 1, repaired=False), self.stop(1, "75", 5), self.stop(1, "J1", 9), self.stop(2, "EL", 12)]
        lines = rows("faults", *found)
        self.assertEqual(lines[:2], ["Lane 1, all entries found: 3 stops, 2 with error code J1 and 1 with error code 75.", "Lane 2, all entries found: 1 stop, 1 with error code EL."])
        self.assertTrue(lines[2].endswith("lane 1 stopped with error code J1 (Jam switch TS1); not proven repaired."), lines[2])
        self.assertTrue(lines[3].endswith("proven repaired after 1 min 0 s."), lines[3])
        self.assertEqual(len(rows("faults", found[0])), 1, "a single stop needs no total")
        self.assertTrue(rows("faults", {**self.stop(1, "J1", 9), "stopped_between": True})[0].endswith("proven repaired after 1 min 0 s, with another stop of the lane in between."))

    def test_a_list_that_was_cut_off_is_no_total(self) -> None:
        lines = rows("faults", self.stop(1, "J1", 1), self.stop(1, "J1", 2), truncated=True, limit=2)
        self.assertIn("Only the newest 2 entries were looked at", lines[0])
        self.assertTrue(lines[1].startswith("Lane 1, among the newest 2 entries: 2 stops"), lines[1])
        changes = [{"sensor_id": "table.switch_ts1", "closed": closed, "recorded_at": NOW} for closed in (True, False)]
        self.assertEqual(rows("contact_history", *changes, truncated=True, limit=2)[1], "Among the newest 2 entries: Jam switch TS1 closed 1 time and opened 1 time.")

    def test_repairs_and_contacts(self) -> None:
        base = {"lane_id": 1, "code": "J1", "recorded_at": NOW, "procedure_id": None, "step_id": None, "component_id": "table.switch_ts1", "result": None, "next_test": None, "next_test_ms": None, "next_test_at": None}
        done = [{**base, "kind": "restart_test", "result": "passed"}, {**base, "kind": "restart_test", "result": "failed"}, {**base, "kind": "repair_step"}]
        self.assertEqual(rows("maintenance", *done)[0], "Lane 1, all entries found: 2 restart tests (1 passed and 1 failed) and 1 repair step.")
        # A step is told with the test that followed, because only that says whether it helped.
        step = {**base, "kind": "step"}
        self.assertTrue(rows("maintenance", step)[0].endswith("for error code J1 (Jam switch TS1): done. No restart test for it followed."))
        self.assertTrue(rows("maintenance", {**step, "next_test": "passed", "next_test_ms": 5000, "next_test_at": NOW})[0].endswith(f"done. The next restart test for it passed at {when(NOW, NOW)}."))
        changes = [{"sensor_id": "table.switch_ts1", "closed": closed, "recorded_at": NOW} for closed in (True, False, True)]
        self.assertEqual(rows("contact_history", *changes)[0], "All entries found: Jam switch TS1 closed 2 times and opened 1 time.")

    def test_since_when(self) -> None:
        self.assertEqual(rows("last_known_state", {"lane_id": 3, "state_name": "Running", "recorded_at": NOW}), [f"Lane 3 was last recorded as \"Running\" at {when(NOW, NOW)}. No later change of its state is recorded."])
        whole = {"sessions": 2, "simulated_hours": 3.5, "first_at": NOW - timedelta(days=2), "last_at": NOW, "newest_began": NOW - timedelta(hours=3)}
        self.assertIn(f"The newest session began at {when(whole['newest_began'], NOW)}.", rows("history_span", whole)[1])

    def test_a_state_in_the_simulators_words(self) -> None:
        self.assertIn("raised 'waiting for a ball' position", WORDS.meaning("waiting_for_ball"))
        self.assertTrue(WORDS.meaning("running").startswith('"Running": Bowling in progress'))
        self.assertNotIn("NexgenCycle", WORDS.meaning("running"), "a class of the program means nothing to a player")
        self.assertEqual(WORDS.meaning("dancing"), "")

    def test_a_restart_test_belongs_to_a_repair(self) -> None:
        """On a machine that runs, "not made yet" would read as if its last repair had never been proven."""
        def told(**snapshot: Any) -> str:
            return " ".join(WORDS.snapshot(AssistantContext.model_validate(make_context(**snapshot))))
        self.assertIn("Restart test: not made yet.", told())
        self.assertNotIn("Restart test", told(displayed_code="", repair_progress=[], suspected_causes=[], machine_state="running", trouble_light=False, inspected_components=[], completed_steps=[]))

    def test_a_title_is_never_cut_in_a_bracket(self) -> None:
        for code in registry().error_codes:
            title = WORDS.title(code)
            self.assertEqual(title.count("("), title.count(")"), title)


if __name__ == "__main__":
    unittest.main()
