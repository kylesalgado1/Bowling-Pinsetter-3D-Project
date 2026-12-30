"""What a question asks for and the language model has passed over, told with the lines of the source itself.

A model now and then circles around the point. It says what an error code means and not what can cause it,
it tells the numbers of one lane although the question compares that lane with the others, or all that it
wrote about the records was refused. The evidence holds the answer even so. This module picks those lines
and words nothing of its own. checks.py reads them like any other statement.
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Sequence
from typing import Any

from backend.documents.wording import stems
from backend.orchestrator.checks import SPOKEN, Statement, compares_all, lanes_in, orders_lanes, said_of, tells_of_none
from backend.orchestrator.evidence import CAUSES, Evidence, cause_lines
from backend.orchestrator.subject import Subject

LOOKS_BACK = ("history", "recurring", "maintenance")
# A page with this many lines is a list, and its beginning says nothing about its middle.
A_LIST = 8
MOST_LINES = 3
# With these words somebody asks what to do about a stop. "Does the pinsetter have an oil filter? Need help" is about something else.
_ABOUT_A_STOP = frozenset(stems(
    "a an the this that these those it its is are was be been do does did has have had i we you me us my our what which who how why when where and or but so if to of on in at for from with after now then again still "
    "please can could should must may might will would go goes went come came keep keeps show display tell know say look see lane one two three four machine pinsetter stop stops stopped down error fault code problem issue "
    "matter wrong trouble troubleshoot diagnose happen happened cause causes caused causing reason part parts component check inspect test find fix repair repaired solve replace help need guide walk talk lead take through "
    "step steps start begin try next first last possible likely suspect behind blame broken bad faulty responsible running run work working not no"))


def beginning(text: str, most: int = 700) -> str:
    """Whole lines and sentences up to a length."""
    if len(text) <= most:
        return text
    cut = max(text.rfind(end, 0, most) + len(end.rstrip()) for end in (". ", ".\n", "\n"))
    return text[: cut if cut > 200 else most].rstrip() + " […]"


def fitting(text: str, question: str) -> str:
    """Of a long list, such as the parts of a drawing, the few lines that share most with the question. Empty when none stands out."""
    lines = [line for line in text.split("\n") if line.strip()]
    if len(lines) < A_LIST:
        return ""
    asked = said_of(question)
    shared = [stems(line) & asked for line in lines]
    often = Counter(word for words in shared for word in words)
    # A word of every third line tells nothing apart.
    rare = [{word for word in words if often[word] * 3 <= len(lines)} for words in shared]
    most = max(map(len, rare), default=0)
    best = [line for line, words in zip(lines, rare, strict=True) if len(words) == most]
    return "\n".join(best) if most and len(best) <= MOST_LINES else ""


def left_out(subject: Subject, pieces: Sequence[Evidence], statements: Sequence[Statement], pointed_at: Sequence[str], guides: bool) -> list[dict[str, Any]]:
    """``pointed_at`` names the evidence of the refused statements, ``guides`` tells whether possible causes may be told."""
    if not statements or any(statement.kind == "question" or tells_of_none(statement.text) for statement in statements):
        # "No stop with EL is recorded on lane 4" has put the question right, and nothing more belongs to it.
        return []
    found = [_records(subject, pieces, statements, pointed_at), _comparison(subject, pieces, statements), _causes(subject, pieces, statements) if guides else None]
    return [raw for raw in found if raw is not None]


def _records(subject: Subject, pieces: Sequence[Evidence], statements: Sequence[Statement], pointed_at: Sequence[str]) -> dict[str, Any] | None:
    """The question is about the past, and every statement about the past was refused."""
    of_the_past = {piece.id: piece for piece in pieces if piece.source in ("history", "live", "context")}
    if subject.reading.kind not in LOOKS_BACK or any(of_the_past.keys() & set(statement.evidence) for statement in statements):
        return None
    meant = next((piece for name in pointed_at if (piece := of_the_past.get(name)) is not None and piece.source == "history"), None)
    return {"kind": "simulated", "text": f"{meant.title}. {beginning(meant.text, 350)}", "evidence": [meant.id]} if meant is not None else None


def _comparison(subject: Subject, pieces: Sequence[Evidence], statements: Sequence[Statement]) -> dict[str, Any] | None:
    """The question compares lanes, and the answer speaks of one."""
    reading, told = subject.reading, " ".join(statement.text for statement in statements)
    if reading.kind != "history" or not reading.has("compare") or not (subject.among_all or len(subject.lanes) > 1) or len(lanes_in(told)) > 1 or compares_all(told):
        return None
    lines = [(piece, line) for piece in pieces if piece.source == "history" for line in piece.text.split("\n") if orders_lanes(line)]
    columns = [column for pattern, column, _ in SPOKEN if pattern.search(reading.text)]
    best = next(((piece, line) for column in columns for piece, line in lines if line.lower().startswith(column)), lines[0] if lines else None)
    return {"kind": "simulated", "text": best[1], "evidence": [best[0].id]} if best is not None else None


def _besides(question: str, entry: str) -> set[str]:
    """What a question speaks of that has nothing to do with a stop, nor with the code on the display."""
    return {word for word in said_of(question) - _ABOUT_A_STOP - said_of(entry) if not word.isdigit()}


def _causes(subject: Subject, pieces: Sequence[Evidence], statements: Sequence[Statement]) -> dict[str, Any] | None:
    """The question asks why a code came or what to do about it, and most of the causes that its page lists are not told."""
    reading = subject.reading
    if len(subject.codes) != 1 or reading.describes or not reading.has("why", "trouble", "guide") or reading.has("slow", "compare") \
            or not (reading.codes or subject.shows in subject.codes or reading.has("trouble", "the_stop")):
        return None
    code = subject.codes[0]
    entry = next((piece for piece in pieces if piece.documented and code in piece.codes and CAUSES in piece.text), None)
    causes = cause_lines(entry.text)[1] if entry is not None else ()
    said = said_of(" ".join(statement.text for statement in statements))
    told = sum(len(words & said) >= 0.5 * len(words) for _, cause in causes if (words := said_of(cause)))
    if entry is None or not causes or told * 2 >= len(causes) or not (reading.codes or reading.has("the_stop") and not reading.parts) and _besides(reading.text, entry.text):
        return None
    return {"kind": "documented", "text": beginning(f"Possible causes of error code {code}: " + " ".join(f"{n}. {' '.join(cause.split())}" for n, cause in causes)), "evidence": [entry.id]}
