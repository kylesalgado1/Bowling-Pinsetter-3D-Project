"""Measures how often the search puts the right manual page among its first results.

    python -m backend.evaluation.retrieval                     # the tuning questions
    python -m backend.evaluation.retrieval --set heldout       # the questions that were kept apart
    python -m backend.evaluation.retrieval --set model2        # the questions of another author (write_questions.py)
    python -m backend.evaluation.retrieval --compare           # every search alone, and without each of them
    python -m backend.evaluation.retrieval --out result.json   # with the outcome of every question

Recall@5 is the share of the needed pages among the first five results, averaged over the questions. A
page counts as found when a result comes from it, or names it as another place of the same text.
Questions without an answer in the manuals are counted apart: there the right outcome is "not found".
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections.abc import Collection, Sequence
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

from backend.config import Settings
from backend.db.database import Database, DatabaseUnavailable
from backend.diagnostics.registry import DataRegistry
from backend.documents.ingest import make_embedder
from backend.documents.search import WAYS, Answer, Search, Way

FOLDER = Path(__file__).parent
DEPTH = 5


@dataclass(frozen=True)
class Question:
    id: str
    ask: str
    topic: str
    words: str
    # Groups of pages that answer equally well: (document_id, printed page).
    gold: tuple[frozenset[tuple[str, str]], ...]


@dataclass(frozen=True)
class Outcome:
    id: str
    ask: str
    topic: str
    words: str
    answerable: bool
    recall: float
    # The place of the first right page, or 0.
    first: int
    supported: bool
    strength: float
    results: tuple[str, ...]
    elapsed_ms: float


def load(name: str) -> list[Question]:
    data = json.loads((FOLDER / f"retrieval_{name}.json").read_text(encoding="utf-8"))
    names: dict[str, str] = data["manuals"]

    def place(page: str) -> tuple[str, str]:
        manual, label = page.split(":", 1)
        return names[manual], label

    return [Question(q["id"], q["ask"], q["topic"], q["words"], tuple(frozenset(map(place, group)) for group in q["gold"])) for q in data["questions"]]


def judge(question: Question, answer: Answer) -> Outcome:
    places = [{(found.document_id, found.page), *((other.document_id, other.page) for other in found.also_in)} for found in answer.passages[:DEPTH]]
    hit = sum(any(group & place for place in places) for group in question.gold)
    first = next((n for n, place in enumerate(places, start=1) if any(group & place for group in question.gold)), 0)
    return Outcome(question.id, question.ask, question.topic, question.words, bool(question.gold), hit / len(question.gold) if question.gold else 0.0, first,
                   answer.supported, round(answer.strength, 3), tuple(found.chunk_id for found in answer.passages), round(answer.elapsed_ms, 2))


def measure(search: Search, questions: Sequence[Question], ways: Collection[Way] = WAYS) -> list[Outcome]:
    return [judge(question, search.search(search.understand(question.ask, limit=DEPTH), ways)) for question in questions]


def summary(outcomes: Sequence[Outcome]) -> dict[str, Any]:
    asked = [o for o in outcomes if o.answerable]
    others = [o for o in outcomes if not o.answerable]
    times = sorted(o.elapsed_ms for o in outcomes)
    return {
        "questions": len(asked),
        "recall_at_5": round(statistics.fmean(o.recall for o in asked), 4),
        "right_page_first": round(statistics.fmean(o.first == 1 for o in asked), 4),
        "mean_reciprocal_rank": round(statistics.fmean(1 / o.first if o.first else 0.0 for o in asked), 4),
        "wrongly_called_unsupported": sum(not o.supported for o in asked),
        "without_answer": len(others),
        "called_unsupported": sum(not o.supported for o in others),
        "by_topic": {topic: round(statistics.fmean(o.recall for o in asked if o.topic == topic), 4) for topic in dict.fromkeys(o.topic for o in asked)},
        "by_words": {words: round(statistics.fmean(o.recall for o in asked if o.words == words), 4) for words in dict.fromkeys(o.words for o in asked)},
        "median_ms": round(statistics.median(times), 1),
        "p95_ms": round(times[min(len(times) - 1, int(0.95 * len(times)))], 1),
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--set", default="tuning", choices=sorted(path.stem.removeprefix("retrieval_") for path in FOLDER.glob("retrieval_*.json")))
    parser.add_argument("--compare", action="store_true")
    parser.add_argument("--out", type=Path)
    options = parser.parse_args(argv)
    settings = Settings.from_env()
    database = Database(settings)
    questions = load(options.set)
    try:
        search = Search(database, DataRegistry(settings.data_dir), embedder=make_embedder(settings))
        search.search(search.understand("warm up"))
        outcomes = measure(search, questions)
        report: dict[str, Any] = {"set": options.set, "space": search.space(), "all_ways": summary(outcomes)}
        if options.compare:
            report["alone"] = {way: summary(measure(search, questions, (way,)))["recall_at_5"] for way in WAYS}
            report["without"] = {way: summary(measure(search, questions, tuple(w for w in WAYS if w != way)))["recall_at_5"] for way in WAYS}
    except DatabaseUnavailable as error:
        print(f"PostgreSQL is needed: {error}", file=sys.stderr)
        return 1
    finally:
        database.close()
    for o in outcomes:
        if o.answerable and (o.recall < 1 or not o.supported) or not o.answerable and o.supported:
            print(f"{o.id} {o.recall:4.2f} {'' if o.supported else 'called unsupported '}strength {o.strength:.2f}  {o.ask}\n      {', '.join(o.results)}")
    print(json.dumps(report, indent=2, ensure_ascii=False))
    if options.out:
        options.out.write_text(json.dumps({**report, "outcomes": [asdict(o) for o in outcomes]}, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
