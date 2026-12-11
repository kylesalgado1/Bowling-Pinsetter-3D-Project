"""Read-only access to the SQLite chunk index.

Every call opens its own read-only connection, so the store is safe to share
between FastAPI's worker threads and the provider timeout thread.
"""

from __future__ import annotations

import json
import logging
import re
import sqlite3
from collections.abc import Iterable, Iterator, Sequence
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any, cast

from backend.retrieval.chunks import KIND_PRIORITY, Chunk, ChunkKind, RetrievedChunk, SourceKind

logger = logging.getLogger("bowlingsim.backend.retrieval.store")

# Score weights (gameplay_assumption: ranking heuristics, not documentation).
CODE_MATCH_SCORE = 10.0
CODE_CHUNK_BONUS = 3.0
COMPONENT_MATCH_SCORE = 4.0
COMPONENT_MATCH_CAP = 3
FTS_TOP_SCORE = 3.0
MAX_FTS_TERMS = 16
# Short component chunks match many words of a part name; they are mainly for exact
# component lookups, so their full-text weight is lower.
FTS_KIND_WEIGHT: dict[str, float] = {"component": 0.4}

STOPWORDS: frozenset[str] = frozenset(
    """a an and are as at be but by can could did do does for from had has have how i if in into is it its
    me my no not of on or our should so than that the their them then there these this those to too
    was we were what when where which while who why will with would you your next now still show tell
    please about""".split()
)

_COLUMNS = (
    "chunk_id, doc_id, title, version, page, pdf_page, section, machine_model, "
    "codes, component_ids, kind, source_kind, text, tags"
)


def sanitize_fts_query(text: str) -> str:
    """Turn free text into a safe FTS5 query: quoted alphanumeric terms joined by OR.

    FTS5 syntax characters (quotes, parentheses, ``*``, ``:``, ``-``, ``^``,
    ``NEAR``/``AND``/``OR``/``NOT`` operators) never reach the query engine.
    """
    terms: list[str] = []
    for token in re.findall(r"[A-Za-z0-9]+", text):
        lowered = token.lower()
        if lowered in STOPWORDS or (len(lowered) < 2 and not lowered.isdigit()):
            continue
        if lowered not in terms:
            terms.append(lowered)
        if len(terms) >= MAX_FTS_TERMS:
            break
    return " OR ".join(f'"{term}"' for term in terms)


@dataclass(frozen=True)
class StoreStats:
    chunks: int
    by_kind: dict[str, int]
    pdf_text_pages: list[str]
    skipped_pages: list[str]
    documents: list[str]


class ChunkStore:
    """Search over the chunk index built by :mod:`backend.retrieval.build_index`."""

    def __init__(self, path: Path) -> None:
        if not path.is_file():
            raise FileNotFoundError(f"Chunk index not found: {path}")
        self.path: Path = path

    @contextmanager
    def _connect(self) -> Iterator[sqlite3.Connection]:
        conn = sqlite3.connect(f"file:{self.path}?mode=ro", uri=True)
        try:
            yield conn
        finally:
            conn.close()

    @staticmethod
    def _row_to_chunk(row: Sequence[Any]) -> Chunk:
        return Chunk(
            chunk_id=str(row[0]),
            doc_id=str(row[1]),
            title=str(row[2]),
            version=str(row[3]),
            page=str(row[4]),
            pdf_page=int(row[5]) if row[5] is not None else None,
            section=str(row[6]),
            machine_model=str(row[7]),
            codes=tuple(json.loads(row[8])),
            component_ids=tuple(json.loads(row[9])),
            kind=cast(ChunkKind, str(row[10])),
            source_kind=cast(SourceKind, str(row[11])),
            text=str(row[12]),
            tags=tuple(json.loads(row[13])),
        )

    def get(self, chunk_id: str) -> Chunk | None:
        with self._connect() as conn:
            row = conn.execute(f"SELECT {_COLUMNS} FROM chunks WHERE chunk_id = ?", (chunk_id,)).fetchone()
        return self._row_to_chunk(row) if row else None

    def get_many(self, chunk_ids: Iterable[str]) -> list[Chunk]:
        ids = list(dict.fromkeys(chunk_ids))
        if not ids:
            return []
        placeholders = ",".join("?" for _ in ids)
        with self._connect() as conn:
            rows = conn.execute(f"SELECT {_COLUMNS} FROM chunks WHERE chunk_id IN ({placeholders})", ids).fetchall()
        by_id = {c.chunk_id: c for c in (self._row_to_chunk(r) for r in rows)}
        return [by_id[i] for i in ids if i in by_id]

    def by_tag(self, tags: Iterable[str]) -> list[Chunk]:
        tag_list = list(dict.fromkeys(tags))
        if not tag_list:
            return []
        placeholders = ",".join("?" for _ in tag_list)
        with self._connect() as conn:
            rows = conn.execute(
                f"SELECT {_COLUMNS} FROM chunks WHERE chunk_id IN "
                f"(SELECT chunk_id FROM chunk_tags WHERE tag IN ({placeholders})) ORDER BY chunk_id",
                tag_list,
            ).fetchall()
        return [self._row_to_chunk(r) for r in rows]

    def by_kind(self, kind: str) -> list[Chunk]:
        with self._connect() as conn:
            rows = conn.execute(f"SELECT {_COLUMNS} FROM chunks WHERE kind = ? ORDER BY chunk_id", (kind,)).fetchall()
        return [self._row_to_chunk(r) for r in rows]

    def search(
        self,
        question: str,
        codes: Sequence[str] = (),
        component_ids: Sequence[str] = (),
        limit: int = 12,
    ) -> list[RetrievedChunk]:
        """Rank chunks by exact code match, exact component match and FTS relevance."""
        scores: dict[str, float] = {}
        code_list = list(dict.fromkeys(c for c in codes if c))
        component_list = list(dict.fromkeys(c for c in component_ids if c))
        with self._connect() as conn:
            if code_list:
                placeholders = ",".join("?" for _ in code_list)
                for chunk_id, kind in conn.execute(
                    f"SELECT DISTINCT cc.chunk_id, c.kind FROM chunk_codes cc JOIN chunks c USING (chunk_id) "
                    f"WHERE cc.code IN ({placeholders})",
                    code_list,
                ):
                    bonus = CODE_CHUNK_BONUS if kind == "error_code" else 0.0
                    scores[chunk_id] = scores.get(chunk_id, 0.0) + CODE_MATCH_SCORE + bonus
            if component_list:
                placeholders = ",".join("?" for _ in component_list)
                for chunk_id, matches in conn.execute(
                    f"SELECT chunk_id, COUNT(*) FROM chunk_components WHERE component_id IN ({placeholders}) "
                    f"GROUP BY chunk_id",
                    component_list,
                ):
                    scores[chunk_id] = scores.get(chunk_id, 0.0) + COMPONENT_MATCH_SCORE * min(
                        int(matches), COMPONENT_MATCH_CAP
                    )
            fts_query = sanitize_fts_query(question)
            if fts_query:
                try:
                    rows = conn.execute(
                        "SELECT f.chunk_id, c.kind, bm25(chunks_fts) FROM chunks_fts f "
                        "JOIN chunks c ON c.chunk_id = f.chunk_id "
                        "WHERE chunks_fts MATCH ? ORDER BY bm25(chunks_fts) LIMIT ?",
                        (fts_query, max(limit * 5, 60)),
                    ).fetchall()
                except sqlite3.OperationalError as exc:
                    logger.warning("FTS query failed (%s); continuing with exact matches", exc)
                    rows = []
                # bm25() is negative, lower is better; scale relative to the best match.
                best = min((float(r[2]) for r in rows), default=0.0)
                for chunk_id, kind, rank in rows:
                    relevance = float(rank) / best if best < 0 else 0.0
                    weight = FTS_KIND_WEIGHT.get(str(kind), 1.0)
                    scores[str(chunk_id)] = scores.get(str(chunk_id), 0.0) + weight * FTS_TOP_SCORE * relevance
        if not scores:
            return []
        chunks = {c.chunk_id: c for c in self.get_many(scores)}
        ranked = sorted(
            (RetrievedChunk(chunk=chunks[cid], score=score) for cid, score in scores.items() if cid in chunks),
            key=lambda r: (-r.score, KIND_PRIORITY.get(r.chunk.kind, 99), r.chunk.chunk_id),
        )
        return ranked[: max(limit, 0)]

    def metadata(self) -> dict[str, Any]:
        with self._connect() as conn:
            rows = conn.execute("SELECT key, value FROM metadata").fetchall()
        return {str(k): json.loads(v) for k, v in rows}

    def stats(self) -> StoreStats:
        with self._connect() as conn:
            total = int(conn.execute("SELECT COUNT(*) FROM chunks").fetchone()[0])
            by_kind = {str(k): int(n) for k, n in conn.execute("SELECT kind, COUNT(*) FROM chunks GROUP BY kind")}
        meta = self.metadata()
        skipped_raw = meta.get("skipped_pages", [])
        skipped = [str(item["page"]) for item in skipped_raw if isinstance(item, dict) and "page" in item]
        return StoreStats(
            chunks=total,
            by_kind=by_kind,
            pdf_text_pages=[str(p) for p in meta.get("pdf_text_pages", [])],
            skipped_pages=skipped,
            documents=[str(d) for d in meta.get("documents", [])],
        )
