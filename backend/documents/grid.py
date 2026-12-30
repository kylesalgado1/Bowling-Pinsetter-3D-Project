"""Finds the ruled tables of a page and reads them cell by cell.

The tables of these manuals are drawn with real lines. The lines say which words share a cell and
which cell spans several rows, and nothing else does: read by position alone, a transformer tap ends
up beside the wrong voltage.
"""

from __future__ import annotations

from collections.abc import Callable, Sequence
from dataclasses import dataclass

# Two line ends closer than this belong together (points).
NEAR = 3.0
MIN_LINE = 8.0
# A drawing has lines too, but hardly ever words between all of them. And a table fills the text
# column, which a drawing seldom does.
MIN_FILLED = 0.7
MIN_WIDTH = 0.6
# A short cell that spans rows ("208V") belongs to each of them, a long one is a note.
MAX_REPEATED = 40


@dataclass(frozen=True)
class Line:
    """A horizontal (``across``) or vertical line at ``at``, from ``start`` to ``end``."""

    across: bool
    at: float
    start: float
    end: float


@dataclass(frozen=True)
class Grid:
    # Column edges from left to right, row edges from top to bottom.
    xs: tuple[float, ...]
    ys: tuple[float, ...]
    # Which cell each square of the grid belongs to: owner[row][column].
    owner: tuple[tuple[int, ...], ...]

    @property
    def width(self) -> float:
        return self.xs[-1] - self.xs[0]

    @property
    def whole(self) -> bool:
        """Whether every cell is a rectangle. If one is not, a line is missing from the drawing, words
        of several cells run together, and nothing says any more which value belongs to which row."""
        squares: dict[int, list[tuple[int, int]]] = {}
        for r, row in enumerate(self.owner):
            for c, cell in enumerate(row):
                squares.setdefault(cell, []).append((r, c))
        for own in squares.values():
            height, width = (max(axis) - min(axis) + 1 for axis in zip(*own, strict=True))
            if height * width != len(own):
                return False
        return True

    def square_at(self, x: float, y: float) -> tuple[int, int] | None:
        if not (self.xs[0] <= x <= self.xs[-1] and self.ys[-1] <= y <= self.ys[0]):
            return None
        column = sum(1 for edge in self.xs[1:-1] if x >= edge)
        row = sum(1 for edge in self.ys[1:-1] if y <= edge)
        return row, column


def line_between(ax: float, ay: float, bx: float, by: float) -> Line | None:
    """The axis-parallel line from a to b, or None for a slanted or short one."""
    if abs(ay - by) < 1.0 and abs(ax - bx) >= MIN_LINE:
        return Line(True, (ay + by) / 2.0, min(ax, bx), max(ax, bx))
    if abs(ax - bx) < 1.0 and abs(ay - by) >= MIN_LINE:
        return Line(False, (ax + bx) / 2.0, min(ay, by), max(ay, by))
    return None


def _touch(a: Line, b: Line) -> bool:
    if a.across == b.across:
        return abs(a.at - b.at) <= NEAR and a.start <= b.end + NEAR and b.start <= a.end + NEAR
    return b.start - NEAR <= a.at <= b.end + NEAR and a.start - NEAR <= b.at <= a.end + NEAR


def _levels(values: Sequence[float]) -> list[float]:
    levels: list[list[float]] = []
    for value in sorted(values):
        if levels and value - levels[-1][-1] <= NEAR:
            levels[-1].append(value)
        else:
            levels.append([value])
    return [sum(level) / len(level) for level in levels]


def _groups(count: int, joined: Callable[[int, int], bool]) -> list[int]:
    """Labels 0 to count-1 so that joined items, directly or through others, share a label."""
    label = list(range(count))

    def top(i: int) -> int:
        while label[i] != i:
            label[i] = label[label[i]]
            i = label[i]
        return i

    for i in range(count):
        for j in range(i):
            if top(i) != top(j) and joined(i, j):
                label[top(i)] = top(j)
    return [top(i) for i in range(count)]


def find_grids(lines: Sequence[Line]) -> list[Grid]:
    """Every table of at least two columns and two rows whose lines touch each other."""
    if len(lines) > 2500:
        return []  # A drawing.
    labels = _groups(len(lines), lambda i, j: _touch(lines[i], lines[j]))
    grids: list[Grid] = []
    for name in dict.fromkeys(labels):
        own = [line for line, label in zip(lines, labels, strict=True) if label == name]
        xs = _levels([line.at for line in own if not line.across])
        ys = _levels([line.at for line in own if line.across])[::-1]
        if len(xs) < 3 or len(ys) < 3 or len(xs) > 16 or len(ys) > 80:
            continue
        rows, columns = len(ys) - 1, len(xs) - 1

        def wall(across: bool, at: float, middle: float, own: Sequence[Line] = own) -> bool:
            return any(line.across == across and abs(line.at - at) <= NEAR and line.start <= middle <= line.end for line in own)

        def joined(a: int, b: int, xs: Sequence[float] = xs, ys: Sequence[float] = ys, columns: int = columns) -> bool:
            (ra, ca), (rb, cb) = divmod(a, columns), divmod(b, columns)
            if ra == rb and abs(ca - cb) == 1:
                return not wall(False, xs[max(ca, cb)], (ys[ra] + ys[ra + 1]) / 2.0)
            if ca == cb and abs(ra - rb) == 1:
                return not wall(True, ys[max(ra, rb)], (xs[ca] + xs[ca + 1]) / 2.0)
            return False

        owner = _groups(rows * columns, joined)
        grids.append(Grid(tuple(xs), tuple(ys), tuple(tuple(owner[r * columns : (r + 1) * columns]) for r in range(rows))))
    return grids


def table_rows(grid: Grid, words: dict[int, str]) -> list[tuple[str, ...]] | None:
    """The rows of a table, given the words of each cell. A short cell that spans rows is told in each
    of them, a long one once, and an empty one is a dash. None when so few cells hold words that this
    must be a drawing."""
    cells = {cell for row in grid.owner for cell in row}
    if len(cells) < 4 or sum(1 for cell in cells if words.get(cell)) < MIN_FILLED * len(cells):
        return None
    rows: list[tuple[str, ...]] = []
    told: set[int] = set()
    for row in grid.owner:
        own = [cell for cell in dict.fromkeys(row) if cell not in told]
        texts = [words.get(cell) or "—" for cell in own]
        told.update(cell for cell in own if len(words.get(cell, "")) > MAX_REPEATED)
        while texts and texts[-1] == "—":
            texts.pop()
        if texts and (not rows or rows[-1] != tuple(texts)):
            rows.append(tuple(texts))
    return rows
