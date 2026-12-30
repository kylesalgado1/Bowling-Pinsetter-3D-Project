"""Lazily created, thread-safe application state. Building it does no I/O."""

from __future__ import annotations

import logging
import threading

from backend.assistant.service import AssistantService
from backend.config import Settings
from backend.db.database import Database
from backend.diagnostics.registry import DataRegistry
from backend.documents.ingest import Ingest, Librarian, make_embedder
from backend.documents.search import Search
from backend.intelligence.queries import Intelligence
from backend.orchestrator.memory import Memory
from backend.orchestrator.service import Assistant
from backend.providers.base import Provider
from backend.providers.chat import ChatModel, make_chat_model
from backend.providers.factory import make_provider
from backend.retrieval.build_index import IndexBuildError, ensure_index
from backend.retrieval.store import ChunkStore
from backend.telemetry.catalog import Catalog
from backend.telemetry.live import LiveState
from backend.telemetry.store import TelemetryStore

logger = logging.getLogger("bowlingsim.backend.api")


class Runtime:
    def __init__(self, settings: Settings | None, provider: Provider | None, store: ChunkStore | None, chat_model: ChatModel | None = None) -> None:
        self._settings = settings
        self._provider = provider
        self._store = store
        self._registry: DataRegistry | None = None
        self._service: AssistantService | None = None
        self._index_error: str | None = None
        self._database: Database | None = None
        self._catalog: Catalog | None = None
        self._telemetry: TelemetryStore | None = None
        self._intelligence: Intelligence | None = None
        self._search: Search | None = None
        self._memory: Memory | None = None
        self._assistant: Assistant | None = None
        self._chat_model = chat_model
        self.librarian = Librarian(lambda: Ingest(self.settings, self.database, self.registry, make_embedder(self.settings)))
        self.live = LiveState()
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

    # ------------------------------------------------------------------ PostgreSQL and telemetry

    @property
    def database(self) -> Database:
        with self._lock:
            if self._database is None:
                self._database = Database(self.settings)
                logger.info("PostgreSQL: %s", self._database.target)
            return self._database

    @property
    def catalog(self) -> Catalog:
        with self._lock:
            if self._catalog is None:
                self._catalog = Catalog(self.registry)
            return self._catalog

    @property
    def telemetry(self) -> TelemetryStore:
        """The writer. Its thread starts with the first use, not with the import."""
        with self._lock:
            if self._telemetry is None:
                self._telemetry = TelemetryStore(self.database, self.settings.retention_days)
                self._telemetry.start()
            return self._telemetry

    @property
    def intelligence(self) -> Intelligence:
        with self._lock:
            if self._intelligence is None:
                self._intelligence = Intelligence(self.database)
            return self._intelligence

    @property
    def search(self) -> Search:
        with self._lock:
            if self._search is None:
                self._search = Search(self.database, self.registry, embedder=make_embedder(self.settings))
            return self._search

    # ------------------------------------------------------------------ the conversation

    @property
    def memory(self) -> Memory:
        with self._lock:
            if self._memory is None:
                self._memory = Memory(self.database)
            return self._memory

    @property
    def assistant(self) -> Assistant:
        with self._lock:
            if self._assistant is None:
                model = self._chat_model or make_chat_model(self.settings)
                logger.info("Chat: %s", f"{model.name} ({model.model})" if model is not None else "no language model, records are shown as they are")
                self._assistant = Assistant(self.registry, self.live, self.intelligence, self.search, self.memory, model)
            return self._assistant

    def close(self) -> None:
        """Writes the telemetry and the messages that are waiting and lets the connections go."""
        with self._lock:
            telemetry, memory, database = self._telemetry, self._memory, self._database
            self._telemetry = self._database = self._intelligence = self._search = self._memory = self._assistant = None
        if memory is not None:
            memory.close()
        if telemetry is not None:
            telemetry.stop()
        if database is not None:
            database.close()
