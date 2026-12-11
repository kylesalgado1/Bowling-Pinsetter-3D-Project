"""Abstract provider interface (SPEC section 18).

A provider turns a :class:`ProviderPrompt` into a JSON string of the shape
``{"statements": [{"text", "chunk_ids"}], "commands": [...]}``. The pipeline
in :mod:`backend.assistant.service` parses, cites and validates that output;
providers never decide anything themselves.
"""

from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass

from backend.retrieval.chunks import Chunk
from backend.schemas.models import AssistantContext


class ProviderError(RuntimeError):
    """Any failure to obtain an answer: SDK, network, timeout, configuration."""


class ProviderTimeoutError(ProviderError):
    """The provider did not answer within the configured timeout."""


@dataclass(frozen=True)
class ProviderPrompt:
    system_instruction: str
    user_prompt: str
    question: str
    context: AssistantContext
    chunks: tuple[Chunk, ...]

    @property
    def chunk_ids(self) -> frozenset[str]:
        return frozenset(c.chunk_id for c in self.chunks)


class Provider(ABC):
    """A language provider. ``name`` is what ``AssistantResponse.provider`` reports."""

    name: str

    @abstractmethod
    def generate(self, prompt: ProviderPrompt) -> str:
        """Return the raw JSON answer, or raise :class:`ProviderError`."""
