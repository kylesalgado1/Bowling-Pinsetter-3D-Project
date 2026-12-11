"""Real Godot context snapshots (backend/tests/fixtures/godot_context_snapshots.json) against the backend.

The fixture is produced by godot/tests/core/test_context_fixture.gd from LaneSimulation.context_snapshot
at every J1 repair stage and assistance level; that GUT test fails if Godot's output drifts from it.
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

    def test_progress_never_exceeds_total(self) -> None:
        for entry in stages():
            for progress in entry["context"]["repair_progress"]:
                with self.subTest(stage=entry["stage"], procedure=progress["procedure_id"]):
                    self.assertLessEqual(progress["completed"], progress["total"])


if __name__ == "__main__":
    unittest.main()
