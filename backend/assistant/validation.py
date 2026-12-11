"""Command validation (SPEC sections 14, 15, 18).

Commands are validated one by one, so one bad command never drops the good
ones. Unknown types, malformed commands, unknown component ids, unknown step
ids and unknown document references are dropped and logged; so are commands
the level's permissions do not allow. Godot validates every command again.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any

from pydantic import ValidationError

from backend.assistant.policy import AssistancePolicy
from backend.diagnostics.registry import DataRegistry
from backend.schemas.models import (
    COMMAND_ADAPTER,
    COMMAND_TYPES,
    ClearHighlightsCommand,
    Command,
    DemonstrateNormalOperationCommand,
    FocusCameraCommand,
    HighlightCommand,
    ShowDocReferenceCommand,
    ShowInfoCommand,
    ShowRepairStepCommand,
)

logger = logging.getLogger("bowlingsim.backend.assistant.validation")

MAX_COMMANDS = 8  # gameplay_assumption: keeps one answer from flooding the scene.
# gameplay_assumption: the largest suspect set of any code has 11 components (code 10), so every
# legitimate suspect highlight fits; anything larger is a runaway answer.
MAX_HIGHLIGHT_IDS = 12


@dataclass(frozen=True)
class DroppedCommand:
    index: int
    reason: str
    raw: Any


@dataclass
class ValidationResult:
    commands: list[Command] = field(default_factory=list)
    dropped: list[DroppedCommand] = field(default_factory=list)


def _drop(result: ValidationResult, index: int, reason: str, raw: Any) -> None:
    logger.warning("Command %d dropped: %s", index, reason)
    result.dropped.append(DroppedCommand(index=index, reason=reason, raw=raw))


def _check(command: Command, policy: AssistancePolicy, registry: DataRegistry) -> str | None:
    """Return a drop reason, or ``None`` when the command is allowed."""
    perms = policy.context.permissions
    match command:
        case FocusCameraCommand(component_id=cid) | ShowInfoCommand(component_id=cid) | DemonstrateNormalOperationCommand(
            component_id=cid
        ):
            if not registry.has_component(cid):
                return f"unknown component id {cid!r}"
            # Only Beginner has auto camera (SPEC section 19). Without it, the assistant may move
            # the scene's focus only to a component the player named, targeted or inspected, or
            # to the displayed code's own switch.
            if not policy.may_point_at(cid):
                return (
                    f"auto_camera is not permitted at this level; {command.type} only for a component "
                    "the player named, targeted or inspected"
                )
            return None
        case HighlightCommand(component_ids=ids, role=role):
            if len(ids) > MAX_HIGHLIGHT_IDS:
                return f"highlight of {len(ids)} components exceeds {MAX_HIGHLIGHT_IDS}"
            unknown = [cid for cid in ids if not registry.has_component(cid)]
            if unknown:
                return f"unknown component id(s) {unknown}"
            if role == "suspected":
                if not perms.highlight_suspects:
                    return "highlight_suspects is not permitted at this level"
                outside = [cid for cid in ids if cid not in policy.suspect_component_ids]
                if outside:
                    return f"component(s) {outside} are not part of a suspected or confirmed cause"
                return None
            if role == "repair_step":
                if not perms.step_guidance:
                    return "step_guidance is not permitted at this level"
                outside = [cid for cid in ids if cid not in policy.repair_target_ids]
                if outside:
                    return f"component(s) {outside} are not targets of an allowed repair step"
                return None
            # role == "selected": neutral outline.
            if policy.selectable_component_ids is not None:
                outside = [cid for cid in ids if cid not in policy.selectable_component_ids]
                if outside:
                    return f"component(s) {outside} are not the camera target or inspected at this level"
            return None
        case ShowRepairStepCommand(step_id=step_id):
            if step_id not in policy.known_step_ids:
                return f"unknown step id {step_id!r} for the active code(s)"
            if not perms.step_guidance:
                return "step_guidance is not permitted at this level"
            if step_id not in policy.allowed_step_ids:
                return f"step {step_id!r} belongs to a cause this level does not allow"
            return None
        case ShowDocReferenceCommand(doc_id=doc_id, page=page):
            if doc_id not in registry.documents:
                return f"unknown document {doc_id!r}"
            if doc_id not in policy.context.available_docs:
                return f"document {doc_id!r} is not available in this scenario"
            if not registry.is_valid_doc_page(doc_id, page):
                return f"page {page!r} is not a page of {doc_id}"
            return None
        case ClearHighlightsCommand():
            return None
    return "unhandled command type"


def validate_commands(raw_commands: list[Any], policy: AssistancePolicy, registry: DataRegistry) -> ValidationResult:
    result = ValidationResult()
    for index, raw in enumerate(raw_commands):
        if not isinstance(raw, dict):
            _drop(result, index, "not an object", raw)
            continue
        kind = raw.get("type")
        if not isinstance(kind, str) or kind not in COMMAND_TYPES:
            _drop(result, index, f"unknown command type {kind!r}", raw)
            continue
        try:
            command = COMMAND_ADAPTER.validate_python(raw)
        except ValidationError as exc:
            _drop(result, index, f"malformed {kind}: {exc.error_count()} error(s)", raw)
            continue
        if isinstance(command, HighlightCommand):
            command = command.model_copy(update={"component_ids": list(dict.fromkeys(command.component_ids))})
        reason = _check(command, policy, registry)
        if reason is not None:
            _drop(result, index, reason, raw)
            continue
        if len(result.commands) >= MAX_COMMANDS:
            _drop(result, index, f"more than {MAX_COMMANDS} commands", raw)
            continue
        result.commands.append(command)
    return result
