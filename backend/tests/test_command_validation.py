"""Command validation: closed set, known ids, permission gating, one by one."""

from __future__ import annotations

import unittest
from typing import Any

from backend.assistant.policy import AssistancePolicy, build_policy
from backend.assistant.validation import MAX_HIGHLIGHT_IDS, validate_commands
from backend.schemas.models import AssistantContext, HighlightCommand
from backend.tests.support import GS_DOC_ID, make_context, registry

FOREIGN = {"code": "J1", "cause_id": "foreign_object"}
INTERMEDIATE_CONFIRMED_PERMS = {
    "highlight_suspects": True, "auto_camera": False, "step_guidance": True, "reveal_root_cause": False,
}


def policy(level: str = "beginner", question: str = "", **overrides: Any) -> AssistancePolicy:
    return build_policy(AssistantContext.model_validate(make_context(level, **overrides)), registry(), question)


def kept(raw: list[Any], pol: AssistancePolicy) -> list[dict[str, Any]]:
    result = validate_commands(raw, pol, registry())
    return [c.model_dump(mode="json") for c in result.commands]


class CommandValidationTest(unittest.TestCase):
    def test_unknown_type_dropped_others_survive(self) -> None:
        raw = [
            {"type": "run_shell", "cmd": "rm -rf /"},
            {"type": "focus_camera", "component_id": "table.swing_shaft"},
            "not an object",
            {"type": "set_component_state", "component_id": "table.switch_ts1", "sensor_state": "open"},
            {"type": "clear_highlights"},
        ]
        result = validate_commands(raw, policy(), registry())
        self.assertEqual([c.type for c in result.commands], ["focus_camera", "clear_highlights"])
        self.assertEqual([d.index for d in result.dropped], [0, 2, 3])

    def test_non_string_type_is_dropped_without_raising(self) -> None:
        # A type that is a list or dict is unhashable; it must be dropped, not crash the request.
        bad_types: list[Any] = [[], {}, {"a": 1}, 1, None, True]
        for bad in bad_types:
            with self.subTest(type=bad):
                raw: list[Any] = [{"type": bad}, {"type": "clear_highlights"}]
                result = validate_commands(raw, policy(), registry())
                self.assertEqual([c.type for c in result.commands], ["clear_highlights"])
                self.assertEqual([d.index for d in result.dropped], [0])

    def test_oversized_highlight_dropped_and_ids_deduplicated(self) -> None:
        pol = policy("beginner")  # any component may get the neutral outline at this level
        many = sorted(registry().components)[: MAX_HIGHLIGHT_IDS + 1]
        raw = [
            {"type": "highlight", "component_ids": many, "role": "selected"},
            {"type": "highlight", "component_ids": ["table.swing_shaft", "table.swing_shaft"], "role": "selected"},
        ]
        self.assertEqual(kept(raw, pol), [{"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "selected"}])
        # Every code's full suspect set still fits, so a legitimate suspect highlight is never dropped.
        for code, info in registry().error_codes.items():
            with self.subTest(code=code):
                self.assertLessEqual(len({cid for c in info.causes for cid in c.component_ids}), MAX_HIGHLIGHT_IDS)

    def test_without_auto_camera_only_player_focus_components(self) -> None:
        moves = [
            {"type": "focus_camera", "component_id": "table.swing_shaft"},
            {"type": "show_info", "component_id": "table.swing_shaft"},
            {"type": "demonstrate_normal_operation", "component_id": "table.swing_shaft"},
        ]
        for level in ("intermediate", "expert"):
            with self.subTest(level=level, case="unprompted"):
                self.assertEqual(kept(moves, policy(level)), [])
            with self.subTest(level=level, case="named in the question"):
                self.assertEqual(kept(moves, policy(level, question="Show me the swing shaft")), moves)
            with self.subTest(level=level, case="camera target"):
                self.assertEqual(kept(moves, policy(level, camera_target="table.swing_shaft")), moves)
            with self.subTest(level=level, case="inspected"):
                inspected = [{"component_id": "table.swing_shaft", "observed": {"obstruction": "none"}}]
                self.assertEqual(kept(moves, policy(level, inspected_components=inspected)), moves)
            with self.subTest(level=level, case="the displayed code's own switch"):
                ts1 = {"type": "focus_camera", "component_id": "table.switch_ts1"}
                self.assertEqual(kept([ts1], policy(level)), [ts1])
        # Beginner has auto camera (SPEC section 19).
        self.assertEqual(kept(moves, policy("beginner")), moves)

    def test_no_repair_steps_once_no_case_is_open(self) -> None:
        # Running with a blank display after a verified repair: a model cannot offer more steps.
        pol = policy(
            "beginner", machine_state="running", displayed_code="", trouble_light=False,
            safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False, "main_power_off": False, "main_power_locked_out": False, "nexgen_power_off": False, "isolated": False},
            verification_status="passed", confirmed_root_cause={"code": "J1", "cause_id": "ts1_short"},
            completed_steps=[{"procedure_id": "j1_ts1_short", "step_id": "replace_ts1_switch"}],
        )
        self.assertTrue(pol.case_closed)
        raw = [
            {"type": "show_repair_step", "step_id": "repair_ts1_wiring"},
            {"type": "highlight", "component_ids": ["wiring.switch_ts1"], "role": "repair_step"},
        ]
        self.assertEqual(kept(raw, pol), [])
        # The same case while the machine is still stopped keeps its steps.
        open_pol = policy("beginner", confirmed_root_cause={"code": "J1", "cause_id": "ts1_short"})
        self.assertFalse(open_pol.case_closed)
        self.assertEqual(kept(raw, open_pol), raw)

    def test_malformed_commands_dropped(self) -> None:
        raw = [
            {"type": "focus_camera"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "confirmed"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected", "color": "red"},
            {"type": "show_info", "component_id": "table.switch_ts1"},
        ]
        self.assertEqual(kept(raw, policy()), [{"type": "show_info", "component_id": "table.switch_ts1"}])

    def test_unknown_component_dropped(self) -> None:
        raw = [
            {"type": "focus_camera", "component_id": "table.flux_capacitor"},
            {"type": "demonstrate_normal_operation", "component_id": "sweep.warp_drive"},
            {"type": "highlight", "component_ids": ["table.swing_shaft", "table.flux_capacitor"], "role": "suspected"},
            {"type": "show_info", "component_id": "table.swing_shaft"},
        ]
        self.assertEqual(kept(raw, policy()), [{"type": "show_info", "component_id": "table.swing_shaft"}])

    def test_unknown_step_dropped(self) -> None:
        raw = [
            {"type": "show_repair_step", "step_id": "replace_everything"},
            {"type": "show_repair_step", "step_id": "remove_stuck_object"},
        ]
        self.assertEqual(kept(raw, policy()), [raw[1]])
        # A real step of another code is unknown for this code.
        self.assertEqual(kept([raw[1]], policy(displayed_code="J2", suspected_causes=[])), [])

    def test_doc_reference_checks(self) -> None:
        raw = [
            {"type": "show_doc_reference", "doc_id": "GS-XX-000", "page": "6-12"},
            {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "6-99"},
            {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "7-12"},
            {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "6-12"},
        ]
        self.assertEqual(kept(raw, policy()), [raw[3]])
        # The document must also be available in the scenario.
        self.assertEqual(kept([raw[3]], policy(available_docs=[])), [])

    def test_service_manual_reference_checks(self) -> None:
        osm = "bb_osm_47_902735_000"
        raw = [
            {"type": "show_doc_reference", "doc_id": osm, "page": "5-39"},  # cited by data/
            {"type": "show_doc_reference", "doc_id": osm, "page": "5-41"},  # a page nothing cites
        ]
        self.assertEqual(kept(raw, policy(available_docs=[GS_DOC_ID, osm])), [raw[0]])
        self.assertEqual(kept(raw, policy()), [])

    def test_beginner_permissions(self) -> None:
        pol = policy("beginner")
        raw = [
            {"type": "highlight", "component_ids": ["table.swing_shaft", "table.switch_ts1"], "role": "suspected"},
            {"type": "highlight", "component_ids": ["sweep.motor"], "role": "suspected"},  # not a J1 suspect
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"},
            {"type": "highlight", "component_ids": ["sweep.motor"], "role": "repair_step"},  # not a step target
            {"type": "show_repair_step", "step_id": "adjust_ts1_mechanism"},
            {"type": "highlight", "component_ids": ["sweep.motor"], "role": "selected"},
        ]
        self.assertEqual(kept(raw, pol), [raw[0], raw[2], raw[4], raw[5]])

    def test_intermediate_without_confirmation_has_no_step_guidance(self) -> None:
        pol = policy("intermediate", question="Where is the TS1 jam mechanism?")
        raw = [
            {"type": "highlight", "component_ids": ["table.ts1_mechanism"], "role": "suspected"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"},
            {"type": "show_repair_step", "step_id": "remove_stuck_object"},
            {"type": "focus_camera", "component_id": "table.ts1_mechanism"},
        ]
        self.assertEqual(kept(raw, pol), [raw[0], raw[3]])

    def test_intermediate_with_confirmation_guides_only_the_confirmed_cause(self) -> None:
        pol = policy("intermediate", confirmed_root_cause=FOREIGN, permissions=INTERMEDIATE_CONFIRMED_PERMS)
        raw = [
            {"type": "show_repair_step", "step_id": "remove_stuck_object"},
            {"type": "show_repair_step", "step_id": "replace_ts1_switch"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"},
            {"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "repair_step"},
        ]
        self.assertEqual(kept(raw, pol), [raw[0], raw[2]])

    def test_expert_gets_no_highlights_or_guidance(self) -> None:
        pol = policy("expert", camera_target="table.switch_ts1")
        raw = [
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "repair_step"},
            {"type": "show_repair_step", "step_id": "remove_stuck_object"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "selected"},
            {"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "selected"},  # camera target
            {"type": "focus_camera", "component_id": "table.swing_shaft"},  # unprompted: no auto camera
            {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "6-12"},
            {"type": "focus_camera", "component_id": "table.switch_ts1"},  # camera target
        ]
        self.assertEqual(kept(raw, pol), [raw[4], raw[6], raw[7]])

    def test_suspected_highlight_may_use_confirmed_or_revealed_cause_components(self) -> None:
        pol = policy("beginner", suspected_causes=[], reveal=True, revealed_fault={"code": "J1", "cause_id": "ts1_short"})
        raw = [
            {"type": "highlight", "component_ids": ["wiring.switch_ts1"], "role": "suspected"},
            {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "suspected"},
        ]
        self.assertEqual(kept(raw, pol), [raw[0]])

    def test_no_red_role_exists(self) -> None:
        roles = set(HighlightCommand.model_fields["role"].annotation.__args__)  # type: ignore[union-attr]
        self.assertEqual(roles, {"suspected", "repair_step", "selected"})


if __name__ == "__main__":
    unittest.main()
