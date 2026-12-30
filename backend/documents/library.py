"""Turns one manual into the passages that are stored: what each is about, and for which machines.

Two kinds of text meet here. Most passages are read from the PDF. Fourteen pages of the troubleshooting
guide keep their words back to front, so nothing on them can be read by a program. Their tables were
copied by hand and checked against the printed pages (docs/VERIFICATION_LOG.md), and those copies stand
in for them.
"""

from __future__ import annotations

import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from pathlib import Path

from backend.diagnostics.registry import DataRegistry, DocumentInfo, ErrorCodeInfo
from backend.documents.extract import Page, read_pages
from backend.documents.passages import Passage, code_heading, passages, problem_heading
from backend.documents.vocabulary import Vocabulary, codes_in_table, codes_named, plain
from backend.retrieval.build_index import verification_log_chunks

# The four simulated machines (backend/db/migrate.py, MACHINE).
SIMULATED_MODEL = "GS-X"
# The GS-X begins with this machine series: "GS-X Frame Assembly (424 and Above)", parts catalog p.4H.
FIRST_GSX_SERIES = 424
TROUBLESHOOTING = "GS-TS-47-902739-000"

_THIS_MODEL = re.compile(r"\bGS ?-? ?X\b|\bnexgen\b", re.IGNORECASE)
_OTHER_MODEL = re.compile(r"\bGS ?-? ?\d\d\b", re.IGNORECASE)
# "GS Electronics Boxes" (parts catalog p.10M) follow the Consolidated Electronics. The same assembly
# for the Nexgen Controller has a page of its own (p.16M).
_OLD_ELECTRONICS = re.compile(r"\bsilver box|\bred box|\bconsolidated|\bGS electronics box", re.IGNORECASE)
_UP_TO = re.compile(r"series\s+(?:\d+\s+(?:through|to|-)\s+)?(\d+)(\s+and\s+(?:below|prior|above|later))?", re.IGNORECASE)


@dataclass(frozen=True)
class Record:
    """One row of document_chunks."""

    chunk_id: str
    document_id: str
    revision: str
    page: str
    pdf_page: int
    section: str
    heading: str
    machine_model: str
    kind: str
    # "pdf_text", or "checked_copy" for a page that was copied by hand.
    source_kind: str
    component_ids: tuple[str, ...]
    error_codes: tuple[str, ...]
    tags: tuple[str, ...]
    body: str

    @property
    def title(self) -> str:
        return " › ".join(part for part in (self.section, self.heading) if part)


def leaves_out_gsx(words: str) -> bool:
    """Whether a heading or a question names only machines or electronics other than the GS-X with its
    Nexgen Controller, such as "GS-96 and Below", "Series 43 through 207" or "Silver Box"."""
    words = plain(words)
    if re.search(r"\bpre[- ]GS-?X\b", words, re.IGNORECASE):
        return True
    if _THIS_MODEL.search(words):
        return False
    if _OTHER_MODEL.search(words) or _OLD_ELECTRONICS.search(words):
        return True
    last = _UP_TO.search(words)
    # "Series 443 and Above" has no last series. "Series 442 and Prior" still holds the first GS-X.
    return last is not None and not re.search("above|later", (last.group(2) or "").lower()) and int(last.group(1)) < FIRST_GSX_SERIES


def _machines(passage: Passage, title_model: str) -> tuple[str, bool]:
    """The machines a passage is for, and whether the GS-X is among them. The innermost heading that
    names a machine decides, then the section, then the title of the manual."""
    for words in [*reversed(passage.heading.split(" › ")), passage.section]:
        if leaves_out_gsx(words):
            return words, False
        if _THIS_MODEL.search(words):
            return SIMULATED_MODEL if "nexgen" not in words.lower() else title_model, True
    return title_model, True


def records(document: DocumentInfo, title_model: str, revision: str, found: Iterable[tuple[Passage, str]], vocabulary: Vocabulary) -> list[Record]:
    """Passages with their source, as rows. They are numbered page by page."""
    rows: list[Record] = []
    count: dict[str, int] = {}
    for passage, source_kind in found:
        label = passage.page.label
        count[label] = count.get(label, 0) + 1
        caption = passage.body.split("\n", 1)[0] if passage.kind in ("figure", "table") else ""
        about = vocabulary.about([caption, *reversed(passage.heading.split(" › "))])
        machines, ours = _machines(passage, title_model)
        codes = [*passage.codes, *(codes_in_table(passage.body.split("\n")) if passage.kind == "table" else []), *codes_named(passage.body)]
        rows.append(Record(
            chunk_id=f"{document.doc_id}/{label}/{count[label]}", document_id=document.doc_id, revision=passage.page.edition or revision, page=label,
            pdf_page=passage.page.pdf_page, section=passage.section, heading=passage.heading, machine_model=machines, kind=passage.kind,
            source_kind=source_kind, component_ids=tuple(dict.fromkeys([*about, *vocabulary.component_ids(passage.body)])),
            error_codes=tuple(dict.fromkeys(codes)), body=passage.body,
            tags=(*(f"about:{cid}" for cid in about), *([] if ours else [f"not_for:{SIMULATED_MODEL}"])),
        ))
    return rows


def display_text(code: ErrorCodeInfo) -> str:
    """What Table 6-1 prints beside a code. The registry's own titles say more than the table does."""
    switch = re.match(r"^([A-Z]+?)\s?(Found|Ntfnd)$", code.extended_code)
    if switch:
        name = "SW. OOR" if switch.group(1) == "OOR" else f"Switch {switch.group(1)}"
        return f"{name} is Not Expected But Found" if switch.group(2) == "Found" else f"{name} Expected But Not Found"
    if code.code.isdigit():
        number = int(code.code)
        if number <= 10:
            return f"Pin Loading Time Out Pin {number}"
        return f"#{number - 50 or 10} Pin Not Detected in Diagnostics" if number < 60 else f"Invalid Machine State {number - 90}"
    return {"P0": "Out-of-Range", "EJ": "Elevator Jam", "EL": "Pin Count Switch Shorted for 5 Seconds", "J1": "Jam Switch TS1",
            "J2": "Jam Switch TS2 (Tower)", "BA": "Accelerator Motor (overload)"}[code.code]


def checked_copies(registry: DataRegistry, log_text: str) -> list[Passage]:
    """The tables of the troubleshooting guide that were copied by hand: error codes and problems."""
    document = registry.documents[TROUBLESHOOTING]

    def page(label: str) -> Page:
        return Page(document.pdf_pages.get(label) or int(label.split("-")[1]), label, "Section 6: Troubleshooting", "", ())

    found: list[Passage] = []
    order = ["P0", *(c for c in registry.error_codes if c.isdigit()), "EJ", "EL", "J1", "J2", "BA"]
    codes = [registry.error_codes[c] for c in order]
    for part in (codes[:16], codes[16:32], codes[32:]):
        rows = "\n".join(f"{c.standard_code or '—'} | {c.extended_code} | {display_text(c)}" for c in part)
        found.append(Passage(page("6-5"), page("6-5").section, "Pinsetter Clearing Procedure After Stop", "table",
                             f"Table 6-1. Error Display\nStd. Code | Extended Code\n{rows}", tuple(c.code for c in part)))
    # The ten loading codes share their causes, and so do the codes of one invalid state table.
    entries: dict[tuple[str, tuple[str, ...]], list[str]] = {}
    for code in codes:
        causes = tuple(f"{', '.join(map(str, cause.manual_items)) or '•'}. {cause.description}" for cause in code.causes)
        entries.setdefault((code.source.page, causes), []).append(code.code)
    for (label, causes), group in entries.items():
        names = "\n".join(f"Error code {c} ({registry.error_codes[c].extended_code}): {registry.error_codes[c].title}." for c in group)
        title = registry.error_codes[group[0]].title
        if len(group) > 1:  # Ten pins or six states share one entry.
            title = re.sub(r"^(Pin) \d+|^(Invalid machine state) \d", lambda m: m.group(1) or f"{m.group(2)}s", title)
        found.append(Passage(page(label), page(label).section, f"Error Code Description and Causes › {code_heading(group, title)}",
                             "error_code_table", f"{names}\nPossible causes:\n" + "\n".join(causes), tuple(group)))
    for chunk in verification_log_chunks(registry, log_text, TROUBLESHOOTING):
        if chunk.kind == "problem":
            body = re.sub(r"; (?=cause \d+: )|(?<=\. )(?=cause 1: )", "\n", chunk.text.replace(" (no error code)", ""))
            body = re.sub(r"(?m)^cause ", "Cause ", body)
            found.append(Passage(page(chunk.page), page(chunk.page).section, f"Problem, cause and corrective action › {problem_heading(body)}", "problem", body))
    return sorted(found, key=lambda p: p.page.pdf_page)


def read_document(document: DocumentInfo, path: Path, title_model: str, revision: str, registry: DataRegistry, vocabulary: Vocabulary, log_text: str) -> list[Record]:
    """Every passage of one manual, in the order of its pages."""
    pages: Sequence[Page] = list(read_pages(path))
    found = [(passage, "pdf_text") for passage in passages(pages)]
    if document.doc_id == TROUBLESHOOTING:
        copied = checked_copies(registry, log_text)
        unread = {page.label for page in pages if page.problem}
        found += [(passage, "checked_copy") for passage in copied if passage.page.label in unread]
        found.sort(key=lambda item: item[0].page.pdf_page)
    return records(document, title_model, revision, found, vocabulary)
