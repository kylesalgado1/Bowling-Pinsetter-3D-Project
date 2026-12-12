"""Read-only loaders for the shared data registry in ``data/``.

This module only reads verified data (components, error codes, repair
procedures, machine states, documents). It contains no simulation logic:
Godot is authoritative for machine state, diagnostics and repair validation.
"""

from __future__ import annotations

import json
import logging
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from backend.diagnostics.fault_facts import FaultFacts

logger = logging.getLogger("bowlingsim.backend.registry")

PAGE_LABEL_RE = re.compile(r"^([0-9]+)-([0-9]+)$")
_LETTER_CODES = re.compile(r"(?<![A-Za-z0-9])(P0|J1|J2|EL|EJ|BA)(?![A-Za-z0-9])")
_LOWER_CODES = re.compile(r"(?<![a-z0-9])(p0|j1|j2)(?![a-z0-9])")
# "el", "ej" and "ba" typed in lower case count only next to a word that marks them as a code.
_LOWER_WORD_CODES = re.compile(
    r"\b(?:codes?|errors?|err|mean\w*|about|displays?|displaying|shows?|showing|says|reads)\s+[\"']?(el|ej|ba)[\"']?(?![a-z0-9])"
    r"|(?<![a-z0-9])[\"']?(el|ej|ba)[\"']?\s+(?:codes?|errors?|mean\w*)\b"
)
# "code 61", "error 1" (zero-padded to "01"), "code: 61", "code #61", and lists such as "codes 61 and 62".
_NUMERIC_CODES = re.compile(r"\b(?:code|error|err)s?\s*[:#]?\s*([0-9]{1,2})(?![0-9\-.:/][0-9]|[0-9])", re.IGNORECASE)
_NUMERIC_LIST_ITEM = re.compile(r"\s*(?:,|/|&|\band\b|\bor\b)\s*(?:#\s*)?([0-9]{1,2})(?![0-9\-.:/][0-9]|[0-9])", re.IGNORECASE)
# A bare two-digit number the player reads off the display ("What does 61 mean?", "the display
# shows 92"). Page labels ("6-12") and decimals never match.
_BARE_NUMERIC_CODES = re.compile(
    r"\b(?:shows?|showing|shown|displays?|displaying|displayed|reads|says|flash\w*)\s+(?:a\s+|an\s+|the\s+)?[\"']?"
    r"([0-9]{2})(?![0-9\-.:/]?[0-9])"
    r"|(?:\bwhat\s+(?:does|is)|\bexplain)\s+[\"']?([0-9]{2})(?![0-9\-.:/]?[0-9])"
    r"|(?<![0-9\-.:/])\b([0-9]{2})[\"']?\s+(?:means?|meaning|codes?|errors?)\b",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class CitationRef:
    doc_id: str
    page: str
    section: str
    pdf_page: int | None

    @staticmethod
    def from_json(raw: Any) -> CitationRef | None:
        """Return a citation, or ``None`` for ``"gameplay_assumption"``/unverified provenance."""
        if not isinstance(raw, dict):
            return None
        doc_id = raw.get("doc_id")
        page = raw.get("page")
        section = raw.get("section")
        if not isinstance(doc_id, str) or not isinstance(page, str) or not isinstance(section, str):
            return None
        pdf_page_raw = raw.get("pdf_page")
        pdf_page = pdf_page_raw if isinstance(pdf_page_raw, int) and pdf_page_raw >= 1 else None
        return CitationRef(doc_id=doc_id, page=page, section=section, pdf_page=pdf_page)

    def as_dict(self) -> dict[str, str | int]:
        out: dict[str, str | int] = {"doc_id": self.doc_id, "page": self.page, "section": self.section}
        if self.pdf_page is not None:
            out["pdf_page"] = self.pdf_page
        return out


@dataclass(frozen=True)
class ComponentInfo:
    component_id: str
    display_name: str
    subsystem: str
    parent_id: str | None
    kind: str
    status: str
    doc_refs: tuple[CitationRef, ...]


@dataclass(frozen=True)
class CauseInfo:
    code: str
    cause_id: str
    description: str
    component_ids: tuple[str, ...]
    manual_items: tuple[int, ...]
    repair_procedure_id: str | None


@dataclass(frozen=True)
class Predicate:
    """A flat ``{component_id, field, op, value}`` predicate (composites are not flattened)."""

    component_id: str
    field: str
    op: str
    value: str | float | bool


@dataclass(frozen=True)
class ErrorCodeInfo:
    code: str
    standard_code: str | None
    extended_code: str
    title: str
    type: str
    machine_model: str
    source: CitationRef
    causes: tuple[CauseInfo, ...]
    sensor_conditions: tuple[Predicate, ...]
    verification_conditions: tuple[Predicate, ...]
    repair_procedure_ids: tuple[str, ...]
    doc_refs: tuple[CitationRef, ...]


@dataclass(frozen=True)
class StepInfo:
    procedure_id: str
    step_id: str
    order: int
    description: str
    tool: str | None
    target_component_id: str
    interaction_type: str
    source: CitationRef


@dataclass(frozen=True)
class ProcedureInfo:
    code: str
    procedure_id: str
    cause_id: str
    title: str
    steps: tuple[StepInfo, ...]
    source: CitationRef


@dataclass(frozen=True)
class DocumentInfo:
    doc_id: str
    title: str
    version: str
    part_number: str
    local_filename: str
    page_count: int
    page_labels: frozenset[str]
    page_sections: dict[str, str]
    pdf_pages: dict[str, int]


def _load_json(path: Path) -> Any:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def _predicates(raw: Any) -> tuple[Predicate, ...]:
    out: list[Predicate] = []
    if isinstance(raw, list):
        for item in raw:
            if isinstance(item, dict) and {"component_id", "field", "op", "value"} <= item.keys():
                out.append(
                    Predicate(
                        component_id=str(item["component_id"]),
                        field=str(item["field"]),
                        op=str(item["op"]),
                        value=item["value"],
                    )
                )
    return tuple(out)


def _walk_citations(node: Any) -> list[CitationRef]:
    found: list[CitationRef] = []
    if isinstance(node, dict):
        citation = CitationRef.from_json(node)
        if citation is not None:
            found.append(citation)
        for value in node.values():
            found.extend(_walk_citations(value))
    elif isinstance(node, list):
        for item in node:
            found.extend(_walk_citations(item))
    return found


class DataRegistry:
    """Immutable view of the verified data files."""

    def __init__(self, data_dir: Path) -> None:
        self.data_dir: Path = data_dir
        self.components: dict[str, ComponentInfo] = {}
        self.error_codes: dict[str, ErrorCodeInfo] = {}
        self.procedures: dict[str, ProcedureInfo] = {}
        self.documents: dict[str, DocumentInfo] = {}
        # error_codes.json "document": the troubleshooting manual the verification log and PDF page text cover
        self.primary_doc_id: str = ""
        self.machine_states: dict[str, Any] = {}
        self._load()
        # Source-tagged facts (Track 1, data/documentation/fault_facts.json); empty if absent.
        self.fault_facts: FaultFacts = FaultFacts.load(data_dir)

    # ------------------------------------------------------------------ load

    def _load(self) -> None:
        components_raw = _load_json(self.data_dir / "components" / "components.json")
        codes_raw = _load_json(self.data_dir / "error_codes" / "error_codes.json")
        self.machine_states = _load_json(self.data_dir / "machine_states.json")
        procedure_files = sorted((self.data_dir / "repair_procedures").glob("*.json"))
        procedures_raw = [_load_json(path) for path in procedure_files]

        for item in components_raw.get("components", []):
            refs = tuple(c for c in (CitationRef.from_json(r) for r in item.get("doc_refs", [])) if c is not None)
            info = ComponentInfo(
                component_id=item["id"],
                display_name=item.get("display_name", item["id"]),
                subsystem=item.get("subsystem", ""),
                parent_id=item.get("parent_id"),
                kind=item.get("kind", ""),
                status=item.get("status", ""),
                doc_refs=refs,
            )
            self.components[info.component_id] = info

        for item in codes_raw.get("codes", []):
            source = CitationRef.from_json(item.get("source"))
            if source is None:
                logger.warning("Error code %s has no citation; skipped", item.get("code"))
                continue
            code = str(item["code"])
            causes = tuple(
                CauseInfo(
                    code=code,
                    cause_id=c["cause_id"],
                    description=c.get("description", ""),
                    component_ids=tuple(c.get("component_ids", [])),
                    manual_items=tuple(int(n) for n in c.get("manual_items", [])),
                    repair_procedure_id=c.get("repair_procedure_id"),
                )
                for c in item.get("causes", [])
            )
            refs = tuple(c for c in (CitationRef.from_json(r) for r in item.get("doc_refs", [])) if c is not None)
            self.error_codes[code] = ErrorCodeInfo(
                code=code,
                standard_code=item.get("standard_code"),
                extended_code=item.get("extended_code", ""),
                title=item.get("title", ""),
                type=item.get("type", ""),
                machine_model=item.get("machine_model", ""),
                source=source,
                causes=causes,
                sensor_conditions=_predicates(item.get("sensor_conditions")),
                verification_conditions=_predicates(item.get("verification_conditions")),
                repair_procedure_ids=tuple(item.get("repair_procedure_ids", [])),
                doc_refs=refs,
            )

        for file_raw in procedures_raw:
            code = str(file_raw.get("code", ""))
            for proc in file_raw.get("procedures", []):
                proc_source = CitationRef.from_json(proc.get("source"))
                steps: list[StepInfo] = []
                for step in proc.get("steps", []):
                    step_source = CitationRef.from_json(step.get("source")) or proc_source
                    if step_source is None:
                        logger.warning("Step %s has no citation; skipped", step.get("step_id"))
                        continue
                    steps.append(
                        StepInfo(
                            procedure_id=proc["procedure_id"],
                            step_id=step["step_id"],
                            order=int(step.get("order", 0)),
                            description=step.get("description", ""),
                            tool=step.get("tool"),
                            target_component_id=step["target_component_id"],
                            interaction_type=step.get("interaction_type", ""),
                            source=step_source,
                        )
                    )
                if proc_source is None:
                    logger.warning("Procedure %s has no citation; skipped", proc.get("procedure_id"))
                    continue
                self.procedures[proc["procedure_id"]] = ProcedureInfo(
                    code=code,
                    procedure_id=proc["procedure_id"],
                    cause_id=proc.get("cause_id", ""),
                    title=proc.get("title", ""),
                    steps=tuple(steps),
                    source=proc_source,
                )

        all_citations = (
            _walk_citations(components_raw)
            + _walk_citations(codes_raw)
            + _walk_citations(self.machine_states)
            + _walk_citations(procedures_raw)
        )
        primary = codes_raw.get("document")
        if isinstance(primary, dict) and isinstance(primary.get("doc_id"), str):
            self.primary_doc_id = primary["doc_id"]
        documents = [primary, *codes_raw.get("other_documents", [])]
        for document in documents:
            if isinstance(document, dict) and isinstance(document.get("doc_id"), str):
                self.documents[document["doc_id"]] = self._document_info(document, all_citations)

    @staticmethod
    def _document_info(document: dict[str, Any], citations: list[CitationRef]) -> DocumentInfo:
        doc_id: str = document["doc_id"]
        page_count = int(document.get("page_count", 0))
        cited = [c for c in citations if c.doc_id == doc_id]
        labels: set[str] = {c.page for c in cited}
        sections: dict[str, str] = {}
        pdf_pages: dict[str, int] = {}
        for c in cited:
            sections.setdefault(c.page, c.section)
            if c.pdf_page is not None:
                pdf_pages.setdefault(c.page, c.pdf_page)
        # The cited labels show the manual's numbering: printed label "<section>-N"
        # is PDF page N (docs/VERIFICATION_LOG.md, "Page labels"). When every cited
        # label shares one section prefix and agrees with that rule, every page of
        # the file gets a label.
        prefixes = {m.group(1) for m in (PAGE_LABEL_RE.match(p) for p in labels) if m is not None}
        consistent = all(
            PAGE_LABEL_RE.match(label) is not None and int(label.split("-")[1]) == pdf
            for label, pdf in pdf_pages.items()
        )
        # A manual numbered 1..N straight through (the GS-X Operation Manual): every cited
        # label is a plain number equal to its PDF page, so every page gets its number.
        plain = bool(pdf_pages) and all(label.isdigit() and int(label) == pdf for label, pdf in pdf_pages.items())
        if plain and all(label.isdigit() for label in labels) and page_count > 0:
            for n in range(1, page_count + 1):
                labels.add(str(n))
                pdf_pages.setdefault(str(n), n)
        if len(prefixes) == 1 and consistent and page_count > 0:
            prefix = next(iter(prefixes))
            for n in range(1, page_count + 1):
                label = f"{prefix}-{n}"
                labels.add(label)
                pdf_pages.setdefault(label, n)
        local_path = str(document.get("local_path", f"{doc_id}.pdf"))
        return DocumentInfo(
            doc_id=doc_id,
            title=str(document.get("title", doc_id)),
            version=str(document.get("sha256", document.get("part_number", ""))),
            part_number=str(document.get("part_number", "")),
            local_filename=Path(local_path).name,
            page_count=page_count,
            page_labels=frozenset(labels),
            page_sections=sections,
            pdf_pages=pdf_pages,
        )

    # --------------------------------------------------------------- queries

    def has_component(self, component_id: str) -> bool:
        return component_id in self.components

    def display_name(self, component_id: str) -> str:
        info = self.components.get(component_id)
        return info.display_name if info is not None else component_id

    def cause(self, code: str, cause_id: str) -> CauseInfo | None:
        info = self.error_codes.get(code)
        if info is None:
            return None
        for cause in info.causes:
            if cause.cause_id == cause_id:
                return cause
        return None

    def procedures_for_code(self, code: str) -> list[ProcedureInfo]:
        return [p for p in self.procedures.values() if p.code == code]

    def procedures_for_cause(self, code: str, cause_id: str) -> list[ProcedureInfo]:
        return [p for p in self.procedures.values() if p.code == code and p.cause_id == cause_id]

    def step_ids_for_code(self, code: str) -> frozenset[str]:
        return frozenset(s.step_id for p in self.procedures_for_code(code) for s in p.steps)

    def is_valid_doc_page(self, doc_id: str, page: str) -> bool:
        doc = self.documents.get(doc_id)
        return doc is not None and page in doc.page_labels

    def section_for_page(self, doc_id: str, page: str) -> str:
        doc = self.documents.get(doc_id)
        if doc is None:
            return doc_id
        return doc.page_sections.get(page, doc.title)

    @staticmethod
    def _keyword_numeric_codes(text: str) -> list[str]:
        found: list[str] = []
        for match in _NUMERIC_CODES.finditer(text):
            found.append(match.group(1).zfill(2))
            end = match.end()
            while True:
                item = _NUMERIC_LIST_ITEM.match(text, end)
                if item is None:
                    break
                found.append(item.group(1).zfill(2))
                end = item.end()
        return found

    @staticmethod
    def _strict_code_candidates(text: str) -> list[str]:
        """Code-like tokens written unambiguously: letter codes as printed (J1, EL, BA), lower-case
        p0/j1/j2, and numbers right after "code"/"error" ("code 61", "error 1", "codes 61 and 62")."""
        found = _LETTER_CODES.findall(text) + [m.upper() for m in _LOWER_CODES.findall(text)]
        found += DataRegistry._keyword_numeric_codes(text)
        return list(dict.fromkeys(found))

    @staticmethod
    def _question_code_candidates(text: str) -> list[str]:
        """Code-like tokens in a player's question: the strict forms plus lower-case el/ej/ba next
        to a code word, and bare two-digit numbers read off the display ("What does 61 mean?")."""
        found = DataRegistry._strict_code_candidates(text)
        lowered = text.lower()
        for match in _LOWER_WORD_CODES.finditer(lowered):
            found.append((match.group(1) or match.group(2)).upper())
        for match in _BARE_NUMERIC_CODES.finditer(text):
            found.append(next(g for g in match.groups() if g))
        return list(dict.fromkeys(found))

    def codes_in_text(self, text: str) -> list[str]:
        """Registry error codes a player's question names (see ``_question_code_candidates``)."""
        return [code for code in self._question_code_candidates(text) if code in self.error_codes]

    def unknown_codes_in_text(self, text: str) -> list[str]:
        """Code-like tokens in a question that are not codes of the registry ("code 99")."""
        return [code for code in self._question_code_candidates(text) if code not in self.error_codes]

    def codes_in_statement(self, text: str) -> list[str]:
        """Registry error codes an answer statement names, matched strictly so page labels
        ("6-12"), step numbers and pin counts in prose are never taken for codes."""
        return [code for code in self._strict_code_candidates(text) if code in self.error_codes]

    def switch_component(self, switch_id: str) -> str | None:
        for sw in self.machine_states.get("switches", []):
            if str(sw.get("switch_id", "")).lower() == switch_id.lower():
                return str(sw["component_id"])
        return None

    def switch_id_for(self, component_id: str) -> str | None:
        for sw in self.machine_states.get("switches", []):
            if sw.get("component_id") == component_id:
                return str(sw["switch_id"])
        return None

    @staticmethod
    def _switch_pattern(switch_id: str) -> re.Pattern[str]:
        """How a text names a switch by its manual id.

        Multi-letter ids (TS1, SM, OOR) match case-insensitively, alone or next to "switch".
        One-letter ids must be written as the manual writes them: "switch A", "switch \"A\"",
        "\"A\" switch" or "the A switch". Lower-case "a" is never taken for Switch A: "a switch"
        and "is the switch a problem" use the English article. Other one-letter ids may also be
        typed in lower case after "switch" ("switch b").
        """
        sid = switch_id.lower()
        if len(sid) > 1:
            escaped = re.escape(sid)
            return re.compile(
                rf"\bswitch\s+\"?{escaped}\"?(?![a-z0-9])|(?<![a-z0-9])\"?{escaped}\"?\s+switch\b|\b{escaped}\b",
                re.IGNORECASE,
            )
        upper = re.escape(sid.upper())
        after = rf"[{upper}]" if sid == "a" else rf"[{upper}{re.escape(sid)}]"
        return re.compile(
            rf"\b(?i:switch)\s+\"?{after}\"?(?![A-Za-z0-9])"
            rf"|(?<![A-Za-z0-9])\"{upper}\"\s+(?i:switch)\b"
            rf"|\b(?i:the)\s+{upper}\s+(?i:switch)\b"
        )

    def components_in_text(self, text: str, specific_only: bool = False) -> list[str]:
        """Component ids a free-text question names, most specific first.

        Switches match by their manual id ("switch A", "TS1"); other components by id or display
        name (at least 4 characters). With ``specific_only`` a single-word name ("lane",
        "approach", "pit") does not count, so ordinary prose is not taken for a component.
        """
        lowered = text.lower()
        found: list[tuple[int, str]] = []
        for sw in self.machine_states.get("switches", []):
            if self._switch_pattern(str(sw["switch_id"])).search(text):
                found.append((100, str(sw["component_id"])))
        for comp in self.components.values():
            display = comp.display_name.lower()
            singular = display[:-1] if display.endswith("s") else display
            # Display names alone are often generic ("Pin holder swing shafts"); the
            # last words of the name are also accepted ("swing shaft").
            tail = " ".join(singular.split()[-2:])
            for name in (display, singular, tail, comp.component_id):
                if len(name) < 4 or (specific_only and name != comp.component_id and len(name.split()) < 2):
                    continue
                if re.search(rf"(?<![a-z0-9]){re.escape(name)}(?![a-z0-9])", lowered):
                    found.append((len(name), comp.component_id))
        ordered = sorted(found, key=lambda item: (-item[0], item[1]))
        return list(dict.fromkeys(cid for _, cid in ordered))

    def state_kind(self, state_id: str) -> str | None:
        """The ``kind`` of a machine state (operating, stopped, clearing, ...), or ``None``."""
        for state in self.machine_states.get("states", []):
            if state.get("state_id") == state_id:
                kind = state.get("kind")
                return str(kind) if kind is not None else None
        return None

    @property
    def doc_ids(self) -> list[str]:
        return sorted(self.documents)
