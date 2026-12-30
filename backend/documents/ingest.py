"""Reads the registered manuals into PostgreSQL.

    python -m backend.documents.ingest                    # read what is new or changed
    python -m backend.documents.ingest --force            # read everything again
    python -m backend.documents.ingest --document <id>    # one manual

Only the manuals listed in data/error_codes/error_codes.json are read, only from data/documentation/,
and only when the file's sha256 is the registered one. So every stored passage comes from a document
whose machine and edition were checked before. A manual is replaced in one transaction: a search sees
either all of the old passages or all of the new ones.
"""

from __future__ import annotations

import argparse
import hashlib
import logging
import sys
import threading
import time
from collections.abc import Callable, Iterable, Iterator, Sequence
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import asdict, dataclass
from datetime import UTC, datetime
from multiprocessing import get_context
from pathlib import Path
from typing import Any, Literal

import psycopg

from backend.config import Settings
from backend.db.database import Database, DatabaseUnavailable
from backend.diagnostics.registry import DataRegistry, DocumentInfo
from backend.documents.embeddings import LOCAL_MODEL, Embedder, EmbeddingError, GeminiEmbedder, LocalEmbedder, Vectors, as_vector
from backend.documents.library import Record, read_document
from backend.documents.vocabulary import Vocabulary

logger = logging.getLogger("bowlingsim.backend.documents.ingest")

LOCK = 20270448
# A change in one of these can change the passages, so the manuals are then read again.
_READER = tuple(Path(__file__).with_name(f"{name}.py") for name in ("extract", "grid", "passages", "vocabulary", "library"))
State = Literal["stored", "unchanged", "missing", "refused"]
_COLUMNS = ("chunk_id", "document_id", "revision", "page", "pdf_page", "section", "heading", "machine_model", "kind", "source_kind",
            "component_ids", "error_codes", "tags", "body")
_INSERT = f"INSERT INTO document_chunks ({', '.join(_COLUMNS)}) VALUES ({', '.join('%s' for _ in _COLUMNS)})"


@dataclass(frozen=True)
class Outcome:
    document_id: str
    state: State
    passages: int
    detail: str
    seconds: float


@dataclass(frozen=True)
class Job:
    """What a process needs to read one manual."""

    document_id: str
    path: Path
    machine_model: str
    revision: str
    data_dir: Path
    log_path: Path


def _read(job: Job) -> list[Record]:
    registry = DataRegistry(job.data_dir)
    return read_document(registry.documents[job.document_id], job.path, job.machine_model, job.revision, registry, Vocabulary(registry),
                         job.log_path.read_text(encoding="utf-8"))


def _read_all(jobs: Sequence[Job]) -> Iterator[tuple[Job, list[Record]]]:
    """Reading a PDF is slow and keeps one processor busy, so each manual gets its own process. The
    service, which can start this too, goes on answering meanwhile."""
    if not jobs:
        return
    with ProcessPoolExecutor(min(len(jobs), 4), mp_context=get_context("spawn")) as pool:
        running = {pool.submit(_read, job): job for job in jobs}
        for future in as_completed(running):
            yield running[future], future.result()


def file_of(document: DocumentInfo, settings: Settings) -> Path:
    return settings.data_dir / "documentation" / document.local_filename


def make_embedder(settings: Settings) -> GeminiEmbedder | None:
    """The provider's embedding model, or None without a key. The local one is always there."""
    if settings.provider != "gemini" or not settings.gemini_api_key:
        return None
    return GeminiEmbedder(settings.gemini_api_key, settings.embedding_model, settings.provider_timeout_s, settings.gemini_base_url)


class Ingest:
    def __init__(self, settings: Settings, database: Database, registry: DataRegistry, embedder: Embedder | None = None) -> None:
        self._settings = settings
        self._database = database
        self._registry = registry
        self._embedder = embedder

    def run(self, document_ids: Iterable[str] | None = None, force: bool = False, tell: Callable[[Outcome], None] | None = None) -> list[Outcome]:
        wanted = list(document_ids) if document_ids is not None else list(self._registry.documents)
        unknown = [name for name in wanted if name not in self._registry.documents]
        if unknown:
            raise KeyError(f"not a registered manual: {', '.join(unknown)}")
        outcomes: dict[str, Outcome] = {}

        def done(outcome: Outcome) -> None:
            outcomes[outcome.document_id] = outcome
            logger.info("%s: %s, %d passages in %.1f s. %s", outcome.document_id, outcome.state, outcome.passages, outcome.seconds, outcome.detail)
            if tell is not None:
                tell(outcome)

        began = time.monotonic()
        build = self._build()
        jobs: list[Job] = []
        for name in wanted:
            job = self._look(self._registry.documents[name], build, force)
            if isinstance(job, Outcome):
                done(job)
            else:
                jobs.append(job)
        for job, rows in _read_all(jobs):
            self._store(job.document_id, rows, build)
            done(Outcome(job.document_id, "stored", len(rows), "", round(time.monotonic() - began, 1)))
        self._finish(bool(jobs))
        return [outcomes[name] for name in wanted]

    def _look(self, document: DocumentInfo, build: str, force: bool) -> Job | Outcome:
        """Whether a manual has to be read, and that it is the registered one."""
        path = file_of(document, self._settings)

        def result(state: State, passages: int, detail: str = "") -> Outcome:
            return Outcome(document.doc_id, state, passages, detail, 0.0)

        with self._database.write() as connection:
            row = connection.execute(
                "SELECT d.title, d.machine_model, d.revision, d.build, d.sha256, (SELECT count(*) FROM document_chunks c WHERE c.document_id = d.document_id) "
                "FROM documents d WHERE d.document_id = %s", (document.doc_id,)).fetchone()
        if row is None:
            raise DatabaseUnavailable("the manuals are not registered; run python -m backend.db.migrate")
        _, model, revision, build_before, digest, count = row
        if not path.is_file():
            return result("missing", count, f"{path.name} is not in data/documentation (see SOURCES.md)")
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            return result("refused", count, f"{path.name} is not the registered edition: its sha256 differs")
        if build == build_before and count and not force:
            return result("unchanged", count)
        return Job(document.doc_id, path, model, revision, self._settings.data_dir, self._settings.verification_log_path)

    def _build(self) -> str:
        """Everything the passages are made with besides the PDF: the reader itself and the data it uses."""
        data = self._settings.data_dir
        parts = hashlib.sha256()
        for path in (*_READER, data / "components" / "components.json", data / "error_codes" / "error_codes.json", self._settings.verification_log_path):
            parts.update(path.read_bytes())
        return parts.hexdigest()[:16]

    def _store(self, document_id: str, rows: Sequence[Record], build: str) -> None:
        with self._database.write() as connection:
            connection.execute("SELECT pg_advisory_xact_lock(%s)", (LOCK,))
            # Vectors that were paid for are kept for every passage whose text stays the same.
            bought = connection.execute(
                "SELECT e.model, md5(c.section || c.heading || c.body), e.embedding::text FROM embeddings e JOIN document_chunks c USING (chunk_id) "
                "WHERE c.document_id = %s AND e.model <> %s", (document_id, LOCAL_MODEL)).fetchall()
            connection.execute("DELETE FROM document_chunks WHERE document_id = %s", (document_id,))
            with connection.cursor() as cursor:
                cursor.executemany(_INSERT, [tuple(list(v) if isinstance(v := getattr(row, name), tuple) else v for name in _COLUMNS) for row in rows])
                cursor.executemany(
                    "INSERT INTO embeddings (chunk_id, model, embedding) SELECT chunk_id, %s, %s::vector FROM document_chunks "
                    "WHERE document_id = %s AND md5(section || heading || body) = %s ON CONFLICT DO NOTHING",
                    [(model, vector, document_id, text) for model, text, vector in bought])
            connection.execute("UPDATE documents SET verified = true, ingested_at = now(), build = %s WHERE document_id = %s", (build, document_id))

    def _finish(self, changed: bool) -> None:
        """Vectors and word counts cover all manuals together, so they come last."""
        with self._database.write() as connection:
            connection.execute("SELECT pg_advisory_xact_lock(%s)", (LOCK,))
            missing = connection.execute(
                "SELECT count(*) FROM document_chunks c WHERE NOT EXISTS (SELECT 1 FROM embeddings e WHERE e.chunk_id = c.chunk_id AND e.model = %s)", (LOCAL_MODEL,)).fetchone()
            if changed or (missing is not None and missing[0]):
                rows = self._texts(connection)
                if rows:
                    local = LocalEmbedder.fit([(title, body) for _, title, body in rows])
                    connection.execute("DELETE FROM embeddings WHERE model = %s", (LOCAL_MODEL,))
                    self._keep(connection, LOCAL_MODEL, [row[0] for row in rows], local.passages([(title, body) for _, title, body in rows]), local.to_bytes())
                connection.execute("REFRESH MATERIALIZED VIEW search_terms")
        if self._embedder is not None:
            self._buy(self._embedder)

    def _buy(self, embedder: Embedder) -> None:
        with self._database.read() as reader:
            del reader  # The assistant's role must work too, or the search will not.
        with self._database.write() as connection:
            rows = self._texts(connection, embedder.model)
        try:
            for start in range(0, len(rows), 100):
                part = rows[start : start + 100]
                vectors = embedder.passages([(title, body) for _, title, body in part])
                with self._database.write() as connection:
                    self._keep(connection, embedder.model, [row[0] for row in part], vectors, None)
        except EmbeddingError as error:
            logger.warning("%s has no vectors for some passages: %s", embedder.model, error)

    @staticmethod
    def _texts(connection: psycopg.Connection[Any], without: str = "") -> list[tuple[str, str, str]]:
        found = connection.execute(
            "SELECT c.chunk_id, concat_ws(' › ', nullif(c.section, ''), nullif(c.heading, '')), c.body FROM document_chunks c "
            "WHERE NOT EXISTS (SELECT 1 FROM embeddings e WHERE e.chunk_id = c.chunk_id AND e.model = %s) ORDER BY c.chunk_id", (without,)).fetchall()
        return [(row[0], row[1], row[2]) for row in found]

    @staticmethod
    def _keep(connection: psycopg.Connection[Any], model: str, ids: Sequence[str], vectors: Vectors, fitted: bytes | None) -> None:
        with connection.cursor() as cursor:
            cursor.executemany("INSERT INTO embeddings (chunk_id, model, embedding) VALUES (%s, %s, %s::vector) ON CONFLICT DO NOTHING",
                               [(chunk_id, model, as_vector(vector)) for chunk_id, vector in zip(ids, vectors, strict=True)])
        connection.execute(
            "INSERT INTO embedding_models (model, passages, fitted) VALUES (%s, (SELECT count(*) FROM embeddings WHERE model = %s), %s) "
            "ON CONFLICT (model) DO UPDATE SET passages = EXCLUDED.passages, fitted = EXCLUDED.fitted, fitted_at = now()", (model, model, fitted))


class Librarian:
    """Reads manuals in the background of the service, one request at a time."""

    def __init__(self, ingest: Callable[[], Ingest]) -> None:
        self._ingest = ingest
        self._lock = threading.Lock()
        self._thread: threading.Thread | None = None
        self._state: dict[str, Any] = {"state": "idle"}

    def start(self, document_ids: Sequence[str] | None = None, force: bool = False) -> bool:
        """False when it is reading already."""
        with self._lock:
            if self._state["state"] == "running":
                return False
            self._state = {"state": "running", "started_at": datetime.now(UTC), "outcomes": []}
            self._thread = threading.Thread(target=self._run, args=(document_ids, force), name="librarian", daemon=True)
            self._thread.start()
            return True

    def _run(self, document_ids: Sequence[str] | None, force: bool) -> None:
        changes: dict[str, Any] = {"state": "done"}
        try:
            self._ingest().run(document_ids, force, self._tell)
        except Exception as error:  # Whatever goes wrong in this thread has to reach the one who asks.
            logger.exception("The manuals could not be read")
            changes = {"state": "failed", "problem": f"{type(error).__name__}: {str(error).splitlines()[0] if str(error) else ''}"}
        with self._lock:
            self._state = {**self._state, **changes, "finished_at": datetime.now(UTC)}

    def _tell(self, outcome: Outcome) -> None:
        with self._lock:
            self._state = {**self._state, "outcomes": [*self._state["outcomes"], asdict(outcome)]}

    def state(self) -> dict[str, Any]:
        with self._lock:
            return dict(self._state)

    def wait(self, timeout_s: float) -> bool:
        """Whether it has finished within that time."""
        thread = self._thread
        if thread is not None:
            thread.join(timeout_s)
        return thread is None or not thread.is_alive()


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--document", action="append", metavar="ID")
    parser.add_argument("--force", action="store_true")
    options = parser.parse_args(argv)
    logging.basicConfig(level=logging.WARNING, format="%(message)s")
    settings = Settings.from_env()
    database = Database(settings)

    def tell(outcome: Outcome) -> None:
        print("{document_id:24s} {state:9s} {passages:5d} passages {seconds:6.1f} s  {detail}".format(**asdict(outcome)))

    try:
        outcomes = Ingest(settings, database, DataRegistry(settings.data_dir), make_embedder(settings)).run(options.document, options.force, tell)
    except (DatabaseUnavailable, psycopg.Error, KeyError) as error:
        print(f"Nothing was stored: {error}", file=sys.stderr)
        return 1
    finally:
        database.close()
    return 1 if any(outcome.state in ("missing", "refused") for outcome in outcomes) else 0


if __name__ == "__main__":
    sys.exit(main())
