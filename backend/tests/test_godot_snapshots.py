"""Real Godot context snapshots (backend/tests/fixtures/godot_context_snapshots.json) against the backend.

The fixture is produced by godot/tests/core/test_context_fixture.gd from LaneSimulation.context_snapshot
at every J1 repair stage, the J2 stages of the three-way j2_table_height alternative group, EL, EJ and BA stopped, and every
assistance level; that GUT test fails if Godot's output drifts from it.
"""

from __future__ import annotations

import json
import unittest
from pathlib import Path
from typing import Any

from backend.assistant.service import AssistantService
from backend.providers.offline import OfflineFallbackProvider
from backend.schemas.models import AssistantQuery
from backend.tests.support import registry, store

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "godot_context_snapshots.json"


def stages() -> list[dict[str, Any]]:
    loaded: list[dict[str, Any]] = json.loads(FIXTURE.read_text(encoding="utf-8"))
    return loaded


def stage(name: str) -> dict[str, Any]:
    return next(s["context"] for s in stages() if s["stage"] == name)


class GodotSnapshotsTest(unittest.TestCase):
    def test_every_real_snapshot_is_a_valid_request(self) -> None:
        loaded = stages()
        self.assertGreaterEqual(len(loaded), 28)
        for entry in loaded:
            with self.subTest(stage=entry["stage"]):
                AssistantQuery.model_validate({"question": "What's next?", "context": entry["context"]})

    def test_offline_answers_every_real_snapshot(self) -> None:
        reg = registry()
        service = AssistantService(reg, OfflineFallbackProvider(reg), store())
        for entry in stages():
            for question in ("Why did the machine stop?", "What's next?", "Did I fix it?"):
                with self.subTest(stage=entry["stage"], question=question):
                    query = AssistantQuery.model_validate({"question": question, "context": entry["context"]})
                    response = service.answer(query)
                    self.assertEqual(response.provider, "offline_fallback")
                    self.assertTrue(response.message)

    def test_cycling_in_diagnostics_is_not_isolated(self) -> None:
        ctx = stage("cycling_in_diagnostics/beginner")
        self.assertTrue(ctx["safety"]["stop_run_at_stop"])
        self.assertFalse(ctx["safety"]["isolated"])

    def test_gsx_power_stages(self) -> None:
        # docs/adr/0006: the GS-X EJ flow (OM p.38) locked out, then PF after the restart, and power
        # lost in Machine Cycling diagnostics.
        from backend.assistant.policy import AssistancePolicy

        locked = stage("gsx_ej_locked_out_guard_off/beginner")
        self.assertEqual(locked["machine_state"], "powered_off")
        self.assertEqual(locked["displayed_code"], "")
        self.assertTrue(locked["safety"]["main_power_locked_out"])
        self.assertTrue(locked["safety"]["isolated"])
        self.assertEqual(locked["sensor_readings"]["safety_controller.rear_door_interlock"], "closed")
        pf = stage("gsx_ej_power_failure/beginner+reveal")
        self.assertEqual(pf["machine_state"], "power_failure")
        self.assertEqual(pf["displayed_code"], "PF")
        self.assertEqual(pf["revealed_fault"], {"code": "EJ", "cause_id": "pin_caught", "variant_id": "pin_at_bottom"})
        reg = registry()
        policy = AssistancePolicy.from_context(AssistantQuery.model_validate({"question": "q", "context": pf}).context, reg)
        self.assertIn("EJ", policy.active_codes, "PF is a display value; the open case is still EJ")
        self.assertNotIn("PF", policy.active_codes)
        cycling = stage("gsx_power_lost_in_diagnostics/beginner")
        self.assertEqual(cycling["machine_state"], "powered_off")
        self.assertTrue(cycling["safety"]["nexgen_power_off"])
        self.assertTrue(cycling["safety"]["isolated"])

    def test_failed_test_cycle_reoffers_the_other_alternative(self) -> None:
        # Wiring shorted, switch replaced first: J1 comes back and the wiring step must be offered.
        reg = registry()
        service = AssistantService(reg, OfflineFallbackProvider(reg), store())
        ctx = stage("verification_failed/beginner+reveal")
        self.assertEqual(ctx["verification_status"], "failed")
        query = AssistantQuery.model_validate({"question": "What's next?", "context": ctx})
        response = service.answer(query)
        steps = [c.model_dump(mode="json").get("step_id") for c in response.commands]
        self.assertIn("repair_ts1_wiring", steps)
        self.assertNotIn("Every step of", response.message)

    def test_failed_j2_cycle_offers_an_alternative_not_yet_done(self) -> None:
        # Angle "1" out of adjustment, Angle "2" adjusted first: J2 comes back, and the offered step
        # is another alternative of the same order group, never the one already validated.
        reg = registry()
        service = AssistantService(reg, OfflineFallbackProvider(reg), store())
        ctx = stage("j2_verification_failed/beginner+reveal")
        self.assertEqual(ctx["displayed_code"], "J2")
        self.assertEqual(ctx["verification_status"], "failed")
        self.assertIn({"procedure_id": "j2_table_height", "step_id": "adjust_angle_2"}, ctx["completed_steps"])
        query = AssistantQuery.model_validate({"question": "What's next?", "context": ctx})
        response = service.answer(query)
        steps = [c.model_dump(mode="json").get("step_id") for c in response.commands]
        offered = [s for s in steps if s]
        self.assertTrue(offered, response.message)
        self.assertTrue(set(offered) <= {"adjust_table_height", "adjust_angle_1"}, offered)
        self.assertNotIn("Every step of", response.message)

    def test_j2_recovers_with_verification_passed(self) -> None:
        ctx = stage("j2_recovered/beginner")
        self.assertEqual(ctx["displayed_code"], "")
        self.assertEqual(ctx["verification_status"], "passed")
        self.assertEqual(ctx["machine_state"], "running")

    def test_el_ej_ba_real_snapshots_carry_source_tagged_facts(self) -> None:
        # Stopped EL / EJ / BA snapshots from the core (docs/adr/0005).
        reg = registry()
        service = AssistantService(reg, OfflineFallbackProvider(reg), store())
        for code in ("EL", "EJ", "BA"):
            beginner = stage(f"{code.lower()}_stopped/beginner")
            self.assertEqual(beginner["displayed_code"], code)
            self.assertEqual(beginner["machine_state"], "stopped_fault")
            query = AssistantQuery.model_validate({"question": f"What does {code} mean?", "context": beginner})
            message = service.answer(query).message
            self.assertIn("From field experience (not in the manual):", message, code)
            self.assertIn("unspecified in manual", message, code)
            expert = stage(f"{code.lower()}_stopped/expert")
            query = AssistantQuery.model_validate({"question": f"What does {code} mean?", "context": expert})
            message = service.answer(query).message
            self.assertNotIn("Causes:", message, code)
            self.assertNotIn("wait 5 seconds", message, code)
            self.assertNotIn("lock out power", message, code)

    def test_progress_never_exceeds_total(self) -> None:
        for entry in stages():
            for progress in entry["context"]["repair_progress"]:
                with self.subTest(stage=entry["stage"], procedure=progress["procedure_id"]):
                    self.assertLessEqual(progress["completed"], progress["total"])


if __name__ == "__main__":
    unittest.main()
