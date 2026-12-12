"""Request models: closed snapshot shape, hidden-data rejection, level rules."""

from __future__ import annotations

import unittest
from typing import Any

from pydantic import ValidationError

from backend.schemas.models import AssistantContext, AssistantQuery
from backend.tests.support import BASE_CONTEXT, make_context, query


class RequestModelTest(unittest.TestCase):
    def assert_rejected(self, payload: dict[str, Any]) -> None:
        with self.assertRaises(ValidationError):
            AssistantQuery.model_validate(payload)

    def test_valid_contexts_for_every_level(self) -> None:
        for level in ("beginner", "intermediate", "expert"):
            with self.subTest(level=level):
                AssistantQuery.model_validate(query("What does J1 mean?", level))
        AssistantQuery.model_validate(
            query("next?", "intermediate", confirmed_root_cause={"code": "J1", "cause_id": "foreign_object"},
                  permissions={"highlight_suspects": True, "auto_camera": False, "step_guidance": True,
                               "reveal_root_cause": False})
        )

    def test_hidden_fields_are_rejected(self) -> None:
        for key, value in (
            ("actual_fault", {"code": "J1", "cause_id": "ts1_short"}),
            ("chosen_cause", "ts1_short"),
            ("rng_draw", 0.42),
            ("variant", "a"),
        ):
            payload = query("q")
            payload["context"][key] = value
            with self.subTest(key=key):
                self.assert_rejected(payload)

    def test_extra_keys_rejected_at_every_level_of_nesting(self) -> None:
        payload = query("q")
        payload["debug"] = True
        self.assert_rejected(payload)
        payload = query("q")
        payload["context"]["permissions"]["god_mode"] = True
        self.assert_rejected(payload)
        payload = query("q")
        payload["context"]["safety"]["lockout"] = True
        self.assert_rejected(payload)
        payload = query("q", inspected_components=[
            {"component_id": "table.swing_shaft", "observed": {"obstruction": "foreign_object"}, "fault": True}
        ])
        self.assert_rejected(payload)

    def test_observed_fields_exclude_ground_truth(self) -> None:
        ok = query("q", inspected_components=[{"component_id": "table.swing_shaft",
                                              "observed": {"obstruction": "foreign_object", "position": "home"}}])
        AssistantQuery.model_validate(ok)
        for observed in ({"fault_status": "faulty"}, {"obstruction": "gremlin"}, {"electrical_condition": "fine"}):
            with self.subTest(observed=observed):
                self.assert_rejected(query("q", inspected_components=[
                    {"component_id": "table.swing_shaft", "observed": observed}]))

    def test_every_key_is_required(self) -> None:
        for key in BASE_CONTEXT:
            payload = query("q")
            del payload["context"][key]
            with self.subTest(key=key):
                self.assert_rejected(payload)

    def test_question_length(self) -> None:
        self.assert_rejected(query(""))
        self.assert_rejected(query("x" * 2001))
        AssistantQuery.model_validate(query("x" * 2000))

    def test_component_ids_and_codes_must_match_patterns(self) -> None:
        self.assert_rejected(query("q", camera_target="Table/SwingShaft"))
        self.assert_rejected(query("q", sensor_readings={"TS1": "closed"}))
        self.assert_rejected(query("q", sensor_readings={"table.switch_ts1": "half"}))
        self.assert_rejected(query("q", displayed_code="ZZ"))
        # PF (Power Failure) is a display value of the power_failure state, never a fault reference.
        AssistantQuery.model_validate(query("q", displayed_code="PF"))
        self.assert_rejected(query("q", "beginner", reveal=True, revealed_fault={"code": "PF", "cause_id": "power"}))
        self.assert_rejected(query("q", player_location="Mechanic Area"))
        AssistantQuery.model_validate(query("q", player_location=""))
        AssistantQuery.model_validate(query("q", displayed_code=""))
        bad = make_context("beginner")
        bad["suspected_causes"][0]["component_ids"] = ["table"]
        self.assert_rejected({"question": "q", "context": bad})

    def test_isolated_is_derived(self) -> None:
        power_on = {"main_power_off": False, "main_power_locked_out": False, "nexgen_power_off": False}
        self.assert_rejected(query("q", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False,
                                                **power_on, "isolated": True}))
        AssistantQuery.model_validate(query("q", safety={"mechanic_stop_switch_off": False,
                                                         "stop_run_at_stop": True, **power_on, "isolated": True}))
        # GS-X: a Nexgen without power isolates (OM p.36 step 1); a lockout needs the switch off,
        # and the switch off means no Nexgen power.
        locked = {"main_power_off": True, "main_power_locked_out": True, "nexgen_power_off": True}
        AssistantQuery.model_validate(query("q", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False,
                                                         **locked, "isolated": True}))
        self.assert_rejected(query("q", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False,
                                                **locked, "isolated": False}))
        self.assert_rejected(query("q", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": True,
                                                **{**locked, "main_power_off": False}, "isolated": True}))
        self.assert_rejected(query("q", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": True,
                                                **{**power_on, "main_power_off": True}, "isolated": True}))
        # A machine cycling in Machine Cycling diagnostics is not isolated, whatever the flags (p.6-9).
        cycling_safety = {"mechanic_stop_switch_off": False, "stop_run_at_stop": True, **power_on}
        self.assert_rejected(query("q", machine_state="machine_cycling_diagnostics",
                                   safety={**cycling_safety, "isolated": True}))
        AssistantQuery.model_validate(query("q", machine_state="machine_cycling_diagnostics",
                                            safety={**cycling_safety, "isolated": False}))

    def test_revealed_fault_rules(self) -> None:
        fault = {"code": "J1", "cause_id": "ts1_short"}
        AssistantQuery.model_validate(query("q", "beginner", reveal=True, revealed_fault=fault))
        # variant_id (2026-12-11): optional, a snake id or null; never set on a confirmed cause.
        self.assert_rejected(query("q", "intermediate", confirmed_root_cause={**fault, "variant_id": "ts1_wiring_shorted"}))
        AssistantQuery.model_validate(query("q", "intermediate", confirmed_root_cause={**fault, "variant_id": None}))
        AssistantQuery.model_validate(query("q", "beginner", reveal=True, revealed_fault={**fault, "variant_id": "ts1_wiring_shorted"}))
        AssistantQuery.model_validate(query("q", "beginner", reveal=True, revealed_fault={**fault, "variant_id": None}))
        self.assert_rejected(query("q", "beginner", reveal=True, revealed_fault={**fault, "variant_id": "Wiring"}))
        # Reveal on without a fault is fine (null).
        AssistantQuery.model_validate(query("q", "beginner", reveal=True))
        self.assert_rejected(query("q", "beginner", reveal=False, revealed_fault=fault))
        self.assert_rejected(query("q", "intermediate", revealed_fault=fault))
        self.assert_rejected(query("q", "expert", revealed_fault=fault))

    def test_permissions_must_match_level(self) -> None:
        def perms(h: bool, a: bool, s: bool, r: bool) -> dict[str, bool]:
            return {"highlight_suspects": h, "auto_camera": a, "step_guidance": s, "reveal_root_cause": r}

        # Expert: everything false and no suspects.
        self.assert_rejected(query("q", "expert", permissions=perms(True, False, False, False)))
        self.assert_rejected(query("q", "expert", permissions=perms(False, False, True, False)))
        expert = make_context("expert")
        expert["suspected_causes"] = make_context("beginner")["suspected_causes"]
        self.assert_rejected({"question": "q", "context": expert})
        # Intermediate: no auto camera, no reveal, step guidance only once confirmed.
        self.assert_rejected(query("q", "intermediate", permissions=perms(True, True, False, False)))
        self.assert_rejected(query("q", "intermediate", permissions=perms(True, False, False, True)))
        self.assert_rejected(query("q", "intermediate", permissions=perms(True, False, True, False)))
        self.assert_rejected(query("q", "intermediate", confirmed_root_cause={"code": "J1", "cause_id": "ts1_adjust"},
                                   permissions=perms(True, False, False, False)))
        # Beginner: highlight, auto camera and step guidance on.
        for p in (perms(False, True, True, False), perms(True, False, True, False), perms(True, True, False, False)):
            with self.subTest(perms=p):
                self.assert_rejected(query("q", "beginner", permissions=p))

    def test_model_dump_has_exactly_the_contract_keys(self) -> None:
        context = AssistantContext.model_validate(make_context("beginner"))
        self.assertEqual(set(context.model_dump().keys()), set(BASE_CONTEXT.keys()))


if __name__ == "__main__":
    unittest.main()
