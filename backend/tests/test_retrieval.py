"""Chunk index: builds without the PDF, valid citations, ranking, FTS safety, PDF page filtering."""

from __future__ import annotations

import re
import shutil
import sqlite3
import unittest

from backend.diagnostics.registry import DataRegistry
from backend.retrieval.build_index import (
    EXPECTED_PROBLEM_COUNT,
    EXPECTED_SOP_STEPS,
    build_index,
    drop_reversed_lines,
    ensure_index,
    has_unpaired_columns,
    index_is_current,
    is_scrambled,
    read_metadata,
    verification_log_chunks,
)
from backend.retrieval.store import ChunkStore, sanitize_fts_query
from backend.tests.support import (ALL_DOC_IDS, CITED_ONLY, GS_DOC_ID, GS_PDF, VERIFICATION_LOG, registry,
                                   store, temp_dir)

REQUIRED_COLUMNS = {
    "chunk_id", "doc_id", "title", "version", "page", "pdf_page", "section", "machine_model",
    "codes", "component_ids", "kind", "source_kind", "text",
}


class IndexWithoutPdfTest(unittest.TestCase):
    def test_builds_without_pdf_and_has_no_page_text(self) -> None:
        s = store()
        stats = s.stats()
        self.assertGreater(stats.chunks, 400)
        self.assertNotIn("page_text", stats.by_kind)
        self.assertEqual(stats.pdf_text_pages, [])
        self.assertEqual(stats.by_kind["error_code"], len(registry().error_codes))
        self.assertEqual(stats.by_kind["problem"], EXPECTED_PROBLEM_COUNT)
        self.assertEqual(stats.documents, ALL_DOC_IDS)
        sop_steps = [c for c in s.by_kind("sop") if re.fullmatch(r"sop:step_[0-9]+", c.chunk_id)]
        self.assertEqual(len(sop_steps), EXPECTED_SOP_STEPS)

    def test_index_works_when_pdf_is_absent_from_data_dir(self) -> None:
        data = temp_dir() / "data"
        shutil.copytree(registry().data_dir, data, ignore=shutil.ignore_patterns("*.pdf", "*.sqlite*"))
        reg = DataRegistry(data)
        out = temp_dir() / "idx.sqlite"
        report = build_index(out, reg, VERIFICATION_LOG, use_pdf=True)
        self.assertFalse(report.pdf_present)
        self.assertEqual(read_metadata(out)["pdf_status"], {GS_DOC_ID: "absent"} | CITED_ONLY)

    def test_columns(self) -> None:
        conn = sqlite3.connect(str(store().path))
        try:
            columns = {row[1] for row in conn.execute("PRAGMA table_info(chunks)")}
        finally:
            conn.close()
        self.assertTrue(REQUIRED_COLUMNS <= columns)

    def test_service_manual_citations_are_indexed(self) -> None:
        # The TS1 actuator arm and J1's arm adjustment step cite the Operations & Service Manual; their chunks must
        # be in the index under that document, not dropped as an unknown document. (error_codes.json diagnostic
        # steps, expected behavior and notes are not indexed as chunks for any document.)
        conn = sqlite3.connect(str(store().path))
        try:
            ids = [row[0] for row in conn.execute("SELECT chunk_id FROM chunks")]
        finally:
            conn.close()
        osm = [c for c in store().get_many(ids) if c.doc_id == "bb_osm_47_902735_000"]
        self.assertTrue(osm)
        self.assertIn("5-39", {c.page for c in osm})
        self.assertTrue(all(c.pdf_page is not None for c in osm))

    def test_every_chunk_carries_a_valid_citation(self) -> None:
        reg = registry()
        conn = sqlite3.connect(str(store().path))
        try:
            ids = [row[0] for row in conn.execute("SELECT chunk_id FROM chunks")]
        finally:
            conn.close()
        for chunk in store().get_many(ids):
            with self.subTest(chunk=chunk.chunk_id):
                self.assertIn(chunk.doc_id, reg.documents)
                doc = reg.documents[chunk.doc_id]
                self.assertIn(chunk.page, doc.page_labels)
                self.assertTrue(chunk.section)
                self.assertEqual(chunk.version, doc.version)
                if chunk.pdf_page is not None and chunk.doc_id == GS_DOC_ID:
                    self.assertEqual(chunk.pdf_page, int(chunk.page.split("-")[1]))
                for cid in chunk.component_ids:
                    self.assertTrue(reg.has_component(cid), cid)

    def test_no_chunk_for_unverified_components_or_uncited_transitions(self) -> None:
        reg = registry()
        unverified = [c.component_id for c in reg.components.values() if c.status != "documented" or not c.doc_refs]
        self.assertTrue(unverified)
        for cid in unverified:
            self.assertIsNone(store().get(f"component:{cid}"))
        for transition in reg.machine_states["transitions"]:
            if not isinstance(transition.get("source"), dict):
                self.assertIsNone(store().get(f"transition:{transition['transition_id']}"))

    def test_component_chunks_make_no_placement_claims(self) -> None:
        # The manual names parts; their mounting locations are TODO(UNVERIFIED) (VERIFICATION_LOG.md).
        reg = registry()
        for chunk in store().by_kind("component"):
            cid = chunk.component_ids[0]
            with self.subTest(chunk=chunk.chunk_id):
                self.assertRegex(
                    chunk.text,
                    rf"^{re.escape(reg.display_name(cid))} \({re.escape(cid)}\) is named in the manual on page\(s\) "
                    r"[0-9]+-[0-9]+(, [0-9]+-[0-9]+)*\.$",
                )

    def test_problem_chunks_cite_their_pages(self) -> None:
        for chunk in store().by_kind("problem"):
            self.assertTrue(13 <= int(chunk.page.split("-")[1]) <= 21, chunk.chunk_id)
        self.assertEqual(store().get("problem:6a").page, "6-15")  # type: ignore[union-attr]
        self.assertEqual(store().get("problem:1").page, "6-13")  # type: ignore[union-attr]

    def test_j1_query_returns_j1_chunks_first(self) -> None:
        results = store().search("What does J1 mean?", codes=["J1"], limit=8)
        self.assertEqual(results[0].chunk.chunk_id, "code:J1")
        for r in results[:4]:
            self.assertIn("J1", r.chunk.codes)

    def test_component_match_ranks_component_chunks(self) -> None:
        results = store().search("where is it", component_ids=["table.switch_ts1"], limit=5)
        ids = [r.chunk.chunk_id for r in results]
        self.assertIn("switch:ts1", ids)

    def test_fts_only_query(self) -> None:
        results = store().search("ball does not return accelerator", limit=5)
        self.assertIn("problem:1", [r.chunk.chunk_id for r in results])

    def test_fts_sanitisation(self) -> None:
        self.assertEqual(sanitize_fts_query('J1" OR (NEAR(a b)) AND -x* col:val ^start'), '"j1" OR "near" OR "col" OR "val" OR "start"')
        self.assertEqual(sanitize_fts_query("the of and"), "")
        for nasty in ('"', "'", "(", ")", "*", "NOT", "AND OR NOT", 'a"b', "\x00", "ü ö", "x" * 5000):
            with self.subTest(nasty=nasty):
                store().search(nasty, limit=3)  # must not raise

    def test_get_and_stats(self) -> None:
        chunk = store().get("cause:J1:foreign_object")
        assert chunk is not None
        self.assertEqual(chunk.kind, "cause")
        self.assertIn("table.swing_shaft", chunk.component_ids)
        self.assertIsNone(store().get("nope"))

    def test_ensure_index_rebuilds_when_missing_or_stale(self) -> None:
        out = temp_dir() / "lazy.sqlite"
        reg = registry()
        self.assertFalse(index_is_current(out, reg, VERIFICATION_LOG, use_pdf=False))
        ensure_index(out, reg, VERIFICATION_LOG, use_pdf=False)
        self.assertTrue(index_is_current(out, reg, VERIFICATION_LOG, use_pdf=False))
        conn = sqlite3.connect(str(out))
        conn.execute("UPDATE metadata SET value = '\"old\"' WHERE key = 'sources_fingerprint'")
        conn.commit()
        conn.close()
        self.assertFalse(index_is_current(out, reg, VERIFICATION_LOG, use_pdf=False))
        ensure_index(out, reg, VERIFICATION_LOG, use_pdf=False)
        self.assertTrue(index_is_current(out, reg, VERIFICATION_LOG, use_pdf=False))

    def test_log_chunks_cite_the_page_of_every_sentence(self) -> None:
        by_id = {c.chunk_id: c for c in store().by_kind("sop")}
        # Display (p.6-3, p.6-12): the extended-code sentence is the p.6-12 footnote.
        self.assertEqual(by_id["sop:display"].page, "6-3")
        self.assertNotIn("extended code", by_id["sop:display"].text)
        self.assertEqual(by_id["sop:display:6-12"].page, "6-12")
        self.assertIn("extended code", by_id["sop:display:6-12"].text)
        # SOP step 3 (p.6-3): "The error symbol shows which switch failed" is p.6-4 text.
        self.assertEqual(by_id["sop:step_3"].page, "6-3")
        self.assertNotIn("failed to act normally", by_id["sop:step_3"].text)
        self.assertEqual(by_id["sop:step_3:6-4"].page, "6-4")
        self.assertIn("failed to act normally", by_id["sop:step_3:6-4"].text)
        for chunk in by_id.values():
            with self.subTest(chunk=chunk.chunk_id):
                self.assertEqual(chunk.pdf_page, int(chunk.page.split("-")[1]))
                self.assertNotRegex(chunk.text, r"p\.\s*[0-9]+-[0-9]+")

    def test_every_page_marker_of_a_log_line_gets_a_chunk(self) -> None:
        log = VERIFICATION_LOG.read_text(encoding="utf-8")
        chunks = verification_log_chunks(registry(), log, GS_DOC_ID)
        pages_by_base: dict[str, set[str]] = {}
        for chunk in chunks:
            if chunk.kind == "sop":
                base = chunk.chunk_id.split(":")[0] + ":" + chunk.chunk_id.split(":")[1]
                pages_by_base.setdefault(base, set()).add(chunk.page)
        sop = log.split("\n## SOP", 1)[1].split("\n## ", 1)[0]
        lines = {f"sop:step_{m.group(1)}": m.group(0) for m in re.finditer(r"(?m)^([0-9]+)\. .+$", sop)}
        for label, chunk_id in (("Display", "sop:display"), ("Cable Repair", "sop:cable_repair")):
            m = re.search(rf"(?m)^\*\*{re.escape(label)} \(.+$", log)
            assert m is not None
            lines[chunk_id] = m.group(0)
        for chunk_id, line in lines.items():
            markers = set(re.findall(r"p\.\s*([0-9]+-[0-9]+)", line))
            with self.subTest(chunk=chunk_id):
                self.assertTrue(markers)
                self.assertEqual(pages_by_base[chunk_id], markers)

    def test_always_retrieved_log_chunks_include_their_other_pages(self) -> None:
        from backend.assistant.policy import build_policy
        from backend.assistant.service import AssistantService
        from backend.providers.offline import OfflineFallbackProvider
        from backend.schemas.models import AssistantContext
        from backend.tests.support import make_context

        reg = registry()
        context = AssistantContext.model_validate(make_context("expert"))
        ids = {c.chunk_id for c in AssistantService(reg, OfflineFallbackProvider(reg), store()).retrieve(
            "What does the display show?", context, build_policy(context, reg))}
        self.assertTrue({"sop:display", "sop:display:6-12", "sop:step_3", "sop:step_3:6-4"} <= ids)

    def test_store_rejects_missing_file(self) -> None:
        with self.assertRaises(FileNotFoundError):
            ChunkStore(temp_dir() / "missing.sqlite")


class ScrambleDetectionTest(unittest.TestCase):
    def test_detects_reversed_layer(self) -> None:
        self.assertTrue(is_scrambled("Section 6: Troubleshooting 6-8 EDOC DEDNETXE *EDOC"))
        self.assertTrue(is_scrambled("eht elbat hctiws eht dna nip eht elbat"))
        self.assertFalse(is_scrambled("Bowling in Progress. The following information and procedures should be used."))

    def test_half_clean_half_reversed_page_keeps_only_the_clean_lines(self) -> None:
        raw = (
            "6-6 Section 6: Troubleshooting\nTable 6-2. Invalid Machine States.\n"
            "4. Clear the jam, repair or replace the failed part, or make the adjustment.\n"
            "5. Turn the STOP/RUN switch to the run position.\n"
            "dilavnI\nenihcaM\netatS\nhctiwS\n)09(0\n)0dlvnI( desolCemoHdesolCnepO peewS pU nepO toN drawroF\n"
        )
        self.assertFalse(is_scrambled(raw))  # the page-level detector alone misses it
        kept, dropped = drop_reversed_lines(raw)
        self.assertEqual(dropped, 6)
        self.assertIn("Turn the STOP/RUN switch", kept)
        self.assertNotRegex(kept.lower(), r"dilavni|hctiws|\)09\(")
        clean = "Cable Repair\n1. When a cable is inoperative, swap the cable with a spare.\nCheck the switch (open or closed)."
        self.assertEqual(drop_reversed_lines(clean), (clean, 0))

    def test_column_by_column_table_is_detected(self) -> None:
        codes = "\n".join(str(n) for n in range(59, 75))
        self.assertTrue(has_unpaired_columns(f"Section 6: Troubleshooting 6-5\n{codes}\nSwitch A is Not Expected But Found"))
        self.assertFalse(has_unpaired_columns("RUN\nSTOP STOP\nMODE ENTER\nSET SET\n(2)\nENTER KEY\nThe Error Display symbol."))


@unittest.skipUnless(GS_PDF.is_file(), "GS manual PDF absent (it is kept out of git)")
class IndexWithPdfTest(unittest.TestCase):
    def test_scrambled_landscape_pages_are_skipped(self) -> None:
        out = temp_dir() / "with_pdf.sqlite"
        report = build_index(out, registry(), VERIFICATION_LOG, use_pdf=True)
        self.assertTrue(report.pdf_present)
        scrambled = {s["page"] for s in report.skipped_pages if s["reason"] == "scrambled_text_layer"}
        self.assertEqual(scrambled, {f"6-{n}" for n in range(8, 22)})
        self.assertNotIn("6-2", report.pdf_text_pages)  # intentionally blank page
        self.assertTrue({"6-3", "6-4", "6-6", "6-7"} <= set(report.pdf_text_pages))
        # Table 6-1 extracts one column at a time (codes, then names): no code-description pairing.
        self.assertNotIn("6-5", report.pdf_text_pages)
        reasons = {(s["page"], s["reason"]) for s in report.skipped_pages}
        self.assertIn(("6-5", "table_layout_unpaired"), reasons)
        # Page 6-6 keeps its clean upper half; the rotated Table 6-2 comes out reversed and is dropped.
        self.assertIn(("6-6", "reversed_lines_dropped"), reasons)
        s = ChunkStore(out)
        for label in report.pdf_text_pages:
            chunk = s.get(f"page:{label}")
            assert chunk is not None
            self.assertEqual(chunk.source_kind, "pdf_text")
            self.assertEqual(chunk.pdf_page, int(label.split("-")[1]))
            with self.subTest(page=label):
                self.assertNotRegex(chunk.text.lower(), r"dilavni|hctiws|enihcam|desolc|drawrof")
        page_6 = s.get("page:6-6")
        assert page_6 is not None
        self.assertIn("Turn the STOP/RUN switch to the run position.", page_6.text)
        for n in range(8, 22):
            self.assertIsNone(s.get(f"page:6-{n}"))
        meta = read_metadata(out)
        self.assertEqual(meta["pdf_status"], {GS_DOC_ID: "used"} | CITED_ONLY)
        results = s.search("continuity ohmmeter cable", limit=10)
        self.assertIn("page:6-7", [r.chunk.chunk_id for r in results])


if __name__ == "__main__":
    unittest.main()
