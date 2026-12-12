"""Source-tagged fault facts (data/documentation/fault_facts.json, Track 1).

Every fact carries a ``source_tag``:

- ``manual``: an official Brunswick document. Either a located citation
  (``page`` like ``"6-12"`` in the GS manual, ``"2-5"`` in the Operations &
  Service Manual, ``"38"`` in the GS-X Operation Manual, ``"28J"`` in the parts
  catalog) or a manual fact whose page is ``"TODO(UNVERIFIED)"`` (not located;
  none is left after 2026-12-11, the path stays for new facts).
- ``field_experience``: Kyle's field experience, never a manual fact.
- ``inferred``: inferred, not stated in any manual.
- ``generic``: a generic clear flow reused where no specific one is known.
- ``gameplay_assumption``: a simulator design choice.

Unknowns are listed as ``unspecified`` entries: the assistant must say
"unspecified in manual" for them instead of guessing. A missing or unreadable
file gives empty facts, so the core game and the assistant still work.
"""

from __future__ import annotations

import json
import logging
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Literal, cast

logger = logging.getLogger("bowlingsim.backend.diagnostics.fault_facts")

FAULT_FACTS_FILE = Path("documentation") / "fault_facts.json"
SourceTag = Literal["manual", "field_experience", "inferred", "generic", "gameplay_assumption"]
SOURCE_TAGS: tuple[SourceTag, ...] = ("manual", "field_experience", "inferred", "generic", "gameplay_assumption")
UNSPECIFIED_IN_MANUAL = "unspecified in manual"
_PAGE_RE = re.compile(r"^([0-9]+-[0-9]+|[0-9]{1,3}|[0-9]{1,3}[A-Z])$")


@dataclass(frozen=True)
class FaultFact:
    code: str
    fact_id: str
    text: str
    source_tag: SourceTag
    doc_id: str | None
    page: str | None
    section: str | None
    pdf_page: int | None
    note: str | None
    cause_ids: tuple[str, ...] = ()
    variant_ids: tuple[str, ...] = ()
    conflict: str | None = None
    # "fact", or "clear" for a repair / clear instruction (given only with step guidance).
    kind: str = "fact"

    @property
    def is_clear(self) -> bool:
        return self.kind == "clear"

    @property
    def located(self) -> bool:
        """A manual fact with a real page in a known document (citable)."""
        return self.source_tag == "manual" and self.page is not None and bool(_PAGE_RE.match(self.page)) and bool(self.doc_id)

    @property
    def label(self) -> str:
        """How the assistant must introduce this fact."""
        if self.source_tag == "manual":
            if self.located:
                return f"manual ({self.doc_id} p.{self.page})"
            return "manual (page not yet located)"
        return {
            "field_experience": "field experience (not in any manual)",
            "inferred": "inferred (not stated in any manual)",
            "generic": "generic clear flow (no code-specific procedure in the manual)",
            "gameplay_assumption": "simulator assumption (not a Brunswick fact)",
        }[self.source_tag]

    def as_dict(self) -> dict[str, Any]:
        source: dict[str, Any] = {}
        if self.doc_id is not None:
            source["doc_id"] = self.doc_id
        if self.page is not None:
            source["page"] = self.page
        if self.section is not None:
            source["section"] = self.section
        if self.pdf_page is not None:
            source["pdf_page"] = self.pdf_page
        if self.note is not None:
            source["note"] = self.note
        out: dict[str, Any] = {
            "fact_id": self.fact_id,
            "kind": self.kind,
            "text": self.text,
            "source_tag": self.source_tag,
            "label": self.label,
            "source": source,
            "cause_ids": list(self.cause_ids),
            "variant_ids": list(self.variant_ids),
        }
        if self.conflict is not None:
            out["conflict"] = self.conflict
        return out


@dataclass(frozen=True)
class Unspecified:
    code: str
    field_name: str
    text: str


@dataclass(frozen=True)
class CodeFacts:
    code: str
    title: str
    facts: tuple[FaultFact, ...]
    unspecified: tuple[Unspecified, ...]
    clear_flow_tag: str | None = None
    raw: dict[str, Any] = field(default_factory=dict)

    def by_tag(self, tag: SourceTag) -> tuple[FaultFact, ...]:
        return tuple(f for f in self.facts if f.source_tag == tag)


class FaultFacts:
    """Read-only view of fault_facts.json."""

    def __init__(self, codes: dict[str, CodeFacts], aliases: tuple[dict[str, Any], ...] = ()) -> None:
        self.codes: dict[str, CodeFacts] = codes
        self.aliases: tuple[dict[str, Any], ...] = aliases

    def for_code(self, code: str) -> CodeFacts | None:
        return self.codes.get(code)

    @classmethod
    def load(cls, data_dir: Path) -> FaultFacts:
        path = data_dir / FAULT_FACTS_FILE
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            logger.warning("No fault facts file at %s", path)
            return cls({})
        except (OSError, json.JSONDecodeError) as exc:
            logger.error("Fault facts file %s unreadable: %s", path, exc)
            return cls({})
        return cls.from_json(raw)

    @classmethod
    def from_json(cls, raw: Any) -> FaultFacts:
        codes: dict[str, CodeFacts] = {}
        if not isinstance(raw, dict):
            return cls({})
        for code, entry in (raw.get("codes") or {}).items():
            if not isinstance(entry, dict):
                continue
            facts: list[FaultFact] = []
            for item in entry.get("facts", []):
                fact = _fact(str(code), item)
                if fact is not None:
                    facts.append(fact)
            unspecified = tuple(
                Unspecified(code=str(code), field_name=str(u.get("field", "")), text=str(u.get("text", "")))
                for u in entry.get("unspecified", [])
                if isinstance(u, dict) and u.get("text")
            )
            clear_flow = entry.get("clear_flow")
            codes[str(code)] = CodeFacts(
                code=str(code),
                title=str(entry.get("title", "")),
                facts=tuple(facts),
                unspecified=unspecified,
                clear_flow_tag=str(clear_flow.get("source_tag")) if isinstance(clear_flow, dict) else None,
                raw=entry,
            )
        aliases = tuple(a for a in raw.get("aliases", []) if isinstance(a, dict))
        return cls(codes, aliases)


def _fact(code: str, item: Any) -> FaultFact | None:
    if not isinstance(item, dict):
        return None
    tag = item.get("source_tag")
    if tag not in SOURCE_TAGS:
        logger.warning("Fault fact %s:%s has unknown source_tag %r; skipped", code, item.get("fact_id"), tag)
        return None
    source = item.get("source")
    doc_id: str | None = None
    page: str | None = None
    section: str | None = None
    pdf_page: int | None = None
    note: str | None = None
    if isinstance(source, dict):
        doc_id = source.get("doc_id") if isinstance(source.get("doc_id"), str) else None
        page = source.get("page") if isinstance(source.get("page"), str) else None
        section = source.get("section") if isinstance(source.get("section"), str) else None
        pdf_page = source.get("pdf_page") if isinstance(source.get("pdf_page"), int) else None
        note = source.get("note") if isinstance(source.get("note"), str) else None
    if tag != "manual":
        # A non-manual fact never carries a document page (it is not a document citation).
        doc_id, page, section, pdf_page = None, None, None, None
    return FaultFact(
        code=code,
        fact_id=str(item["fact_id"]),
        text=str(item["text"]),
        source_tag=cast(SourceTag, tag),
        doc_id=doc_id,
        page=page,
        section=section,
        pdf_page=pdf_page,
        note=note,
        cause_ids=tuple(str(c) for c in item.get("cause_ids", [])),
        variant_ids=tuple(str(v) for v in item.get("variant_ids", [])),
        conflict=item.get("conflict") if isinstance(item.get("conflict"), str) else None,
        kind="clear" if item.get("kind") == "clear" else "fact",
    )
