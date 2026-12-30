"""/api/v1/chat: questions about the machines and the manuals.

``/chat/stream`` sends server-sent events while the answer grows, ``/chat`` the same answer in one
piece. backend/orchestrator/service.py lists the events. Every statement carries the evidence it
rests on, and nothing here can change a machine.
"""

from __future__ import annotations

import itertools
import json
import logging
import threading
from collections.abc import Callable, Iterator
from contextlib import AbstractContextManager
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, ConfigDict, Field, StringConstraints

from backend.api.runtime import Runtime
from backend.orchestrator.service import Event
from backend.schemas.models import AssistantContext

logger = logging.getLogger("bowlingsim.backend.api.chat")

# Answers that may be written at the same time, each on its own thread.
AT_ONCE = 4
# One piece has to be complete before the deadline of an ordinary request.
IN_ONE_PIECE_S = 20.0
_LISTS = {"statement": "statements", "action": "actions", "notice": "notices"}


class ChatRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    question: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=2000)]
    chat_id: UUID | None = Field(default=None, description="The conversation to go on with. Leave it out to begin one.")
    context: AssistantContext | None = Field(default=None, description="The game's snapshot of the machine the player is at, filtered for the assistance level")
    session_id: UUID | None = Field(default=None, description="The session the game sends its telemetry under. Only its readings are the present then. Left out, it is the session that began last.")


class CitationOut(BaseModel):
    document_id: str
    title: str
    page: str
    pdf_page: int | None
    section: str


class EvidenceOut(BaseModel):
    id: str
    source: Literal["document", "history", "live", "context", "simulator", "limits"]
    title: str
    place: CitationOut | None = None
    tool: str | None = Field(default=None, description="The database query behind a piece of history")
    tag: str | None = Field(default=None, description="How a note of the simulator is founded: manual, field_experience, inferred, generic or gameplay_assumption")


class StatementOut(BaseModel):
    n: int
    kind: Literal["documented", "simulated", "inferred", "unavailable", "question"]
    text: str
    evidence: list[str]
    citations: list[CitationOut]


class ActionOut(BaseModel):
    name: str
    arguments: dict[str, Any]
    label: str
    asked: bool = Field(description="The question itself asked for it")


class NoticeOut(BaseModel):
    code: str
    text: str


class ChatAnswer(BaseModel):
    chat_id: UUID
    kind: str = Field(description="How the question was read")
    sources: list[str]
    lanes: list[int]
    codes: list[str]
    parts: list[str]
    statements: list[StatementOut]
    evidence: list[EvidenceOut]
    actions: list[ActionOut]
    follow_ups: list[str]
    notices: list[NoticeOut]
    provider: str
    model: str | None
    ms: float
    first_token_ms: float | None = Field(description="Until the first word of the model")
    first_ms: float | None = Field(description="Until the first statement that passed the checks")
    refused: int = Field(description="Statements of the model that did not pass the checks")


class MessageOut(BaseModel):
    role: Literal["user", "assistant"]
    body: str
    citations: list[dict[str, Any]]
    actions: list[dict[str, Any]]
    evidence: list[dict[str, Any]]
    provider: str | None
    latency_ms: int | None
    created_at: datetime


class ChatOut(BaseModel):
    chat_id: UUID
    messages: list[MessageOut]


def make_chat_router(runtime: Runtime, answering: Callable[[str], AbstractContextManager[None]], pace: Callable[[Request], None]) -> APIRouter:
    router = APIRouter(prefix="/chat", tags=["assistant"])
    places = threading.BoundedSemaphore(AT_ONCE)

    def events(asked: ChatRequest, within_s: float | None = None) -> Iterator[Event]:
        """The answer, on one of the few places. The place is taken before the first event, so a full house is told at once."""
        if not places.acquire(blocking=False):
            raise HTTPException(503, "Too many questions are being answered at the moment", headers={"Retry-After": "2"})
        steps = _on_place(asked, within_s)
        # Begun here, so that the place is given back even when nobody reads on.
        return itertools.chain([next(steps)], steps)

    def _on_place(asked: ChatRequest, within_s: float | None) -> Iterator[Event]:
        try:
            yield from runtime.assistant.answer(asked.question, asked.chat_id, asked.context, within_s, asked.session_id)
        finally:
            places.release()

    @router.post("/stream", summary="Ask, and read the answer while it is written", response_class=StreamingResponse,
                 responses={200: {"content": {"text/event-stream": {}}, "description": "Events: plan, notice, evidence, statement, action, follow_up, done, error"}})
    def stream(asked: ChatRequest, request: Request) -> StreamingResponse:
        pace(request)
        return StreamingResponse(_lines(events(asked)), media_type="text/event-stream", headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"})

    @router.post("", response_model=ChatAnswer, summary="Ask, and get the whole answer at once")
    def chat(asked: ChatRequest, request: Request) -> ChatAnswer:
        pace(request)
        answer: dict[str, Any] = {name: [] for name in (*_LISTS.values(), "evidence", "follow_ups")}
        for event in events(asked, IN_ONE_PIECE_S):
            if event.name in ("plan", "done"):
                answer |= {key: value for key, value in event.data.items() if key != "statements"}
            elif event.name == "evidence":
                answer["evidence"] += event.data["items"]
            elif event.name == "follow_up":
                answer["follow_ups"].append(event.data["text"])
            elif event.name == "statement":
                answer["statements"].insert(event.data["n"] - 1, event.data)
            else:
                answer[_LISTS[event.name]].append(event.data)
        for n, statement in enumerate(answer["statements"], 1):
            statement["n"] = n
        return ChatAnswer.model_validate(answer)

    @router.get("/{chat_id}", response_model=ChatOut, summary="A stored conversation, oldest message first")
    def stored(chat_id: UUID) -> ChatOut:
        with answering("The conversation"):
            messages = runtime.memory.messages(chat_id)
        if not messages:
            raise HTTPException(404, "There is no such conversation")
        return ChatOut(chat_id=chat_id, messages=[MessageOut.model_validate(message) for message in messages])

    @router.delete("/{chat_id}", status_code=204, summary="Forget a conversation")
    def forget(chat_id: UUID) -> None:
        with answering("The conversation"):
            runtime.memory.forget(chat_id)

    return router


def _lines(events: Iterator[Event]) -> Iterator[str]:
    """Server-sent events. The status line is long gone when something breaks, so an error is an event too."""
    try:
        for event in events:
            yield f"event: {event.name}\ndata: {json.dumps(event.data, ensure_ascii=False)}\n\n"
    except Exception:
        logger.exception("An answer broke off")
        yield f"event: error\ndata: {json.dumps({'text': 'The assistant ran into an error. The simulation is not affected.'})}\n\n"
