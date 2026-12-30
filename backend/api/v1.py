"""/api/v1: lanes, telemetry, documents and the assistant's conversations.

The live state of the machines comes from memory, so /lanes and /lanes/{id}/status work without
PostgreSQL. Anything about the past needs it and answers 503 while it is away. Routes that touch the
database are plain functions: FastAPI runs those in worker threads.
"""

from __future__ import annotations

import logging
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Path, Query
from pydantic import BaseModel, Field

from backend.api.chat import make_chat_router
from backend.api.guard import Gate
from backend.api.library import make_library_router
from backend.api.runtime import Runtime
from backend.db.database import DatabaseUnavailable
from backend.db.migrate import LANES, MACHINE, sensor_rows
from backend.intelligence.queries import BadParameters, Result
from backend.schemas.models import COMPONENT_ID_PATTERN, ERROR_CODE_PATTERN
from backend.telemetry.catalog import Rejected
from backend.telemetry.models import Event, LaneLive, TelemetryBatch, TelemetryReceipt
from backend.telemetry.store import SessionMark

logger = logging.getLogger("bowlingsim.backend.api.v1")

LaneNumber = Annotated[int, Path(ge=1, le=LANES, description="Lane 1 to 4")]
SessionId = Annotated[UUID | None, Query(description="Only this simulation session")]
Limit = Annotated[int, Query(ge=1, le=200)]


class Freshness(BaseModel):
    """Where the present state comes from and how old it is."""

    source: Literal["live", "history", "none"]
    as_of: datetime | None = None
    age_s: float | None = None
    stale: bool = True
    session_id: UUID | None = None
    sim_ms: int | None = None
    paused: bool | None = None
    rate: float | None = None


class LaneOut(BaseModel):
    lane_id: int
    name: str
    pair: int = Field(description="Lanes of a pair share one ball accelerator")
    manufacturer: str
    model: str
    controller: str
    now: LaneLive | None = Field(default=None, description="What the machine shows, from live telemetry")
    last_state: str | None = Field(default=None, description="The last recorded state when nothing live is known")


class LanesOut(BaseModel):
    freshness: Freshness
    lanes: list[LaneOut]


class LaneStatusOut(BaseModel):
    freshness: Freshness
    lane: LaneOut


class SensorOut(BaseModel):
    sensor_id: str
    short_name: str
    display_name: str
    detects: str
    document_id: str | None
    page: str | None
    closed: bool | None = Field(description="Null when no reading is known")
    changes: int | None = None
    changed_at: datetime | None = None


class SensorsOut(BaseModel):
    freshness: Freshness
    lane_id: int
    sensors: list[SensorOut]


class FaultOut(BaseModel):
    session_id: UUID
    lane_id: int
    code: str
    title: str
    sim_ms: int
    recorded_at: datetime
    resolved_at: datetime | None
    resolved_sim_ms: int | None
    document_id: str
    page: str
    section: str
    pdf_page: int | None


class FaultsOut(BaseModel):
    lane_id: int
    faults: list[FaultOut]
    more: bool


class MaintenanceOut(BaseModel):
    session_id: UUID
    lane_id: int
    kind: str
    code: str | None
    procedure_id: str | None
    step_id: str | None
    component_id: str | None
    display_name: str | None
    result: str
    sim_ms: int
    recorded_at: datetime


class MaintenanceListOut(BaseModel):
    lane_id: int
    records: list[MaintenanceOut]
    more: bool


def lane_facts(lane_id: int) -> dict[str, Any]:
    manufacturer, model, controller, _ = MACHINE
    return {"lane_id": lane_id, "name": f"Lane {lane_id:02d}", "pair": (lane_id + 1) // 2, "manufacturer": manufacturer, "model": model, "controller": controller}


def make_router(runtime: Runtime, gate: Gate) -> APIRouter:
    router = APIRouter(prefix="/api/v1")

    @contextmanager
    def answering(what: str) -> Iterator[None]:
        """Turns the failures of the database into honest answers."""
        try:
            yield
        except DatabaseUnavailable as error:
            raise HTTPException(503, f"{what} is unavailable: {error}", headers={"Retry-After": "5"}) from error
        except psycopg.errors.QueryCanceled as error:
            raise HTTPException(504, f"{what} took too long to answer") from error

    def ask(tool: str, **params: Any) -> Result:
        try:
            with answering("The history"):
                return runtime.intelligence.run(tool, **{k: v for k, v in params.items() if v is not None})
        except BadParameters as error:
            raise HTTPException(422, str(error)) from error

    def present() -> tuple[Freshness, dict[int, LaneOut]]:
        lanes = {n: LaneOut(**lane_facts(n)) for n in range(1, LANES + 1)}
        moment = runtime.live.now()
        if moment.known:
            assert moment.session is not None and moment.age_s is not None
            for number, live in moment.lanes.items():
                if number in lanes:
                    lanes[number].now = live
            return Freshness(source="live", as_of=datetime.now(UTC) - timedelta(seconds=moment.age_s), age_s=round(moment.age_s, 1), stale=moment.stale,
                             session_id=moment.session.id, sim_ms=moment.sim_ms, paused=moment.paused, rate=moment.rate), lanes
        try:
            rows = runtime.intelligence.run("last_known_state").rows
        except (DatabaseUnavailable, psycopg.Error):
            return Freshness(source="none"), lanes
        for row in rows:
            if row["lane_id"] in lanes:
                lanes[row["lane_id"]].last_state = row["state"]
        if not rows:
            return Freshness(source="none"), lanes
        newest = max(rows, key=lambda row: row["recorded_at"])
        return Freshness(source="history", as_of=newest["recorded_at"], age_s=round((datetime.now(UTC) - newest["recorded_at"]).total_seconds(), 1),
                         session_id=newest["session_id"], sim_ms=newest["sim_ms"]), lanes

    @router.get("/lanes", response_model=LanesOut, tags=["lanes"], summary="Every lane and what its machine shows")
    def lanes() -> LanesOut:
        freshness, found = present()
        return LanesOut(freshness=freshness, lanes=list(found.values()))

    @router.get("/lanes/{lane_id}/status", response_model=LaneStatusOut, tags=["lanes"], summary="One lane's present state")
    def lane_status(lane_id: LaneNumber) -> LaneStatusOut:
        freshness, found = present()
        return LaneStatusOut(freshness=freshness, lane=found[lane_id])

    @router.get("/lanes/{lane_id}/sensors", response_model=SensorsOut, tags=["lanes"], summary="Every contact of one lane")
    def lane_sensors(lane_id: LaneNumber, session_id: SessionId = None) -> SensorsOut:
        freshness, found = present()
        now = found[lane_id].now
        history: dict[str, dict[str, Any]] = {}
        try:
            history = {row["sensor_id"]: row for row in ask("contact_activity", lane_id=lane_id, session_id=session_id).rows}
        except HTTPException as error:
            # Live readings are still worth showing. Without those there is nothing to answer with.
            if now is None or session_id is not None:
                raise error
        sensors: list[SensorOut] = []
        for sensor_id, short, detects, document_id, page in sensor_rows(runtime.registry):
            past = history.get(sensor_id)
            reading = now.contacts.get(sensor_id) if now is not None and session_id is None else None
            sensors.append(SensorOut(
                sensor_id=sensor_id, short_name=short, display_name=runtime.registry.display_name(sensor_id), detects=detects, document_id=document_id, page=page,
                closed=reading if reading is not None else (past["closed"] if past else None),
                changes=past["changes"] if past else None, changed_at=past["changed_at"] if past else None))
        return SensorsOut(freshness=freshness, lane_id=lane_id, sensors=sensors)

    @router.get("/lanes/{lane_id}/faults", response_model=FaultsOut, tags=["lanes"], summary="Stops with an error code, newest first")
    def lane_faults(
        lane_id: LaneNumber, limit: Limit = 20, open_only: bool = False, session_id: SessionId = None,
        code: Annotated[str | None, Query(pattern=ERROR_CODE_PATTERN)] = None,
    ) -> FaultsOut:
        found = ask("faults", lane_id=lane_id, limit=limit, open_only=open_only, session_id=session_id, code=code)
        return FaultsOut(lane_id=lane_id, faults=[FaultOut(**row) for row in found.rows], more=found.truncated)

    @router.get("/lanes/{lane_id}/maintenance", response_model=MaintenanceListOut, tags=["lanes"], summary="Repair steps and restart tests, newest first")
    def lane_maintenance(
        lane_id: LaneNumber, limit: Limit = 20, session_id: SessionId = None,
        component_id: Annotated[str | None, Query(pattern=COMPONENT_ID_PATTERN)] = None,
    ) -> MaintenanceListOut:
        found = ask("maintenance", lane_id=lane_id, limit=limit, session_id=session_id, component_id=component_id)
        return MaintenanceListOut(lane_id=lane_id, records=[MaintenanceOut(**row) for row in found.rows], more=found.truncated)

    @router.post("/telemetry", response_model=TelemetryReceipt, tags=["telemetry"], summary="A batch of recorded entries from the game")
    def telemetry(batch: TelemetryBatch) -> TelemetryReceipt:
        events: list[Event] = []
        rows = []
        reasons: list[str] = []
        rejected = 0
        for raw in batch.events:
            try:
                event = runtime.catalog.read(raw)
                if event.session_id != batch.session.id:
                    raise Rejected("an entry of another session")
                rows.extend(runtime.catalog.rows(event))
                events.append(event)
            except Rejected as error:
                rejected += 1
                if len(reasons) < 5:
                    reasons.append(str(error))
        if rejected:
            logger.warning("%d telemetry entries refused: %s", rejected, "; ".join(reasons))
        runtime.live.take(batch, events)
        queued = runtime.telemetry.offer(SessionMark(batch.session, batch.sent_at, batch.sim_ms, batch.dropped), rows)
        return TelemetryReceipt(accepted=len(events), rejected=rejected, storage="queued" if queued else "memory", reasons=reasons)

    router.include_router(make_library_router(runtime, answering))
    router.include_router(make_chat_router(runtime, answering, gate.question))
    return router
