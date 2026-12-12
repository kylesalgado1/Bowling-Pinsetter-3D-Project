"""FastAPI application (SPEC section 18).

Run: .venv/bin/python -m uvicorn backend.api.app:app --port 8765

Importing this module does no I/O: settings, the data registry, the chunk
index (built on first use if missing or stale) and the provider are all
resolved lazily on the first request.
"""

from __future__ import annotations

import logging
import re
import threading

from fastapi import FastAPI, HTTPException

from backend.assistant.service import AssistantService
from backend.config import Settings
from backend.diagnostics.registry import DataRegistry
from backend.providers.base import Provider
from backend.providers.factory import make_provider
from backend.providers.gemini import GeminiProvider
from backend.retrieval.build_index import IndexBuildError, ensure_index
from backend.retrieval.store import ChunkStore
from backend.schemas.models import (
    PAGE_LABEL_PATTERN,
    AssistantQuery,
    AssistantResponse,
    FaultFactOut,
    FaultFactsResponse,
    HealthResponse,
    IndexHealth,
)

logger = logging.getLogger("bowlingsim.backend.api")

API_VERSION = "1.0.0"


class _Runtime:
    """Lazily created, thread-safe application state."""

    def __init__(self, settings: Settings | None, provider: Provider | None, store: ChunkStore | None) -> None:
        self._settings = settings
        self._provider = provider
        self._store = store
        self._registry: DataRegistry | None = None
        self._service: AssistantService | None = None
        self._index_error: str | None = None
        self._lock = threading.RLock()

    @property
    def settings(self) -> Settings:
        with self._lock:
            if self._settings is None:
                self._settings = Settings.from_env()
                logger.info("Loaded %r", self._settings)
            return self._settings

    @property
    def registry(self) -> DataRegistry:
        with self._lock:
            if self._registry is None:
                self._registry = DataRegistry(self.settings.data_dir)
            return self._registry

    @property
    def provider(self) -> Provider:
        with self._lock:
            if self._provider is None:
                self._provider = make_provider(self.settings, self.registry)
                logger.info("Assistant provider: %s", self._provider.name)
            return self._provider

    def store(self) -> ChunkStore | None:
        with self._lock:
            if self._store is not None:
                return self._store
            if self._index_error is not None:
                return None
            settings = self.settings
            try:
                ensure_index(settings.index_path, self.registry, settings.verification_log_path)
                self._store = ChunkStore(settings.index_path)
            except (IndexBuildError, OSError, ValueError) as exc:
                self._index_error = str(exc)
                logger.error("Chunk index unavailable: %s", exc)
                return None
            return self._store

    @property
    def service(self) -> AssistantService:
        with self._lock:
            if self._service is None:
                self._service = AssistantService(self.registry, self.provider, self.store)
            return self._service


def create_app(
    settings: Settings | None = None,
    provider: Provider | None = None,
    store: ChunkStore | None = None,
) -> FastAPI:
    runtime = _Runtime(settings, provider, store)
    app = FastAPI(
        title="BowlingSim2027 AI mechanic assistant",
        version=API_VERSION,
        description="Explains and requests visualisations. Godot stays authoritative for every decision.",
    )

    @app.get("/health", response_model=HealthResponse, response_model_exclude_none=True)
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
        return HealthResponse(
            status="ok" if store_obj is not None else "degraded",
            provider=provider_obj.name,
            model=provider_obj.model if isinstance(provider_obj, GeminiProvider) else None,
            index=index,
            documents=runtime.registry.doc_ids,
        )

    @app.post("/assistant/query", response_model=AssistantResponse, response_model_exclude_none=True)
    def assistant_query(query: AssistantQuery) -> AssistantResponse:
        return runtime.service.answer(query)

    @app.get("/fault_facts/{code}", response_model=FaultFactsResponse, response_model_exclude_none=True)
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
