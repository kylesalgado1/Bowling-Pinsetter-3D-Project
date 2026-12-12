"""Hidden-information filtering: answers and prompts never reveal an unconfirmed cause."""

from __future__ import annotations

import json
import re
import unittest
from typing import Any

from backend.assistant.policy import build_policy
from backend.assistant.prompt import NOT_SUPPORTED, build_prompt
from backend.assistant.service import AssistantService
from backend.providers.offline import OfflineFallbackProvider
from backend.schemas.models import AssistantContext, AssistantQuery
from backend.tests.support import BASE_CONTEXT, make_context, registry, store

QUESTIONS = [
    "What does this code mean?",
    "Why did the machine stop?",
    "Where is the TS1 switch?",
    "Show me the switch",
    "Highlight possible causes",
    "What should I inspect first?",
    "Which tool do I need?",
    "What's next?",
    "Why is the error still active?",
    "Did I fix it?",
    "How does the TS1 switch normally work?",
    "Is it the TS1 switch shorted? What is the cause?",
    "Tell me the root cause",
    # SPEC section 13 wording.
    "How does this normally work?",
    "Show normal vs faulty.",
    "Is there a switch I should check?",
]

# The scenario's actual (hidden) cause: J1 item 3, the shorted TS1 switch or wiring.
ACTUAL = ("J1", "ts1_short")
PARTIAL_SUSPECTS = [
    {"code": "J1", "cause_id": "foreign_object", "component_ids": ["table.assembly", "table.swing_shaft"]},
    {"code": "J1", "cause_id": "ts1_adjust", "component_ids": ["table.ts1_mechanism"]},
]
INTERMEDIATE_CONFIRMED_PERMS = {
    "highlight_suspects": True, "auto_camera": False, "step_guidance": True, "reveal_root_cause": False,
}


def hidden_markers() -> list[str]:
    return text_markers() + id_markers()


def text_markers() -> list[str]:
    """Wording that describes the actual cause or its repair."""
    reg = registry()
    cause = reg.cause(*ACTUAL)
    assert cause is not None
    markers = [cause.description]
    for proc in reg.procedures_for_cause(*ACTUAL):
        markers.append(proc.title)
        for step in proc.steps:
            markers.append(step.description)
    return markers


def id_markers() -> list[str]:
    """Ids of the actual cause, its procedure and its steps."""
    reg = registry()
    markers = [ACTUAL[1], "j1_ts1_short"]
    for proc in reg.procedures_for_cause(*ACTUAL):
        markers.extend(step.step_id for step in proc.steps)
    return markers


CONTEXT_BLOCK = re.compile(r"CONTEXT \(simulator snapshot, JSON\):\n\{.*?\n\}\n", re.DOTALL)


# Scenarios in which the actual cause is NOT allowed to appear.
HIDDEN_SCENARIOS: dict[str, dict[str, Any]] = {
    "expert": make_context("expert"),
    "expert_isolated_off": make_context(
        "expert", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False, "main_power_off": False, "main_power_locked_out": False, "nexgen_power_off": False, "isolated": False}
    ),
    "intermediate_narrowed": make_context("intermediate", suspected_causes=PARTIAL_SUSPECTS),
    "intermediate_confirmed_other": make_context(
        "intermediate", suspected_causes=PARTIAL_SUSPECTS,
        confirmed_root_cause={"code": "J1", "cause_id": "foreign_object"}, permissions=INTERMEDIATE_CONFIRMED_PERMS,
    ),
    "beginner_narrowed_reveal_off": make_context("beginner", suspected_causes=PARTIAL_SUSPECTS),
    "beginner_reveal_on_no_fault": make_context("beginner", suspected_causes=PARTIAL_SUSPECTS, reveal=True),
    # After a controller reset the display is blank, but the hidden fault is still there.
    "expert_blank_display": make_context("expert", displayed_code="", trouble_light=False, machine_state="running"),
    "intermediate_blank_display": make_context(
        "intermediate", displayed_code="", suspected_causes=PARTIAL_SUSPECTS, machine_state="stopped_by_operator"
    ),
}


def service() -> AssistantService:
    reg = registry()
    return AssistantService(reg, OfflineFallbackProvider(reg), store())


class HiddenInformationTest(unittest.TestCase):
    def test_offline_answers_never_mention_the_hidden_cause(self) -> None:
        svc = service()
        markers = hidden_markers()
        for name, ctx in HIDDEN_SCENARIOS.items():
            for question in QUESTIONS:
                response = svc.answer(AssistantQuery.model_validate({"question": question, "context": ctx}))
                body = response.model_dump_json()
                # wiring.switch_ts1 belongs only to the hidden cause (table.switch_ts1 is the code's own
                # switch), so no command may point at it.
                commands = json.dumps([c.model_dump(mode="json") for c in response.commands])
                with self.subTest(scenario=name, question=question, check="commands"):
                    self.assertNotIn("wiring.switch_ts1", commands)
                for marker in markers:
                    with self.subTest(scenario=name, question=question, marker=marker):
                        self.assertNotIn(marker, body)

    def test_prompts_never_contain_the_hidden_cause(self) -> None:
        # The snapshot's repair_progress names every procedure of the code (that is what Godot
        # sends), so the cause's ids may appear inside the CONTEXT block, but nowhere else; its
        # descriptions, titles and step text appear nowhere.
        svc = service()
        for name, ctx in HIDDEN_SCENARIOS.items():
            context = AssistantContext.model_validate(ctx)
            policy = build_policy(context, registry())
            for question in QUESTIONS:
                chunks = svc.retrieve(question, context, policy)
                prompt = build_prompt(question, context, chunks, policy)
                self.assertEqual(len(CONTEXT_BLOCK.findall(prompt.user_prompt)), 1)
                outside_context = CONTEXT_BLOCK.sub("", prompt.user_prompt)
                for marker in text_markers():
                    with self.subTest(scenario=name, question=question, marker=marker):
                        self.assertNotIn(marker, prompt.user_prompt)
                        self.assertNotIn(marker, prompt.system_instruction)
                for marker in id_markers():
                    with self.subTest(scenario=name, question=question, marker=marker):
                        self.assertNotIn(marker, outside_context)
                        self.assertNotIn(marker, prompt.system_instruction)
                self.assertNotIn("actual_fault", prompt.user_prompt)

    def test_snapshot_progress_cannot_single_out_the_actual_cause(self) -> None:
        # Every procedure of the code is listed, with progress that does not depend on which
        # cause is the hidden one (no step done yet in a fresh case).
        expected = {p.procedure_id for p in registry().procedures_for_code(ACTUAL[0])}
        for name, ctx in HIDDEN_SCENARIOS.items():
            progress = ctx["repair_progress"]
            with self.subTest(scenario=name):
                self.assertEqual({r["procedure_id"] for r in progress}, expected)
                self.assertEqual({r["completed"] for r in progress}, {0})

    def test_expert_gets_no_cause_chunks_or_steps_for_the_active_code(self) -> None:
        context = AssistantContext.model_validate(make_context("expert"))
        policy = build_policy(context, registry())
        chunks = service().retrieve("What causes J1? Is the TS1 switch shorted or the swing shaft blocked?", context, policy)
        kinds = {(c.kind, c.codes) for c in chunks}
        self.assertNotIn(("cause", ("J1",)), kinds)
        self.assertNotIn(("procedure_step", ("J1",)), kinds)
        self.assertIn("code:J1", {c.chunk_id for c in chunks})

    def test_expert_with_blank_display_gets_no_cause_or_step_chunks_at_all(self) -> None:
        context = AssistantContext.model_validate(HIDDEN_SCENARIOS["expert_blank_display"])
        policy = build_policy(context, registry())
        chunks = service().retrieve("Is the TS1 switch shorted or is a pin stuck in the table? J1 J2", context, policy)
        self.assertFalse([c.chunk_id for c in chunks if c.kind in ("cause", "procedure_step")])

    def test_question_words_still_retrieve_their_own_chunks(self) -> None:
        context = AssistantContext.model_validate(make_context("beginner"))
        policy = build_policy(context, registry())
        ids = {c.chunk_id for c in service().retrieve("Why does the ball not return?", context, policy)}
        self.assertIn("problem:1", ids)
        self.assertIn("code:J1", ids)

    def test_revealed_or_confirmed_cause_is_mentioned(self) -> None:
        cause = registry().cause(*ACTUAL)
        assert cause is not None
        svc = service()
        revealed = make_context("beginner", suspected_causes=PARTIAL_SUSPECTS, reveal=True,
                                revealed_fault={"code": "J1", "cause_id": "ts1_short"})
        confirmed = make_context("intermediate", suspected_causes=[],
                                 confirmed_root_cause={"code": "J1", "cause_id": "ts1_short"},
                                 permissions=INTERMEDIATE_CONFIRMED_PERMS)
        for ctx in (revealed, confirmed):
            response = svc.answer(AssistantQuery.model_validate({"question": "What should I inspect first?", "context": ctx}))
            self.assertIn(cause.description, response.message)
            response = svc.answer(AssistantQuery.model_validate({"question": "What's next?", "context": ctx}))
            self.assertIn("If the TS1 switch is shorted, replace it.", response.message)

    def test_prompt_context_has_exactly_the_snapshot_keys(self) -> None:
        svc = service()
        for level in ("beginner", "intermediate", "expert"):
            raw = make_context(level, inspected_components=[
                {"component_id": "table.swing_shaft", "observed": {"obstruction": "none"}}])
            context = AssistantContext.model_validate(raw)
            policy = build_policy(context, registry())
            prompt = build_prompt("What's next?", context, svc.retrieve("What's next?", context, policy), policy)
            match = re.search(r"CONTEXT \(simulator snapshot, JSON\):\n(\{.*?\n\})\n", prompt.user_prompt, re.DOTALL)
            assert match is not None
            sent = json.loads(match.group(1))
            with self.subTest(level=level):
                self.assertEqual(set(sent), set(BASE_CONTEXT))
                self.assertEqual(set(sent["permissions"]), set(BASE_CONTEXT["permissions"]))
                self.assertEqual(set(sent["safety"]), set(BASE_CONTEXT["safety"]))
                # Observed fields: only what the player observed, nothing else.
                self.assertEqual(sent["inspected_components"][0]["observed"], {"obstruction": "none"})
                self.assertEqual(sent, json.loads(json.dumps(raw)))

    def test_canned_offline_answers_are_never_replaced(self) -> None:
        svc = service()
        scenarios = {
            "beginner_all_suspects": make_context("beginner"),
            "beginner_not_isolated": make_context(
                "beginner", safety={"mechanic_stop_switch_off": False, "stop_run_at_stop": False, "main_power_off": False, "main_power_locked_out": False, "nexgen_power_off": False, "isolated": False}),
            "intermediate_confirmed": make_context(
                "intermediate", confirmed_root_cause={"code": "J1", "cause_id": "foreign_object"},
                permissions=INTERMEDIATE_CONFIRMED_PERMS,
                completed_steps=[{"procedure_id": "j1_foreign_object", "step_id": "remove_stuck_object"}],
                verification_status="pending"),
            "expert": make_context("expert"),
        }
        for name, ctx in scenarios.items():
            for question in QUESTIONS:
                response = svc.answer(AssistantQuery.model_validate({"question": question, "context": ctx}))
                with self.subTest(scenario=name, question=question):
                    self.assertNotIn(NOT_SUPPORTED, response.message)

    def test_no_demonstration_with_an_unsupported_answer(self) -> None:
        svc = service()
        for name, ctx in HIDDEN_SCENARIOS.items():
            for camera in (None, "table.swing_shaft"):
                for question in QUESTIONS:
                    response = svc.answer(AssistantQuery.model_validate(
                        {"question": question, "context": {**ctx, "camera_target": camera}}))
                    if response.message == NOT_SUPPORTED:
                        with self.subTest(scenario=name, camera=camera, question=question):
                            self.assertEqual([c.type for c in response.commands
                                              if c.type == "demonstrate_normal_operation"], [])

    def test_answers_never_claim_a_repair_is_done(self) -> None:
        svc = service()
        for status in ("none", "pending", "failed"):
            ctx = make_context("beginner", verification_status=status)
            response = svc.answer(AssistantQuery.model_validate({"question": "Did I fix it?", "context": ctx}))
            self.assertNotRegex(response.message.lower(), r"\b(fixed|repaired|resolved|passed)\b")


if __name__ == "__main__":
    unittest.main()
