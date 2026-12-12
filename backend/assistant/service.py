"""The assistant pipeline (SPEC sections 17 and 18).

retrieve -> build prompt -> provider.generate -> parse strict JSON ->
enforce citations -> validate commands -> AssistantResponse.

Diagnostics and validation stay deterministic and separate from language
generation. A provider error, timeout, malformed JSON or a wrongly shaped
payload falls back to the offline provider, and ``response.provider`` always
names the provider that actually answered.
"""

from __future__ import annotations

import logging
import sqlite3
from collections.abc import Callable

from backend.assistant.citations import (
    ProviderOutput,
    ProviderOutputError,
    enforce_citations,
    parse_provider_output,
)
from backend.assistant.policy import AssistancePolicy, build_policy
from backend.assistant.prompt import NOT_SUPPORTED, build_prompt
from backend.assistant.validation import validate_commands
from backend.diagnostics.registry import DataRegistry
from backend.providers.base import Provider, ProviderError, ProviderPrompt
from backend.providers.offline import OfflineFallbackProvider
from backend.retrieval.chunks import CONTEXT_CHUNK_ID, Chunk
from backend.retrieval.fact_chunks import fact_chunks
from backend.retrieval.store import ChunkStore
from backend.schemas.models import AssistantContext, AssistantQuery, AssistantResponse

logger = logging.getLogger("bowlingsim.backend.assistant.service")

MAX_CHUNKS = 28  # gameplay_assumption: prompt budget.
QUESTION_SLOTS = 4  # slots reserved for full-text matches of the question itself.
SEARCH_LIMIT = 12
ALWAYS_RETRIEVED: tuple[str, ...] = (
    "sop:step_1",
    "sop:step_2",
    "sop:step_3",
    "sop:step_4",
    "sop:step_5",
    "sop:step_6",
    "sop:display",
    "sop:cable_repair",
)


def context_chunk() -> Chunk:
    """Pseudo-chunk for statements about the player's own game state (never a document citation)."""
    return Chunk(
        chunk_id=CONTEXT_CHUNK_ID,
        doc_id="context",
        title="Current simulator snapshot",
        version="",
        page="0-0",
        pdf_page=None,
        section="context",
        machine_model="",
        codes=(),
        component_ids=(),
        kind="context",
        source_kind="context_snapshot",
        text="The simulator's current state as given in CONTEXT (display, sensor readings, safety, inspections, progress, verification status).",
    )


class AssistantService:
    def __init__(
        self,
        registry: DataRegistry,
        provider: Provider,
        store: ChunkStore | Callable[[], ChunkStore | None] | None,
        fallback: OfflineFallbackProvider | None = None,
    ) -> None:
        self.registry: DataRegistry = registry
        self.provider: Provider = provider
        self.fallback: OfflineFallbackProvider = fallback or OfflineFallbackProvider(registry)
        self._store = store

    def _get_store(self) -> ChunkStore | None:
        if self._store is None or isinstance(self._store, ChunkStore):
            return self._store
        return self._store()

    # ------------------------------------------------------------ retrieval

    def retrieve(self, question: str, context: AssistantContext, policy: AssistancePolicy) -> tuple[Chunk, ...]:
        store = self._get_store()
        chunks: list[Chunk] = []
        if store is not None:
            try:
                chunks = self._retrieve_from(store, question, context, policy)
            except (sqlite3.Error, OSError) as exc:
                logger.error("Retrieval failed: %s", exc)
                chunks = []
        else:
            logger.warning("No chunk index available; answering from the snapshot only")
        # Source-tagged fault facts for the codes in play and the codes the question names. They
        # come from the data files, so they are there with or without the index.
        codes = sorted(policy.active_codes | set(self.registry.codes_in_text(question)))
        seen = {c.chunk_id for c in chunks}
        include_clear = policy.context.permissions.step_guidance and not policy.case_closed
        facts = [
            c
            for c in fact_chunks(self.registry, codes, policy.allowed_causes, include_clear)
            if c.chunk_id not in seen
        ]
        return tuple(chunks) + tuple(facts) + (context_chunk(),)

    def _retrieve_from(
        self, store: ChunkStore, question: str, context: AssistantContext, policy: AssistancePolicy
    ) -> list[Chunk]:
        q_codes = self.registry.codes_in_text(question)
        codes = sorted(policy.active_codes | set(q_codes))
        mentioned = self.registry.components_in_text(question)
        focus_ids: list[str] = list(mentioned)
        if context.camera_target is not None:
            focus_ids.append(context.camera_target)
        focus_ids.extend(c.component_id for c in context.inspected_components)
        for code in codes:
            info = self.registry.error_codes.get(code)
            if info is not None:
                focus_ids.extend(p.component_id for p in info.sensor_conditions)
        focus_ids.extend(sorted(policy.suspect_component_ids))

        explicit: list[str] = [f"code:{code}" for code in codes]
        if context.confirmed_root_cause is not None:
            ref = context.confirmed_root_cause
            explicit.append(f"cause:{ref.code}:{ref.cause_id}")
        if context.revealed_fault is not None:
            ref = context.revealed_fault
            explicit.append(f"cause:{ref.code}:{ref.cause_id}")
        explicit.extend(f"cause:{s.code}:{s.cause_id}" for s in context.suspected_causes)
        for proc in policy.allowed_procedures:
            explicit.extend(f"step:{proc.procedure_id}:{step.step_id}" for step in proc.steps)
        explicit.append(f"state:{context.machine_state}")
        explicit.extend(ALWAYS_RETRIEVED)
        # A log step or paragraph that cites several pages is split into one chunk per page.
        explicit.extend(c.chunk_id for c in store.by_tag(f"sop_group:{cid}" for cid in ALWAYS_RETRIEVED))
        for cid in dict.fromkeys(focus_ids):
            switch_id = self.registry.switch_id_for(cid)
            if switch_id:
                explicit.append(f"switch:{switch_id}")
            explicit.append(f"component:{cid}")

        cause_components = sorted(
            {cid for s in context.suspected_causes for cid in s.component_ids} | policy.suspect_component_ids
        )
        searched = store.search(
            question,
            codes=codes,
            component_ids=list(dict.fromkeys(focus_ids + cause_components)),
            limit=SEARCH_LIMIT,
        )

        # Exact code/component matches outrank pure text matches, so the question's own words
        # get reserved slots from a question-only full-text search.
        text_hits = [r.chunk for r in store.search(question, limit=QUESTION_SLOTS * 3)]

        selected: dict[str, Chunk] = {}

        def take(candidates: list[Chunk], budget: int) -> None:
            for chunk in candidates:
                if len(selected) >= budget:
                    return
                if chunk.chunk_id in selected:
                    continue
                if not policy.chunk_allowed(chunk):
                    logger.debug("Chunk %s withheld by assistance policy", chunk.chunk_id)
                    continue
                selected[chunk.chunk_id] = chunk

        take(store.get_many(explicit), MAX_CHUNKS - QUESTION_SLOTS)
        take(text_hits, len(selected) + QUESTION_SLOTS)
        take([r.chunk for r in searched], MAX_CHUNKS)
        return list(selected.values())

    # ------------------------------------------------------------ pipeline

    def _generate(self, provider: Provider, prompt: ProviderPrompt) -> ProviderOutput:
        return parse_provider_output(provider.generate(prompt))

    def _respond(
        self,
        provider: Provider,
        prompt: ProviderPrompt,
        chunks: tuple[Chunk, ...],
        policy: AssistancePolicy,
    ) -> AssistantResponse:
        """Generate, parse, enforce citations, validate commands and build the response."""
        output = self._generate(provider, prompt)
        retrieved = {c.chunk_id: c for c in chunks}
        # Only the deterministic offline templates may state game-state facts citing the snapshot alone.
        offline = isinstance(provider, OfflineFallbackProvider)
        cited = enforce_citations(
            output.statements,
            retrieved,
            allow_context_only=offline,
            context=policy.context,
            registry=self.registry,
        )
        validated = validate_commands(output.commands, policy, self.registry)
        if cited.replaced_statements:
            logger.info("%s: %d statement(s) replaced as unsupported", provider.name, cited.replaced_statements)
        return AssistantResponse(
            message=cited.message,
            citations=cited.citations,
            commands=validated.commands,
            provider=provider.name,
        )

    def answer(self, query: AssistantQuery) -> AssistantResponse:
        context = query.context
        policy = build_policy(context, self.registry, query.question)
        chunks = self.retrieve(query.question, context, policy)
        prompt = build_prompt(query.question, context, chunks, policy)

        # Any failure from generation to the finished response (provider error, timeout,
        # malformed JSON, a wrongly shaped payload, or a bug while checking the answer) falls
        # back to the offline provider, and the response names the provider that answered.
        try:
            return self._respond(self.provider, prompt, chunks, policy)
        except (ProviderError, ProviderOutputError) as exc:
            logger.warning("Provider %s failed (%s: %s); using offline fallback", self.provider.name, type(exc).__name__, exc)
        except Exception as exc:  # A provider bug must never break the game.
            logger.exception("Provider %s raised %s; using offline fallback", self.provider.name, type(exc).__name__)

        if self.provider is not self.fallback:
            try:
                return self._respond(self.fallback, prompt, chunks, policy)
            except Exception as exc:
                logger.exception("Offline fallback failed (%s)", type(exc).__name__)
        return AssistantResponse(message=NOT_SUPPORTED, citations=[], commands=[], provider=self.fallback.name)
