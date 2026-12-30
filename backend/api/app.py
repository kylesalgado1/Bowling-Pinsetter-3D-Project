"""FastAPI application (SPEC section 18).

Run: .venv/bin/python -m uvicorn backend.api.app:app --port 8765

Importing this module does no I/O: settings, the data registry, the chunk
index (built on first use if missing or stale) and the provider are all
resolved lazily on the first request.
"""

from __future__ import annotations

import logging
import re
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import psycopg
from fastapi import Depends, FastAPI, HTTPException

from backend.api.guard import Gate, RequestGuard, configure_logging
from backend.api.runtime import Runtime
from backend.api.v1 import make_router
from backend.config import Settings
from backend.db.database import DatabaseUnavailable
from backend.providers.base import Provider
from backend.providers.chat import ChatModel
from backend.providers.gemini import GeminiProvider
from backend.retrieval.store import ChunkStore
from backend.schemas.models import (
    PAGE_LABEL_PATTERN,
    AssistantQuery,
    AssistantResponse,
    ChatHealth,
    DatabaseHealth,
    FaultFactOut,
    FaultFactsResponse,
    HealthResponse,
    IndexHealth,
    LibraryHealth,
    TelemetryHealth,
)

logger = logging.getLogger("bowlingsim.backend.api")

API_VERSION = "1.2.0"
TAGS = [
    {"name": "lanes", "description": "What the machines show now and what they have recorded."},
    {"name": "telemetry", "description": "How the game reports. Entries are checked one by one against the data files."},
    {"name": "documents", "description": "The official manuals: search, pages with their printed numbers, and reading them in."},
    {"name": "assistant", "description": "Questions about the manuals and the machines. It explains; it never changes a machine."},
    {"name": "service", "description": "The state of this service."},
]


def create_app(
    settings: Settings | None = None,
    provider: Provider | None = None,
    store: ChunkStore | None = None,
    chat_model: ChatModel | None = None,
) -> FastAPI:
    runtime = Runtime(settings, provider, store, chat_model)
    gate = Gate(lambda: runtime.settings)

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        configure_logging()
        yield
        runtime.close()

    app = FastAPI(
        title="BowlingSim2027 AI mechanic assistant",
        version=API_VERSION,
        description="Explains and requests visualisations. Godot stays authoritative for every decision.",
        openapi_tags=TAGS,
        lifespan=lifespan,
        dependencies=[Depends(gate.check)],
    )
    app.add_middleware(RequestGuard, deadline_s=lambda: runtime.settings.request_timeout_s)
    app.include_router(make_router(runtime, gate))

    @app.get("/health", response_model=HealthResponse, response_model_exclude_none=True, tags=["service"])
    def health() -> HealthResponse:
        provider_obj = runtime.provider
        store_obj = runtime.store()
        if store_obj is not None:
            stats = store_obj.stats()
            indexed = set(stats.pdf_text_pages)
            labels = [p for p in stats.skipped_pages if _is_page_label(p)]
            index = IndexHealth(
                chunks=stats.chunks,
                pdf_text_pages=stats.pdf_text_pages,
                # A page with only some lines dropped (6-6) is indexed, so it is reported as partial.
                partial_pages=[p for p in labels if p in indexed],
                skipped_pages=[p for p in labels if p not in indexed],
            )
        else:
            index = IndexHealth(chunks=0, pdf_text_pages=[], partial_pages=[], skipped_pages=[])
        database = None
        if runtime.database.configured:
            up = runtime.database.is_up()
            database = DatabaseHealth(up=up, problem=None if up else runtime.database.last_error)
        library = None
        if database is not None and database.up:
            try:
                manuals = [document["passages"] for document in runtime.search.documents() if document["passages"]]
                library = LibraryHealth(manuals=len(manuals), passages=sum(manuals), vector_space=runtime.search.space())
            except (DatabaseUnavailable, psycopg.Error) as error:
                logger.warning("The library cannot be read: %s", type(error).__name__)
        telemetry = None
        live = runtime.live.now()
        if live.age_s is not None:
            counts = runtime.telemetry.counts
            telemetry = TelemetryHealth(age_s=round(live.age_s, 1), stale=live.stale, queued=counts.queued, written=counts.written,
                                        dropped=counts.dropped, refused=counts.refused, last_write_ms=round(counts.last_write_ms, 1))
        writer = runtime.assistant.model
        return HealthResponse(
            status="ok" if store_obj is not None and (database is None or database.up) else "degraded",
            provider=provider_obj.name,
            model=provider_obj.model if isinstance(provider_obj, GeminiProvider) else None,
            index=index,
            documents=runtime.registry.doc_ids,
            database=database,
            library=library,
            telemetry=telemetry,
            chat=ChatHealth(provider=writer.name, model=writer.model) if writer is not None else ChatHealth(provider="records"),
        )

    @app.post("/assistant/query", response_model=AssistantResponse, response_model_exclude_none=True, tags=["assistant"],
              dependencies=[Depends(gate.question)])
    def assistant_query(query: AssistantQuery) -> AssistantResponse:
        return runtime.service.answer(query)

    @app.get("/fault_facts/{code}", response_model=FaultFactsResponse, response_model_exclude_none=True, tags=["assistant"])
    def fault_facts(code: str) -> FaultFactsResponse:
        """Source-tagged facts for an error code (general knowledge only: no game state, no hidden
        fault). 404 for a code the registry does not have; empty lists for a code with no facts."""
        registry = runtime.registry
        info = registry.error_codes.get(code)
        if info is None:
            raise HTTPException(status_code=404, detail=f"unknown error code {code!r}")
        entry = registry.fault_facts.for_code(code)
        groups: dict[str, list[FaultFactOut]] = {
            "manual": [],
            "field_experience": [],
            "inferred": [],
            "generic": [],
            "gameplay_assumption": [],
        }
        unspecified: list[str] = []
        if entry is not None:
            for fact in entry.facts:
                groups[fact.source_tag].append(FaultFactOut.model_validate(fact.as_dict()))
            unspecified = [u.text for u in entry.unspecified]
        return FaultFactsResponse(
            code=code,
            title=entry.title if entry is not None and entry.title else info.title,
            manual=groups["manual"],
            field_experience=groups["field_experience"],
            inferred=groups["inferred"],
            generic=groups["generic"],
            gameplay_assumption=groups["gameplay_assumption"],
            unspecified_in_manual=unspecified,
        )

    return app


def _is_page_label(value: str) -> bool:
    return re.match(PAGE_LABEL_PATTERN, value) is not None


app: FastAPI = create_app()
