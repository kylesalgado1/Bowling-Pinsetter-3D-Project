"""Cuts the pages of a manual into passages that can be cited one by one.

A passage never crosses a page, so its citation names one page. It follows the manual's own order:
text stays under its heading, a table row keeps its cells together, a figure keeps its callouts, and
an entry of the error code tables or of the problem tables stays whole with its causes and actions.
"""

from __future__ import annotations

import math
import re
import statistics
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Literal

from backend.documents.extract import Cell, Page, Row, join_lines, lettered_sections

# Long enough for a procedure, short enough that a citation points at something.
MAX_CHARS = 1100
MIN_CHARS = 45
# Lettering inside drawings is smaller than any running text. The troubleshooting tables are as small,
# but they are read by their own functions.
DRAWING_SIZE = 7.7
# Lines of one paragraph or of one table cell stand closer than this many times their size.
LINE_GAP = 1.55

PassageKind = Literal["text", "figure", "table", "problem", "error_code_table", "parts"]

_PROBLEM_HEADER = re.compile(r"PROBLEM\W+CAUSE\W+CORRECTIVE ACTION")
_CODES_HEADER = re.compile(r"FAILURE DESCRIPTION\W+POSSIBLE CAUSES")
_PARTS_HEADER = re.compile(r"\bPart No\.?\s+Description", re.IGNORECASE)
_NUMBER = re.compile(r"^\d{1,2}\.$")
_PROBLEM = re.compile(r"^\d{1,2}[ab]?\.\s")
_CODE = re.compile(r"^(?:\*\s*)?(PO|P0|EJ|EL|J1|J2|BA|IL|PF|\d\d)\b")
_CALLOUT = re.compile(r"^\(\d{1,2}\)")
_LIST_ITEM = re.compile(r"^(?:\d{1,2}[.)]|[a-z][.)]|•|-)\s")
_ADVICE = re.compile(r"^(?:NOTE|IMPORTANT|WARNING|CAUTION|DANGER)\b", re.IGNORECASE)
_CAPTION = re.compile(r"^(?:Figure|Table)\s+\d+[-.]?\d*", re.IGNORECASE)


@dataclass(frozen=True)
class Passage:
    page: Page
    section: str
    # The headings above it, largest first, without the section.
    heading: str
    kind: PassageKind
    body: str
    # Error codes that a table entry is about, as the manual prints them.
    codes: tuple[str, ...] = ()

    @property
    def title(self) -> str:
        return " › ".join(part for part in (self.section, self.heading) if part)


@dataclass
class _Entry:
    """One problem, or one group of error codes."""

    name: list[str] = field(default_factory=list)
    causes: dict[int, list[str]] = field(default_factory=dict)
    actions: dict[int, list[str]] = field(default_factory=dict)
    codes: list[str] = field(default_factory=list)
    about: list[str] = field(default_factory=list)


# ---------------------------------------------------------------- the troubleshooting tables


def _columns(cells: Sequence[Cell]) -> tuple[float, float] | None:
    """Where the numbers of the causes and of the actions stand."""
    starts = sorted(cell.x for cell in cells if _NUMBER.match(cell.text))
    if len(starts) < 2:
        return None
    middle = (starts[0] + starts[-1]) / 2.0
    left, right = [x for x in starts if x < middle], [x for x in starts if x >= middle]
    if not left or not right or statistics.median(right) - statistics.median(left) < 60.0:
        return None
    return statistics.median(left), statistics.median(right)


def problem_entries(page: Page, open_entry: _Entry | None) -> tuple[list[_Entry], bool]:
    """The problems of one page, and whether the first one goes on from the page before."""
    head = next((i for i, row in enumerate(page.rows) if _PROBLEM_HEADER.search(row.words) and row.size < 14.0), -1)
    rows = page.rows[head + 1 :]
    columns = _columns([cell for row in rows for cell in row.cells])
    if columns is None:
        return [], False
    cause_x, action_x = columns
    entries: list[_Entry] = []
    continued = False
    cause = action = 0

    def add(lines: dict[int, list[str]], number: int, text: str) -> int:
        """Files the text under the number it starts with, else under the one before it."""
        start = re.match(r"^(\d{1,2})\.(?:\s+|$)", text)
        if start:
            number, text = int(start.group(1)), text[start.end() :]
        if number and text:
            lines.setdefault(number, []).append(text)
        return number

    for row in rows:
        for cell in row.cells:
            texts = [cell.text]
            if cell.x < cause_x - 5.0:
                # The problem column. Sometimes one run of text holds the first cause and action too:
                # "13. Pin elevator turns continuously. 1. Faulty CPU. 1. Replace CPU."
                texts = re.split(r"\s1\.?(?:\s+(?=[A-Z])|$)", cell.text) if _PROBLEM.match(cell.text) else texts
                if _PROBLEM.match(texts[0]) or not entries:
                    entries.append(_Entry())
                    cause = action = 0
                entries[-1].name.append(texts.pop(0))
                cause = add(entries[-1].causes, 1, texts[0]) if texts else cause
                action = add(entries[-1].actions, 1, texts[1]) if len(texts) > 1 else action
                continue
            if not entries:
                entries.append(_Entry(name=list(open_entry.name) if open_entry else []))
                continued = open_entry is not None
            if cell.x < action_x - 5.0:
                cause = add(entries[-1].causes, cause, cell.text)
            else:
                action = add(entries[-1].actions, action, cell.text)
    return [e for e in entries if e.causes], continued


def problem_heading(body: str) -> str:
    """The name of a problem in the list of headings: "Problem 5. Pinsetter cycles continuously"."""
    return re.split(r"\s*\((?i:one|continued)|\s+CAUTION\b", body.split("\n", 1)[0])[0].rstrip(". ")


def code_heading(codes: Sequence[str], description: str) -> str:
    """The name of an error code entry in the list of headings: "Error code 75: Switch G expected but not found"."""
    first = re.split(r" - |: |(?<=[a-zA-Z])- |(?<=OUT) (?=A pin)|(?<=0-5) |, (?=OUT-OF)| \((?=Table)", description)[0].strip(" .")
    if first.isupper():
        # The switches keep their capitals, the shouting goes.
        first = re.sub(r"\b(switch|is|not|expected|but|was|found|pins?|table|up|loading|time|out|pick|can't|elevator|jam|invalid|machine|states|"
                       r"accelerator|ball|detected|in|diagnostics|tower)\b", lambda m: m.group().lower(), first, flags=re.IGNORECASE)
        first = first[:1].upper() + first[1:]
    named = codes[0] if len(codes) == 1 else f"{codes[0]} to {codes[-1]}"
    return f"Error code{'s' if len(codes) > 1 else ''} {named}: {first}"


def _problem_text(entry: _Entry, continued: bool) -> str:
    name = join_lines(entry.name)
    parts = [f"Problem {name}{' (continued)' if continued else ''}"]
    for number in sorted(entry.causes):
        cause, action = join_lines(entry.causes[number]), join_lines(entry.actions.get(number, []))
        parts.append(f"Cause {number}: {cause}" + (f" Corrective action: {action}" if action else ""))
    return "\n".join(parts)


def _apart(rows: Sequence[Row], gap: float) -> list[list[Row]]:
    """Splits rows wherever more than ``gap`` points of white lie between two of them."""
    groups: list[list[Row]] = []
    for row in rows:
        if groups and groups[-1][-1].y - row.y <= gap:
            groups[-1].append(row)
        else:
            groups.append([row])
    return groups


def code_entries(page: Page) -> tuple[list[_Entry], list[str]]:
    """Error codes with their description and possible causes, and the notes below the table."""
    head = next((i for i, row in enumerate(page.rows) if _CODES_HEADER.search(row.words)), -1)
    rows = page.rows[head + 1 :]
    numbered = [cell.x for row in rows for cell in row.cells if re.match(r"^\d{1,2}\.\s\S", cell.text) and cell.x > 200.0]
    if not numbered:
        return [], []
    causes_x = statistics.median(numbered) - 12.0
    codes_x = min((cell.x for row in rows for cell in row.cells if _CODE.match(cell.text)), default=0.0) + 12.0
    pitch = statistics.median([a.y - b.y for a, b in zip(rows, rows[1:], strict=False)] or [8.0])
    entries: list[_Entry] = []
    notes: list[str] = []
    # White space divides the entries. Their numbers cannot: a first cause can stand above its code.
    for group in _apart(rows, 1.6 * pitch):
        left = [cell for row in group for cell in row.cells if cell.x < causes_x]
        right = [" ".join(cell.text for cell in row.cells if cell.x >= causes_x) for row in group]
        if any(cell.x < codes_x and _CODE.match(cell.text) for cell in left):
            entries.append(_Entry())
        elif left:
            notes.append(join_lines(cell.text for row in group for cell in row.cells if cell.text != "i").removeprefix("i "))
            continue
        if not entries:
            continue
        entry = entries[-1]
        for row in group:
            cells = [cell.text for cell in row.cells if cell.x < causes_x]
            code = _CODE.match(cells[0]) if cells and row.cells[0].x < codes_x else None
            if code:
                entry.codes.append(code.group(1).replace("PO", "P0"))
                # Ten codes share one description: "01 | Pin1 Ld | PIN LOADING TIME OUT".
                if len(cells) > 1 and code.group(0) == cells[0]:
                    entry.name.append(" ".join(cells[:2]))
                    cells = cells[2:]
            if cells and re.search(r"\s1\.$", cells[-1]):
                # The number of the first cause was set with the description.
                cells[-1] = cells[-1][:-3].rstrip()
                at = group.index(row)
                right[at] = "1. " + right[at]
            entry.about.extend(cells)
        for words in filter(None, right):
            number = re.match(r"^(\d{1,2})\.\s", words)
            if number or not entry.causes:
                entry.causes[int(number.group(1)) if number else 0] = [words]
            else:
                entry.causes[max(entry.causes)].append(words)
    return entries, notes


def _code_text(entry: _Entry) -> str:
    causes = "\n".join(join_lines(lines) for _, lines in sorted(entry.causes.items()))
    name = f"{', '.join(entry.name)}: " if entry.name else ""
    return f"Error code {name}{join_lines(entry.about)}\nPossible causes:\n{causes}"


# ---------------------------------------------------------------- everything else


def _tidy(row: Row) -> Row | None:
    """The row without icons, tick boxes and lettering that belongs to a drawing."""
    if row.table:
        return row
    cells = list(row.cells)
    if len(cells) > 1 and cells[0].text == "i" and cells[0].size > 14.0:
        cells = cells[1:]
    if cells[0].size > 13.0 and not cells[0].bold and (cells[0].text == "o" or cells[0].text.startswith("o ")):
        rest = cells[0].text[2:]
        cells = [Cell(cells[0].x, cells[0].end, 11.0, False, False, join_lines(["•", rest, *(c.text for c in cells[1:])]))]
    size = max(cell.size for cell in cells)
    longest = max(len(cell.text.split()) for cell in cells)
    if size < DRAWING_SIZE and longest < 5 or size < 9.0 and longest <= 2 and not _CALLOUT.match(cells[0].text):
        return None
    # Also the letters G and O that mark grease and oil points beside the maintenance lists, and digits
    # in brackets that a turned table left behind.
    if all(re.fullmatch(r"[\W_]+|\(\d{1,2}\)|\)\d\d\(\d|[GO](?: [GO])*", cell.text) for cell in cells):
        return None
    return Row(row.y, tuple(cells))


def table_lines(row: Row) -> list[str]:
    """One line for each row of a ruled table, cells joined with " | "."""
    # The error display table prints two lists side by side. The second one follows the first.
    second = [n for texts in row.table for n in range(2, len(texts)) if _CODE.fullmatch(texts[0]) and _CODE.fullmatch(texts[n])]
    middle = statistics.mode(second) if second else 0
    halves: tuple[list[str], list[str]] = ([], [])
    for texts in row.table:
        for half, cells in zip(halves, (texts[:middle], texts[middle:]) if middle else (texts, ()), strict=True):
            # An empty first cell stays: "— | IL | Interlock Switch Open" has no standard code.
            line = " | ".join(cells).rstrip("|— ")
            if line and line not in half[-1:]:
                half.append(line)
    return halves[0] + (halves[1][1:] if halves[1][:1] == halves[0][:1] else halves[1])


def _side_by_side(rows: Sequence[Row], start: int) -> tuple[int, list[str]]:
    """Text in three or more columns without lines, such as the boxes of a flow chart: the index after
    it, and one line for each group of rows, with the words of each column together."""
    lines: list[str] = []
    end = start
    for group in _apart(rows[start:], LINE_GAP * min(rows[start].size, 11.0)):
        if sum(1 for row in group if len(row.cells) >= 3) * 2 < len(group) or group[0].cells[0].italic or any(row.table for row in group):
            break
        columns: list[tuple[float, float, list[str]]] = []
        for row in group:
            for cell in row.cells:
                near = next((n for n, c in enumerate(columns) if cell.x < c[1] and cell.end > c[0]), -1)
                if near >= 0:
                    left, right, words = columns[near]
                    columns[near] = (min(left, cell.x), max(right, cell.end), [*words, cell.text])
                else:
                    columns.append((cell.x, cell.end, [cell.text]))
        lines.append(" | ".join(join_lines(words) for _, _, words in sorted(columns, key=lambda c: c[0])))
        end += len(group)
    return (end, lines) if end - start >= 2 else (start, [])


@dataclass(frozen=True)
class _Block:
    kind: PassageKind
    text: str
    caption: str = ""


def _blocks(rows: Sequence[Row]) -> list[_Block]:
    """Paragraphs, tables and figures of one page, in reading order."""
    blocks: list[_Block] = []
    paragraph: list[str] = []
    before: Row | None = None

    def close() -> None:
        if paragraph:
            blocks.append(_Block("text", join_lines(paragraph)))
            paragraph.clear()

    i = 0
    imprint = len(rows) < 20 and any(row.words.startswith("©") for row in rows)
    while i < len(rows):
        row = rows[i]
        words = row.words
        first = row.cells[0]
        # A figure: its caption in italics, then the callouts in small capitals.
        if first.italic and row.size < 10.8 and (_CAPTION.match(words) or i + 1 < len(rows) and _CALLOUT.match(rows[i + 1].words)):
            close()
            callouts: list[str] = []
            j = i + 1
            while j < len(rows) and rows[j].size < 9.0 and (callouts or _CALLOUT.match(rows[j].words)):
                callouts.append(rows[j].words)
                j += 1
            blocks.append(_Block("figure", words + (f"\nCallouts: {join_lines(callouts)}" if callouts else "")))
            before, i = None, j
            continue
        if row.table:
            close()
            # Its caption stands below it and goes with every part of a long table.
            captioned = i + 1 < len(rows) and rows[i + 1].cells[0].italic and rows[i + 1].words.startswith("Table")
            blocks.append(_Block("table", "\n".join(table_lines(row)), rows[i + 1].words if captioned else ""))
            before, i = None, i + (2 if captioned else 1)
            continue
        if len(row.cells) >= 3:
            end, lines = _side_by_side(rows, i)
            if end > i:
                close()
                blocks.append(_Block("table", "\n".join(lines)))
                before, i = None, end
                continue
        if row.size < 9.0 and len(words.split()) < 6 and not imprint:
            # Lettering of a drawing, with no caption to say which.
            i += 1
            continue
        fresh = before is None or before.y - row.y > LINE_GAP * min(row.size, 11.0) or _LIST_ITEM.match(words) or _ADVICE.match(words)
        if fresh:
            close()
        paragraph.append(words)
        before = row
        i += 1
    close()
    return blocks


def _pack(blocks: Sequence[_Block]) -> list[_Block]:
    """Fills passages up to MAX_CHARS with whole paragraphs. A longer paragraph is cut at a sentence."""
    packed: list[_Block] = []
    waiting: list[str] = []

    def flush() -> None:
        if waiting:
            packed.append(_Block("text", "\n".join(waiting)))
            waiting.clear()

    for block in blocks:
        if block.kind != "text":
            # A short figure or table stays with the words that lead to it only when both fit.
            flush()
            parts = _split(block.text, "\n")
            # The later parts of a long table repeat its first line, which names the columns.
            head = block.text.split("\n", 1)[0] if block.kind == "table" and len(parts) > 1 else ""
            for n, part in enumerate(parts):
                packed.append(_Block(block.kind, "\n".join(filter(None, (block.caption, head if n else "", part)))))
            continue
        for part in _split(block.text, " "):
            if waiting and sum(map(len, waiting)) + len(part) > MAX_CHARS:
                flush()
            waiting.append(part)
    flush()
    return packed


def _split(text: str, at: str) -> list[str]:
    """Cuts a long text between lines or sentences, into parts of about the same length."""
    if len(text) <= MAX_CHARS:
        return [text]
    pieces = text.split("\n") if at == "\n" else re.split(r"(?<=[.!?])\s+", text)
    share = len(text) / math.ceil(len(text) / (0.95 * MAX_CHARS))
    parts: list[str] = []
    for piece in pieces:
        if parts and len(parts[-1]) + len(piece) / 2 < share and len(parts[-1]) + len(piece) < MAX_CHARS:
            parts[-1] += at + piece
        else:
            parts.append(piece)
    return parts


def _parts_passages(page: Page, section: str) -> list[Passage]:
    head = next(i for i, row in enumerate(page.rows) if _PARTS_HEADER.search(row.words))
    title = join_lines(row.words for row in page.rows[head + 1 :] if row.size >= 13.0 and all(c.bold for c in row.cells))
    items = [row.words for row in page.rows[head + 1 :] if row.size < 12.0]
    lines: list[str] = []
    for item in items:
        if re.match(r"^\d{1,3}\.\s", item) or re.match(r"^\d\d-\d{6}-\d{3}", item) or not lines:
            lines.append(item)
        else:
            lines[-1] += " " + item
    return [Passage(page, section, title, "parts", part) for part in _split("\n".join(lines), "\n")]


def passages(pages: Sequence[Page]) -> list[Passage]:
    """Every passage of one manual, in the order of its pages."""
    letters = lettered_sections(pages)
    found: list[Passage] = []
    stack: dict[int, str] = {}
    section = ""
    open_problem: _Entry | None = None
    for page in pages:
        if page.problem:
            continue
        here = page.section or letters.get(page.label[-1:], "")
        if here != section:
            section, stack = here, {}
        words = " ".join(row.words for row in page.rows)
        if _PARTS_HEADER.search(words):
            found.extend(_parts_passages(page, section))
            continue
        # The operator guide prints no section, so its largest heading stands in for one.
        for row in page.rows:
            level = row.heading_level
            if level and (_PROBLEM_HEADER.search(words) or _CODES_HEADER.search(words)):
                stack = {k: v for k, v in stack.items() if k < level} | {level: row.words}
        if _PROBLEM_HEADER.search(words):
            entries, continued = problem_entries(page, open_problem)
            for i, entry in enumerate(entries):
                body = _problem_text(entry, continued and i == 0)
                found.append(Passage(page, section, f"Problem, cause and corrective action › {problem_heading(body)}", "problem", body))
            open_problem = entries[-1] if entries else open_problem
            continue
        if _CODES_HEADER.search(words):
            entries, notes = code_entries(page)
            title = "Error codes, description and causes"
            for entry in entries:
                codes = tuple(dict.fromkeys(entry.codes))
                about = re.sub(rf"^(?:PO|{'|'.join(codes)})?\s*(?:\* )?(?:BA |Pin [A-Z]\w+ |\w{{1,3}} ?Found |\w{{1,3}} ?N(?:t|)fnd |Pin Cnt |Elev Jam |TS\d Jam )", "", join_lines(entry.about))
                found.append(Passage(page, section, f"{title} › {code_heading(codes, about)}" if codes else title, "error_code_table", _code_text(entry), codes))
            if notes:
                found.append(Passage(page, section, title, "text", "\n".join(notes)))
            continue
        # The page with the publisher's address is all in small print, and nothing there belongs to a drawing.
        rows = list(page.rows) if words.count("©") and len(page.rows) < 20 else [tidy for row in page.rows if (tidy := _tidy(row)) is not None]
        under: list[Row] = []

        def finish(rows_under: list[Row], heading: str) -> None:
            for block in _pack(_blocks(rows_under)):
                found.append(Passage(page, section, heading, block.kind, block.text))

        for row in rows:
            level = row.heading_level
            if not level:
                under.append(row)
                continue
            finish(under, _path(stack, section))
            under = []
            stack = {k: v for k, v in stack.items() if k < level} | {level: _heading_words(row.words)}
        finish(under, _path(stack, section))
    return _merge_small(found)


def _heading_words(words: str) -> str:
    # Headings in capitals read better in a citation list the way a sentence is written.
    if words.isupper() and len(words) > 4:
        words = words.capitalize()
        words = re.sub(r"\bgs\b", "GS", words, flags=re.IGNORECASE)
    return words


def _path(stack: dict[int, str], section: str) -> str:
    names = [name for _, name in sorted(stack.items()) if name.lower() != section.lower() and name.lower() not in section.lower()]
    return " › ".join(names)


def _merge_small(found: Sequence[Passage]) -> list[Passage]:
    """A passage of a few words says nothing alone, so it joins its neighbour on the same page."""
    merged: list[Passage] = []
    for passage in found:
        last = merged[-1] if merged else None
        small = len(passage.body) < MIN_CHARS or last is not None and len(last.body) < MIN_CHARS
        if last is not None and small and last.page is passage.page and passage.kind in ("text", "figure", "table") and last.kind in ("text", "figure", "table") and len(last.body) + len(passage.body) < MAX_CHARS:
            heading = passage.heading if len(last.body) < MIN_CHARS else last.heading
            lead = f"{passage.heading}: " if passage.heading not in (last.heading, "") and heading == last.heading else ""
            merged[-1] = Passage(last.page, last.section, heading, last.kind if len(last.body) >= len(passage.body) else passage.kind, f"{last.body}\n{lead}{passage.body}", last.codes + passage.codes)
        else:
            merged.append(passage)
    return [p for p in merged if len(p.body) >= 20]
