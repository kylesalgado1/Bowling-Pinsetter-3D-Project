"""Fault-fact pseudo-chunks (data/documentation/fault_facts.json).

Built at query time, never stored in the index. A located manual fact (a page
of the local GS manual) is a document chunk and can become a response
citation. Every other fact (field experience, inferred, generic, simulator
assumption, manual facts whose page is not yet located, and the
"unspecified in manual" entries) uses ``FACTS_DOC_ID``: it can support a
statement, but it is never a document citation, so it cannot pass as a page
of a manual.
"""

from __future__ import annotations

from collections.abc import Iterable

from backend.diagnostics.fault_facts import UNSPECIFIED_IN_MANUAL, FaultFact, Unspecified
from backend.diagnostics.registry import DataRegistry
from backend.retrieval.chunks import FACTS_DOC_ID, Chunk

FACT_PREFIX = "fact:"
UNSPECIFIED_PREFIX = "unspecified:"
UNSPECIFIED_TAG = "unspecified"


def fact_chunk_id(code: str, fact_id: str) -> str:
    return f"{FACT_PREFIX}{code}:{fact_id}"


def unspecified_chunk_id(code: str, field_name: str) -> str:
    return f"{UNSPECIFIED_PREFIX}{code}:{field_name}"


def _fact_chunk(registry: DataRegistry, fact: FaultFact) -> Chunk:
    component_ids: list[str] = []
    for cause_id in fact.cause_ids:
        cause = registry.cause(fact.code, cause_id)
        if cause is not None:
            component_ids.extend(cause.component_ids)
    tags = [f"code:{fact.code}", f"source_tag:{fact.source_tag}", f"fact_kind:{fact.kind}"]
    tags.extend(f"cause:{fact.code}:{cause_id}" for cause_id in fact.cause_ids)
    if fact.located:
        doc_id = str(fact.doc_id)
        page = str(fact.page)
        section = fact.section or registry.section_for_page(doc_id, page)
        pdf_page = fact.pdf_page
    else:
        doc_id, page, section, pdf_page = FACTS_DOC_ID, "0-0", "fault facts", None
    return Chunk(
        chunk_id=fact_chunk_id(fact.code, fact.fact_id),
        doc_id=doc_id,
        title=f"{fact.code} fact [{fact.label}]",
        version="",
        page=page,
        pdf_page=pdf_page,
        section=section,
        machine_model="",
        codes=(fact.code,),
        component_ids=tuple(dict.fromkeys(component_ids)),
        kind="fault_fact",
        source_kind="fault_facts",
        text=fact.text,
        tags=tuple(tags),
        source_tag=fact.source_tag,
    )


def _unspecified_chunk(item: Unspecified) -> Chunk:
    return Chunk(
        chunk_id=unspecified_chunk_id(item.code, item.field_name),
        doc_id=FACTS_DOC_ID,
        title=f"{item.code}: {UNSPECIFIED_IN_MANUAL}",
        version="",
        page="0-0",
        pdf_page=None,
        section="fault facts",
        machine_model="",
        codes=(item.code,),
        component_ids=(),
        kind="fault_fact",
        source_kind="fault_facts",
        text=item.text,
        tags=(f"code:{item.code}", f"source_tag:{UNSPECIFIED_TAG}"),
        source_tag=UNSPECIFIED_TAG,
    )


def fact_chunks(
    registry: DataRegistry,
    codes: Iterable[str],
    allowed_causes: frozenset[tuple[str, str]] | None = None,
    include_clear: bool = True,
) -> list[Chunk]:
    """Fact chunks for ``codes`` in file order.

    A fact about specific causes is included only when every one of its causes is allowed
    (``allowed_causes``, the assistance policy's causes in play), so facts never reveal a cause
    the player's assistance level hides. ``None`` allows every cause. A clear / corrective fact
    (kind "clear") is included only with ``include_clear`` (the snapshot's step guidance), like
    repair-step chunks.
    """
    chunks: list[Chunk] = []
    for code in dict.fromkeys(codes):
        entry = registry.fault_facts.for_code(code)
        if entry is None:
            continue
        for fact in entry.facts:
            if fact.is_clear and not include_clear:
                continue
            if allowed_causes is not None and fact.cause_ids:
                if not all((code, cause_id) in allowed_causes for cause_id in fact.cause_ids):
                    continue
            chunks.append(_fact_chunk(registry, fact))
        chunks.extend(_unspecified_chunk(item) for item in entry.unspecified)
    return chunks
