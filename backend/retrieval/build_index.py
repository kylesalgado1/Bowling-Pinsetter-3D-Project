"""Build the SQLite documentation index used for retrieval (SPEC section 17).

Primary chunks come from the verified data: the error code registry, the
repair procedures, the machine states, the component registry and the
Problem/Cause/Corrective Action tables and SOP that docs/VERIFICATION_LOG.md
records (checked against the rendered pages in Track 0). Secondary chunks are
raw page text from the PDF, used only for pages whose text layer is clean: the
landscape pages 6-8 to 6-21 have a scrambled, reversed text layer
(docs/VERIFICATION_LOG.md, "Method") and are skipped and recorded. Reversed
lines on otherwise clean pages (the rotated Table 6-2 on page 6-6) are dropped,
and table pages whose text layer comes out one column at a time (Table 6-1 on
page 6-5, which loses the code-to-description pairing) are skipped; the
verified registry chunks cover both tables.

A verification-log step or paragraph that cites several pages is split by
sentence, so every chunk's text comes from the page its citation names.

Run: python -m backend.retrieval.build_index [--out PATH] [--no-pdf]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import re
import sqlite3
import sys
import tempfile
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from backend.config import Settings
from backend.diagnostics.registry import CitationRef, DataRegistry, DocumentInfo
from backend.retrieval.chunks import Chunk, ChunkKind, SourceKind

logger = logging.getLogger("bowlingsim.backend.retrieval.build")

BUILDER_VERSION = "4"

# Section names as the data files cite them (see data/error_codes/error_codes.json).
SECTION_PROBLEMS = "Section 6: Problem/Cause/Corrective Action"

# Expected structure of docs/VERIFICATION_LOG.md. The parser fails loudly when
# the log no longer matches, instead of silently indexing less.
EXPECTED_PROBLEM_COUNT = 29
EXPECTED_SOP_STEPS = 6
LOG_PARAGRAPHS: dict[str, str] = {
    "Display": "sop:display",
    "Not detected by the CPU": "sop:not_detected",
    "Figure 6-1": "sop:figure_6_1",
    "Cable Repair": "sop:cable_repair",
}

# Reversed words that only appear in the scrambled text layer of the landscape pages.
REVERSED_MARKERS: tuple[str, ...] = ("EDOC", "MELBORP", "NOITPIRCSED", "NOITCAEVITCERROC", "ESUAC")
COMMON_WORDS: tuple[str, ...] = ("the", "and", "switch", "table", "pin")
# Table and state words as they appear reversed in a rotated table's text layer ("hctiwS",
# "dilavnI"). None of them is a substring of an ordinary English word.
REVERSED_VOCABULARY: tuple[str, ...] = (
    "hctiws", "elbat", "dilavni", "dlvni", "enihcam", "etats", "desolc", "nepo", "emoh",
    "peews", "drawrof", "noitisop", "gnittops", "sgnot", "ylbmessa", "rotavele", "rewol",
)
# A table whose text layer comes out one column at a time: a long run of short lines.
COLUMN_RUN_LINE_CHARS = 8
COLUMN_RUN_MIN_LINES = 12


class IndexBuildError(RuntimeError):
    """The sources do not have the structure the builder expects."""


@dataclass
class BuildReport:
    path: Path
    chunk_count: int
    pdf_present: bool
    pdf_text_pages: list[str] = field(default_factory=list)
    skipped_pages: list[dict[str, str]] = field(default_factory=list)


# ---------------------------------------------------------------- utilities


def _strip_markdown(text: str) -> str:
    text = text.replace("**", "").replace("`", "")
    return re.sub(r"\s+", " ", text).strip()


def _first_page(text: str) -> str | None:
    match = re.search(r"p\.\s*([0-9]+-[0-9]+)", text)
    return match.group(1) if match else None


_PAGE_MARKER_RE = re.compile(r"\((?:Table [0-9-]+ )?p\.\s*([0-9]+-[0-9]+)[^)]*\)")


def _sentences_by_page(text: str, default_page: str) -> list[tuple[str, str]]:
    """Split log text into (page, sentences) groups, in order of first appearance.

    A sentence that carries its own "(p.X-Y ...)" marker belongs to that page; a marker standing
    alone after a sentence ("... stopped. (p.6-3) The error ...") belongs to the sentence before
    it. Every other sentence inherits ``default_page`` (the step's or paragraph's first page).
    """
    sentences = [s for s in re.split(r"(?<=[.!?])\s+|(?<=[.!?]\))\s+", text.strip()) if s]
    merged: list[str] = []
    for sentence in sentences:
        lead = _PAGE_MARKER_RE.match(sentence)
        while lead is not None and merged:
            merged[-1] += " " + lead.group(0)
            sentence = sentence[lead.end() :].strip()
            lead = _PAGE_MARKER_RE.match(sentence)
        if sentence:
            merged.append(sentence)
    groups: dict[str, list[str]] = {}
    for sentence in merged:
        marker = _PAGE_MARKER_RE.search(sentence)
        page = marker.group(1) if marker else default_page
        groups.setdefault(page, []).append(sentence)
    return [(page, " ".join(parts)) for page, parts in groups.items()]


def _drop_editorial(text: str) -> str:
    """Drop the log's modelling and editorial sentences (they are not manual facts)."""
    sentences = re.split(r"(?<=[.!?])\s+", text)
    keep = [
        s
        for s in sentences
        if not re.search(r"\b(simulat\w*|the draft|below)\b", s, flags=re.IGNORECASE)
    ]
    out = " ".join(keep)
    out = re.sub(r"\s*\(The draft[^)]*\)", "", out)
    # Page markers move into the chunk's citation instead of the text.
    out = re.sub(r"\s*\((?:Table [0-9-]+ )?p\.\s*[0-9]+-[0-9]+[^)]*\)", "", out)
    return re.sub(r"\s+", " ", out).strip()


def _names(registry: DataRegistry, component_ids: Iterable[str]) -> str:
    return ", ".join(f"{registry.display_name(cid)} ({cid})" for cid in component_ids)


def _make(
    *,
    chunk_id: str,
    doc: DocumentInfo,
    citation: CitationRef,
    title: str,
    text: str,
    kind: ChunkKind,
    source_kind: SourceKind,
    codes: Sequence[str] = (),
    component_ids: Sequence[str] = (),
    tags: Sequence[str] = (),
    machine_model: str = "GS-Series",
) -> Chunk:
    return Chunk(
        chunk_id=chunk_id,
        doc_id=citation.doc_id,
        title=title,
        version=doc.version,
        page=citation.page,
        pdf_page=citation.pdf_page if citation.pdf_page is not None else doc.pdf_pages.get(citation.page),
        section=citation.section,
        machine_model=machine_model,
        codes=tuple(dict.fromkeys(codes)),
        component_ids=tuple(dict.fromkeys(component_ids)),
        kind=kind,
        source_kind=source_kind,
        text=text,
        tags=tuple(dict.fromkeys(tags)),
    )


def _doc_for(registry: DataRegistry, citation: CitationRef) -> DocumentInfo | None:
    doc = registry.documents.get(citation.doc_id)
    if doc is None:
        logger.warning("Citation to unknown document %s skipped", citation.doc_id)
    return doc


def _predicate_text(registry: DataRegistry, component_id: str, field_name: str, value: object) -> str:
    return f"{registry.display_name(component_id)} ({component_id}) {field_name} is {value}"


# ------------------------------------------------------- registry chunks


def registry_chunks(registry: DataRegistry) -> list[Chunk]:
    chunks: list[Chunk] = []

    for code, info in sorted(registry.error_codes.items()):
        doc = _doc_for(registry, info.source)
        if doc is None:
            continue
        standard = info.standard_code if info.standard_code else "none"
        parts = [
            f"Error code {code} (extended code {info.extended_code}; standard code {standard}).",
            f"{info.title}.",
            f"Type: {info.type.replace('_', ' ')}.",
        ]
        if info.sensor_conditions:
            conds = "; ".join(
                _predicate_text(registry, p.component_id, p.field, p.value) for p in info.sensor_conditions
            )
            parts.append(f"The code is shown when: {conds}.")
        if info.verification_conditions:
            conds = "; ".join(
                _predicate_text(registry, p.component_id, p.field, p.value) for p in info.verification_conditions
            )
            parts.append(f"Verification condition: {conds}.")
        chunks.append(
            _make(
                chunk_id=f"code:{code}",
                doc=doc,
                citation=info.source,
                title=f"Error code {code} ({info.extended_code})",
                text=" ".join(parts),
                kind="error_code",
                source_kind="verified_registry",
                codes=[code],
                component_ids=[p.component_id for p in info.sensor_conditions],
                tags=[f"code:{code}"],
                machine_model=info.machine_model or "GS-Series",
            )
        )
        for cause in info.causes:
            items = ", ".join(str(n) for n in cause.manual_items) or "unnumbered"
            text = (
                f"Possible cause of error code {code} ({info.extended_code}), manual item {items}: "
                f"{cause.description} Components: {_names(registry, cause.component_ids)}."
            )
            tags = [f"cause:{code}:{cause.cause_id}"]
            if cause.repair_procedure_id:
                tags.append(f"procedure:{cause.repair_procedure_id}")
            chunks.append(
                _make(
                    chunk_id=f"cause:{code}:{cause.cause_id}",
                    doc=doc,
                    citation=info.source,
                    title=f"Code {code} cause: {cause.cause_id}",
                    text=text,
                    kind="cause",
                    source_kind="verified_registry",
                    codes=[code],
                    component_ids=cause.component_ids,
                    tags=tags,
                    machine_model=info.machine_model or "GS-Series",
                )
            )

    for proc in sorted(registry.procedures.values(), key=lambda p: p.procedure_id):
        for step in proc.steps:
            doc = _doc_for(registry, step.source)
            if doc is None:
                continue
            tool = step.tool if step.tool else "none"
            text = (
                f"Repair procedure {proc.procedure_id} for error code {proc.code}, cause {proc.cause_id} "
                f"({proc.title}). Step {step.order} ({step.step_id}): {step.description} "
                f"Target: {registry.display_name(step.target_component_id)} ({step.target_component_id}). "
                f"Interaction: {step.interaction_type.replace('_', ' ')}. Tool: {tool}."
            )
            chunks.append(
                _make(
                    chunk_id=f"step:{proc.procedure_id}:{step.step_id}",
                    doc=doc,
                    citation=step.source,
                    title=f"{proc.code} repair step {step.step_id}",
                    text=text,
                    kind="procedure_step",
                    source_kind="verified_registry",
                    codes=[proc.code],
                    component_ids=[step.target_component_id],
                    tags=[
                        f"procedure:{proc.procedure_id}",
                        f"cause:{proc.code}:{proc.cause_id}",
                        f"step:{step.step_id}",
                    ],
                )
            )

    chunks.extend(_machine_state_chunks(registry))
    chunks.extend(_component_chunks(registry))
    return chunks


def _machine_state_chunks(registry: DataRegistry) -> list[Chunk]:
    machine = registry.machine_states
    chunks: list[Chunk] = []
    switch_components: dict[str, str] = {}
    for sw in machine.get("switches", []):
        citation = CitationRef.from_json(sw.get("source"))
        switch_components[str(sw["switch_id"])] = str(sw["component_id"])
        if citation is None:
            continue
        doc = _doc_for(registry, citation)
        if doc is None:
            continue
        cid = str(sw["component_id"])
        chunks.append(
            _make(
                chunk_id=f"switch:{sw['switch_id']}",
                doc=doc,
                citation=citation,
                title=f"Switch {str(sw['switch_id']).upper()} ({registry.display_name(cid)})",
                text=f"Switch {str(sw['switch_id']).upper()}, {registry.display_name(cid)} ({cid}): {sw.get('detects', '')}",
                kind="switch",
                source_kind="verified_registry",
                component_ids=[cid],
            )
        )
    for lock in machine.get("interlocks", []):
        citation = CitationRef.from_json(lock.get("source"))
        if citation is None:
            continue
        doc = _doc_for(registry, citation)
        if doc is None:
            continue
        requires = lock.get("requires", {})
        lock_comps = [str(lock.get("actuator_component_id", ""))]
        if isinstance(requires, dict) and "component_id" in requires:
            lock_comps.append(str(requires["component_id"]))
        chunks.append(
            _make(
                chunk_id=f"interlock:{lock['interlock_id']}",
                doc=doc,
                citation=citation,
                title=f"Interlock {lock['interlock_id']}",
                text=f"Interlock: {lock.get('description', '')}",
                kind="switch",
                source_kind="verified_registry",
                component_ids=[c for c in lock_comps if c],
            )
        )
    for state in machine.get("states", []):
        citation = CitationRef.from_json(state.get("source"))
        if citation is None:
            continue
        doc = _doc_for(registry, citation)
        if doc is None:
            continue
        text = f"Machine state {state['state_id']} ({state.get('display_name', '')}): {state.get('description', '')}"
        signature = state.get("switch_signature") or {}
        comps: list[str] = []
        if isinstance(signature, dict) and signature:
            sig_parts = []
            for sw_id, value in signature.items():
                cid = switch_components.get(str(sw_id), "")
                if cid:
                    comps.append(cid)
                sig_parts.append(f"switch {str(sw_id).upper()} {value}")
            text += " Switch states: " + ", ".join(sig_parts) + "."
        codes = [str(state["error_code"])] if state.get("error_code") else []
        chunks.append(
            _make(
                chunk_id=f"state:{state['state_id']}",
                doc=doc,
                citation=citation,
                title=f"Machine state {state.get('display_name', state['state_id'])}",
                text=text,
                kind="state",
                source_kind="verified_registry",
                codes=codes,
                component_ids=comps,
                tags=[f"state:{state['state_id']}"],
            )
        )
    for transition in machine.get("transitions", []):
        citation = CitationRef.from_json(transition.get("source"))
        if citation is None:
            continue  # gameplay_assumption / TODO(UNVERIFIED) transitions get no chunk.
        doc = _doc_for(registry, citation)
        if doc is None:
            continue
        chunks.append(
            _make(
                chunk_id=f"transition:{transition['transition_id']}",
                doc=doc,
                citation=citation,
                title=f"Transition {transition['from']} to {transition['to']}",
                text=(
                    f"Transition from {transition['from']} to {transition['to']} "
                    f"({transition.get('trigger_event', '')}): {transition.get('description', '')}"
                ),
                kind="state",
                source_kind="verified_registry",
                tags=[f"state:{transition['from']}", f"state:{transition['to']}"],
            )
        )
    return chunks


def _component_chunks(registry: DataRegistry) -> list[Chunk]:
    chunks: list[Chunk] = []
    for comp in sorted(registry.components.values(), key=lambda c: c.component_id):
        if comp.status != "documented" or not comp.doc_refs:
            continue  # TODO(UNVERIFIED) components get no chunk and no invented location.
        citation = comp.doc_refs[0]
        doc = _doc_for(registry, citation)
        if doc is None:
            continue
        # Only the name is documented: doc_refs support that the manual names the part, not
        # where it is mounted (mounting locations are TODO(UNVERIFIED) in docs/VERIFICATION_LOG.md),
        # so the registry hierarchy is deliberately left out of the cited text.
        pages = ", ".join(dict.fromkeys(ref.page for ref in comp.doc_refs if ref.doc_id == citation.doc_id))
        text = f"{comp.display_name} ({comp.component_id}) is named in the manual on page(s) {pages}."
        chunks.append(
            _make(
                chunk_id=f"component:{comp.component_id}",
                doc=doc,
                citation=citation,
                title=comp.display_name,
                text=text,
                kind="component",
                source_kind="verified_registry",
                component_ids=[comp.component_id],
            )
        )
    return chunks


# ------------------------------------------------- verification log chunks


def verification_log_chunks(registry: DataRegistry, log_text: str, doc_id: str) -> list[Chunk]:
    doc = registry.documents.get(doc_id)
    if doc is None:
        raise IndexBuildError(f"Unknown document {doc_id}")
    chunks: list[Chunk] = []
    chunks.extend(_problem_chunks(registry, doc, log_text))
    chunks.extend(_sop_chunks(registry, doc, log_text))
    return chunks


def _section_text(log_text: str, heading_prefix: str) -> str:
    lines = log_text.splitlines()
    start: int | None = None
    for i, line in enumerate(lines):
        if line.startswith("## ") and line[3:].startswith(heading_prefix):
            start = i + 1
            break
    if start is None:
        raise IndexBuildError(f"Verification log has no section starting with {heading_prefix!r}")
    end = len(lines)
    for j in range(start, len(lines)):
        if lines[j].startswith("## "):
            end = j
            break
    return "\n".join(lines[start:end])


def _citation(registry: DataRegistry, doc: DocumentInfo, page: str, section: str | None = None) -> CitationRef:
    if page not in doc.page_labels:
        raise IndexBuildError(f"Page {page} is not a page of {doc.doc_id}")
    return CitationRef(
        doc_id=doc.doc_id,
        page=page,
        section=section or registry.section_for_page(doc.doc_id, page),
        pdf_page=doc.pdf_pages.get(page),
    )


def _problem_chunks(registry: DataRegistry, doc: DocumentInfo, log_text: str) -> list[Chunk]:
    section = _section_text(log_text, "Problem / Cause / Corrective Action")
    header_re = re.compile(r"^\*\*(?P<num>[0-9]+[ab]?)\. (?P<title>.+?)\*\*\s*\(p\.(?P<page>[0-9]+-[0-9]+)\)\s*$")
    row_re = re.compile(r"^\|\s*(?P<n>[0-9]+)\s*\|\s*(?P<cause>.+?)\s*\|\s*(?P<action>.+?)\s*\|\s*$")
    problems: list[tuple[str, str, str, list[tuple[str, str, str]]]] = []
    for line in section.splitlines():
        header = header_re.match(line)
        if header:
            problems.append((header.group("num"), header.group("title"), header.group("page"), []))
            continue
        row = row_re.match(line)
        if row and problems:
            problems[-1][3].append((row.group("n"), row.group("cause"), row.group("action")))
    if len(problems) != EXPECTED_PROBLEM_COUNT:
        raise IndexBuildError(
            f"Expected {EXPECTED_PROBLEM_COUNT} problems in the verification log, found {len(problems)}"
        )
    chunks: list[Chunk] = []
    for num, title, page, rows in problems:
        if not rows:
            raise IndexBuildError(f"Problem {num} has no cause rows")
        page_no = int(page.split("-")[1])
        if not 13 <= page_no <= 21:
            raise IndexBuildError(f"Problem {num} cites page {page}, outside 6-13 to 6-21")
        title_clean = _strip_markdown(title).rstrip(".")
        body = "; ".join(f"cause {n}: {_strip_markdown(c)} Corrective action: {_strip_markdown(a)}" for n, c, a in rows)
        text = f"Problem {num} (no error code): {title_clean}. {body}"
        chunks.append(
            _make(
                chunk_id=f"problem:{num}",
                doc=doc,
                citation=_citation(registry, doc, page, SECTION_PROBLEMS),
                title=f"Problem {num}: {title_clean}",
                text=text,
                kind="problem",
                source_kind="verification_log",
            )
        )
    return chunks


def _paged_chunks(
    registry: DataRegistry,
    doc: DocumentInfo,
    base_id: str,
    raw: str,
    default_page: str,
    title: str,
    prefix: str,
) -> list[Chunk]:
    """One chunk per cited page of a log step or paragraph. The default page keeps ``base_id``;
    the others get ``<base_id>:<page>``. Every part carries the tag ``sop_group:<base_id>``."""
    chunks: list[Chunk] = []
    groups = _sentences_by_page(_strip_markdown(raw), default_page)
    pages = [page for page, _ in groups]
    primary = default_page if default_page in pages else pages[0]
    for page, sentences in groups:
        text = _drop_editorial(sentences)
        if not text:
            continue
        chunks.append(
            _make(
                chunk_id=base_id if page == primary else f"{base_id}:{page}",
                doc=doc,
                citation=_citation(registry, doc, page),
                title=title,
                text=f"{prefix}: {text}",
                kind="sop",
                source_kind="verification_log",
                tags=[f"sop_group:{base_id}"],
            )
        )
    if not any(c.chunk_id == base_id for c in chunks):
        raise IndexBuildError(f"{base_id} has no text on its own page {primary}")
    return chunks


def _sop_chunks(registry: DataRegistry, doc: DocumentInfo, log_text: str) -> list[Chunk]:
    chunks: list[Chunk] = []
    sop = _section_text(log_text, "SOP")
    steps = [m for m in (re.match(r"^([0-9]+)\. (.+)$", line) for line in sop.splitlines()) if m]
    if len(steps) != EXPECTED_SOP_STEPS:
        raise IndexBuildError(f"Expected {EXPECTED_SOP_STEPS} SOP steps, found {len(steps)}")
    for step_match in steps:
        number = step_match.group(1)
        raw = step_match.group(2)
        page = _first_page(raw)
        if page is None:
            raise IndexBuildError(f"SOP step {number} has no page reference")
        title = f"Pinsetter clearing procedure after a stop, step {number}"
        chunks.extend(_paged_chunks(registry, doc, f"sop:step_{number}", raw, page, title, title))

    found: set[str] = set()
    para_re = re.compile(r"^\*\*(?P<label>[^*(]+?)\s*\((?P<pages>p\.[^)]*)\)[^*]*\*\*\s*(?P<body>.+)$")
    for line in log_text.splitlines():
        para_match = para_re.match(line)
        if not para_match:
            continue
        label = para_match.group("label").strip()
        chunk_id = LOG_PARAGRAPHS.get(label)
        if chunk_id is None or chunk_id in found:
            continue
        page = _first_page(para_match.group("pages"))
        if page is None:
            raise IndexBuildError(f"Paragraph {label!r} has no page reference")
        found.add(chunk_id)
        chunks.extend(_paged_chunks(registry, doc, chunk_id, para_match.group("body"), page, label, label))
    missing = set(LOG_PARAGRAPHS.values()) - found
    if missing:
        raise IndexBuildError(f"Verification log paragraphs not found: {sorted(missing)}")
    return chunks


# ------------------------------------------------------------ PDF chunks


def is_scrambled(text: str) -> bool:
    """Detect the reversed/scrambled text layer of the landscape pages."""
    if any(marker in text for marker in REVERSED_MARKERS):
        return True
    tokens = text.split()
    if not tokens:
        return False
    long_fraction = sum(1 for t in tokens if len(t) >= 18 and "." not in t[:3]) / len(tokens)
    lowered = text.lower()
    forward = sum(lowered.count(w) for w in COMMON_WORDS)
    reversed_hits = sum(lowered.count(w[::-1]) for w in COMMON_WORDS)
    return long_fraction >= 0.3 or (reversed_hits >= 5 and reversed_hits > forward)


def is_reversed_line(line: str) -> bool:
    """A line of a rotated table whose text layer is reversed ("hctiwS", "dilavnI")."""
    lowered = line.lower()
    return any(word in lowered for word in REVERSED_VOCABULARY)


def drop_reversed_lines(raw: str) -> tuple[str, int]:
    """Drop reversed lines from a mostly clean page, and the letterless debris (")09(0") that
    sits among them. Returns the kept text and the number of dropped lines."""
    lines = raw.splitlines()
    reversed_at = [i for i, line in enumerate(lines) if is_reversed_line(line)]
    if not reversed_at:
        return raw, 0
    first = reversed_at[0]
    kept: list[str] = []
    dropped = 0
    for i, line in enumerate(lines):
        debris = i >= first and re.search(r"[A-Za-z]{3}", line) is None
        if i in reversed_at or debris:
            dropped += 1
            continue
        kept.append(line)
    return "\n".join(kept), dropped


def has_unpaired_columns(raw: str) -> bool:
    """A table extracted one column at a time: a long run of short lines (codes, then names)."""
    run = 0
    for line in raw.splitlines():
        if 0 < len(line.strip()) <= COLUMN_RUN_LINE_CHARS:
            run += 1
            if run >= COLUMN_RUN_MIN_LINES:
                return True
        else:
            run = 0
    return False


def pdf_chunks(registry: DataRegistry, doc: DocumentInfo, pdf_path: Path) -> tuple[list[Chunk], list[str], list[dict[str, str]]]:
    """Return (chunks, clean page labels, skipped pages with reasons)."""
    from pypdf import PdfReader  # Imported lazily: only the PDF path needs it.

    reader = PdfReader(str(pdf_path))
    label_for_pdf_page = {n: label for label, n in doc.pdf_pages.items()}
    chunks: list[Chunk] = []
    clean: list[str] = []
    skipped: list[dict[str, str]] = []
    for index, page in enumerate(reader.pages, start=1):
        label = label_for_pdf_page.get(index)
        if label is None:
            skipped.append({"page": f"pdf:{index}", "reason": "no_page_label"})
            continue
        try:
            raw = page.extract_text() or ""
        except Exception as exc:  # pypdf raises many exception types on odd pages.
            logger.warning("Text extraction failed on %s: %s", label, exc)
            skipped.append({"page": label, "reason": "extraction_failed"})
            continue
        text = re.sub(r"\s+", " ", raw).strip()
        if "Intentionally Blank" in text or len(text) < 40:
            skipped.append({"page": label, "reason": "blank"})
            continue
        if is_scrambled(raw):
            skipped.append({"page": label, "reason": "scrambled_text_layer"})
            continue
        if has_unpaired_columns(raw):
            skipped.append({"page": label, "reason": "table_layout_unpaired"})
            continue
        kept_raw, dropped = drop_reversed_lines(raw)
        if dropped:
            skipped.append({"page": label, "reason": "reversed_lines_dropped"})
            text = re.sub(r"\s+", " ", kept_raw).strip()
        clean.append(label)
        citation = CitationRef(
            doc_id=doc.doc_id,
            page=label,
            section=registry.section_for_page(doc.doc_id, label),
            pdf_page=index,
        )
        chunks.append(
            _make(
                chunk_id=f"page:{label}",
                doc=doc,
                citation=citation,
                title=f"{doc.title}, page {label}",
                text=text,
                kind="page_text",
                source_kind="pdf_text",
            )
        )
    return chunks, clean, skipped


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 16), b""):
            digest.update(block)
    return digest.hexdigest()


# ------------------------------------------------------------------ build


def source_paths(data_dir: Path, verification_log: Path) -> list[Path]:
    return [
        data_dir / "error_codes" / "error_codes.json",
        data_dir / "components" / "components.json",
        data_dir / "machine_states.json",
        *sorted((data_dir / "repair_procedures").glob("*.json")),
        verification_log,
    ]


def pdf_path_for(registry: DataRegistry, doc: DocumentInfo) -> Path:
    return registry.data_dir / "documentation" / doc.local_filename


def sources_fingerprint(registry: DataRegistry, verification_log: Path, use_pdf: bool) -> str:
    digest = hashlib.sha256(f"builder:{BUILDER_VERSION}".encode())
    for path in source_paths(registry.data_dir, verification_log):
        digest.update(path.name.encode())
        digest.update(path.read_bytes())
    for doc_id in registry.doc_ids:
        pdf = pdf_path_for(registry, registry.documents[doc_id])
        state = _sha256_file(pdf) if use_pdf and pdf.is_file() else "no_pdf"
        digest.update(f"{doc_id}:{state}".encode())
    return digest.hexdigest()


SCHEMA_SQL = """
CREATE TABLE chunks (
    chunk_id TEXT PRIMARY KEY,
    doc_id TEXT NOT NULL,
    title TEXT NOT NULL,
    version TEXT NOT NULL,
    page TEXT NOT NULL,
    pdf_page INTEGER,
    section TEXT NOT NULL,
    machine_model TEXT NOT NULL,
    codes TEXT NOT NULL,
    component_ids TEXT NOT NULL,
    kind TEXT NOT NULL,
    source_kind TEXT NOT NULL,
    text TEXT NOT NULL,
    tags TEXT NOT NULL
);
CREATE TABLE chunk_codes (chunk_id TEXT NOT NULL, code TEXT NOT NULL);
CREATE INDEX chunk_codes_code ON chunk_codes(code);
CREATE TABLE chunk_components (chunk_id TEXT NOT NULL, component_id TEXT NOT NULL);
CREATE INDEX chunk_components_id ON chunk_components(component_id);
CREATE TABLE chunk_tags (chunk_id TEXT NOT NULL, tag TEXT NOT NULL);
CREATE INDEX chunk_tags_tag ON chunk_tags(tag);
CREATE VIRTUAL TABLE chunks_fts USING fts5(chunk_id UNINDEXED, title, text, tokenize='porter unicode61');
CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""


_COMPONENT_ID_IN_TEXT = re.compile(r"\(?\b[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(?:\.[0-9]{2})?\b\)?")


def fts_text(text: str) -> str:
    """Text for full-text search: component ids are matched exactly elsewhere, so they are
    removed here (their tokens would otherwise swamp the ranking)."""
    return re.sub(r"\s+", " ", _COMPONENT_ID_IN_TEXT.sub(" ", text)).strip()


def write_index(path: Path, chunks: Sequence[Chunk], metadata: dict[str, Any]) -> None:
    """Write the index atomically (temp file in the same folder, then rename)."""
    ids = [c.chunk_id for c in chunks]
    if len(ids) != len(set(ids)):
        dupes = sorted({i for i in ids if ids.count(i) > 1})
        raise IndexBuildError(f"Duplicate chunk ids: {dupes}")
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=str(path.parent))
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        tmp.unlink()
        conn = sqlite3.connect(str(tmp))
        try:
            conn.executescript(SCHEMA_SQL)
            for c in chunks:
                conn.execute(
                    "INSERT INTO chunks VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        c.chunk_id,
                        c.doc_id,
                        c.title,
                        c.version,
                        c.page,
                        c.pdf_page,
                        c.section,
                        c.machine_model,
                        json.dumps(list(c.codes)),
                        json.dumps(list(c.component_ids)),
                        c.kind,
                        c.source_kind,
                        c.text,
                        json.dumps(list(c.tags)),
                    ),
                )
                conn.executemany("INSERT INTO chunk_codes VALUES (?,?)", [(c.chunk_id, code) for code in c.codes])
                conn.executemany(
                    "INSERT INTO chunk_components VALUES (?,?)", [(c.chunk_id, cid) for cid in c.component_ids]
                )
                conn.executemany("INSERT INTO chunk_tags VALUES (?,?)", [(c.chunk_id, tag) for tag in c.tags])
                conn.execute("INSERT INTO chunks_fts VALUES (?,?,?)", (c.chunk_id, c.title, fts_text(c.text)))
            conn.executemany(
                "INSERT INTO metadata VALUES (?,?)", [(key, json.dumps(value)) for key, value in metadata.items()]
            )
            conn.commit()
        finally:
            conn.close()
        os.replace(tmp, path)
    except BaseException:
        if tmp.exists():
            tmp.unlink()
        raise


def build_index(
    out: Path,
    registry: DataRegistry,
    verification_log: Path,
    use_pdf: bool = True,
) -> BuildReport:
    chunks: list[Chunk] = registry_chunks(registry)
    log_text = verification_log.read_text(encoding="utf-8")
    pdf_text_pages: list[str] = []
    skipped: list[dict[str, str]] = []
    pdf_present = False
    pdf_notes: dict[str, str] = {}
    for doc_id in registry.doc_ids:
        doc = registry.documents[doc_id]
        if doc_id != registry.primary_doc_id:
            # Other documents (error_codes.json other_documents) are indexed through the data that cites them;
            # the verification log and the page-text pass cover the primary document only.
            pdf_notes[doc_id] = "cited_only"
            continue
        chunks.extend(verification_log_chunks(registry, log_text, doc_id))
        pdf = pdf_path_for(registry, doc)
        if not use_pdf:
            pdf_notes[doc_id] = "disabled"
            continue
        if not pdf.is_file():
            pdf_notes[doc_id] = "absent"
            logger.info("PDF %s absent; building without page text", pdf)
            continue
        digest = _sha256_file(pdf)
        if digest != doc.version:
            # A different revision was not verified (docs/VERIFICATION_LOG.md): skip its text.
            pdf_notes[doc_id] = "sha256_mismatch"
            logger.warning("PDF %s sha256 %s does not match the verified %s; text skipped", pdf, digest, doc.version)
            continue
        pdf_present = True
        pdf_notes[doc_id] = "used"
        page_chunks, clean, skipped_pages = pdf_chunks(registry, doc, pdf)
        chunks.extend(page_chunks)
        pdf_text_pages.extend(clean)
        skipped.extend(skipped_pages)

    metadata: dict[str, Any] = {
        "builder_version": BUILDER_VERSION,
        "sources_fingerprint": sources_fingerprint(registry, verification_log, use_pdf),
        "use_pdf": use_pdf,
        "pdf_status": pdf_notes,
        "pdf_text_pages": pdf_text_pages,
        "skipped_pages": skipped,
        "documents": registry.doc_ids,
        "chunk_count": len(chunks),
    }
    write_index(out, chunks, metadata)
    logger.info("Index written to %s: %d chunks, %d PDF text pages", out, len(chunks), len(pdf_text_pages))
    return BuildReport(
        path=out,
        chunk_count=len(chunks),
        pdf_present=pdf_present,
        pdf_text_pages=pdf_text_pages,
        skipped_pages=skipped,
    )


def read_metadata(path: Path) -> dict[str, Any]:
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        rows = conn.execute("SELECT key, value FROM metadata").fetchall()
    finally:
        conn.close()
    return {str(k): json.loads(v) for k, v in rows}


def index_is_current(path: Path, registry: DataRegistry, verification_log: Path, use_pdf: bool = True) -> bool:
    if not path.is_file():
        return False
    try:
        meta = read_metadata(path)
    except sqlite3.Error:
        return False
    return meta.get("sources_fingerprint") == sources_fingerprint(registry, verification_log, use_pdf)


def ensure_index(path: Path, registry: DataRegistry, verification_log: Path, use_pdf: bool = True) -> None:
    """Build the index if it is missing or its sources changed."""
    if index_is_current(path, registry, verification_log, use_pdf):
        return
    logger.info("Index %s missing or stale; building", path)
    build_index(path, registry, verification_log, use_pdf=use_pdf)


def main(argv: Sequence[str] | None = None) -> int:
    settings = Settings.from_env()
    parser = argparse.ArgumentParser(description="Build the BowlingSim2027 documentation chunk index.")
    parser.add_argument("--out", type=Path, default=settings.index_path, help="SQLite output path")
    parser.add_argument("--no-pdf", action="store_true", help="index only the verified data, no PDF page text")
    parser.add_argument("--data-dir", type=Path, default=settings.data_dir, help="shared data directory")
    parser.add_argument(
        "--verification-log", type=Path, default=settings.verification_log_path, help="docs/VERIFICATION_LOG.md"
    )
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    try:
        registry = DataRegistry(args.data_dir)
        report = build_index(args.out, registry, args.verification_log, use_pdf=not args.no_pdf)
    except (IndexBuildError, OSError, ValueError) as exc:
        logger.error("Index build failed: %s", exc)
        return 1
    print(
        json.dumps(
            {
                "out": str(report.path),
                "chunks": report.chunk_count,
                "pdf_text_pages": report.pdf_text_pages,
                "skipped_pages": report.skipped_pages,
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
