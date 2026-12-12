"""Provider output parsing and citation enforcement (SPEC section 17).

Every statement must cite chunk ids that were actually retrieved for this
query. Anything else is replaced with "not supported by available
documentation.". Response citations come only from the chunks actually cited.

A language model's statements also pass deterministic content guards, because
some chunks (the SOP steps, the display paragraph, cable repair) are retrieved
for every question and could otherwise "support" any sentence:

- an error code the statement names must be a code of a cited chunk, or named
  in a cited chunk's text;
- a component the statement names must be a component of a cited chunk, or
  named in a cited chunk's text;
- repair-success wording ("the repair is complete", "the fault is fixed") is
  allowed only when the simulator's verification_status is "passed";
- root-cause wording ("the root cause is", "the cause is") is allowed only for
  the confirmed or revealed cause, and the statement must cite that cause's
  chunk;
- a statement citing a fault fact that is not a located manual page must say
  what it is ("field experience", "inferred", "generic", "simulat...",
  "unspecified in manual", or for a manual fact without a located page "page not yet
  located"), and a field-experience or inferred fact must not be presented as
  the manual's ("the manual says") unless a manual chunk for the same code is
  cited too.

Fault-fact chunks (data/documentation/fault_facts.json) support statements on
their own, but only located manual pages become response citations.

Statements beyond MAX_STATEMENTS, or longer than MAX_STATEMENT_CHARS, are not
shown. The deterministic offline templates are exempt from these guards: their
wording is fixed and their facts come from the chunks they cite.
"""

from __future__ import annotations

import json
import logging
import re
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Annotated, Any

from pydantic import BaseModel, ConfigDict, Field, ValidationError

from backend.assistant.prompt import NOT_SUPPORTED
from backend.diagnostics.registry import DataRegistry
from backend.retrieval.chunks import Chunk
from backend.schemas.models import AssistantContext, Citation

logger = logging.getLogger("bowlingsim.backend.assistant.citations")

# gameplay_assumption: answer size limits; MAX_STATEMENTS matches the prompt's "At most 6 statements".
MAX_STATEMENTS = 6
MAX_STATEMENT_CHARS = 600

_SUCCESS_RE = re.compile(
    r"\b(?:repair|fix)\w*\s+(?:is\s+|was\s+|has\s+been\s+|now\s+)*(?:complete[d]?|successful|done|finished|a\s+success)\b"
    r"|\b(?:fault|problem|error|code|jam|issue|machine|pinsetter|it)\s+(?:is\s+|was\s+|has\s+been\s+|now\s+|been\s+)*"
    r"(?:fixed|resolved|cleared|repaired|gone)\b"
    r"|\byou(?:\s+have|'ve)?\s+(?:successfully\s+)?(?:fixed|repaired|resolved|cleared)\b"
    r"|\bsuccessfully\s+(?:fixed|repaired|resolved|cleared)\b"
    r"|\b(?:repair|fix)\w*\s+(?:has\s+|have\s+)?(?:worked|succeeded)\b"
    r"|\bverification\s+(?:has\s+|is\s+)?(?:passed|succeeded)\b",
    re.IGNORECASE,
)
# A conditional ("if the cause is X, ...") names no cause, so it is not matched.
_ROOT_CAUSE_RE = re.compile(
    r"\b(?:root|actual|real|true|underlying)\s+cause\b|(?<!if )(?<!whether )\bthe\s+cause\s+(?:here\s+|of\s+\S+\s+)?(?:is|was)\b",
    re.IGNORECASE,
)


# The wording a statement must contain when it cites a fault fact of this tag.
_TAG_WORDING: dict[str, re.Pattern[str]] = {
    "field_experience": re.compile(r"\bfield\s+experience\b|\bin\s+the\s+field\b", re.IGNORECASE),
    "inferred": re.compile(r"\binferr", re.IGNORECASE),
    "generic": re.compile(r"\bgeneric\b", re.IGNORECASE),
    "gameplay_assumption": re.compile(r"\bsimulat|\bgameplay\b", re.IGNORECASE),
    "unspecified": re.compile(r"\bunspecified\s+in\s+(?:the\s+)?manual\b|\bnot\s+specified\s+in\s+the\s+manual\b", re.IGNORECASE),
}
# A manual fact whose page is not located must say so.
_UNLOCATED_WORDING = re.compile(r"\bnot\s+(?:yet\s+)?located\b|\bunverified\b", re.IGNORECASE)
_MANUAL_KINDS: frozenset[str] = frozenset({"error_code", "cause", "problem", "switch", "procedure_step"})
_MANUAL_CLAIM_RE = re.compile(
    r"\b(?:the\s+)?manual\s+(?:says|states|shows|specifies|describes|confirms)\b|\baccording\s+to\s+the\s+manual\b",
    re.IGNORECASE,
)


class ProviderOutputError(ValueError):
    """The provider's answer is not JSON or does not have the required shape."""


class ProviderStatement(BaseModel):
    model_config = ConfigDict(extra="forbid")

    text: Annotated[str, Field(min_length=1)]
    chunk_ids: list[str]


class ProviderOutput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    statements: Annotated[list[ProviderStatement], Field(min_length=1)]
    commands: list[Any]


_FENCE_RE = re.compile(r"^```(?:json)?\s*(?P<body>.*?)\s*```$", re.DOTALL)


def parse_provider_output(raw: str) -> ProviderOutput:
    text = raw.strip()
    fenced = _FENCE_RE.match(text)
    if fenced:
        text = fenced.group("body")
    try:
        payload = json.loads(text)
    except json.JSONDecodeError as exc:
        raise ProviderOutputError(f"malformed JSON: {exc.msg}") from exc
    try:
        return ProviderOutput.model_validate(payload)
    except ValidationError as exc:
        raise ProviderOutputError(f"wrong shape: {exc.error_count()} error(s)") from exc


@dataclass(frozen=True)
class CitedAnswer:
    message: str
    citations: list[Citation]
    kept_statements: int
    replaced_statements: int


def _content_problem(
    text: str, chunks: list[Chunk], context: AssistantContext, registry: DataRegistry
) -> str | None:
    """Why a model statement is not supported by what it cites, or ``None`` when it is."""
    documents = [c for c in chunks if c.supports_statements]
    facts = [c for c in chunks if c.kind == "fault_fact"]
    for fact in facts:
        wording = _TAG_WORDING.get(fact.source_tag)
        if fact.source_tag == "manual" and not fact.is_document_chunk:
            wording = _UNLOCATED_WORDING
        if wording is not None and not wording.search(text):
            return f"cites a {fact.source_tag} fact ({fact.chunk_id}) without saying so"
    for fact in facts:
        if fact.source_tag not in ("field_experience", "inferred") or not _MANUAL_CLAIM_RE.search(text):
            continue
        # Only a manual chunk about the same code backs "the manual says" (the always-retrieved
        # SOP chunks do not).
        manual_cited = any(
            set(c.codes) & set(fact.codes)
            and (c.kind in _MANUAL_KINDS or (c.kind == "fault_fact" and c.source_tag == "manual"))
            for c in chunks
        )
        if not manual_cited:
            return "presents a field-experience or inferred fact as the manual's"
    named_codes = registry.codes_in_statement(text)
    if named_codes:
        supported_codes = {code for c in documents for code in c.codes}
        for chunk in documents:
            supported_codes.update(registry.codes_in_statement(chunk.text))
        missing = [code for code in named_codes if code not in supported_codes]
        if missing:
            return f"names code(s) {missing} that no cited chunk covers"
    named_components = registry.components_in_text(text, specific_only=True)
    if named_components:
        supported_components = {cid for c in documents for cid in c.component_ids}
        for chunk in documents:
            supported_components.update(registry.components_in_text(chunk.text))
        missing = [cid for cid in named_components if cid not in supported_components]
        if missing:
            return f"names component(s) {missing} that no cited chunk covers"
    if context.verification_status != "passed" and _SUCCESS_RE.search(text):
        return f"claims a repair succeeded while verification_status is {context.verification_status!r}"
    if _ROOT_CAUSE_RE.search(text):
        known = [ref for ref in (context.confirmed_root_cause, context.revealed_fault) if ref is not None]
        if not known:
            return "names a root cause that is neither confirmed nor revealed"
        cited_ids = {c.chunk_id for c in documents}
        if not any(f"cause:{ref.code}:{ref.cause_id}" in cited_ids for ref in known):
            return "names a root cause without citing the confirmed or revealed cause"
    return None


def enforce_citations(
    statements: list[ProviderStatement],
    retrieved: Mapping[str, Chunk],
    allow_context_only: bool = False,
    context: AssistantContext | None = None,
    registry: DataRegistry | None = None,
) -> CitedAnswer:
    """Keep statements whose chunk ids are all retrieved; replace the rest.

    A statement citing only the context pseudo-chunk is accepted only when
    ``allow_context_only`` is set (the deterministic offline provider, whose
    templates are fixed). A language model must also cite a document chunk, so
    it cannot launder an invented claim through the snapshot. For a language
    model, given ``context`` and ``registry``, the content guards of this module
    apply too, and at most MAX_STATEMENTS statements are read.
    """
    model_output = not allow_context_only
    if model_output and len(statements) > MAX_STATEMENTS:
        logger.info("%d statement(s) beyond %d ignored", len(statements) - MAX_STATEMENTS, MAX_STATEMENTS)
        statements = statements[:MAX_STATEMENTS]
    texts: list[str] = []
    cited: list[Chunk] = []
    kept = 0
    replaced = 0
    for statement in statements:
        ids = [cid.strip() for cid in statement.chunk_ids]
        valid = bool(ids) and all(cid in retrieved for cid in ids)
        if valid and model_output and all(not retrieved[cid].supports_statements for cid in ids):
            valid = False
        text = " ".join(statement.text.split())
        problem: str | None = None
        if valid and model_output and len(text) > MAX_STATEMENT_CHARS:
            problem = f"longer than {MAX_STATEMENT_CHARS} characters"
        elif valid and model_output and context is not None and registry is not None:
            problem = _content_problem(text, [retrieved[cid] for cid in ids], context, registry)
        if valid and text and problem is None:
            kept += 1
            texts.append(text)
            cited.extend(retrieved[cid] for cid in ids)
        else:
            replaced += 1
            if problem is not None:
                logger.info("Statement replaced: %s", problem)
            elif ids and all(cid in retrieved for cid in ids):
                logger.info("Statement replaced: cites only the context snapshot")
            elif ids:
                logger.info("Statement replaced: cites unretrieved chunk(s) %s", [i for i in ids if i not in retrieved])
            else:
                logger.info("Statement replaced: no citation")
            if not texts or texts[-1] != NOT_SUPPORTED:
                texts.append(NOT_SUPPORTED)

    citations: list[Citation] = []
    seen: set[tuple[str, str, str, int | None]] = set()
    for chunk in cited:
        if not chunk.is_document_chunk:
            continue
        key = (chunk.doc_id, chunk.page, chunk.section, chunk.pdf_page)
        if key in seen:
            continue
        seen.add(key)
        citations.append(Citation(doc_id=chunk.doc_id, page=chunk.page, section=chunk.section, pdf_page=chunk.pdf_page))
    return CitedAnswer(message=" ".join(texts), citations=citations, kept_statements=kept, replaced_statements=replaced)
