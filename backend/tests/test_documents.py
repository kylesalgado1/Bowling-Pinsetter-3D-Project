"""The library of manuals: what is read from the PDFs, how it is stored, and what a search finds.

The first classes need nothing. The others read the four manuals from data/documentation into a
throwaway database, and are skipped when a manual or PostgreSQL is not there.
"""

from __future__ import annotations

import dataclasses
import re
import shutil
import threading
import unittest
from collections.abc import Sequence
from typing import Any
from unittest import mock

import numpy as np
from fastapi.testclient import TestClient

from backend.api.app import create_app
from backend.documents.embeddings import DIMENSIONS, LOCAL_MODEL, EmbeddingError, LocalEmbedder, Vectors
from backend.documents.ingest import Ingest, file_of
from backend.documents.library import display_text, leaves_out_gsx
from backend.documents.search import Found, Search
from backend.documents.vocabulary import OTHER_NAMES, Vocabulary, codes_in_table, words_of
from backend.documents.wording import OTHER_WORDS, Spelling, concepts, reports_a_fault, subjects_asked
from backend.evaluation.retrieval import load, measure, summary
from backend.retrieval.build_index import verification_log_chunks
from backend.tests.db_support import LibraryCase
from backend.tests.support import (ALL_DOC_IDS, DATA_DIR, GS_DOC_ID, OM_DOC_ID, OSM_DOC_ID, PARTS_DOC_ID, VERIFICATION_LOG, offline_settings, registry, store,
                                   temp_dir)


class VocabularyTest(unittest.TestCase):
    def setUp(self) -> None:
        self.words = Vocabulary(registry())

    def test_the_longest_name_is_the_part(self) -> None:
        for text, expected in (
            ("Replace the ball door solenoid.", ["ball_return.ball_door_solenoid"]), ("the ball door is binding", ["ball_return.ball_door"]),
            ("The #7 pin holder is bent", ["table.pinholder.07"]), ("Check the Nexgen CPU PCB", ["nexgen.cpu_pcb"]),
            ("a pinholder", [f"table.pinholder.{n:02d}" for n in range(1, 11)]),
        ):
            with self.subTest(text=text):
                self.assertEqual(self.words.component_ids(text), expected)

    def test_a_switch_is_known_by_its_letter(self) -> None:
        for text, expected in (
            ('Switches "A", "B" and "SM"', ["table.switch_a", "switch_cluster.switch_b", "sweep.switch_sm"]), ("the A switch", ["table.switch_a"]),
            ("A switch is defective", []), ('the "OOR" pin', []), ("the “G” switch", ["sweep.switch_g"]), ("TS2", ["tower.switch_ts2"]),
        ):
            with self.subTest(text=text):
                self.assertEqual(self.words.component_ids(text), expected)

    def test_a_question_may_be_careless(self) -> None:
        asked = {cid for mention in self.words.mentions("why does switch b not close when the table comes down", asked=True) for cid in mention.component_ids}
        self.assertEqual(asked, {"switch_cluster.switch_b", "table.assembly"})
        self.assertEqual(self.words.component_ids("the table comes down"), [], "running text about a table names no part")

    def test_codes_are_not_counts_or_lanes(self) -> None:
        for text, expected in (
            ("What does 75 mean?", ["75"]), ("error code PO", ["P0"]), ("J1 or J2?", ["J1", "J2"]), ("It shows ElevJam", ["EJ"]), ("Invld 3", ["93"]),
            ("Pin7 Ld", ["07"]), ("the display says A Found", ["60"]), ("we found a pin", []), ("Why did lane 03 stop?", []), ("the last 10 errors", []),
            ("after 90 seconds", []), ("lanes 1 and 4", []), ("How do I clear 75?", ["75"]), ("75", ["75"]), ("lane 2 stopped with 75", ["75"]),
            ("fault 7", ["07"]), ("the display shows a 7", ["07"]), ("the 7 pin", []), ("pin 7 falls over", []), ("a gap of 75 mm", []), ("GS-96", []),
            ("page 6-13", []), ("part 47-142672-000", []), ("75 percent of the time", []), ("section 75", []), ("99", []),
        ):
            with self.subTest(text=text):
                self.assertEqual(self.words.codes(text), expected)

    def test_a_question_about_history_names_no_code_by_accident(self) -> None:
        """A wrong code here would filter the history by it and answer "no stops"."""
        for text in (
            "Compare the reliability of Lane 01 and Lane 04.", "lane 01 versus 04", "Compare lane 01 with 04", "the last 50 errors", "faults in the last 60 days", "90 minutes ago",
            "within 60 s", "after 90 s", "a 60-day history", "show me 50 entries", "at 09:50", "on December 05", "What happened before the stop on 03?", "machine 01",
            "50/60 Hz", "Lane 2 had 60 errors", "I bowled a 75",
        ):
            with self.subTest(text=text):
                self.assertEqual(self.words.codes(text), [])
        for text, expected in (
            ("How many 75 errors on lane 2?", ["75"]), ("the 75 error", ["75"]), ("Does 75 stop the machine?", ["75"]), ("75 in the last 60 minutes", ["75"]),
            ("I keep getting 03 on lane 04", ["03"]), ("Lane 1 or lane 2 with 75?", ["75"]), ("It stopped with 03", ["03"]), ("The display says AcelOff", ["BA"]),
            ("PwrFail", ["PF"]), ("it shows pf", ["PF"]),
        ):
            with self.subTest(text=text):
                self.assertEqual(self.words.codes(text), expected)

    def test_every_alias_points_at_a_registered_part(self) -> None:
        for _, component_id in OTHER_NAMES:
            self.assertTrue(self.words.group(component_id))


class WordingTest(unittest.TestCase):
    def test_everyday_words_bring_the_manuals_words(self) -> None:
        for text, expected in (
            ("The elevator never stops.", "continuously"), ("How do I take the old belt off?", "removal"), ("it won't let go of the pin", "release"),
            ("How often should I look after it?", "schedule"), ("the conveyor", "transport band"),
        ):
            with self.subTest(text=text):
                self.assertIn(expected, {word for concept in concepts(text) for word in concept.manual})

    def test_the_kind_of_question(self) -> None:
        for text, expected in (
            ("Why does the sweep stay down?", ("troubleshoots",)), ("The table keeps cycling", ("troubleshoots",)),
            ("What should I check if the pinsetter isn't sweeping properly?", ("troubleshoots",)), ("What's the part number for the crank arm?", ("parts",)),
            ("How do I adjust the shark?", ("adjusts",)), ("How often do I grease the chain?", ("maintains",)), ("What does switch SM do?", ("describes",)),
        ):
            with self.subTest(text=text):
                self.assertEqual(subjects_asked(text), expected)
        for text in ("Why should I lock out the power?", "Show me the sweep", "How high is the sweep board?"):
            with self.subTest(text=text):
                self.assertFalse(reports_a_fault(text))

    def test_slips_are_corrected_and_english_is_left_alone(self) -> None:
        names = Vocabulary(registry()).words()
        spelling = Spelling({"white", "grounding", "jammed", "stopped", "running", *names}, names)
        for text, expected in (
            ("the distrubutor is jamed", "the distributor is jammed"), ("adjsut the solanoid", "adjust the solenoid"), ("swich", "switch"),
            ("Write me a poem about the sea.", None), ("How do I bake sourdough bread?", None), ("a grinding noise", None), ("charge the battery", None),
        ):
            with self.subTest(text=text):
                self.assertEqual(spelling.corrected(text), expected or text)

    def test_no_everyday_word_stands_for_itself_only(self) -> None:
        for manual, everyday in OTHER_WORDS:
            self.assertTrue(set(everyday.split("|")) - set(manual.split("|")), manual)


class MachinesTest(unittest.TestCase):
    def test_other_series_are_told_from_the_gs_x(self) -> None:
        for heading, other in (
            ("GS-96 and Below", True), ("Drive Frame (Series 43 through 207)", True), ("Silver Box", True), ("GS Electronics Boxes", True), ("Pre GS-X Shark", True),
            ("GS-X Frame Assembly (424 and Above)", False), ("Right Drive Frame Assembly (Machine Series 443 and Above)", False),
            ("Series 442 and Prior", False), ("GS-96, GS-98 and GS-X", False), ("Nexgen Controller", False), ("Table Motor", False),
        ):
            with self.subTest(heading=heading):
                self.assertEqual(leaves_out_gsx(heading), other)

    def test_codes_in_a_table(self) -> None:
        self.assertEqual(codes_in_table(["A FOUND | 60 | SWITCH A", "Pin1ld - Pin3ld | 01-03 | X", "PO | Pin OOR | Out", "Switch | 24V | x"]), ["60", "01", "02", "03", "P0"])


class CountingEmbedder:
    """Stands in for the provider: made-up but steady vectors, and a count of the texts it was sent."""

    model = "stand-in/768"

    def __init__(self) -> None:
        self.sent: list[str] = []
        self.broken = False

    def _vectors(self, texts: Sequence[str]) -> Vectors:
        rows = np.zeros((len(texts), DIMENSIONS), dtype=np.float32)
        for row, text in zip(rows, texts, strict=True):
            for word in set(words_of(text)):
                row[sum(map(ord, word)) % DIMENSIONS] += 1.0
        return np.asarray(rows / np.maximum(np.linalg.norm(rows, axis=1, keepdims=True), 1e-9), dtype=np.float32)

    def passages(self, texts: Sequence[tuple[str, str]]) -> Vectors:
        if self.broken:
            raise EmbeddingError("no connection")
        self.sent += [body for _, body in texts]
        return self._vectors([f"{title} {body}" for title, body in texts])

    def question(self, text: str) -> Vectors:
        if self.broken:
            raise EmbeddingError("no connection")
        return np.asarray(self._vectors([text])[0])


def setUpModule() -> None:
    silent = mock.patch("backend.api.app.configure_logging", new=lambda: None)
    silent.start()
    unittest.addModuleCleanup(silent.stop)


class PagesCase(LibraryCase):
    def rows(self, where: str, *values: Any) -> list[tuple[Any, ...]]:
        with self.database.write() as connection:
            return list(connection.execute(
                f"SELECT chunk_id, page, heading, body, error_codes, component_ids, source_kind, pdf_page FROM document_chunks WHERE {where} ORDER BY pdf_page, chunk_id",
                values).fetchall())

    def find(self, text: str, **fields: Any) -> list[Found]:
        return list(self.search.search(self.search.understand(text, **fields)).passages)


class ManualsTest(PagesCase):
    """What was stored, against facts that were read from the printed pages by eye."""

    def test_every_error_code_has_its_entry_in_each_manual(self) -> None:
        for document in (GS_DOC_ID, OSM_DOC_ID, OM_DOC_ID):
            entries = self.rows("document_id = %s AND kind = 'error_code_table'", document)
            with self.subTest(document=document):
                self.assertEqual(sorted(code for row in entries for code in row[4]), sorted(registry().error_codes))
                self.assertEqual(len(entries), 24, "ten loading codes share one entry, and so do others")
                for row in entries:
                    self.assertRegex(row[2], r"Error codes? (?:[A-Z0-9]{2})(?: to [0-9]{2})?: [A-Z]")

    def test_the_problems_are_those_of_the_checked_copy(self) -> None:
        checked = {}
        for chunk in verification_log_chunks(registry(), VERIFICATION_LOG.read_text(encoding="utf-8"), GS_DOC_ID):
            if chunk.kind == "problem":
                checked[chunk.chunk_id.split(":")[1]] = (chunk.page, len(re.findall(r"cause \d+:", chunk.text)))
        self.assertEqual(len(checked), 29)
        for document in (GS_DOC_ID, OSM_DOC_ID, OM_DOC_ID):
            found: dict[str, tuple[str, int]] = {}
            for row in self.rows("document_id = %s AND kind = 'problem'", document):
                number = re.search(r"Problem (\d+[ab]?)\b", row[2])
                assert number is not None, row[2]
                self.assertNotIn(number.group(1), found)
                found[number.group(1)] = (row[1], len(re.findall(r"(?m)^Cause \d+:", row[3])))
                self.assertEqual(len(re.findall(r"Corrective action:", row[3])), found[number.group(1)][1], row[3])
            with self.subTest(document=document):
                if document == OM_DOC_ID:  # The operator guide numbers its pages through.
                    self.assertEqual({n: causes for n, (_, causes) in found.items()}, {n: causes for n, (_, causes) in checked.items()})
                else:
                    self.assertEqual(found, checked)

    def test_table_6_1_says_what_the_page_says(self) -> None:
        from pypdf import PdfReader  # Only needed here and by the reader itself.

        words = re.sub(r"\W+", " ", PdfReader(file_of(registry().documents[GS_DOC_ID], self.settings)).pages[4].extract_text().upper().replace("PO ", "P0 "))
        for code in registry().error_codes.values():
            text = re.sub(r"\W+", " ", display_text(code).upper()).strip()
            with self.subTest(code=code.code):
                # The print drops a letter or two: "In" for "in Diagnostics" cut at the edge of its cell.
                self.assertIn(" ".join(text.split()[:4]), words)

    def test_codes_without_a_standard_number(self) -> None:
        for page in ("6-5", "7-34"):
            text = "\n".join(row[3] for row in self.rows("document_id = %s AND page = %s", OSM_DOC_ID, page))
            with self.subTest(page=page):
                self.assertRegex(text, r"(?i)IL \| Interlock Switch Open")
                self.assertRegex(text, r"(?i)PwrFail")
                self.assertRegex(text, r"(?i)BA \\| AcelOff \\| Accelerator Motor")

    def test_a_table_keeps_its_cells(self) -> None:
        text = "\n".join(row[3] for row in self.rows("document_id = %s AND page = '3-10'", OSM_DOC_ID))
        rows = [[cell.strip() for cell in line.split(" | ")] for line in text.splitlines() if " | " in line]
        self.assertIn(["200V", "BLK", "J37"], [row[:3] for row in rows] + [["200V", *row[:2]] for row in rows])
        for wire, plug in (("BLK/RED", "J25"), ("BLK/YEL", "J42"), ("BLK/YEL", "J43")):
            self.assertTrue(any(wire in row and plug in row for row in rows), f"{wire} on {plug}")

    def test_pages_carry_their_printed_number(self) -> None:
        for document, offset in ((OSM_DOC_ID, {2: 60, 5: 160, 6: 212}), (GS_DOC_ID, {6: 0})):
            for _, page, _, _, _, _, _, pdf_page in self.rows("document_id = %s AND page ~ '^[0-9]-[0-9]+$'", document):
                section, number = map(int, page.split("-"))
                if section in offset:
                    self.assertEqual(pdf_page, number + offset[section], page)
        self.assertEqual({row[7] - int(row[1]) for row in self.rows("document_id = %s AND page ~ '^[0-9]+$'", OM_DOC_ID)}, {0})

    def test_unreadable_pages_come_from_the_checked_copy(self) -> None:
        self.assertEqual({row[6] for row in self.rows("document_id = %s AND page IN ('6-8', '6-13', '6-21')", GS_DOC_ID)}, {"checked_copy"})
        self.assertEqual({row[6] for row in self.rows("document_id <> %s", GS_DOC_ID)}, {"pdf_text"})

    def test_other_machines_are_marked(self) -> None:
        for page, other in (("10M", True), ("16M", False)):
            with self.subTest(page=page):
                self.assertEqual({bool(row) for row in [self.one("SELECT 'not_for:GS-X' = ANY(tags) FROM document_chunks WHERE document_id = %s AND page = %s LIMIT 1", PARTS_DOC_ID, page)]}, {other})

    def test_every_alias_is_a_word_of_the_manuals(self) -> None:
        text = " ".join(" ".join(words_of(f"{row[2]} {row[3]}")) for row in self.rows("true"))
        for name, _ in OTHER_NAMES:
            with self.subTest(name=name):
                self.assertIn(" ".join(words_of(name)), text)


class StoringTest(PagesCase):
    def test_nothing_is_read_twice(self) -> None:
        with mock.patch("backend.documents.ingest._read_all", side_effect=lambda jobs: iter(jobs and self.fail("read again"))):
            self.assertEqual({outcome.state for outcome in Ingest(self.settings, self.database, registry()).run()}, {"unchanged"})

    def test_a_missing_or_different_file_changes_nothing(self) -> None:
        folder = temp_dir() / "data"
        shutil.copytree(DATA_DIR, folder, ignore=shutil.ignore_patterns("*.pdf", "*.sqlite"))
        settings = dataclasses.replace(self.settings, data_dir=folder)
        guide = registry().documents[GS_DOC_ID]
        ingest = Ingest(settings, self.database, registry())
        before = self.one("SELECT count(*) FROM document_chunks WHERE document_id = %s", GS_DOC_ID)
        self.assertEqual([(o.state, o.passages) for o in ingest.run([GS_DOC_ID])], [("missing", before)])
        file_of(guide, settings).write_bytes(file_of(guide, self.settings).read_bytes() + b"%")
        self.assertEqual([(o.state, o.passages) for o in ingest.run([GS_DOC_ID])], [("refused", before)])
        with self.assertRaises(KeyError):
            ingest.run(["somebody_elses_manual"])
        self.assertEqual(self.one("SELECT count(*) FROM document_chunks WHERE document_id = %s", GS_DOC_ID), before)

    def test_bought_vectors_are_kept_and_not_bought_again(self) -> None:
        provider = CountingEmbedder()
        self.addCleanup(self._forget, provider.model)
        total = self.one("SELECT count(*) FROM document_chunks")
        Ingest(self.settings, self.database, registry(), provider).run()
        self.assertEqual(len(provider.sent), total)
        Ingest(self.settings, self.database, registry(), provider).run([GS_DOC_ID], force=True)
        self.assertEqual(len(provider.sent), total, "the text did not change, so its vectors stay")
        self.assertEqual(self.one("SELECT count(*) FROM embeddings WHERE model = %s", provider.model), total)
        search = Search(self.database, registry(), embedder=provider)
        request = search.understand("What does error code 75 mean?")
        self.assertEqual(search.search(request).space, provider.model)
        provider.broken = True
        answer = search.search(request)
        self.assertEqual((answer.space, answer.passages[0].error_codes), (LOCAL_MODEL, ("75",)), "without the provider the local vectors answer")

    def _forget(self, model: str) -> None:
        with self.database.write() as connection:
            connection.execute("DELETE FROM embeddings WHERE model = %s", (model,))
            connection.execute("DELETE FROM embedding_models WHERE model = %s", (model,))

    def test_the_local_model_is_the_same_every_time(self) -> None:
        texts = [("Sweep", "The sweep motor turns the crank arm."), ("Elevator", "The pin elevator lifts pins to the distributor."), ("Sweep", "The sweep board clears pins.")]
        a, b = LocalEmbedder.fit(texts), LocalEmbedder.fit(texts)
        self.assertTrue(np.array_equal(a.passages(texts), b.passages(texts)))
        self.assertTrue(np.allclose(LocalEmbedder.from_bytes(a.to_bytes()).question("sweep motor"), a.question("sweep motor"), atol=1e-3))
        self.assertFalse(a.question("Bundesliga").any(), "a question of unknown words is near nothing")


class SearchTest(PagesCase):
    def test_the_entry_about_a_code_comes_first(self) -> None:
        for code, text in (("75", "What does 75 mean?"), ("EL", "The display shows EL"), ("03", "Error code 03"), ("BA", "What causes BA?")):
            with self.subTest(code=code):
                first = self.find(text)[0]
                self.assertEqual(first.kind, "error_code_table")
                self.assertIn(code, first.error_codes)

    def test_the_same_entry_in_three_manuals_is_one_result(self) -> None:
        found = self.find("Problem: the sweep stays down after the table has set the pins")
        first = found[0]
        self.assertIn("Problem 16", first.heading)
        self.assertEqual({first.document_id, *(place.document_id for place in first.also_in)}, {OM_DOC_ID, OSM_DOC_ID, GS_DOC_ID})
        self.assertEqual(first.document_id, OM_DOC_ID, "the simulated machine's own manual is shown")
        self.assertEqual(len({f.entry for f in found if f.entry}), len([f for f in found if f.entry]))

    def test_other_machines_only_when_they_are_asked_for(self) -> None:
        def tagged(found: list[Found]) -> list[Found]:
            return [f for f in found if "not_for:GS-X" in f.tags]

        self.assertEqual(tagged(self.find("electronics box assembly part number", limit=20)), [])
        self.assertTrue(tagged(self.find("What is in the Silver Box?", limit=20)))
        self.assertTrue(tagged(self.find("electronics box assembly part number", limit=20, machine_model=None)))

    def test_filters(self) -> None:
        self.assertEqual({f.document_id for f in self.find("ball door", document_ids=(OM_DOC_ID,))}, {OM_DOC_ID})
        self.assertEqual({f.kind for f in self.find("ball door", kinds=("problem",))}, {"problem"})
        for found in self.find("how do I adjust it", components=("ball_return.ball_door",)):
            self.assertIn("ball_return.ball_door", found.component_ids)
        self.assertEqual(len(self.find("pin", limit=500)), 20, "never more than twenty")

    def test_what_the_manuals_do_not_speak_of(self) -> None:
        for text in ("How do I bake sourdough bread?", "Who won the football match?", "What is the capital of France?", "", "?!"):
            with self.subTest(text=text):
                self.assertFalse(self.search.search(self.search.understand(text)).supported)

    def test_a_question_is_never_a_statement(self) -> None:
        for text in ("'; DROP TABLE lanes; --", "sweep' OR '1'='1", "sweep & !table <-> (", "%(ids)s {0} \\ \x00", "ünïcödé 日本語 🎳"):
            with self.subTest(text=text):
                self.find(text)
        self.assertEqual(self.one("SELECT count(*) FROM lanes"), 4)

    def test_switch_a_is_found_although_a_is_an_article(self) -> None:
        self.assertIn(("2-4", True), {(f.page, "table.switch_a" in f.component_ids) for f in self.find("What does switch A do?")})

    def test_a_page_is_read_in_order(self) -> None:
        page = self.search.page(OSM_DOC_ID, "2-4")
        self.assertEqual([int(f.chunk_id.rsplit("/", 1)[1]) for f in page], list(range(1, len(page) + 1)))
        self.assertEqual(self.search.page(OSM_DOC_ID, "99-1"), [])

    def test_the_right_page_is_among_five(self) -> None:
        """The target of the brief is 90%. The numbers for the report come from evaluation/retrieval.py.

        The questions of the language model have a lower floor on purpose. They measure the search, and a
        test that only just passes would turn them into something the search is tuned for."""
        for name, floor in (("tuning", 0.9), ("heldout", 0.9), ("model2", 0.8)):
            with self.subTest(questions=name):
                result = summary(measure(self.search, load(name)))
                self.assertGreaterEqual(result["recall_at_5"], floor, result)


class RoutesTest(PagesCase):
    def client(self, **changes: Any) -> TestClient:
        settings = dataclasses.replace(self.settings, **changes)
        return TestClient(create_app(settings=settings, store=store()), base_url="http://127.0.0.1:8765", client=("127.0.0.1", 50000))

    def test_a_search_names_manual_edition_and_page(self) -> None:
        with self.client() as http:
            body = http.get("/api/v1/documents/search", params={"q": "What does the display mean by 75?", "limit": 3}).json()
            self.assertEqual((body["supported"], body["error_codes"], body["vector_space"], len(body["passages"])), (True, ["75"], LOCAL_MODEL, 3))
            first = body["passages"][0]
            self.assertEqual((first["document_id"], first["part_number"], first["page"], first["pdf_page"]), (OM_DOC_ID, "47-902005-GBR", "51", 51))
            self.assertEqual({(place["document_id"], place["page"]) for place in first["also_in"]}, {(OSM_DOC_ID, "6-11"), (GS_DOC_ID, "6-11")})
            page = http.get(f"/api/v1/documents/{first['document_id']}/pages/{first['page']}").json()
            self.assertIn(first["body"], [passage["body"] for passage in page["passages"]])
            by_part = http.get("/api/v1/documents/search", params={"q": "What does it do?", "component_id": "sweep.switch_sm"}).json()
            self.assertIn("sweep.switch_sm", by_part["passages"][0]["component_ids"])
            manuals = {d["document_id"]: d for d in http.get("/api/v1/documents").json()["documents"]}
            self.assertEqual(sorted(manuals), ALL_DOC_IDS)
            self.assertTrue(all(d["passages"] > 50 and d["file_present"] for d in manuals.values()))
            self.assertEqual(http.get("/health").json()["library"], {"manuals": 4, "passages": sum(d["passages"] for d in manuals.values()), "vector_space": LOCAL_MODEL})

    def test_a_manual_can_be_leafed_through(self) -> None:
        with self.client() as http:
            def page(label: str) -> dict[str, Any]:
                body: dict[str, Any] = http.get(f"/api/v1/documents/{OM_DOC_ID}/pages/{label}").json()
                return body

            here = page("51")
            self.assertEqual((here["before"], here["after"]), ("50", "52"))
            seen = [here]
            while seen[-1]["after"] is not None:
                seen.append(page(seen[-1]["after"]))
                self.assertEqual(seen[-1]["before"], seen[-2]["page"], "back leads to where one came from")
            self.assertEqual([p["pdf_page"] for p in seen], sorted({p["pdf_page"] for p in seen}))
            while seen[0]["before"] is not None:
                seen.insert(0, page(seen[0]["before"]))
            self.assertEqual(sum(len(p["passages"]) for p in seen), next(d["passages"] for d in http.get("/api/v1/documents").json()["documents"] if d["document_id"] == OM_DOC_ID))

    def test_bad_requests(self) -> None:
        with self.client() as http:
            for path, status in (
                ("search", 422), ("search?q=x&limit=99", 422), ("search?q=x&kind=novel", 422), ("search?q=x&component_id=sweep.nothing", 422), ("search?q=x&code=%27--", 422),
                (f"search?q={'x' * 1001}", 422), (f"{OSM_DOC_ID}/pages/99-9", 404), ("..%2F..%2Fetc/pages/1", 404), (f"{OSM_DOC_ID}/pages/%27%20OR%201", 422),
            ):
                with self.subTest(path=path[:60]):
                    answer = http.get(f"/api/v1/documents/{path}")
                    self.assertEqual((answer.status_code, answer.headers.get("x-missing")), (status, None))

    def test_a_page_of_a_manual_that_nobody_has_loaded(self) -> None:
        library = [row | {"passages": 0 if row["document_id"] == OM_DOC_ID else row["passages"]} for row in Search(self.database, registry()).documents()]
        with self.client() as http, mock.patch.object(Search, "documents", return_value=library), mock.patch.object(Search, "page", return_value=[]):
            for document, missing in ((OM_DOC_ID, "manual"), (OSM_DOC_ID, None)):
                answer = http.get(f"/api/v1/documents/{document}/pages/52")
                self.assertEqual((answer.status_code, answer.headers.get("x-missing")), (404, missing), "the game tells a manual that is not there from a page without words")

    def test_reading_manuals_needs_the_token_and_runs_once(self) -> None:
        with self.client(api_token="secret-for-this-test") as http:
            url, here = "/api/v1/documents/ingest", {"Authorization": "Bearer secret-for-this-test"}
            self.assertEqual(http.post(url, json={}).status_code, 401)
            self.assertEqual(http.post(url, json={"document_ids": ["not_ours"]}, headers=here).status_code, 422)
            self.assertEqual(http.post(url, json={"path": "/etc/passwd"}, headers=here).status_code, 422)
            self.assertEqual(http.get(url).json()["state"], "idle")
            hold = threading.Event()
            real = Ingest.run
            with mock.patch.object(Ingest, "run", autospec=True, side_effect=lambda *args: (hold.wait(10), real(*args))[1]):
                self.assertEqual(http.post(url, json={}, headers=here).status_code, 202)
                self.assertEqual(http.post(url, json={}, headers=here).status_code, 409)
                self.assertEqual(http.get("/api/v1/documents/search", params={"q": "sweep"}).status_code, 200, "searching goes on")
                hold.set()
                for _ in range(200):
                    state = http.get(url).json()
                    if state["state"] != "running":
                        break
                    threading.Event().wait(0.02)
            self.assertEqual((state["state"], {o["state"] for o in state["outcomes"]}, len(state["outcomes"])), ("done", {"unchanged"}, 4))


class WithoutDatabaseTest(unittest.TestCase):
    def test_every_route_says_so(self) -> None:
        settings = dataclasses.replace(offline_settings(), database_url="postgresql://nobody@127.0.0.1:1/none", reader_password="x")
        with TestClient(create_app(settings=settings, store=store()), base_url="http://127.0.0.1:8765", client=("127.0.0.1", 50000)) as http:
            for path in ("", "/search?q=sweep", f"/{OSM_DOC_ID}/pages/2-4"):
                with self.subTest(path=path):
                    reply = http.get(f"/api/v1/documents{path}")
                    self.assertEqual((reply.status_code, reply.headers.get("retry-after")), (503, "5"))
            self.assertEqual(http.post("/api/v1/documents/ingest", json={}).status_code, 503)
            self.assertNotIn("library", http.get("/health").json())


if __name__ == "__main__":
    unittest.main()
