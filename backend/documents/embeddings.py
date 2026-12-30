"""Turns passages and questions into vectors whose nearness means "about the same thing".

Two ways, stored side by side under their own model names, so that vectors of different spaces are
never compared:

* ``GeminiEmbedder`` asks Google's embedding model. It needs the key and the internet.
* ``LocalEmbedder`` is latent semantic analysis fitted to these manuals. It learns which words occur in
  the same passages, needs nothing but numpy, and works without any connection. It also sees pieces of
  words, so "distrubutor" still lies near "distributor".

Neither replaces the full-text and exact searches in search.py. They add passages that say the same
thing in other words.
"""

from __future__ import annotations

import io
import logging
import math
from collections import Counter, defaultdict
from collections.abc import Iterable, Sequence
from typing import Any, Protocol

import numpy as np
from numpy.typing import NDArray

from backend.documents.vocabulary import words_of

logger = logging.getLogger("bowlingsim.backend.documents.embeddings")

# The column embeddings.embedding is a vector of this length.
DIMENSIONS = 768
Vectors = NDArray[np.float32]

LOCAL_MODEL = "local-lsa-1"
LOCAL_RANK = 256
# A word counts this many times as much as all of its pieces together.
WORD_WEIGHT = 2.0
PIECE = 4
_COMMON = frozenset(
    "a an and any are as at be been but by can could did do does for from had has have how i if in into is it its just me my no not of on "
    "or our please should so than that the their them then there these they this those to too was we were what when where which while who why "
    "will with would you your".split()
)

GEMINI_BATCH = 50


class EmbeddingError(RuntimeError):
    """The vectors could not be made: no key, no network or an unexpected answer."""


class Embedder(Protocol):
    @property
    def model(self) -> str: ...

    def passages(self, texts: Sequence[tuple[str, str]]) -> Vectors:
        """One row for each (title, body), of length 1."""
        ...

    def question(self, text: str) -> Vectors: ...


def _features(text: str) -> dict[str, float]:
    """Words, and the four-letter pieces of each word, with their weights."""
    counts: defaultdict[str, float] = defaultdict(float)
    for word in words_of(text):
        if word in _COMMON:
            continue
        counts[word] += WORD_WEIGHT
        if len(word) > PIECE and word.isalpha():
            padded = f"<{word}>"
            pieces = [padded[i : i + PIECE] for i in range(len(padded) - PIECE + 1)]
            for piece in pieces:
                counts["~" + piece] += 1.0 / math.sqrt(len(pieces))
    return {name: 1.0 + math.log(value) if value > 1.0 else value for name, value in counts.items()}


def _unit(rows: NDArray[Any]) -> NDArray[Any]:
    length = np.linalg.norm(rows, axis=-1, keepdims=True)
    return np.asarray(np.divide(rows, length, out=np.zeros_like(rows), where=length > 1e-9))


class LocalEmbedder:
    model = LOCAL_MODEL

    def __init__(self, names: Sequence[str], weights: NDArray[np.float32], projection: NDArray[np.float32]) -> None:
        self._names = list(names)
        self._index = {name: i for i, name in enumerate(self._names)}
        self._weights = weights
        self._projection = projection  # One row for each name.

    @classmethod
    def fit(cls, texts: Sequence[tuple[str, str]], rank: int = LOCAL_RANK) -> LocalEmbedder:
        """Learns from the passages themselves. The same passages always give the same vectors."""
        if not texts:
            raise EmbeddingError("there are no passages to learn from")
        documents = [_features(f"{title}\n{title}\n{body}") for title, body in texts]
        seen = Counter(name for document in documents for name in document)
        names = sorted(name for name, count in seen.items() if count > 1) or sorted(seen)
        index = {name: i for i, name in enumerate(names)}
        weights = np.array([math.log((1 + len(texts)) / (1 + seen[name])) + 1.0 for name in names], dtype=np.float32)
        table = np.zeros((len(texts), len(names)), dtype=np.float64)
        for i, document in enumerate(documents):
            for name, value in document.items():
                if name in index:
                    table[i, index[name]] = value * weights[index[name]]
        table = _unit(table)
        # There are far fewer passages than words, so the small square matrix is solved instead.
        values, left = np.linalg.eigh(table @ table.T)
        keep = np.argsort(values)[::-1][: min(rank, DIMENSIONS, len(texts))]
        keep = keep[values[keep] > 1e-8 * values.max()]
        scale = np.sqrt(values[keep])
        axes = left[:, keep]
        axes = axes * np.sign(axes[np.abs(axes).argmax(axis=0), np.arange(axes.shape[1])])  # Either sign is right. This fixes one.
        return cls(names, weights, (table.T @ (axes / scale)).astype(np.float32))

    def words(self) -> list[str]:
        """The words of the manuals, without the pieces and without words that occur only once."""
        return [name for name in self._names if not name.startswith("~")]

    def _embed(self, features: Iterable[dict[str, float]]) -> Vectors:
        rows: list[NDArray[np.float32]] = []
        for document in features:
            known = [(self._index[name], value) for name, value in document.items() if name in self._index]
            row = np.zeros(DIMENSIONS, dtype=np.float32)
            if known:
                at = np.array([i for i, _ in known])
                values = np.array([value for _, value in known], dtype=np.float32) * self._weights[at]
                row[: self._projection.shape[1]] = values @ self._projection[at]
            rows.append(row)
        return _unit(np.stack(rows)).astype(np.float32)

    def passages(self, texts: Sequence[tuple[str, str]]) -> Vectors:
        return self._embed(_features(f"{title}\n{title}\n{body}") for title, body in texts)

    def question(self, text: str) -> Vectors:
        return np.asarray(self._embed([_features(text)])[0])

    def to_bytes(self) -> bytes:
        out = io.BytesIO()
        np.savez_compressed(out, names=np.array(self._names), weights=self._weights, projection=self._projection.astype(np.float16))
        return out.getvalue()

    @classmethod
    def from_bytes(cls, data: bytes) -> LocalEmbedder:
        with np.load(io.BytesIO(data), allow_pickle=False) as stored:
            return cls([str(name) for name in stored["names"]], stored["weights"].astype(np.float32), stored["projection"].astype(np.float32))


class GeminiEmbedder:
    """Google's embedding model through the google-genai SDK, which is imported only when it is used."""

    def __init__(self, api_key: str, model: str, timeout_s: float, base_url: str | None = None) -> None:
        self._api_key = api_key
        self._name = model
        self._timeout_s = timeout_s
        self._base_url = base_url
        self._client: Any = None

    @property
    def model(self) -> str:
        return f"{self._name}/{DIMENSIONS}"

    def _call(self, texts: Sequence[str], task: str) -> Vectors:
        from google import genai
        from google.genai import types

        try:
            if self._client is None:
                options = types.HttpOptions(timeout=int(self._timeout_s * 1000), base_url=self._base_url, retry_options=types.HttpRetryOptions(attempts=1))
                self._client = genai.Client(api_key=self._api_key, http_options=options)
            # The first generation takes the task as a parameter, later ones read it from the text.
            old = self._name.startswith("gemini-embedding-001")
            answer = self._client.models.embed_content(
                model=self._name, contents=[types.Content(parts=[types.Part(text=text)]) for text in texts],
                config=types.EmbedContentConfig(output_dimensionality=DIMENSIONS, task_type=task if old else None),
            )
        except Exception as error:  # The SDK's, httpx's and the system's errors have no common base class.
            raise EmbeddingError(f"{type(error).__name__} from the embedding service") from error
        rows = [list(item.values or []) for item in answer.embeddings or []]
        if len(rows) != len(texts) or any(len(row) != DIMENSIONS for row in rows):
            raise EmbeddingError("the embedding service sent an unexpected answer")
        return _unit(np.array(rows, dtype=np.float32)).astype(np.float32)

    def passages(self, texts: Sequence[tuple[str, str]]) -> Vectors:
        prepared = [f"title: {title or 'none'} | text: {body}" for title, body in texts]
        return np.concatenate([self._call(prepared[i : i + GEMINI_BATCH], "RETRIEVAL_DOCUMENT") for i in range(0, len(prepared), GEMINI_BATCH)])

    def question(self, text: str) -> Vectors:
        prepared = text if self._name.startswith("gemini-embedding-001") else f"task: question answering | query: {text}"
        return np.asarray(self._call([prepared], "RETRIEVAL_QUERY")[0])


def as_vector(row: Vectors) -> str:
    """The text form pgvector reads."""
    return "[" + ",".join(f"{value:.6g}" for value in row.tolist()) + "]"

