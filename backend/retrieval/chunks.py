"""Chunk record shared by the index builder and the store (SPEC section 17)."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Literal

ChunkKind = Literal[
    "error_code",
    "cause",
    "problem",
    "switch",
    "state",
    "procedure_step",
    "sop",
    "component",
    "page_text",
    "context",
    "fault_fact",
]
SourceKind = Literal["verified_registry", "verification_log", "pdf_text", "context_snapshot", "fault_facts"]

# Pseudo-chunk that lets a statement cite the player's own game state (from the
# context snapshot). It is never stored in the index and never becomes a
# document citation. gameplay_assumption: statements about the current game
# state are not Brunswick facts, so they cite the snapshot instead.
CONTEXT_CHUNK_ID = "context:snapshot"

# doc_id of fault-fact chunks that are not a located manual page (field experience, inferred,
# generic, gameplay_assumption, manual facts whose page is TODO(UNVERIFIED), and the
# "unspecified in manual" entries). They support statements but never become document citations.
FACTS_DOC_ID = "fault_facts"

KIND_PRIORITY: dict[str, int] = {
    "error_code": 0,
    "cause": 1,
    "procedure_step": 2,
    "switch": 3,
    "state": 4,
    "sop": 5,
    "component": 6,
    "problem": 7,
    "page_text": 8,
    "context": 9,
    "fault_fact": 10,
}


@dataclass(frozen=True)
class Chunk:
    chunk_id: str
    doc_id: str
    title: str
    version: str
    page: str
    pdf_page: int | None
    section: str
    machine_model: str
    codes: tuple[str, ...]
    component_ids: tuple[str, ...]
    kind: ChunkKind
    source_kind: SourceKind
    text: str
    # Free-form keys used to scope retrieval (e.g. "cause:J1:foreign_object",
    # "procedure:j1_foreign_object"). Stored in the index, not shown to providers.
    tags: tuple[str, ...] = field(default=())
    # fault_fact chunks only: manual, field_experience, inferred, generic, gameplay_assumption or
    # unspecified (data/documentation/fault_facts.json).
    source_tag: str = ""

    @property
    def is_document_chunk(self) -> bool:
        """The chunk is a citable document page (it may become a response citation)."""
        if self.kind == "context":
            return False
        if self.kind == "fault_fact":
            return self.doc_id != FACTS_DOC_ID
        return True

    @property
    def supports_statements(self) -> bool:
        """The chunk can support a model statement on its own (everything but the snapshot)."""
        return self.kind != "context"

    def citation(self) -> dict[str, str | int]:
        out: dict[str, str | int] = {"doc_id": self.doc_id, "page": self.page, "section": self.section}
        if self.pdf_page is not None:
            out["pdf_page"] = self.pdf_page
        return out


@dataclass(frozen=True)
class RetrievedChunk:
    chunk: Chunk
    score: float
