"""What the language model wants to look up before it answers, and what comes back.

The rules (gather.plan) collect the evidence that a question usually needs. When that does not answer
it, the model names what it wants to see: a page of a manual, a search in the manuals, the machine as it
is now, or one of the approved queries. It names, and this module reads the name, checks every value and
fetches it. The same fence, the same filters and the same limits hold as for everything else. What does
not pass is dropped, and nothing here can change a record or a machine.
"""

from __future__ import annotations

import logging
import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass, field, replace
from datetime import datetime
from typing import Any

import psycopg

from backend.db.database import DatabaseUnavailable
from backend.db.migrate import LANES
from backend.diagnostics.registry import DataRegistry
from backend.documents.contents import MANUALS as SHORT
from backend.documents.wording import SMALL_WORDS, stems
from backend.intelligence.queries import TOOLS, BadParameters, Intelligence, UnknownTool
from backend.orchestrator.actions import read_call
from backend.orchestrator.evidence import LETTERS, WEAK, Evidence, Fence, Source, number
from backend.orchestrator.gather import Call, Gatherer, NoManuals
from backend.orchestrator.wish import MANUALS
from backend.orchestrator.wordings import listed
from backend.telemetry.catalog import DRIVES
from backend.telemetry.live import Moment

logger = logging.getLogger("bowlingsim.backend.orchestrator.look_up")

# How often the model may ask for more before it has to answer, and for how much at once.
MAX_LOOKS = 2
MAX_WANTED = 6
MAX_PIECES = 12
# So many rows are counted, and so many lines are shown.
MAX_ROWS, MAX_LINES = 200, 80
FOUND = 4
_ONE_WORD = re.compile(r"[a-z0-9][a-z0-9'/-]*", re.IGNORECASE)
# "The manuals do not say how long …": what such a sentence is about are its other words.
_SCAFFOLD = frozenset(stems(
    "the manual manuals record records recorded history live reading readings here have has say says tell tells give gives name names list lists mention mentions describe describes contain contains show shows state states "
    "not no none nothing neither nor any anything information page pages loaded found stand stands about which what how when where why who whether this that these those it its is are was were be been can cannot could do does "
    "did for of on in at to from with without by and or but as so if one simulator simulation machine pinsetter gs-x brunswick service parts catalog operation operations separate specific exact"))


@dataclass
class Found:
    pieces: list[Evidence] = field(default_factory=list)
    # What was asked for and brought nothing new, in words for the model.
    nothing: list[str] = field(default_factory=list)


def described(registry: DataRegistry) -> str:
    """How to ask, for the instructions of the model."""
    def fields(name: str) -> str:
        return ", ".join(key if info.is_required() else f"{key}?" for key, info in TOOLS[name].params.model_fields.items() if key != "session_id")

    return "\n".join([
        "- page(manual, page): a page of a manual, by the short name and the printed number of the CONTENTS",
        "- search(text): the passages of the manuals that fit a few words, and on how many pages these words stand",
        "- live(lane_id): the state, the display, the switches and the drives of a machine now",
        *(f"- {name}({fields(name)}): {tool.description}" for name, tool in TOOLS.items())])


class LookUp:
    def __init__(self, registry: DataRegistry, intelligence: Intelligence, gatherer: Gatherer) -> None:
        self._registry = registry
        self._intelligence = intelligence
        self._gatherer = gatherer

    def fetch(self, wanted: Sequence[str], known: Sequence[Evidence], fence: Fence, moment: Moment, now: datetime) -> Found:
        """The pieces that are not there yet, numbered on from those that are."""
        found = Found()
        texts = {self._flat(piece.text) for piece in known}
        for asked in list(dict.fromkeys(" ".join(call.split()) for call in wanted))[:MAX_WANTED]:
            try:
                pieces = self._one(asked, fence, moment, now)
            except (UnknownTool, BadParameters, ValueError) as error:
                logger.info("Look-up refused: %s", error)
                found.nothing.append(f"{asked}: this cannot be looked up ({str(error)[:120]}).")
                continue
            except (NoManuals, DatabaseUnavailable, psycopg.Error) as error:
                logger.warning("Look-up failed: %s", type(error).__name__)
                found.nothing.append(f"{asked}: it could not be reached.")
                continue
            new = [piece for piece in pieces if self._flat(piece.text) not in texts][:MAX_PIECES - len(found.pieces)]
            texts |= {self._flat(piece.text) for piece in new}
            found.pieces += new
            if not new:
                found.nothing.append(f"{asked}: nothing beyond the evidence.")
        found.pieces = numbered_on(found.pieces, known)
        return found

    @staticmethod
    def _flat(text: str) -> str:
        return " ".join(text.lower().split())

    def _one(self, asked: str, fence: Fence, moment: Moment, now: datetime) -> list[Evidence]:
        call = read_call(asked)
        if call is None:
            raise ValueError("not a call")
        name, values = call
        if name == "page":
            return self._page(str(values.get("manual", values.get("document_id", ""))), str(values.get("page", "")), fence)
        if name == "search":
            return self.search(str(values.get("text", "")), fence)
        if name == "live":
            return self._live(values.get("lane_id"), moment)
        for key in ("since", "until"):
            if key in values:
                at = datetime.fromisoformat(str(values[key]))
                values[key] = at if at.tzinfo is not None else at.replace(tzinfo=now.tzinfo)
        for key in ("component_id", "sensor_id"):
            if key in values and values[key] not in self._registry.components:
                raise ValueError(f"there is no part {values[key]!r}")
        if values.get("component_id") is not None and name == "component_usage" and values["component_id"] not in DRIVES.values():
            raise ValueError(f"runs are recorded for {listed(DRIVES.values())} only")
        if "code" in values and str(values["code"]) not in self._registry.error_codes:
            raise ValueError(f"there is no error code {values['code']!r}")
        if "limit" in values:
            values["limit"] = min(MAX_ROWS, int(values["limit"]))
        self._intelligence.check(name, {key: value for key, value in values.items() if key != "session_id"})
        piece = self._gatherer.look_up(Call(name, {key: value for key, value in values.items() if key != "session_id"}), now)
        lines = piece.text.split("\n")
        if len(lines) > MAX_LINES:
            piece = replace(piece, text="\n".join([*lines[:MAX_LINES], f"{len(lines) - MAX_LINES} older entries were counted and are not listed."]))
        return [piece]

    def _page(self, manual: str, page: str, fence: Fence) -> list[Evidence]:
        document = SHORT.get(manual.lower(), manual)
        if document not in MANUALS:
            raise ValueError(f"there is no manual {manual!r}")
        return self._gatherer.whole_page(document, page.strip(), fence)

    def _live(self, lane: Any, moment: Moment) -> list[Evidence]:
        if lane is not None and lane not in range(1, LANES + 1):
            raise ValueError(f"there is no lane {lane}")
        return self._gatherer.readings(lane, moment)

    def search(self, text: str, fence: Fence) -> list[Evidence]:
        """Passages, and how often the words stand in the manuals at all. Without the second nobody could say that a thing is not in them."""
        text = " ".join(text.split())[:200]
        if not stems(text) - _SCAFFOLD:
            raise ValueError("a search needs words")
        return [*(piece for piece in self._gatherer.search(text, fence, limit=FOUND) if piece.source == "document"), self._gatherer.spoken(self._phrases(text))]

    @staticmethod
    def _phrases(text: str) -> list[str]:
        words = [word for word in _ONE_WORD.findall(text) if word.lower() not in SMALL_WORDS]
        whole = [" ".join(words)] if 1 < len(words) <= 3 else []
        return list(dict.fromkeys([*whole, *words[:5]]))

    def for_the_missing(self, said: Iterable[str], question: str, fence: Fence) -> list[Evidence]:
        """What the manuals have about things that are said to be missing. The sentence itself would find nothing: only its subject is looked for, once
        by itself and once with the words of the question."""
        pieces: list[Evidence] = []
        for text in said:
            subject = about(text)
            for words in dict.fromkeys((" ".join(subject), " ".join(dict.fromkeys((*about(question), *subject))))):
                if words:
                    pieces += [piece for piece in self._gatherer.search(words, fence, limit=FOUND) if piece.title != WEAK]
        return list({(piece.title, piece.text): piece for piece in pieces}.values())


def about(text: str) -> list[str]:
    """The words that a sentence such as "The manuals do not say how to clean an oil filter" is about."""
    return [word for word in _ONE_WORD.findall(text) if word.lower() not in SMALL_WORDS and not stems(word) <= _SCAFFOLD][:12]


def numbered_on(pieces: Iterable[Evidence], known: Sequence[Evidence]) -> list[Evidence]:
    """Ids that go on from those that are given already."""
    counts: dict[Source, int] = {}
    for piece in known:
        counts[piece.source] = counts.get(piece.source, 0) + 1
    return [replace(piece, id=f"{LETTERS[piece.source]}{int(piece.id[1:]) + counts.get(piece.source, 0)}") for piece in number(pieces)]
