"""What the assistant may talk about and request, derived only from the snapshot.

The snapshot is already filtered by Godot's AssistanceFilter. This module
narrows retrieval and commands further, so a provider can never cite or point
at a cause the player's assistance level does not allow (SPEC sections 15, 17,
19). It never decides machine state and never validates repairs.

gameplay_assumption: the scoping rules below (which causes and steps count as
allowed for each level) are game design choices, not Brunswick facts.
"""

from __future__ import annotations

from dataclasses import dataclass

from backend.diagnostics.registry import DataRegistry, ProcedureInfo
from backend.retrieval.chunks import Chunk
from backend.schemas.models import AssistantContext


@dataclass(frozen=True)
class AssistancePolicy:
    context: AssistantContext
    active_codes: frozenset[str]
    allowed_causes: frozenset[tuple[str, str]]
    suspect_component_ids: frozenset[str]
    allowed_procedures: tuple[ProcedureInfo, ...]
    allowed_step_ids: frozenset[str]
    known_step_ids: frozenset[str]
    """Every step of the active codes' procedures. Not a permission: used to tell unknown steps apart."""
    repair_target_ids: frozenset[str]
    selectable_component_ids: frozenset[str] | None
    """``None`` means any registry component may get the neutral 'selected' outline."""
    player_focus_ids: frozenset[str]
    """Components the player pointed at: named in the question, the camera target, inspected
    components, and the sensor components of the active codes (the display names that switch, so
    pointing at it reveals nothing hidden). Without ``auto_camera`` the assistant may move the
    camera, show info or demonstrate only for these."""
    case_closed: bool
    """No fault is active: the machine is in an operating state and the display is blank. The CPU
    re-reads the switches on restart and stops again with a code if a fault remains, so a running
    machine with no code has no open case. No repair steps are offered then."""

    @classmethod
    def from_context(cls, context: AssistantContext, registry: DataRegistry, question: str = "") -> AssistancePolicy:
        perms = context.permissions
        codes: set[str] = set()
        # PF (GS-X power failure, OM p.46) is a display value, not an error code (docs/adr/0006).
        if context.displayed_code and context.displayed_code in registry.error_codes:
            codes.add(context.displayed_code)
        # After a controller reset the display can be blank while a repair is in progress;
        # the repair's procedures still identify the case's code.
        for proc_id in [s.procedure_id for s in context.completed_steps] + [
            r.procedure_id for r in context.repair_progress
        ]:
            proc = registry.procedures.get(proc_id)
            if proc is not None:
                codes.add(proc.code)
        causes: set[tuple[str, str]] = set()
        suspect_ids: set[str] = set()
        for suspect in context.suspected_causes:
            codes.add(suspect.code)
            causes.add((suspect.code, suspect.cause_id))
            suspect_ids.update(suspect.component_ids)
        for ref in (context.confirmed_root_cause, context.revealed_fault):
            if ref is None:
                continue
            codes.add(ref.code)
            causes.add((ref.code, ref.cause_id))
            info = registry.cause(ref.code, ref.cause_id)
            if info is not None:
                suspect_ids.update(info.component_ids)

        case_closed = registry.state_kind(context.machine_state) == "operating" and not context.displayed_code

        procedures: list[ProcedureInfo] = []
        if perms.step_guidance and not case_closed:
            if context.confirmed_root_cause is not None:
                guided = [(context.confirmed_root_cause.code, context.confirmed_root_cause.cause_id)]
            else:
                guided = sorted(causes)
            for code, cause_id in guided:
                procedures.extend(registry.procedures_for_cause(code, cause_id))

        selectable: frozenset[str] | None
        if perms.highlight_suspects:
            selectable = None
        else:
            own = {c.component_id for c in context.inspected_components}
            if context.camera_target is not None:
                own.add(context.camera_target)
            selectable = frozenset(own)

        focus: set[str] = set(registry.components_in_text(question)) if question else set()
        if context.camera_target is not None:
            focus.add(context.camera_target)
        focus.update(c.component_id for c in context.inspected_components)
        for code in codes:
            code_info = registry.error_codes.get(code)
            if code_info is not None:
                focus.update(p.component_id for p in code_info.sensor_conditions)

        return cls(
            context=context,
            active_codes=frozenset(codes),
            allowed_causes=frozenset(causes),
            suspect_component_ids=frozenset(suspect_ids) if perms.highlight_suspects else frozenset(),
            allowed_procedures=tuple(procedures),
            allowed_step_ids=frozenset(s.step_id for p in procedures for s in p.steps),
            known_step_ids=frozenset(step for code in codes for step in registry.step_ids_for_code(code)),
            repair_target_ids=frozenset(s.target_component_id for p in procedures for s in p.steps),
            selectable_component_ids=selectable,
            player_focus_ids=frozenset(focus),
            case_closed=case_closed,
        )

    def may_point_at(self, component_id: str) -> bool:
        """Whether focus_camera, show_info or demonstrate_normal_operation may target a component."""
        return self.context.permissions.auto_camera or component_id in self.player_focus_ids

    def chunk_allowed(self, chunk: Chunk) -> bool:
        """Cause chunks only for causes in play; repair-step chunks only with step guidance.

        This holds for every code, not just the displayed one: the display can be blank (after a
        controller reset) while the hidden fault is still active, so no code is "safe" to leak.
        """
        if chunk.kind == "cause":
            return any(f"cause:{code}:{cause_id}" in chunk.tags for code, cause_id in self.allowed_causes)
        if chunk.kind == "procedure_step":
            allowed = {f"procedure:{p.procedure_id}" for p in self.allowed_procedures}
            return bool(allowed & set(chunk.tags))
        return True


def build_policy(context: AssistantContext, registry: DataRegistry, question: str = "") -> AssistancePolicy:
    return AssistancePolicy.from_context(context, registry, question)
