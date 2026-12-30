"""Pydantic v2 models for the assistant API (SPEC section 18).

The response models mirror ``data/schemas/ai_response.schema.json`` and
``common.schema.json#/$defs/citation`` exactly. The request models mirror the
context snapshot that Godot's ``AssistanceFilter`` produces (docs/adr/0004,
"Shared context snapshot"). Every model forbids extra keys, so a leaked
hidden field such as ``actual_fault`` is rejected with HTTP 422.
"""

from __future__ import annotations

from typing import Annotated, Literal, Self

from pydantic import BaseModel, ConfigDict, Field, TypeAdapter, model_validator

# Patterns copied from data/schemas/common.schema.json.
COMPONENT_ID_PATTERN = r"^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(\.[0-9]{2})?$"
# A printed page label: "6-12" (GS, OSM), "38" (GS-X OM), "36N" (parts catalog); widened 2026-12-11 (Kyle approved).
PAGE_LABEL_PATTERN = r"^([0-9]+-[0-9]+|[0-9]{1,3}|[0-9]{1,3}[A-Z])$"
SNAKE_ID_PATTERN = r"^[a-z][a-z0-9_]*$"
ERROR_CODE_PATTERN = r"^([0-9]{2}|P0|J1|J2|EL|EJ|BA)$"
# "PF" (Power Failure, GS-X OM Table 1 p.46) is a display value of the power_failure machine state, not an
# error_codes.json code: it is never a FaultRef, a suspected cause or a registry lookup (2026-12-11).
DISPLAYED_CODE_PATTERN = r"^(|[0-9]{2}|P0|J1|J2|EL|EJ|BA|PF)$"
OPTIONAL_SNAKE_ID_PATTERN = r"^(|[a-z][a-z0-9_]*)$"

ComponentId = Annotated[str, Field(pattern=COMPONENT_ID_PATTERN)]
PageLabel = Annotated[str, Field(pattern=PAGE_LABEL_PATTERN)]
SnakeId = Annotated[str, Field(pattern=SNAKE_ID_PATTERN)]
ErrorCode = Annotated[str, Field(pattern=ERROR_CODE_PATTERN)]
DocId = Annotated[str, Field(min_length=1)]

# Value domains from docs/adr/0004 (gameplay_assumption, fixed contract).
SensorState = Literal["open", "closed"]
Obstruction = Literal["none", "pin", "ball", "tool", "broken_part", "foreign_object"]
MechanicalCondition = Literal["ok", "out_of_adjustment", "worn", "broken", "binding", "loose"]
ElectricalCondition = Literal["ok", "shorted", "open_circuit", "blown", "overloaded"]
ConnectionStatus = Literal["connected", "disconnected", "loose"]
AssistanceLevel = Literal["beginner", "intermediate", "expert"]
VerificationStatus = Literal["none", "pending", "passed", "failed"]
HighlightRole = Literal["suspected", "repair_step", "selected"]


class StrictModel(BaseModel):
    model_config = ConfigDict(extra="forbid")


# --------------------------------------------------------------------------
# Response side (ai_response.schema.json)
# --------------------------------------------------------------------------


class Citation(StrictModel):
    doc_id: DocId
    page: PageLabel
    section: Annotated[str, Field(min_length=1)]
    pdf_page: Annotated[int, Field(ge=1)] | None = None


class FocusCameraCommand(StrictModel):
    type: Literal["focus_camera"]
    component_id: ComponentId


class HighlightCommand(StrictModel):
    # There is deliberately no "confirmed" role: only Godot's diagnostic
    # engine can mark a component red (SPEC section 15).
    type: Literal["highlight"]
    component_ids: Annotated[list[ComponentId], Field(min_length=1)]
    role: HighlightRole


class ShowInfoCommand(StrictModel):
    type: Literal["show_info"]
    component_id: ComponentId


class ShowRepairStepCommand(StrictModel):
    type: Literal["show_repair_step"]
    step_id: SnakeId


class DemonstrateNormalOperationCommand(StrictModel):
    type: Literal["demonstrate_normal_operation"]
    component_id: ComponentId


class ShowDocReferenceCommand(StrictModel):
    type: Literal["show_doc_reference"]
    doc_id: DocId
    page: PageLabel


class ClearHighlightsCommand(StrictModel):
    type: Literal["clear_highlights"]


Command = Annotated[
    FocusCameraCommand
    | HighlightCommand
    | ShowInfoCommand
    | ShowRepairStepCommand
    | DemonstrateNormalOperationCommand
    | ShowDocReferenceCommand
    | ClearHighlightsCommand,
    Field(discriminator="type"),
]

COMMAND_ADAPTER: TypeAdapter[Command] = TypeAdapter(Command)
COMMAND_TYPES: frozenset[str] = frozenset(
    {
        "focus_camera",
        "highlight",
        "show_info",
        "show_repair_step",
        "demonstrate_normal_operation",
        "show_doc_reference",
        "clear_highlights",
    }
)


class AssistantResponse(StrictModel):
    message: str
    citations: list[Citation]
    commands: list[Command]
    provider: Annotated[str, Field(min_length=1)]


# --------------------------------------------------------------------------
# Request side (context snapshot from AssistanceFilter)
# --------------------------------------------------------------------------


class SafetySnapshot(StrictModel):
    mechanic_stop_switch_off: bool
    stop_run_at_stop: bool
    # GS-X Safety Power Controller (bb_om_47_902005_gbr p.15-17; added 2026-12-11, Kyle approved):
    # the main power switch off, locked out with a lockout device, and the Nexgen box without power.
    main_power_off: bool
    main_power_locked_out: bool
    nexgen_power_off: bool
    isolated: bool

    @model_validator(mode="after")
    def _isolated_is_derived(self) -> Self:
        # GS-TS-47-902739-000 p.6-3 step 1: either switch isolates the pinsetter; on the GS-X a
        # Nexgen without power does too (OM p.36 step 1). Isolation also needs the machine not to be
        # cycling in diagnostics; that part is checked on the context.
        if self.isolated and not (self.mechanic_stop_switch_off or self.stop_run_at_stop or self.nexgen_power_off):
            raise ValueError("isolated needs mechanic_stop_switch_off, stop_run_at_stop or nexgen_power_off")
        return self


class ObservedConditions(StrictModel):
    """Only the fields an inspection or measurement reveals (docs/adr/0004).

    ``inspect`` reveals position, obstruction, mechanical_condition and
    connection_status; ``measure`` with the ohmmeter reveals
    electrical_condition. ``fault_status`` is ground truth and never allowed.
    """

    position: str | None = None
    obstruction: Obstruction | None = None
    mechanical_condition: MechanicalCondition | None = None
    electrical_condition: ElectricalCondition | None = None
    connection_status: ConnectionStatus | None = None


class InspectedComponent(StrictModel):
    component_id: ComponentId
    observed: ObservedConditions


class SuspectedCause(StrictModel):
    code: ErrorCode
    cause_id: SnakeId
    component_ids: list[ComponentId]


class FaultRef(StrictModel):
    code: ErrorCode
    cause_id: SnakeId
    # The variant of the cause (godot/scripts/core/fault_effects.gd variant_ids; root_cause.schema.json
    # variants). Same hidden-information policy as cause_id. Added 2026-12-11 (Kyle approved).
    variant_id: SnakeId | None = None


class CompletedStep(StrictModel):
    procedure_id: SnakeId
    step_id: SnakeId


class RepairProgress(StrictModel):
    procedure_id: SnakeId
    completed: Annotated[int, Field(ge=0)]
    total: Annotated[int, Field(ge=0)]

    @model_validator(mode="after")
    def _completed_within_total(self) -> Self:
        if self.completed > self.total:
            raise ValueError("completed cannot exceed total")
        return self


class Permissions(StrictModel):
    highlight_suspects: bool
    auto_camera: bool
    step_guidance: bool
    reveal_root_cause: bool


class AssistantContext(StrictModel):
    """The filtered snapshot. Every key is required (nullable ones included)."""

    lane_id: SnakeId
    assistance_level: AssistanceLevel
    machine_state: SnakeId
    displayed_code: Annotated[str, Field(pattern=DISPLAYED_CODE_PATTERN)]
    trouble_light: bool
    sensor_readings: dict[ComponentId, SensorState]
    safety: SafetySnapshot
    inspected_components: list[InspectedComponent]
    suspected_causes: list[SuspectedCause]
    confirmed_root_cause: FaultRef | None
    completed_steps: list[CompletedStep]
    repair_progress: list[RepairProgress]
    verification_status: VerificationStatus
    player_location: Annotated[str, Field(pattern=OPTIONAL_SNAKE_ID_PATTERN)]  # "" when the scene gives none
    camera_target: ComponentId | None
    selected_tool: SnakeId | None
    available_docs: list[DocId]
    permissions: Permissions
    revealed_fault: FaultRef | None

    @model_validator(mode="after")
    def _level_rules(self) -> Self:
        """Permissions must match the level (SPEC section 19, docs/adr/0004)."""
        perms = self.permissions
        level = self.assistance_level
        if level == "expert":
            if perms.highlight_suspects or perms.auto_camera or perms.step_guidance or perms.reveal_root_cause:
                raise ValueError("expert level: every permission must be false")
            if self.suspected_causes:
                raise ValueError("expert level: suspected_causes must be empty")
        elif level == "intermediate":
            if perms.auto_camera:
                raise ValueError("intermediate level: auto_camera must be false")
            if perms.reveal_root_cause:
                raise ValueError("intermediate level: reveal_root_cause must be false")
            if perms.step_guidance != (self.confirmed_root_cause is not None):
                raise ValueError("intermediate level: step_guidance is true exactly when a root cause is confirmed")
        else:
            if not (perms.highlight_suspects and perms.auto_camera and perms.step_guidance):
                raise ValueError("beginner level: highlight_suspects, auto_camera and step_guidance must be true")
        if self.confirmed_root_cause is not None and self.confirmed_root_cause.variant_id is not None:
            # Observations confirm a cause, never a variant: the variant is hidden data (docs/adr/0004).
            raise ValueError("confirmed_root_cause.variant_id must be null")
        safety = self.safety
        flags = safety.mechanic_stop_switch_off or safety.stop_run_at_stop or safety.nexgen_power_off
        cycling = self.machine_state == "machine_cycling_diagnostics"
        if safety.isolated != (flags and not cycling):
            # p.6-3 step 1, the GS-X front access cutting the Nexgen power (OM p.36 step 1), and a
            # machine cycling in diagnostics (p.6-9) is not stopped.
            raise ValueError(
                "safety.isolated must equal (either stop flag or nexgen_power_off) and not machine_cycling_diagnostics"
            )
        if safety.main_power_locked_out and not safety.main_power_off:
            raise ValueError("safety.main_power_locked_out needs safety.main_power_off (the lockout holds the switch off)")
        if safety.main_power_off and not safety.nexgen_power_off:
            raise ValueError("safety.main_power_off means the Nexgen box has no power (nexgen_power_off)")
        if self.revealed_fault is not None and not (level == "beginner" and perms.reveal_root_cause):
            raise ValueError("revealed_fault is allowed only at beginner level with reveal_root_cause on")
        return self


class AssistantQuery(StrictModel):
    question: Annotated[str, Field(min_length=1, max_length=2000)]
    context: AssistantContext


class IndexHealth(StrictModel):
    chunks: int
    pdf_text_pages: list[PageLabel]
    partial_pages: list[PageLabel]
    skipped_pages: list[PageLabel]


class DatabaseHealth(StrictModel):
    """Absent from /health when no database is configured."""

    up: bool
    problem: str | None = None


class TelemetryHealth(StrictModel):
    """Absent from /health until the first batch arrives."""

    age_s: float
    stale: bool
    queued: int
    written: int
    dropped: int
    refused: int
    last_write_ms: float


class LibraryHealth(StrictModel):
    """The manuals that can be searched. Absent from /health while the database is away."""

    manuals: int
    passages: int
    vector_space: str


class ChatHealth(StrictModel):
    """Who writes the answers of /api/v1/chat: claude, gemini, local, or records when no language model is connected."""

    provider: str
    model: str | None = None


class HealthResponse(StrictModel):
    status: Literal["ok", "degraded"]
    provider: str
    model: str | None = None
    index: IndexHealth
    documents: list[DocId]
    database: DatabaseHealth | None = None
    library: LibraryHealth | None = None
    telemetry: TelemetryHealth | None = None
    chat: ChatHealth | None = None


# --------------------------------------------------------------------------
# Fault facts (data/documentation/fault_facts.json, Track 1). Backend-only: not part of the
# ai_response / assistant_context contract.
# --------------------------------------------------------------------------

SourceTag = Literal["manual", "field_experience", "inferred", "generic", "gameplay_assumption"]


class FaultFactSource(StrictModel):
    doc_id: str | None = None
    page: str | None = None
    section: str | None = None
    pdf_page: int | None = None
    note: str | None = None


class FaultFactOut(StrictModel):
    fact_id: str
    kind: Literal["fact", "clear"]
    text: str
    source_tag: SourceTag
    label: str
    source: FaultFactSource
    cause_ids: list[str]
    variant_ids: list[str]
    conflict: str | None = None


class FaultFactsResponse(StrictModel):
    """Every fact about a code, grouped by source tag, plus what the manual leaves unspecified."""

    code: str
    title: str
    manual: list[FaultFactOut]
    field_experience: list[FaultFactOut]
    inferred: list[FaultFactOut]
    generic: list[FaultFactOut]
    gameplay_assumption: list[FaultFactOut]
    unspecified_in_manual: list[str]
