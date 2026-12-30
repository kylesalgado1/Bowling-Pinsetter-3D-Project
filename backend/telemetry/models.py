"""The telemetry batch Godot posts to /api/v1/telemetry.

Everything in it can be read or watched at a machine. Hidden repair data (the actual fault, wear,
obstructions, drive conditions) has no field here, and unknown fields are refused, so it cannot
arrive by accident either.
"""

from __future__ import annotations

from datetime import UTC, datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field

MAX_EVENTS = 500
LaneNumber = Annotated[int, Field(ge=1, le=99)]
SimMs = Annotated[int, Field(ge=0, le=2**53)]
UnixTime = Annotated[float, Field(ge=946_684_800.0, le=4_102_444_800.0)]  # 2000 to 2100
Name = Annotated[str, Field(max_length=80)]


def moment(seconds: float) -> datetime:
    return datetime.fromtimestamp(seconds, UTC)


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Session(_Strict):
    id: UUID
    mode: Name
    level: Name
    seed: int
    at: UnixTime


class LaneLive(_Strict):
    """What one machine shows at the moment the batch leaves."""

    lane: LaneNumber
    state: Name
    status: Literal["operational", "warning", "maintenance", "fault", "diagnostic", "offline"]
    display: Annotated[str, Field(max_length=16)] = ""
    isolated: bool = False
    case_open: bool = False
    case_code: Annotated[str, Field(max_length=16)] = ""
    verification: Name = "none"
    contacts: Annotated[dict[Name, bool], Field(max_length=64)] = {}
    drives: Annotated[dict[Name, bool], Field(max_length=16)] = {}
    cycles: Annotated[int, Field(ge=0)] = 0
    mean_cycle_ms: Annotated[int, Field(ge=-1)] = -1
    stops: Annotated[int, Field(ge=0)] = 0
    availability: Annotated[float, Field(ge=0.0, le=1.0)] = 1.0


class Event(_Strict):
    """One entry of the game's recorder. `kind` says which of the optional fields it carries."""

    model_config = ConfigDict(extra="forbid", populate_by_name=True)

    id: Annotated[int, Field(ge=1)]
    session_id: UUID
    ms: SimMs
    at: UnixTime
    lane: Annotated[int, Field(ge=0, le=99)]
    kind: Name
    # contact, drive
    component_id: Name | None = None
    closed: bool | None = None
    drive: Name | None = None
    running: bool | None = None
    # snapshot
    contacts: Annotated[dict[Name, bool], Field(max_length=64)] | None = None
    # state
    from_state: Annotated[Name | None, Field(alias="from")] = None
    to_state: Annotated[Name | None, Field(alias="to")] = None
    # fault, step, verification
    code: Name | None = None
    procedure_id: Annotated[str | None, Field(max_length=120)] = None
    step_id: Annotated[str | None, Field(max_length=120)] = None
    status: Name | None = None
    # cycle, cycle_stopped
    cycle: Name | None = None
    duration_ms: Annotated[int | None, Field(ge=0, le=2**31 - 1)] = None
    result: Name | None = None
    # clock
    paused: bool | None = None
    rate: Annotated[float | None, Field(ge=0.0, le=1000.0)] = None
    # session
    mode: Name | None = None
    level: Name | None = None
    seed: int | None = None


class TelemetryBatch(_Strict):
    session: Session
    sent_at: UnixTime
    sim_ms: SimMs
    paused: bool = False
    rate: Annotated[float, Field(ge=0.0, le=1000.0)] = 1.0
    # Entries the game dropped since the session began because its own buffer was full.
    dropped: Annotated[int, Field(ge=0)] = 0
    lanes: Annotated[list[LaneLive], Field(max_length=8)] = []
    # Checked one by one in the service, so one bad entry does not cost the others.
    events: Annotated[list[dict[str, Any]], Field(max_length=MAX_EVENTS)] = []


class TelemetryReceipt(_Strict):
    accepted: int
    rejected: int
    # "queued" for PostgreSQL, which a background thread writes to. "memory" when none is configured.
    storage: Literal["queued", "memory"]
    reasons: list[str] = []
