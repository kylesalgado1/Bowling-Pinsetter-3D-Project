"""A list of what stands on which page, for a language model that picks the pages itself.

One line for each page: its printed number, its headings, the error codes that it explains, and for a
page whose heading other pages have too the words that set it apart. The list tells where something
stands and never what it says. A page of causes gets its codes and its problem only, because the list
goes to the model whatever the assistance level keeps back.
"""

from __future__ import annotations

import math
import re
from collections import Counter
from collections.abc import Mapping, Sequence
from typing import Any

from backend.documents.wording import SMALL_WORDS

# Short names, so that the list stays short. The troubleshooting manual repeats section 6 of the first one word for word.
MANUALS = {"osm": "bb_osm_47_902735_000", "om": "bb_om_47_902005_gbr", "pc": "bb_parts_47_902712_000"}
WORDS_APART = 7
_WORD = re.compile(r"[A-Za-z][A-Za-z/-]{2,}")
# "*24 Ball Stuck in Ball Lift": a form that lists codes has a heading that does not say so.
_CODE_LINE = re.compile(r"(?m)^\*?(\d{2}) [A-Z]")
CODES_OF_A_LIST = 10
_EMPTY = frozenset("page figure note see shown must may then each into using use used make sure step following".split()) | SMALL_WORDS
# Their text names causes.
_OF_CAUSES = ("error_code_table", "problem")


def _terms(text: str) -> list[str]:
    words = [word.lower() for word in _WORD.findall(text)]
    pairs = [f"{one} {other}" for one, other in zip(words, words[1:], strict=False) if not {one, other} & _EMPTY]
    return [word for word in words if word not in _EMPTY] + pairs


def _apart(own: Counter[str], pages: Mapping[str, int], total: int, said: str) -> list[str]:
    """The words of a page that few others have, without those of its heading."""
    ranked = sorted(own, key=lambda term: (-(1.0 + math.log(own[term])) * math.log(total / pages[term]), term))
    chosen: list[str] = []
    for term in ranked:
        if term not in said and not any(term in other or other in term for other in chosen):
            chosen.append(term)
            if len(chosen) == WORDS_APART:
                break
    return chosen


def contents(rows: Sequence[Mapping[str, Any]]) -> str:
    """``rows`` are the stored passages in reading order, each with document_id, page, section, heading, kind, error_codes and body."""
    pages: dict[tuple[str, str], list[Mapping[str, Any]]] = {}
    for row in rows:
        pages.setdefault((row["document_id"], row["page"]), []).append(row)
    heads = {place: tuple(dict.fromkeys(row["heading"] for row in found if row["heading"])) for place, found in pages.items()}
    shared = Counter((document, head) for (document, _), head in heads.items())
    terms = {place: Counter(_terms("\n".join(row["body"] for row in found if row["kind"] not in _OF_CAUSES))) for place, found in pages.items()}
    known = Counter(term for own in terms.values() for term in own)
    lines: list[str] = []
    for short, document in MANUALS.items():
        there = [place for place in pages if place[0] == document]
        if there:
            lines.append(f"[{short}]")
        section = ""
        for place in there:
            if (now := pages[place][0]["section"]) and now != section:
                section = now
                lines.append(f"# {section}")
            head = _head(heads[place])
            codes = dict.fromkeys(code for row in pages[place] if row["kind"] == "error_code_table" for code in row["error_codes"])
            apart = _apart(terms[place], known, len(pages), head.lower()) if shared[document, heads[place]] > 1 or not head else []
            text = "\n".join(row["body"] for row in pages[place])
            if not codes and len(listed := set(_CODE_LINE.findall(text))) >= CODES_OF_A_LIST:
                apart = [f"list of {len(listed)} numbered problem codes", *(["also some that the display does not show"] if "not displayed" in text else []), *apart]
            lines.append(f"{place[1]}: {head or 'no heading'}" + (f" ({', '.join(codes)})" if codes else "") + (f" | {', '.join(apart)}" if apart else ""))
    return "\n".join(lines)


def _head(heads: Sequence[str]) -> str:
    """"Error codes › Error code 75" and "Error codes › Error code J1" name what they share once."""
    told: list[str] = []
    before = ""
    for head in heads:
        above, _, own = head.rpartition(" › ")
        if above.endswith("description and causes"):
            # The codes themselves follow in brackets.
            own = ""
        told.append(own if above and above == before else head if own else above)
        before = above
    return "; ".join(dict.fromkeys(part for part in told if part))
