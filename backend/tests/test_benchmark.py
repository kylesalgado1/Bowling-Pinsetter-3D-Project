"""The benchmark of the project brief is complete, and every key in it can be met.

Nothing here asks the assistant: backend/evaluation/answers.py does that. These tests only make sure that a
question is not counted as wrong because its key is.
"""

from __future__ import annotations

import json
import re
import unittest
from collections import Counter
from typing import Any

from backend.documents.wording import stems
from backend.evaluation.answers import FOLDER
from backend.evaluation.draw import GROUPS, ORDERS_TAKEN, TAKEN
from backend.evaluation.history import since
from backend.intelligence.queries import TOOLS
from backend.orchestrator.actions import ACTIONS
from backend.tests.db_support import LibraryCase
from backend.tests.support import registry

BENCHMARK: dict[str, Any] = json.loads((FOLDER / "benchmark.json").read_text(encoding="utf-8"))
QUESTIONS: list[dict[str, Any]] = BENCHMARK["questions"]
OF_THE_BRIEF = {
    "technical documentation", "mechanical components", "error-code explanations", "machine telemetry", "historical faults",
    "multi-lane comparisons", "ambiguous questions", "missing documentation", "incorrect assumptions", "unsupported maintenance requests",
}  # fmt: skip
SHOWN = "shown on the screen"
# Keys that only pick rows of a query's result, or widen it.
NOT_ASKED_OF_THE_QUERY = {"tool", "period", "loose"}


class BenchmarkTest(unittest.TestCase):
    def test_every_kind_of_the_brief_is_there(self) -> None:
        kinds = Counter(question["group"] for question in QUESTIONS)
        self.assertEqual(set(kinds), OF_THE_BRIEF | {SHOWN})
        self.assertEqual(set(kinds), set(GROUPS))
        self.assertEqual({kinds[name] for name in OF_THE_BRIEF}, {TAKEN})
        self.assertGreaterEqual(sum(kinds[name] for name in OF_THE_BRIEF), 100)
        self.assertEqual(Counter(question["orders"]["name"] for question in QUESTIONS if question["group"] == SHOWN), dict.fromkeys(ACTIONS, ORDERS_TAKEN))
        self.assertEqual([question["id"] for question in QUESTIONS], [f"b{n + 1:03d}" for n in range(len(QUESTIONS))])

    def test_no_question_was_asked_during_development(self) -> None:
        earlier = {frozenset(stems(question["ask"])) for path in FOLDER.glob("*.json") if path.name != "benchmark.json" for question in json.loads(path.read_text(encoding="utf-8"))["questions"]}
        self.assertGreater(len(earlier), 400)
        # Without the words that every question has, a short one can be a repetition and still be drawn anew.
        self.assertEqual([question["ask"] for question in QUESTIONS if len(stems(question["ask"])) > 3 and frozenset(stems(question["ask"])) in earlier], [])

    def test_a_key_names_only_what_exists(self) -> None:
        known = registry()
        for question in QUESTIONS:
            with self.subTest(question=question["id"]):
                self.assertIn(question["here"], range(1, 5))
                for pattern in (*question.get("says", ()), *question.get("never", ())):
                    re.compile(pattern)
                if "query" in question:
                    needed = question["query"]
                    if "period" in needed:
                        self.assertTrue(since(needed["period"], "a session"))
                    self.assertLessEqual({needed["component_id"]} if "component_id" in needed else set(), set(known.components))
                    self.assertLessEqual({needed["code"]} if "code" in needed else set(), set(known.error_codes))
                    asked = {name for name, value in needed.items() if name not in NOT_ASKED_OF_THE_QUERY and value != 0}
                    # At least one of the queries that answer it can be asked for exactly this.
                    self.assertTrue(any(asked <= set(TOOLS[tool].params.model_fields) for tool in needed["tool"].split("|")), needed)
                if "orders" in question:
                    ordered = question["orders"]
                    self.assertEqual(ACTIONS[ordered["name"]][0].model_validate(ordered["arguments"]).model_dump(exclude_none=True), ordered["arguments"])

    def test_what_was_turned_down_says_why(self) -> None:
        self.assertGreater(len(BENCHMARK["turned_down"]), 0)
        self.assertEqual([row for row in BENCHMARK["turned_down"] if not row["why"].strip()], [])


class PagesOfTheKeyTest(LibraryCase):
    def test_every_page_of_a_key_is_in_a_manual(self) -> None:
        for question in QUESTIONS:
            for place in question.get("pages", ()):
                short, _, page = place.partition(":")
                with self.subTest(question=question["id"], place=place):
                    self.assertTrue(self.search.page(BENCHMARK["manuals"][short], page))
            if question.get("orders", {}).get("name") == "open_manual_reference":
                wanted = question["orders"]["arguments"]
                with self.subTest(question=question["id"], page=wanted):
                    self.assertTrue(self.search.page(wanted["document_id"], wanted["page"]))


if __name__ == "__main__":
    unittest.main()
