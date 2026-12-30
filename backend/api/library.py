"""/api/v1/documents: the registered manuals, their pages, and the search in them.

A search returns passages with the manual, edition and printed page they stand on, so everything that is
said from them can be looked up. Files are never uploaded here. A manual is added by registering its
sha256 in data/error_codes/error_codes.json and placing the file in data/documentation/.
"""

from __future__ import annotations

from collections.abc import Callable
from contextlib import AbstractContextManager
from datetime import datetime
from typing import Annotated, Any, Literal

from fastapi import APIRouter, HTTPException, Path, Query, Request
from pydantic import BaseModel, ConfigDict, Field

from backend.api.guard import has_token
from backend.api.runtime import Runtime
from backend.documents.ingest import file_of
from backend.documents.search import MAX_RESULTS, Found
from backend.schemas.models import COMPONENT_ID_PATTERN, ERROR_CODE_PATTERN

DOCUMENT_ID_PATTERN = r"^[A-Za-z0-9_-]{3,64}$"
Kind = Literal["text", "figure", "table", "problem", "error_code_table", "parts"]
DocumentId = Annotated[str, Path(pattern=DOCUMENT_ID_PATTERN)]


class PlaceOut(BaseModel):
    document_id: str
    page: str = Field(description="The page number as printed, such as 6-13")
    pdf_page: int | None


class PassageOut(PlaceOut):
    chunk_id: str
    title: str = Field(description="The title of the manual")
    part_number: str
    revision: str
    section: str
    heading: str
    machine_model: str = Field(description="The machines this passage is for")
    kind: Kind
    source_kind: str = Field(description="pdf_text, or checked_copy for a page that was copied by hand because its text cannot be read")
    component_ids: list[str]
    error_codes: list[str]
    body: str


class FoundOut(PassageOut):
    score: float
    found_by: dict[str, int] = Field(description="The searches that found it, and its place in each")
    also_in: list[PlaceOut] = Field(description="Where other manuals have the same text or entry")


class SearchOut(BaseModel):
    query: str = Field(description="The question as it was understood, with slips of the keyboard corrected")
    supported: bool = Field(description="False when the manuals do not seem to speak of this")
    strength: float = Field(description="The share of the question, rare words first, that the best passage contains")
    vector_space: str = Field(description="The embedding model that was used, empty when the search went by words only")
    error_codes: list[str]
    component_ids: list[str]
    passages: list[FoundOut]
    elapsed_ms: float


class DocumentOut(BaseModel):
    document_id: str
    title: str
    part_number: str
    revision: str
    machine_model: str
    applies_to: list[str]
    pages: int | None
    url: str | None
    passages: int
    read_at: datetime | None
    file_present: bool


class DocumentsOut(BaseModel):
    documents: list[DocumentOut]


class PageOut(PlaceOut):
    title: str
    revision: str
    before: str | None = Field(description="The nearest earlier page from which something is stored")
    after: str | None = Field(description="The nearest later page from which something is stored")
    passages: list[PassageOut]


class IngestIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    document_ids: list[Annotated[str, Field(pattern=DOCUMENT_ID_PATTERN)]] | None = Field(default=None, min_length=1, max_length=20, description="All registered manuals when left out")
    force: bool = Field(default=False, description="Read a manual again although nothing has changed")


class IngestOutcome(BaseModel):
    document_id: str
    state: Literal["stored", "unchanged", "missing", "refused"]
    passages: int
    detail: str
    seconds: float


class IngestOut(BaseModel):
    state: Literal["idle", "running", "done", "failed"]
    started_at: datetime | None = None
    finished_at: datetime | None = None
    outcomes: list[IngestOutcome] = []
    problem: str | None = None


def passage(found: Found) -> dict[str, Any]:
    return {
        "chunk_id": found.chunk_id, "document_id": found.document_id, "title": found.document_title, "part_number": found.part_number, "revision": found.revision,
        "page": found.page, "pdf_page": found.pdf_page, "section": found.section, "heading": found.heading, "machine_model": found.machine_model,
        "kind": found.kind, "source_kind": found.source_kind, "component_ids": list(found.component_ids), "error_codes": list(found.error_codes), "body": found.body,
    }


def make_library_router(runtime: Runtime, answering: Callable[[str], AbstractContextManager[None]]) -> APIRouter:
    """``answering(what)`` is a context that turns the failures of the database into 503 and 504."""
    router = APIRouter(prefix="/documents", tags=["documents"])

    @router.get("", response_model=DocumentsOut, summary="The registered manuals")
    def documents() -> DocumentsOut:
        with answering("The library"):
            rows = runtime.search.documents()
        known = runtime.registry.documents
        return DocumentsOut(documents=[
            DocumentOut(**row, file_present=row["document_id"] in known and file_of(known[row["document_id"]], runtime.settings).is_file()) for row in rows])

    @router.get("/search", response_model=SearchOut, summary="Passages of the manuals that answer a question, best first")
    def search(
        q: Annotated[str, Query(min_length=1, max_length=1000, description="A question, a part, an error code or a part number")],
        limit: Annotated[int, Query(ge=1, le=MAX_RESULTS)] = 5,
        machine: Annotated[Literal["GS-X", "all"], Query(description="Only passages for this machine")] = "GS-X",
        document_id: Annotated[list[str] | None, Query(max_length=8)] = None,
        component_id: Annotated[str | None, Query(pattern=COMPONENT_ID_PATTERN, description="The part that is meant")] = None,
        code: Annotated[str | None, Query(pattern=ERROR_CODE_PATTERN)] = None,
        kind: Annotated[list[Kind] | None, Query()] = None,
    ) -> SearchOut:
        if component_id is not None and component_id not in runtime.registry.components:
            raise HTTPException(422, f"unknown component {component_id!r}")
        with answering("The library"):
            request = runtime.search.understand(
                q, codes=[code] if code else [], parts=[component_id] if component_id else [], limit=limit, document_ids=tuple(document_id or ()),
                kinds=tuple(kind or ()), **({"machine_model": None} if machine == "all" else {}))
            answer = runtime.search.search(request)
        return SearchOut(
            query=answer.request.text, supported=answer.supported, strength=round(answer.strength, 3), vector_space=answer.space,
            error_codes=list(answer.request.codes), component_ids=list(answer.request.parts), elapsed_ms=round(answer.elapsed_ms, 1),
            passages=[FoundOut(**passage(found), score=found.score, found_by=dict(found.ranks),
                               also_in=[PlaceOut(document_id=p.document_id, page=p.page, pdf_page=p.pdf_page) for p in found.also_in]) for found in answer.passages])

    @router.get("/ingest", response_model=IngestOut, summary="How the reading of the manuals is going")
    def ingest_state() -> IngestOut:
        return IngestOut.model_validate(runtime.librarian.state())

    @router.post("/ingest", response_model=IngestOut, status_code=202, summary="Reads registered manuals from data/documentation into the library")
    def ingest(body: IngestIn, request: Request) -> IngestOut:
        token = runtime.settings.api_token
        if token is not None and not has_token(request, token):
            raise HTTPException(401, "Adding documents needs the API token", headers={"WWW-Authenticate": "Bearer"})
        unknown = [name for name in body.document_ids or [] if name not in runtime.registry.documents]
        if unknown:
            raise HTTPException(422, f"not a registered manual: {', '.join(unknown)}")
        with answering("The library"):
            runtime.database.check()
        if not runtime.librarian.start(body.document_ids, body.force):
            raise HTTPException(409, "The manuals are being read already", headers={"Retry-After": "10"})
        return IngestOut.model_validate(runtime.librarian.state())

    @router.get("/{document_id}/pages/{page}", response_model=PageOut, summary="Everything that is stored from one printed page")
    def page(document_id: DocumentId, page: Annotated[str, Path(pattern=r"^[0-9A-Za-z-]{1,12}$")]) -> PageOut:
        with answering("The library"):
            found = runtime.search.page(document_id, page)
            before, after = runtime.search.beside(document_id, found[0].pdf_page) if found else (None, None)
            loaded = bool(found) or any(row["document_id"] == document_id and row["passages"] for row in runtime.search.documents())
        if not loaded:
            raise HTTPException(404, f"{document_id} is not loaded", headers={"X-Missing": "manual"})
        if not found:
            raise HTTPException(404, f"nothing is stored from page {page} of {document_id}")
        first = found[0]
        return PageOut(document_id=document_id, page=page, pdf_page=first.pdf_page, title=first.document_title, revision=first.revision, before=before, after=after,
                       passages=[PassageOut(**passage(f)) for f in found])

    return router
