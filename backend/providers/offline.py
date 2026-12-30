"""Deterministic offline provider: templates plus retrieval, no network.

It answers the SPEC section 13 example questions from the retrieved chunks and
the snapshot only. Every statement cites retrieved chunk ids (or the context
pseudo-chunk for the player's own game state), and it only mentions causes and
repair steps the snapshot's permissions allow. Its output goes through the
same citation and command validation as any other provider.

gameplay_assumption: the keyword intent matching and the answer templates are
game design; the facts inside the answers come from the cited chunks.
"""

from __future__ import annotations

import json
import re
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any

from backend.assistant.policy import AssistancePolicy, build_policy
from backend.diagnostics.registry import DataRegistry, ProcedureInfo, StepInfo
from backend.providers.base import Provider, ProviderPrompt
from backend.retrieval.chunks import CONTEXT_CHUNK_ID, Chunk

# Ordered: the first matching intents answer first.
INTENT_PATTERNS: tuple[tuple[str, str], ...] = (
    ("verify", r"\b(did i fix|fixed|still (active|there|showing|on)|resolved|verif\w*|why is .* still|is it fixed)\b"),
    ("next", r"\b(next|what now|step|how do i (fix|repair)|what should i do)\b"),
    ("tool", r"\b(tool|ohmmeter|meter|measure|continuity)\b"),
    ("inspect", r"\b(inspect|check first|look at first|causes?|suspects?|highlight|possible|culprit)\b"),
    ("where", r"\b(where|show me|locate|find)\b"),
    ("normal", r"\b(normal\w*|how does .* work|supposed to)\b"),
    ("stopped", r"\b(why .*stop\w*|stopped|trouble light|shut ?down)\b"),
    ("meaning", r"\b(mean\w*|code|what is|what does|explain)\b"),
)


SYMPTOM_STOPWORDS: frozenset[str] = frozenset(
    {"the", "does", "not", "why", "what", "and", "but", "its", "how", "when", "this", "that", "there", "with"}
)


@dataclass
class _Answer:
    statements: list[dict[str, Any]] = field(default_factory=list)
    commands: list[dict[str, Any]] = field(default_factory=list)

    def say(self, text: str, chunk_ids: Sequence[str]) -> None:
        if any(s["text"] == text for s in self.statements):
            return
        self.statements.append({"text": text, "chunk_ids": list(chunk_ids)})

    def command(self, command: dict[str, Any]) -> None:
        if command not in self.commands:
            self.commands.append(command)


def classify(question: str) -> list[str]:
    """Matched intents in answer order; empty when nothing matched."""
    lowered = question.lower()
    return [name for name, pattern in INTENT_PATTERNS if re.search(pattern, lowered)]


# "The switch", and the one behind the error: "Show me the affected sensor".
SWITCH_WORDS = re.compile(r"\b(?:switch|sensor|contact)\b", re.IGNORECASE)
AFFECTED_WORDS = re.compile(r"\b(?:affected|faulty|failed|tripped|triggered|responsible|involved)\b", re.IGNORECASE)


class OfflineFallbackProvider(Provider):
    name = "offline_fallback"

    def __init__(self, registry: DataRegistry) -> None:
        self.registry: DataRegistry = registry

    # ------------------------------------------------------------ helpers

    def _code_switch(self, policy: AssistancePolicy) -> str | None:
        """The switch whose reading drives the displayed code (TS1 for J1), else the one its title names (EC for EJ)."""
        code = self._primary_code(policy)
        info = self.registry.error_codes.get(code) if code else None
        if info is None:
            return None
        if info.sensor_conditions:
            return info.sensor_conditions[0].component_id
        return next((cid for cid in self.registry.components_in_text(info.title) if self.registry.switch_id_for(cid) is not None), None)

    def _target_component(self, prompt: ProviderPrompt, policy: AssistancePolicy, intents: Sequence[str]) -> str | None:
        mentioned = self.registry.components_in_text(prompt.question)
        if mentioned:
            return mentioned[0]
        camera = prompt.context.camera_target
        if SWITCH_WORDS.search(prompt.question):
            # "the switch": the camera's switch if it is on one, else the displayed code's switch.
            # "the affected switch" is always that of the code.
            code_switch = self._code_switch(policy)
            if code_switch is not None and AFFECTED_WORDS.search(prompt.question):
                return code_switch
            if camera is not None and self.registry.switch_id_for(camera) is not None:
                return camera
            if code_switch is not None:
                return code_switch
        if camera is not None:
            return camera
        if "normal" in intents:
            # "How does this normally work?": the switch behind the displayed code.
            code_switch = self._code_switch(policy)
            if code_switch is not None:
                return code_switch
        if policy.suspect_component_ids:
            return sorted(policy.suspect_component_ids)[0]
        return None

    @staticmethod
    def _cite(chunks: dict[str, Chunk], *ids: str) -> list[str]:
        return [cid for cid in ids if cid in chunks]

    def _primary_code(self, policy: AssistancePolicy) -> str | None:
        ctx = policy.context
        # PF (GS-X power failure) is a display value, not an error code: fall through to the case.
        if ctx.displayed_code and ctx.displayed_code in self.registry.error_codes:
            return ctx.displayed_code
        for ref in (ctx.confirmed_root_cause, ctx.revealed_fault):
            if ref is not None:
                return ref.code
        return sorted(policy.active_codes)[0] if policy.active_codes else None

    def _doc_reference(self, answer: _Answer, chunk: Chunk, policy: AssistancePolicy) -> None:
        if chunk.doc_id in policy.context.available_docs:
            answer.command({"type": "show_doc_reference", "doc_id": chunk.doc_id, "page": chunk.page})

    def _isolation_first(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        # A running machine with no code has no open case: never tell the player to stop it.
        if policy.context.safety.isolated or policy.case_closed:
            return
        # GS-TS-47-902739-000 p.6-3, step 1: stop the pinsetter (rear stop switch or STOP/RUN at STOP).
        ids = self._cite(chunks, "sop:step_1")
        if ids:
            answer.say(
                "The pinsetter is not isolated yet. " + chunks["sop:step_1"].text.split(": ", 1)[-1],
                ids + [CONTEXT_CHUNK_ID],
            )

    # ------------------------------------------------------------ intents

    def _meaning(
        self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy, question: str = ""
    ) -> None:
        named = self.registry.codes_in_text(question)
        if not named and self.registry.unknown_codes_in_text(question):
            # The question names a code the GS manual's table does not have ("code 99"): never
            # answer about the displayed code instead.
            return
        code = named[0] if named else self._primary_code(policy)
        if code is None:
            ids = self._cite(chunks, "sop:display")
            if ids:
                answer.say("No error code is displayed right now. " + chunks["sop:display"].text, ids + [CONTEXT_CHUNK_ID])
            return
        chunk = chunks.get(f"code:{code}")
        info = self.registry.error_codes.get(code)
        if chunk is None or info is None:
            return
        answer.say(f"Code {code} ({info.extended_code}): {info.title}.", [chunk.chunk_id])
        if "01" <= code <= "10" or "50" <= code <= "59":
            # A context snapshot may come from either timing profile.
            manual = "allows 90 seconds for loading" if code <= "10" else "checks the detector at the rack sample"
            answer.say(f"Training allows 40 seconds without confirmation. Manual timing {manual}.", [CONTEXT_CHUNK_ID])
        facts = [c for c in chunks.values() if c.kind == "fault_fact" and code in c.codes]
        if facts:
            # Source-tagged facts (data/documentation/fault_facts.json): manual, then field
            # experience, inferred, generic, then what the manual leaves unspecified.
            self._facts(answer, facts, code)
        elif info.sensor_conditions:
            conds = "; ".join(
                f"{self.registry.display_name(p.component_id)} ({p.component_id}) is {p.value}"
                for p in info.sensor_conditions
            )
            answer.say(f"The controller shows {code} when {conds}.", [chunk.chunk_id])
        self._doc_reference(answer, chunk, policy)

    @staticmethod
    def _facts(answer: _Answer, facts: list[Chunk], code: str) -> None:
        order = {"manual": 0, "field_experience": 1, "inferred": 2, "generic": 3, "unspecified": 4}
        ranked = sorted(
            (c for c in facts if c.source_tag in order),
            key=lambda c: (order[c.source_tag], 0 if c.is_document_chunk else 1),
        )
        for chunk in ranked:
            tag = chunk.source_tag
            if tag == "manual" and chunk.is_document_chunk:
                text = f"The manual ({chunk.doc_id} p.{chunk.page}) says: {chunk.text}"
            elif tag == "manual":
                text = f"A manual (page not yet located) says: {chunk.text}"
            elif tag == "field_experience":
                text = f"From field experience (not in the manual): {chunk.text}"
            elif tag == "inferred":
                text = f"Inferred, not stated in the manual: {chunk.text}"
            elif tag == "generic":
                text = f"Generic clear flow (the manual gives no {code}-specific procedure): {chunk.text}"
            else:
                text = chunk.text
            answer.say(text, [chunk.chunk_id])

    def _stopped(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        state_chunk = chunks.get(f"state:{policy.context.machine_state}")
        if state_chunk is not None:
            answer.say(state_chunk.text.split(": ", 1)[-1], [state_chunk.chunk_id, CONTEXT_CHUNK_ID])
        self._meaning(answer, chunks, policy)

    def _no_open_case(self, answer: _Answer, policy: AssistancePolicy) -> None:
        ctx = policy.context
        answer.say(
            f"No error code is displayed and the machine is {ctx.machine_state.replace('_', ' ')}; "
            f"the simulator's verification status is {ctx.verification_status}.",
            [CONTEXT_CHUNK_ID],
        )

    def _inspect(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        ctx = policy.context
        if policy.case_closed:
            self._no_open_case(answer, policy)
        self._isolation_first(answer, chunks, policy)
        inspected = {c.component_id for c in ctx.inspected_components}
        mentioned: list[tuple[str, str, str]] = []
        if ctx.confirmed_root_cause is not None:
            ref = ctx.confirmed_root_cause
            mentioned.append((ref.code, ref.cause_id, "The diagnostic engine confirmed this cause"))
        elif ctx.revealed_fault is not None:
            ref = ctx.revealed_fault
            mentioned.append((ref.code, ref.cause_id, "Revealed root cause"))
        else:
            for suspect in sorted(ctx.suspected_causes, key=lambda s: (s.code, s.cause_id)):
                mentioned.append((suspect.code, suspect.cause_id, "Suspected cause"))
        for code, cause_id, label in mentioned:
            cause_chunk = chunks.get(f"cause:{code}:{cause_id}")
            cause = self.registry.cause(code, cause_id)
            if cause_chunk is None or cause is None:
                continue
            answer.say(f"{label} for {code}: {cause.description}", [cause_chunk.chunk_id, CONTEXT_CHUNK_ID])
            done = [cid for cid in cause.component_ids if cid in inspected]
            if done:
                names = ", ".join(self.registry.display_name(cid) for cid in done)
                answer.say(f"You have already inspected: {names}.", [CONTEXT_CHUNK_ID])
        if not mentioned:
            primary_code = self._primary_code(policy)
            # GS-TS-47-902739-000 p.6-3, step 2: look for jammed pins on the shark switch or distributor.
            step_2 = self._cite(chunks, "sop:step_2")
            if step_2:
                answer.say(chunks["sop:step_2"].text.split(": ", 1)[-1], step_2)
            code_chunk = chunks.get(f"code:{primary_code}") if primary_code else None
            if code_chunk is not None:
                answer.say(
                    f"The manual lists the possible causes of code {primary_code} on page {code_chunk.page}.",
                    [code_chunk.chunk_id],
                )
                self._doc_reference(answer, code_chunk, policy)
            return
        if ctx.permissions.highlight_suspects and policy.suspect_component_ids and not policy.case_closed:
            answer.command(
                {"type": "highlight", "component_ids": sorted(policy.suspect_component_ids), "role": "suspected"}
            )
            remaining = sorted(policy.suspect_component_ids - inspected)
            if ctx.permissions.auto_camera and remaining:
                answer.command({"type": "focus_camera", "component_id": remaining[0]})

    def _where(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy, target: str | None) -> None:
        if target is None:
            return
        for chunk_id in (f"switch:{self.registry.switch_id_for(target) or ''}", f"component:{target}"):
            chunk = chunks.get(chunk_id)
            if chunk is not None:
                answer.say(chunk.text, [chunk.chunk_id])
        if policy.may_point_at(target):
            answer.command({"type": "focus_camera", "component_id": target})
        if policy.selectable_component_ids is None or target in policy.selectable_component_ids:
            answer.command({"type": "highlight", "component_ids": [target], "role": "selected"})

    def _problem(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy, question: str) -> bool:
        """A symptom with no error code: the Problem/Cause/Corrective Action row it matches best."""
        words = {w for w in re.findall(r"[a-z0-9]+", question.lower()) if len(w) >= 3} - SYMPTOM_STOPWORDS
        best: tuple[int, str] | None = None
        for chunk in chunks.values():
            if chunk.kind != "problem":
                continue
            title_words = set(re.findall(r"[a-z0-9]+", chunk.title.lower()))
            overlap = len(words & title_words)
            if overlap >= 2 and (best is None or overlap > best[0]):
                best = (overlap, chunk.chunk_id)
        if best is None:
            return False
        answer.say(chunks[best[1]].text, [best[1]])
        self._doc_reference(answer, chunks[best[1]], policy)
        return True

    def _about(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy, target: str | None) -> None:
        if target is None:
            return
        for chunk_id in (f"switch:{self.registry.switch_id_for(target) or ''}", f"component:{target}"):
            chunk = chunks.get(chunk_id)
            if chunk is not None:
                answer.say(chunk.text, [chunk.chunk_id])
        if policy.may_point_at(target):
            answer.command({"type": "show_info", "component_id": target})

    def _normal(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy, target: str | None) -> None:
        if target is None:
            return
        chunk = chunks.get(f"switch:{self.registry.switch_id_for(target) or ''}")
        if chunk is None:
            # Nothing cited explains how this part normally works, so nothing is demonstrated.
            return
        answer.say(chunk.text, [chunk.chunk_id])
        if policy.may_point_at(target):
            answer.command({"type": "demonstrate_normal_operation", "component_id": target})

    def _tool(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        ids = self._cite(chunks, "sop:cable_repair")
        if ids:
            # GS-TS-47-902739-000 p.6-7, Cable Repair: continuity with an ohmmeter or SW DIAG mode.
            answer.say(
                "To check a cable for continuity, the manual names an ohmmeter or the Nexgen box's SW DIAG mode.",
                ids,
            )
        if policy.context.selected_tool is not None:
            answer.say(f"Your selected tool is: {policy.context.selected_tool}.", [CONTEXT_CHUNK_ID])

    def _next_procedures(self, policy: AssistancePolicy) -> list[ProcedureInfo]:
        ctx = policy.context
        procedures = list(policy.allowed_procedures)
        if ctx.confirmed_root_cause is None and ctx.revealed_fault is not None:
            revealed = [p for p in procedures if p.code == ctx.revealed_fault.code and p.cause_id == ctx.revealed_fault.cause_id]
            procedures = revealed or procedures
        return sorted(procedures, key=lambda p: p.procedure_id)

    def _next(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        ctx = policy.context
        if policy.case_closed:
            # Recovered or healthy lane: no remaining steps, no isolation, no step commands.
            self._no_open_case(answer, policy)
            return
        if not ctx.permissions.step_guidance:
            # GS-TS-47-902739-000 p.6-6, step 4: clear the jam, repair or replace, or adjust.
            step_4 = self._cite(chunks, "sop:step_4")
            if step_4:
                answer.say(chunks["sop:step_4"].text.split(": ", 1)[-1], step_4)
            code = self._primary_code(policy)
            code_chunk = chunks.get(f"code:{code}") if code else None
            if code_chunk is not None:
                answer.say(f"The manual describes code {code} on page {code_chunk.page}.", [code_chunk.chunk_id])
                self._doc_reference(answer, code_chunk, policy)
            return
        self._isolation_first(answer, chunks, policy)
        done = {(s.procedure_id, s.step_id) for s in ctx.completed_steps}
        procedures = self._next_procedures(policy)
        single = len(procedures) == 1
        for proc in procedures:
            # Steps that share an order are alternatives (ADR 0001): one completed step closes its
            # group, unless the test cycle then failed. In that case the other alternatives stay on
            # offer (e.g. the switch was replaced but the wiring was the short).
            if ctx.verification_status == "failed":
                remaining = [s for s in proc.steps if (proc.procedure_id, s.step_id) not in done]
            else:
                done_orders = {s.order for s in proc.steps if (proc.procedure_id, s.step_id) in done}
                remaining = [s for s in proc.steps if s.order not in done_orders]
            if not remaining:
                # GS-TS-47-902739-000 p.6-6, step 5: turn the STOP/RUN switch to RUN.
                ids = self._cite(chunks, "sop:step_5")
                answer.say(
                    f"Every step of '{proc.title}' is completed; verification status is {ctx.verification_status}.",
                    [CONTEXT_CHUNK_ID],
                )
                if ids:
                    answer.say(chunks["sop:step_5"].text.split(": ", 1)[-1], ids)
                continue
            first_order = min(s.order for s in remaining)
            next_steps: list[StepInfo] = [s for s in remaining if s.order == first_order]
            cause = self.registry.cause(proc.code, proc.cause_id)
            for step in next_steps:
                chunk = chunks.get(f"step:{proc.procedure_id}:{step.step_id}")
                if chunk is None:
                    continue
                prefix = "Next step" if single else f"If the cause is '{(cause.description if cause else proc.cause_id).rstrip('.')}', the step is"
                answer.say(f"{prefix}: {step.description}", [chunk.chunk_id])
            if single:
                answer.command({"type": "show_repair_step", "step_id": next_steps[0].step_id})
                answer.command(
                    {
                        "type": "highlight",
                        "component_ids": sorted({s.target_component_id for s in next_steps}),
                        "role": "repair_step",
                    }
                )

    def _verify(self, answer: _Answer, chunks: dict[str, Chunk], policy: AssistancePolicy) -> None:
        ctx = policy.context
        status_text = {
            "none": "No verification has run yet.",
            "pending": "Verification is pending: the simulator has not confirmed the repair yet.",
            "passed": "The simulator's verification passed.",
            "failed": "The simulator's verification failed: the fault condition is still present.",
        }[ctx.verification_status]
        answer.say(status_text, [CONTEXT_CHUNK_ID])
        code = ctx.displayed_code
        if code:
            info = self.registry.error_codes.get(code)
            code_chunk = chunks.get(f"code:{code}")
            if info is not None and code_chunk is not None:
                answer.say(f"The display still shows code {code} ({info.extended_code}).", [code_chunk.chunk_id, CONTEXT_CHUNK_ID])
                for pred in info.sensor_conditions:
                    reading = ctx.sensor_readings.get(pred.component_id)
                    if reading is None:
                        continue
                    answer.say(
                        f"{self.registry.display_name(pred.component_id)} ({pred.component_id}) reads {reading}; "
                        f"the controller shows {code} when it is {pred.value}.",
                        [code_chunk.chunk_id, CONTEXT_CHUNK_ID],
                    )
            # GS-TS-47-902739-000 p.6-6, step 6: if the machine won't restart, recheck the display.
            step_6 = self._cite(chunks, "sop:step_6")
            if step_6:
                answer.say(chunks["sop:step_6"].text.split(": ", 1)[-1], step_6)
        else:
            answer.say("No error code is displayed right now.", [CONTEXT_CHUNK_ID])

    # ----------------------------------------------------------- generate

    def answer(self, prompt: ProviderPrompt) -> dict[str, Any]:
        chunks = {c.chunk_id: c for c in prompt.chunks}
        policy = build_policy(prompt.context, self.registry, prompt.question)
        result = _Answer()
        intents = classify(prompt.question)
        if not intents:
            # Nothing matched: a code the question names, else a documented symptom it
            # describes, else a component it names.
            if self.registry.codes_in_text(prompt.question):
                intents = ["meaning"]
            else:
                intents = ["problem"]
        target = self._target_component(prompt, policy, intents)
        for intent in intents:
            if intent == "verify":
                self._verify(result, chunks, policy)
            elif intent == "next":
                self._next(result, chunks, policy)
            elif intent == "tool":
                self._tool(result, chunks, policy)
            elif intent == "inspect":
                self._inspect(result, chunks, policy)
            elif intent == "where":
                self._where(result, chunks, policy, target)
            elif intent == "normal":
                self._normal(result, chunks, policy, target)
            elif intent == "problem":
                if not self._problem(result, chunks, policy, prompt.question):
                    # Only a part the question refers to ("the TS1 switch", "a switch").
                    refers = bool(self.registry.components_in_text(prompt.question)) or bool(
                        SWITCH_WORDS.search(prompt.question)
                    )
                    self._about(result, chunks, policy, target if refers else None)
            elif intent == "about":
                self._about(result, chunks, policy, target)
            elif intent == "stopped":
                self._stopped(result, chunks, policy)
            else:
                self._meaning(result, chunks, policy, prompt.question)
        if not result.statements:
            result.say("not supported by available documentation.", [])
        return {"statements": result.statements, "commands": result.commands}

    def generate(self, prompt: ProviderPrompt) -> str:
        return json.dumps(self.answer(prompt), sort_keys=True)
