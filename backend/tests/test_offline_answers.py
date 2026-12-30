"""Offline answers: code and switch references in questions, targets, recovered and healthy lanes."""

from __future__ import annotations

import unittest
from typing import Any

from backend.assistant.prompt import NOT_SUPPORTED
from backend.assistant.service import AssistantService
from backend.providers.offline import OfflineFallbackProvider
from backend.schemas.models import AssistantQuery, AssistantResponse
from backend.tests.support import make_context, registry, store

NOT_ISOLATED = {"mechanic_stop_switch_off": False, "stop_run_at_stop": False, "main_power_off": False, "main_power_locked_out": False, "nexgen_power_off": False, "isolated": False}
J1_PROGRESS = [
    {"procedure_id": "j1_foreign_object", "completed": 0, "total": 1},
    {"procedure_id": "j1_ts1_adjust", "completed": 0, "total": 1},
    {"procedure_id": "j1_ts1_short", "completed": 1, "total": 1},
]


def ask(question: str, level: str = "beginner", **overrides: Any) -> AssistantResponse:
    reg = registry()
    service = AssistantService(reg, OfflineFallbackProvider(reg), store())
    return service.answer(AssistantQuery.model_validate({"question": question, "context": make_context(level, **overrides)}))


def commands(response: AssistantResponse) -> list[dict[str, Any]]:
    return [c.model_dump(mode="json") for c in response.commands]


class CodesInQuestionsTest(unittest.TestCase):
    def test_registry_finds_codes_however_the_player_writes_them(self) -> None:
        reg = registry()
        cases = {
            "What does 61 mean?": ["61"],
            "the display shows 92, what is it?": ["92"],
            "what is error 1?": ["01"],
            "code 1": ["01"],
            "the 01 code": ["01"],
            "what is code: 61": ["61"],
            "codes 61 and 62": ["61", "62"],
            "what does ba mean": ["BA"],
            "what about ej?": ["EJ"],
            "what does el mean": ["EL"],
            "What does J1 mean?": ["J1"],
            "page 6-12": [],
            "the display shows 6-12": [],
            "10 pins fell over": [],
            "It only sets about 10 pins": [],
            "what does code 99 mean?": [],
        }
        for text, expected in cases.items():
            with self.subTest(text=text):
                self.assertEqual(reg.codes_in_text(text), expected)
        self.assertEqual(reg.unknown_codes_in_text("what does code 99 mean?"), ["99"])
        # Answer statements are read strictly: page labels, steps and pin counts are not codes.
        self.assertEqual(reg.codes_in_statement("See page 6-12, step 2, and the 10 pins."), [])

    def test_offline_answers_the_code_the_question_names(self) -> None:
        cases = {
            "What does 61 mean?": "Code 61 ",
            "the display shows 92, what is it?": "Code 92 ",
            "what is error 1?": "Code 01 ",
            "what is code: 61": "Code 61 ",
            "what does ba mean": "Code BA ",
        }
        for question, start in cases.items():
            with self.subTest(question=question):
                message = ask(question).message
                self.assertTrue(message.startswith(start), message)
                self.assertNotIn("J1", message)

    def test_pin_timeouts_explain_the_game_interval(self) -> None:
        for code in ("09", "50", "59"):
            with self.subTest(code=code):
                self.assertIn("40 seconds", ask(f"What does code {code} mean?").message)

    def test_unknown_code_is_not_answered_with_the_displayed_code(self) -> None:
        response = ask("What does code 99 mean?")
        self.assertNotIn("J1", response.message)
        self.assertEqual(response.message, NOT_SUPPORTED)


class SwitchReferencesTest(unittest.TestCase):
    def test_the_article_a_is_not_switch_a(self) -> None:
        reg = registry()
        for text in ("How does a switch normally work?", "Where is a switch I can check?",
                     "is the switch a problem", "Is there a switch I should check?", "A switch is stuck"):
            with self.subTest(text=text):
                self.assertNotIn("table.switch_a", reg.components_in_text(text))
        for text in ("switch A", 'Switch "A"', 'the "A" switch', "the A switch", "Where is switch A?"):
            with self.subTest(text=text):
                self.assertIn("table.switch_a", reg.components_in_text(text))
        self.assertIn("switch_cluster.switch_b", reg.components_in_text("where is switch b"))

    def test_a_switch_during_j1_targets_ts1(self) -> None:
        response = ask("Where is a switch I can check?")
        self.assertIn({"type": "focus_camera", "component_id": "table.switch_ts1"}, commands(response))
        self.assertNotIn("table.switch_a", response.model_dump_json())
        response = ask("Is there a switch I should check?")
        self.assertIn("TS1", response.message)
        self.assertEqual(commands(response), [{"type": "show_info", "component_id": "table.switch_ts1"}])
        response = ask("How does a switch normally work?")
        self.assertEqual(commands(response), [{"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"}])

    def test_the_switch_beats_a_camera_target_that_is_not_a_switch(self) -> None:
        response = ask("How does the switch normally work?", camera_target="table.swing_shaft")
        self.assertIn("TS1", response.message)
        self.assertNotIn(NOT_SUPPORTED, response.message)
        self.assertEqual(commands(response), [{"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"}])
        response = ask("Show me the switch", camera_target="table.swing_shaft")
        self.assertIn({"type": "focus_camera", "component_id": "table.switch_ts1"}, commands(response))
        self.assertIn({"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "selected"}, commands(response))
        # A camera already on a switch is "the switch".
        response = ask("Show me the switch", camera_target="table.switch_a")
        self.assertIn({"type": "focus_camera", "component_id": "table.switch_a"}, commands(response))

    def test_the_affected_sensor_is_that_of_the_code(self) -> None:
        # The example of Milestone 11, also while the camera is on another switch.
        for question in ("Can you show me where the affected sensor is?", "Show me the affected switch", "Where is the sensor that failed?"):
            for camera in (None, "table.switch_a"):
                with self.subTest(question, camera=camera):
                    self.assertIn({"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "selected"}, commands(ask(question, camera_target=camera)))
        # A rule without a contact of its own names one in its title.
        response = ask("Can you show me where the affected sensor is?", displayed_code="EJ", suspected_causes=[], repair_progress=[])
        self.assertIn({"type": "highlight", "component_ids": ["elevator.switch_ec"], "role": "selected"}, commands(response))


class NormalOperationTest(unittest.TestCase):
    SPEC_QUESTIONS = ("How does this normally work?", "Show normal vs faulty.")

    def test_spec_wording_demonstrates_the_displayed_codes_switch(self) -> None:
        for level in ("beginner", "intermediate", "expert"):
            for question in self.SPEC_QUESTIONS:
                with self.subTest(level=level, question=question):
                    response = ask(question, level)
                    self.assertNotIn(NOT_SUPPORTED, response.message)
                    self.assertIn("TS1", response.message)
                    self.assertEqual(
                        commands(response), [{"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"}]
                    )

    def test_no_demonstration_without_a_supporting_statement(self) -> None:
        # The camera is on a part with no switch chunk: nothing explains how it normally works.
        for question in self.SPEC_QUESTIONS:
            with self.subTest(question=question):
                response = ask(question, camera_target="table.swing_shaft")
                self.assertEqual(response.message, NOT_SUPPORTED)
                self.assertEqual(commands(response), [])


class NoOpenCaseTest(unittest.TestCase):
    """A running machine with a blank display: recovered after a repair, or never faulted."""

    RECOVERED = {
        "machine_state": "running", "displayed_code": "", "trouble_light": False, "safety": NOT_ISOLATED,
        "verification_status": "passed", "confirmed_root_cause": {"code": "J1", "cause_id": "ts1_short"},
        "completed_steps": [{"procedure_id": "j1_ts1_short", "step_id": "replace_ts1_switch"}],
        "repair_progress": J1_PROGRESS,
    }
    HEALTHY = {
        "machine_state": "running", "displayed_code": "", "trouble_light": False, "safety": NOT_ISOLATED,
        "suspected_causes": [], "repair_progress": [], "sensor_readings": {},
    }

    def check(self, response: AssistantResponse) -> None:
        self.assertNotIn("not isolated", response.message)
        self.assertNotIn("Stop the pinsetter", response.message)
        self.assertNotIn("Next step", response.message)
        self.assertIn("No error code is displayed", response.message)
        for command in commands(response):
            self.assertNotEqual(command["type"], "show_repair_step")
            self.assertNotEqual(command.get("role"), "repair_step")
            self.assertNotEqual(command.get("role"), "suspected")

    def test_whats_next_after_recovery_and_on_a_healthy_lane(self) -> None:
        for name, overrides in (("recovered", self.RECOVERED), ("healthy", self.HEALTHY)):
            for level in ("beginner", "intermediate", "expert"):
                extra: dict[str, Any] = {}
                if level != "beginner" and name == "recovered":
                    extra = {"confirmed_root_cause": None}
                for question in ("What's next?", "What should I inspect first?"):
                    with self.subTest(case=name, level=level, question=question):
                        self.check(ask(question, level, **{**overrides, **extra}))

    def test_alternative_steps_close_their_order_group(self) -> None:
        # j1_ts1_short: replace_ts1_switch and repair_ts1_wiring share order 1 (switch OR wiring,
        # p.6-12 J1 item 3). After one of them the other is not offered as the next step.
        cause = {"code": "J1", "cause_id": "ts1_short"}
        before = ask("What's next?", confirmed_root_cause=cause)
        self.assertIn("show_repair_step", [c["type"] for c in commands(before)])
        after = ask(
            "What's next?",
            confirmed_root_cause=cause,
            completed_steps=[{"procedure_id": "j1_ts1_short", "step_id": "replace_ts1_switch"}],
            repair_progress=[{"procedure_id": "j1_ts1_short", "completed": 1, "total": 1}],
        )
        steps = [c["step_id"] for c in commands(after) if c["type"] == "show_repair_step"]
        self.assertNotIn("repair_ts1_wiring", steps)
        self.assertIn("is completed", after.message)

    def test_a_stopped_machine_still_gets_steps(self) -> None:
        response = ask("What's next?", safety=NOT_ISOLATED)
        self.assertIn("not isolated", response.message)


if __name__ == "__main__":
    unittest.main()
