"""Reads a Brunswick manual page by page, keeping what each page says about itself.

Every page of these manuals prints its own label, and most print their section and the edition of that
section. A citation built from the printed footer can be checked by opening the page. Text is read
together with its position and typeface, so that headings are recognised by how they are set, and the
drawn lines are read too, so that a table keeps its cells.
"""

from __future__ import annotations

import logging
import re
from collections.abc import Iterable, Iterator, Sequence
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any

from backend.documents.grid import MIN_WIDTH, Line, find_grids, line_between, table_rows
from backend.retrieval.build_index import is_reversed_line

logger = logging.getLogger("bowlingsim.backend.documents")

# Two pages of the operator guide hold drawings with more commands than pypdf reads by default. The
# files are checked against a known sha256 first, so a higher limit is safe.
MAX_DRAWING_COMMANDS = 20_000_000
FOOTER_TOP = 46.0
FOOTER_SIZE = 12.5
# A heading is set bold in at least this size (points).
HEADING_SIZE = 11.8
MONTHS = "January|February|March|April|May|June|July|August|September|October|November|December"
_EDITION = re.compile(rf"({MONTHS})\s+((?:19|20)\d\d)")
_LABEL = re.compile(r"(?<![\w-])(\d{1,2}\s*-\s*\d{1,3}|\d{1,3}\s?[A-Z]|\d{1,3})(?![\w-])")
_SECTION = re.compile(r"\b(Section\s+\d+\s*:\s*.+?|Safety Section)\s*$")
_LEADERS = re.compile(r"\.{6,}")
# The troubleshooting tables are boxes of running text, which passages.py reads line by line.
_PROSE_TABLE = re.compile(r"CORRECTIVE ACTION|POSSIBLE CAUSES")
# The landscape pages of the troubleshooting guide store every word back to front, without blanks.
_REVERSED = re.compile(r"EDOC|MELBORP|NOITPIRCSED|ESUAC")
_ADVICE = re.compile(r"^(?:NOTE|IMPORTANT|WARNING|CAUTION|DANGER)\b", re.IGNORECASE)


@dataclass(frozen=True)
class Cell:
    x: float
    end: float
    size: float
    bold: bool
    italic: bool
    text: str


@dataclass(frozen=True)
class Row:
    y: float
    cells: tuple[Cell, ...]
    # The rows of a ruled table. The whole table then stands in one Row, at the height of its top.
    table: tuple[tuple[str, ...], ...] = ()

    @property
    def text(self) -> str:
        return " | ".join(cell.text for cell in self.cells)

    @property
    def words(self) -> str:
        return " ".join(cell.text for cell in self.cells)

    @property
    def size(self) -> float:
        return max(cell.size for cell in self.cells)

    @property
    def heading_level(self) -> int:
        """0 for ordinary text, otherwise 1 (largest) to 3."""
        words = self.words
        if not all(cell.bold for cell in self.cells) or self.size < HEADING_SIZE or len(words) > 90 or _ADVICE.match(words) or not re.search(r"[A-Za-z]{3}", words):
            return 0
        return 1 if self.size >= 15.5 else (2 if self.size >= 13.5 else 3)


@dataclass(frozen=True)
class Page:
    pdf_page: int
    label: str
    section: str
    edition: str
    rows: tuple[Row, ...]
    # Why this page gives no text: "blank", "contents", "rotated", "reversed", "unreadable" or "no page label".
    problem: str = ""


@dataclass(frozen=True)
class _Fragment:
    x: float
    y: float
    end: float
    size: float
    bold: bool
    italic: bool
    upright: bool
    text: str
    # Whether the PDF itself puts a blank before or after the words.
    blank_before: bool = False
    blank_after: bool = False


def _clean(text: str) -> str:
    return re.sub(r"\s+", " ", text.replace("\u00a0", " ")).strip()


def _width(text: str, font: dict[str, Any], size: float) -> float:
    """How wide a piece of text is, from the font's own widths where it has them."""
    try:
        first, widths = int(font["/FirstChar"]), font["/Widths"]
        known = [float(widths[ord(ch) - first]) for ch in text if 0 <= ord(ch) - first < len(widths)]
        if known:
            return sum(known) / len(known) * len(text) * size / 1000.0
    except (KeyError, TypeError, ValueError):
        pass
    return len(text) * size * 0.5


def _read(page: Any) -> tuple[list[_Fragment], list[Line]]:
    """The pieces of text and the straight lines of a page."""
    found: list[_Fragment] = []
    lines: list[Line] = []
    pen: list[tuple[float, float]] = []

    def draw(operator: Any, operands: Any, cm: Sequence[float], _tm: Sequence[float]) -> None:
        name = operator.decode("latin-1") if isinstance(operator, bytes) else str(operator)
        if name not in ("m", "l", "re"):
            return
        try:
            numbers = [float(value) for value in operands]
        except (TypeError, ValueError):
            return

        def place(x: float, y: float) -> tuple[float, float]:
            return cm[0] * x + cm[2] * y + cm[4], cm[1] * x + cm[3] * y + cm[5]

        if name == "re" and len(numbers) == 4:
            x, y, width, height = numbers
            corners = [place(x, y), place(x + width, y), place(x + width, y + height), place(x, y + height)]
            edges = [(corners[i], corners[(i + 1) % 4]) for i in range(4)]
        elif name in ("m", "l") and len(numbers) == 2:
            point = place(*numbers)
            edges = [(pen[-1], point)] if name == "l" and pen else []
            pen[:] = [point]
        else:
            return
        lines.extend(line for a, b in edges if (line := line_between(*a, *b)) is not None)

    def visit(text: str, cm: Sequence[float], tm: Sequence[float], font: dict[str, Any] | None, size: float) -> None:
        if not text.strip():
            return
        across = (tm[0] * cm[0] + tm[1] * cm[2], tm[0] * cm[1] + tm[1] * cm[3])
        up = (tm[2] * cm[0] + tm[3] * cm[2], tm[2] * cm[1] + tm[3] * cm[3])
        height = (up[0] ** 2 + up[1] ** 2) ** 0.5 * float(size)
        x = tm[4] * cm[0] + tm[5] * cm[2] + cm[4]
        y = tm[4] * cm[1] + tm[5] * cm[3] + cm[5]
        name = str((font or {}).get("/BaseFont", ""))
        # Leading blanks move the words to the right of where the piece starts.
        lead = len(text) - len(text.lstrip(" "))
        x += _width(" " * lead, font or {}, height)
        words = _clean(text)
        found.append(_Fragment(x, y, x + _width(words, font or {}, height), height, "Bold" in name or "Black" in name or "BdXCn" in name, "Italic" in name,
                               abs(across[0]) > abs(across[1]), words, text[:1].isspace(), text[-1:].isspace()))

    page.extract_text(visitor_text=visit, visitor_operand_before=draw)
    return found, lines


def _one_word(left: str, right: str, gap: float) -> bool:
    """Whether two touching pieces are parts of one word, such as "F" and "igure". Only then does no
    blank belong between them. Many fonts here give no widths, so ``gap`` (in letter heights) is an
    estimate: two whole words set side by side must not be taken for one."""
    if not left[-1:].isalnum() or not right[:1].isalnum():
        return True
    a, b = re.findall(r"\w+$", left)[0], re.findall(r"^\w+", right)[0]
    return len(a) == 1 or len(b) == 1 or abs(gap) <= 0.03


def _rows(fragments: Sequence[_Fragment]) -> tuple[Row, ...]:
    """Pieces at one height make a row. A gap wider than a blank starts a new cell."""
    lines: list[list[_Fragment]] = []
    for piece in sorted(fragments, key=lambda f: (-f.y, f.x)):
        if lines and abs(lines[-1][0].y - piece.y) <= max(2.0, 0.25 * piece.size):
            lines[-1].append(piece)
        else:
            lines.append([piece])
    rows: list[Row] = []
    for line in lines:
        cells: list[Cell] = []
        blank = False
        for piece in sorted(line, key=lambda f: f.x):
            if cells and piece.x - cells[-1].end < 0.9 * piece.size:
                last = cells[-1]
                gap = (piece.x - last.end) / piece.size
                apart = blank or piece.blank_before or gap > 0.15 or not _one_word(last.text, piece.text, gap)
                joint = " " if apart and not re.match(r"^[.,;:)]", piece.text) else ""
                cells[-1] = replace(last, end=max(last.end, piece.end), size=max(last.size, piece.size), bold=last.bold and piece.bold,
                                    italic=last.italic and piece.italic, text=last.text + joint + piece.text)
            else:
                cells.append(Cell(piece.x, piece.end, piece.size, piece.bold, piece.italic, piece.text))
            blank = piece.blank_after
        rows.append(Row(line[0].y, tuple(cells)))
    return tuple(rows)


def join_lines(parts: Iterable[str]) -> str:
    """Joins the lines of a paragraph or cell. A word divided at a line end is made whole."""
    text = ""
    for part in parts:
        whole = re.search(r"[A-Za-z]-$", text) is not None and part[:1].isalpha()
        text = text + part if whole or not text else f"{text} {part}"
    return _clean(text)


def _tables(fragments: Sequence[_Fragment], lines: Sequence[Line], page_width: float) -> tuple[list[Row], set[int]]:
    """The ruled tables of a page, and the positions of the pieces of text that belong to them."""
    tables: list[Row] = []
    taken: set[int] = set()
    for grid in find_grids(lines):
        if not MIN_WIDTH * page_width <= grid.width <= page_width:
            continue
        cells: dict[int, list[int]] = {}
        for i, piece in enumerate(fragments):
            square = grid.square_at((piece.x + piece.end) / 2.0, piece.y + 0.3 * piece.size)
            if square is not None:
                cells.setdefault(grid.owner[square[0]][square[1]], []).append(i)
        words = {cell: join_lines(row.words for row in _rows([fragments[i] for i in own])) for cell, own in cells.items()}
        rows = table_rows(grid, words)
        if rows is None or any(_PROSE_TABLE.search(text) for text in words.values()):
            continue
        taken.update(i for own in cells.values() for i in own)
        if not grid.whole:
            continue  # Better no table than one that puts a value in the wrong row.
        text = "\n".join(" | ".join(row) for row in rows)
        tables.append(Row(grid.ys[0], (Cell(grid.xs[0], grid.xs[-1], 9.5, False, False, text),), tuple(rows)))
    return tables, taken


def _footer(rows: Sequence[Row]) -> tuple[str, str, str]:
    """(label, section, edition) as printed at the foot of the page. A page that was revised prints
    both dates, and the later one is its edition."""
    text = " ".join(row.words for row in rows)
    order = MONTHS.split("|")
    dates = sorted(((int(year), order.index(month)) for month, year in _EDITION.findall(text)), reverse=True)
    edition = f"{order[dates[0][1]]} {dates[0][0]}" if dates else ""
    rest = _EDITION.sub(" ", text)
    rest = re.sub(r"Section Rev\.?", " ", rest)
    section = ""
    named = re.search(r"Section\s+\d+\s*:\s*[A-Za-z,&()/\- ]+?(?=\s+\d|\s*$)|Safety Section", rest)
    if named:
        section = _clean(named.group(0)).rstrip(" -")
        section = re.sub(r"\s*:\s*", ": ", section)
        rest = rest.replace(named.group(0), " ")
    # The operator guide prints its whole title there, with "GS-X" and no other number.
    rest = re.sub(r"GS-X Pinsetter w/Advanced \(CE\) Guarding Operation Manual", " ", rest)
    label = _LABEL.search(rest)
    return (re.sub(r"\s", "", label.group(1)) if label else "", section, edition)


def read_pages(path: Path) -> Iterator[Page]:
    """Every page of the PDF, also those without usable text."""
    from pypdf import PdfReader, apply_configuration  # Only this function needs the PDF library.
    from pypdf.errors import PyPdfError

    with apply_configuration(stream_parsing_work_maximum_count=MAX_DRAWING_COMMANDS):
        for number, page in enumerate(PdfReader(str(path)).pages, start=1):
            try:
                fragments, lines = _read(page)
            except (PyPdfError, ValueError, KeyError, IndexError) as error:
                logger.warning("%s, PDF page %d: %s", path.name, number, error)
                yield Page(number, "", "", "", (), "unreadable")
                continue
            # Some pages carry leftovers beside the paper.
            fragments = [f for f in fragments if 0.0 <= f.x <= float(page.mediabox.width) and f.y >= 0.0]
            upright = [f for f in fragments if f.upright]
            # The parts catalog sets each page's title at its foot, in larger type than the footer.
            foot = [f for f in upright if f.y < FOOTER_TOP and f.size < FOOTER_SIZE]
            label, section, edition = _footer(_rows(foot))
            inside = [f for f in upright if f not in foot]
            tables, taken = _tables(inside, lines, float(page.mediabox.width))
            # One turned table (6-6 of the troubleshooting guide) has backward lines on a readable page.
            read = [row for row in _rows([f for i, f in enumerate(inside) if i not in taken]) if not is_reversed_line(row.words)]
            body = tuple(sorted([*read, *tables], key=lambda row: -row.y))
            words = " ".join(row.words for row in body)
            problem = ""
            if not label:
                problem = "no page label"
            elif len(fragments) > 2 * len(upright):
                problem = "rotated"
            elif any(_REVERSED.search(f.text) for f in upright):
                problem = "reversed"
            elif "Intentionally Blank" in words or len(words) < 30:
                # A page may also hold one table and nothing else, and that table could not be read.
                problem = "unreadable" if taken else "blank"
            elif sum(1 for row in body if _LEADERS.search(row.words)) > 4:
                problem = "contents"
            yield Page(number, label, section, edition, body, problem)


def lettered_sections(pages: Sequence[Page]) -> dict[str, str]:
    """The names of sections A, B, C… from the contents pages of the parts catalog."""
    names: dict[str, str] = {}
    for page in pages:
        if page.problem == "contents":
            for row in page.rows:
                match = re.match(r"^Section ([A-Z])\b\s*(.+)$", row.words)
                if match:
                    name = _clean(match.group(2)).capitalize().replace(" gs ", " GS ").replace("Gs ", "GS ").replace("nexgen", "Nexgen")
                    names[match.group(1)] = f"Section {match.group(1)}: {name}"
    return names
