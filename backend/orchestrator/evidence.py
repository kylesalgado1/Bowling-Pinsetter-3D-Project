"""What an answer may rest on: numbered pieces of evidence, and the fence around what stays hidden.

The first letter of an id tells where a piece comes from: D a page of a manual, H the recorded
history, L live telemetry, C what the game tells about the machine the player works on, S the
simulator's own data files, B the limits of this assistant.

A page of a manual may name the hidden cause of a fault. The fence shows of it what the player's
assistance level shows elsewhere (SPEC section 19). It takes the level and the causes in play from the
game's filtered snapshot and from nowhere else.
"""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass, field, replace
from functools import lru_cache
from typing import Any, Literal

from backend.assistant.policy import AssistancePolicy
from backend.diagnostics.registry import DataRegistry
from backend.documents.search import Found
from backend.documents.wording import covered, stems
from backend.orchestrator.question import Reading

Source = Literal["document", "history", "live", "context", "simulator", "limits"]
# The title of the note that the search found nothing that clearly fits.
WEAK = "Weak match in the manuals"
# And of the note that a manual the question names was never put into the library.
NO_SUCH_MANUAL = "No such manual"
LETTERS: dict[Source, str] = {"document": "D", "history": "H", "live": "L", "context": "C", "simulator": "S", "limits": "B"}


@dataclass(frozen=True)
class Place:
    """A page that a reader can open."""

    document_id: str
    title: str
    page: str
    pdf_page: int | None
    section: str

    def plain(self) -> dict[str, Any]:
        return {"document_id": self.document_id, "title": self.title, "page": self.page, "pdf_page": self.pdf_page, "section": self.section}


@dataclass(frozen=True)
class Evidence:
    source: Source
    title: str
    text: str
    # Given by number() in the order in which the pieces are handed over.
    id: str = ""
    place: Place | None = None
    codes: frozenset[str] = frozenset()
    parts: frozenset[str] = frozenset()
    # The database tool behind a piece of history, for the reader who wants to check it.
    tool: str = ""
    # How the simulator's own statements are founded: manual, field_experience, inferred, …
    tag: str = ""
    # The error code of its first row: the newest stop, or the most frequent code.
    leads_to: str = ""

    @property
    def documented(self) -> bool:
        return self.place is not None and self.tag in ("", "manual")

    def plain(self) -> dict[str, Any]:
        """What the player gets to see of it: where it comes from, not the whole text."""
        shown: dict[str, Any] = {"id": self.id, "source": self.source, "title": self.title}
        if self.place is not None:
            shown["place"] = self.place.plain()
        if self.tool:
            shown["tool"] = self.tool
        if self.tag:
            shown["tag"] = self.tag
        return shown


def number(pieces: Iterable[Evidence]) -> list[Evidence]:
    """Gives every piece its id."""
    counts: dict[Source, int] = {}
    numbered = []
    for piece in pieces:
        counts[piece.source] = counts.get(piece.source, 0) + 1
        numbered.append(replace(piece, id=f"{LETTERS[piece.source]}{counts[piece.source]}"))
    return numbered


# The entries of the manuals' troubleshooting section are named after what a technician sees.
_ENTRY = re.compile(r"› (Problem \d+\w?\. .+)$")


def symptom_entries(pieces: Iterable[Evidence]) -> list[tuple[Evidence, str]]:
    """The troubleshooting entries that were found, with their names. None of them counts when the whole search was a weak match."""
    pieces = list(pieces)
    if any(piece.title == WEAK for piece in pieces):
        return []
    return [(piece, match.group(1).rstrip(".")) for piece in pieces if piece.place is not None and (match := _ENTRY.search(piece.title)) is not None]


# From this share of its name on, an entry is about what was asked.
_SAYS_THE_NAME = 0.75


def entries_asked(reading: Reading, pieces: Iterable[Evidence]) -> list[tuple[Evidence, str]]:
    """The troubleshooting entries that a question is about, the closest first: all that were found when it describes what
    goes wrong, else those whose name it says. "Pins jammed in the distributor" is an entry, whatever the display shows."""
    found = symptom_entries(pieces)
    if reading.describes or not found:
        return found
    if reading.codes or reading.unknown_codes or reading.kind not in ("troubleshoot", "recurring", "explain"):
        return []
    # "How do pin holders stay horizontal during loading?" says three words of "Pin holder double loads" and means no fault.
    needed = _SAYS_THE_NAME if reading.kind != "explain" or reading.has("why", "symptom") else 1.0
    return [(piece, name) for piece, name in found if covered(name.partition(". ")[2], reading.text) >= needed]


# --------------------------------------------------------------------------- the fence

CAUSES = "Possible causes:"
_SAID_LITTLE = frozenset(stems("the a an of to is are be and or not in on for its it that this may out from by with check if printed under item"))
# Below this share of common words a printed line is about none of the registry's causes.
_SAME_CAUSE = 0.2
READ_IT_THERE = "The page lists possible causes. At this assistance level they are not repeated here."
MORE_THERE = "The page lists more possible causes than are shown here."


@lru_cache(maxsize=512)
def cause_lines(body: str) -> tuple[str, tuple[tuple[str, str], ...]]:
    """An error code entry as its definition and its numbered cause lines. One line can carry two numbers: "1, 7."."""
    head, _, rest = body.partition(CAUSES)
    parts = re.split(r"(?m)^(\d+(?:, ?\d+)*)\. ", rest)
    return head.strip(), tuple((parts[i], parts[i + 1].strip()) for i in range(1, len(parts) - 1, 2))


def causes_of_line(registry: DataRegistry, code: str, items: str, text: str) -> frozenset[str]:
    """The registry's causes that one printed line stands for, none when it matches no cause.

    One printed line can hold two causes ("Switch C is shorted … Nexgen CPU defective"), and the
    registry lists both with the same number.
    """
    said = stems(text) - _SAID_LITTLE
    best, share = "", 0.0
    causes = registry.error_codes[code].causes if code in registry.error_codes else ()
    for cause in causes:
        words = stems(cause.description) - _SAID_LITTLE
        common = len(said & words) / max(1, len(said | words))
        if common > share:
            best, share = cause.cause_id, common
    if share < _SAME_CAUSE:
        return frozenset()
    printed = {int(item) for item in items.split(",")}
    return frozenset({best, *(cause.cause_id for cause in causes if printed & set(cause.manual_items))})


@dataclass(frozen=True)
class Fence:
    registry: DataRegistry
    # None when the question comes without a snapshot of the game.
    policy: AssistancePolicy | None = None
    # Codes that machines show now, for questions that come without a snapshot.
    shown_codes: frozenset[str] = field(default_factory=frozenset)

    @property
    def level(self) -> str:
        return self.policy.context.assistance_level if self.policy is not None else ""

    @property
    def guides(self) -> bool:
        """Whether the level offers help with causes at all."""
        return self.policy is not None and self.policy.context.permissions.highlight_suspects

    def causes(self, code: str) -> frozenset[str] | None:
        """The causes of a code that may be named, or None for all of them."""
        every = frozenset(cause.cause_id for cause in self.registry.error_codes[code].causes) if code in self.registry.error_codes else frozenset()
        if self.policy is None:
            return frozenset() if code in self.shown_codes else None
        if not self.guides:
            return frozenset()
        if code not in self.policy.active_codes:
            return None
        allowed = frozenset(cause_id for c, cause_id in self.policy.allowed_causes if c == code)
        return None if every and every <= allowed else allowed

    def body(self, found: Found) -> str:
        """The passage as this player may read it here. The page itself can always be opened."""
        if found.kind != "error_code_table" or CAUSES not in found.body:
            return found.body
        # One entry can stand for ten codes ("01 Pin1 Ld, 02 Pin2 Ld, …"), and any of them can be the open case.
        fenced = {code: allowed for code in found.error_codes if (allowed := self.causes(code)) is not None}
        if not fenced:
            return found.body
        head, lines = cause_lines(found.body)
        shown = [(items, text) for items, text in lines if all((named := causes_of_line(self.registry, code, items, text)) and named <= allowed for code, allowed in fenced.items())]
        listed = "\n".join(f"{items}. {text}" for items, text in shown)
        return f"{head}\n{CAUSES}\n{listed}\n{MORE_THERE}" if shown else f"{head}\n{READ_IT_THERE}"
