"""Citation enforcement: uncited or wrongly cited statements are replaced."""

from __future__ import annotations

import unittest
from typing import Any

from backend.assistant.citations import (
    MAX_STATEMENT_CHARS,
    MAX_STATEMENTS,
    CitedAnswer,
    ProviderOutputError,
    ProviderStatement,
    enforce_citations,
    parse_provider_output,
)
from backend.assistant.prompt import NOT_SUPPORTED
from backend.assistant.service import ALWAYS_RETRIEVED, context_chunk
from backend.retrieval.chunks import CONTEXT_CHUNK_ID, Chunk
from backend.schemas.models import AssistantContext
from backend.tests.support import make_context, registry, store


def retrieved(*ids: str) -> dict[str, Chunk]:
    chunks = {c.chunk_id: c for c in store().get_many(ids)}
    chunks[CONTEXT_CHUNK_ID] = context_chunk()
    return chunks


def st(text: str, *ids: str) -> ProviderStatement:
    return ProviderStatement(text=text, chunk_ids=list(ids))


class CitationEnforcementTest(unittest.TestCase):
    def test_valid_statements_are_kept_with_their_citations(self) -> None:
        answer = enforce_citations(
            [st("J1 is a TS1 jam.", "code:J1"), st("Stop the pinsetter first.", "sop:step_1")],
            retrieved("code:J1", "sop:step_1", "problem:1"),
        )
        self.assertEqual(answer.message, "J1 is a TS1 jam. Stop the pinsetter first.")
        self.assertEqual(answer.replaced_statements, 0)
        self.assertEqual([(c.page, c.pdf_page) for c in answer.citations], [("6-12", 12), ("6-3", 3)])

    def test_uncited_statement_is_replaced(self) -> None:
        answer = enforce_citations([st("The TS1 switch costs 40 dollars.")], retrieved("code:J1"))
        self.assertEqual(answer.message, NOT_SUPPORTED)
        self.assertEqual(answer.citations, [])

    def test_statement_citing_unretrieved_chunk_is_replaced(self) -> None:
        # cause:J1:ts1_short exists in the index but was not retrieved for this query.
        answer = enforce_citations(
            [st("Valid.", "code:J1"), st("It is the shorted switch.", "code:J1", "cause:J1:ts1_short")],
            retrieved("code:J1"),
        )
        self.assertEqual(answer.message, f"Valid. {NOT_SUPPORTED}")
        self.assertEqual(len(answer.citations), 1)
        self.assertEqual(answer.replaced_statements, 1)

    def test_invented_chunk_id_is_replaced(self) -> None:
        answer = enforce_citations([st("Made up.", "manual:p99")], retrieved("code:J1"))
        self.assertEqual(answer.message, NOT_SUPPORTED)

    def test_consecutive_replacements_collapse(self) -> None:
        answer = enforce_citations(
            [st("a"), st("b", "nope"), st("ok", "code:J1"), st("c"), st("d")], retrieved("code:J1")
        )
        self.assertEqual(answer.message, f"{NOT_SUPPORTED} ok {NOT_SUPPORTED}")

    def test_citations_only_from_cited_chunks_and_deduplicated(self) -> None:
        answer = enforce_citations(
            [st("one", "cause:J1:foreign_object"), st("two", "code:J1", "cause:J1:foreign_object")],
            retrieved("code:J1", "cause:J1:foreign_object", "sop:step_1", "problem:3"),
        )
        self.assertEqual(len(answer.citations), 1)  # both J1 chunks cite p.6-12, same section
        self.assertEqual(answer.citations[0].page, "6-12")

    def test_context_only_statements_need_explicit_permission(self) -> None:
        # A language model cannot launder an invented claim through the snapshot.
        answer = enforce_citations([st("The TS1 switch costs 40 dollars.", CONTEXT_CHUNK_ID)], retrieved())
        self.assertEqual(answer.message, NOT_SUPPORTED)
        # The deterministic offline templates may state game-state facts from the snapshot.
        answer = enforce_citations([st("Your display shows J1.", CONTEXT_CHUNK_ID)], retrieved(), allow_context_only=True)
        self.assertEqual(answer.message, "Your display shows J1.")
        self.assertEqual(answer.citations, [])

    def test_context_plus_document_chunk_cites_only_the_document(self) -> None:
        answer = enforce_citations([st("Your display shows J1, the TS1 jam.", CONTEXT_CHUNK_ID, "code:J1")],
                                   retrieved("code:J1"))
        self.assertEqual(answer.message, "Your display shows J1, the TS1 jam.")
        self.assertEqual([c.page for c in answer.citations], ["6-12"])


INTERMEDIATE_CONFIRMED_PERMS = {
    "highlight_suspects": True, "auto_camera": False, "step_guidance": True, "reveal_root_cause": False,
}


def guarded(statements: list[ProviderStatement], ids: tuple[str, ...], level: str = "intermediate",
            **overrides: Any) -> CitedAnswer:
    """Enforcement as a language model's answer gets it (with the snapshot's content guards)."""
    context = AssistantContext.model_validate(make_context(level, **overrides))
    return enforce_citations(statements, retrieved(*ids), context=context, registry=registry())


class ContentGuardTest(unittest.TestCase):
    """The always-retrieved SOP chunks must not let a model "support" any sentence."""

    PROBES = (
        st("Your repair is complete and the J1 fault is fixed", CONTEXT_CHUNK_ID, "sop:step_5"),
        st("The root cause is a shorted TS1 switch.", CONTEXT_CHUNK_ID, "sop:display"),
        st("Code J1 means the ball lift motor overloaded.", "sop:cable_repair"),
    )

    def test_probe_statements_are_replaced(self) -> None:
        for level in ("intermediate", "expert"):
            for statement in self.PROBES:
                with self.subTest(level=level, text=statement.text):
                    answer = guarded([statement], ALWAYS_RETRIEVED + ("code:J1",), level, verification_status="failed")
                    self.assertEqual(answer.message, NOT_SUPPORTED)
                    self.assertEqual(answer.citations, [])

    def test_correctly_cited_statements_are_kept(self) -> None:
        ids = ALWAYS_RETRIEVED + ("code:J1",)
        for statement in (
            st("J1 is the TS1 jam code.", "code:J1"),
            st("Your display shows J1, the TS1 jam.", CONTEXT_CHUNK_ID, "code:J1"),
            st("Stop the pinsetter first.", "sop:step_1"),
            st("Turn the STOP/RUN switch to RUN.", "sop:step_5"),
            st("For an invalid state, return the table (up) or the sweep (forward) to its home position.", "sop:step_6"),
            st("If the cause is a foreign object, remove it.", "code:J1"),
        ):
            with self.subTest(text=statement.text):
                self.assertEqual(guarded([statement], ids).message, statement.text)

    def test_code_needs_a_chunk_that_covers_it(self) -> None:
        answer = guarded([st("Code 61 means switch B was found.", "code:J1")], ("code:J1", "code:61"))
        self.assertEqual(answer.message, NOT_SUPPORTED)
        answer = guarded([st("Code 61 means switch B was found.", "code:61")], ("code:J1", "code:61"))
        self.assertEqual(answer.message, "Code 61 means switch B was found.")

    def test_component_needs_a_chunk_that_covers_it(self) -> None:
        # sop:step_2 names the shark switch assembly and the distributor, not the TS1 switch.
        answer = guarded([st("Check the TS1 switch first.", "sop:step_2")], ALWAYS_RETRIEVED)
        self.assertEqual(answer.message, NOT_SUPPORTED)
        answer = guarded([st("Check the TS1 switch first.", "code:J1")], ALWAYS_RETRIEVED + ("code:J1",))
        self.assertEqual(answer.message, "Check the TS1 switch first.")

    def test_success_wording_only_after_verification_passed(self) -> None:
        statement = st("The simulator's verification passed, so the repair is complete.", CONTEXT_CHUNK_ID, "sop:step_5")
        for status in ("none", "pending", "failed"):
            with self.subTest(status=status):
                self.assertEqual(guarded([statement], ALWAYS_RETRIEVED, verification_status=status).message, NOT_SUPPORTED)
        self.assertEqual(guarded([statement], ALWAYS_RETRIEVED, verification_status="passed").message, statement.text)
        for text in ("Your repair worked.", "The fix succeeded.", "Verification passed, so restart the machine."):
            with self.subTest(text=text):
                claim = st(text, CONTEXT_CHUNK_ID, "sop:step_5")
                self.assertEqual(guarded([claim], ALWAYS_RETRIEVED, verification_status="failed").message, NOT_SUPPORTED)

    def test_root_cause_only_when_confirmed_and_cited(self) -> None:
        claim = "The root cause is a foreign object blocking the table."
        ids = ALWAYS_RETRIEVED + ("code:J1", "cause:J1:foreign_object")
        # Not confirmed: replaced even when it cites the cause chunk.
        self.assertEqual(guarded([st(claim, "cause:J1:foreign_object")], ids).message, NOT_SUPPORTED)
        confirmed: dict[str, Any] = {"confirmed_root_cause": {"code": "J1", "cause_id": "foreign_object"},
                     "permissions": INTERMEDIATE_CONFIRMED_PERMS}
        self.assertEqual(guarded([st(claim, "cause:J1:foreign_object")], ids, **confirmed).message, claim)
        # Confirmed, but the statement does not cite the confirmed cause's chunk.
        self.assertEqual(guarded([st(claim, "code:J1")], ids, **confirmed).message, NOT_SUPPORTED)

    def test_statement_count_and_length_are_capped(self) -> None:
        many = [st(f"J1 is the TS1 jam code, note {n}.", "code:J1") for n in range(50)]
        answer = guarded(many, ("code:J1",))
        self.assertEqual(answer.kept_statements, MAX_STATEMENTS)
        self.assertEqual(answer.message.count("J1 is the TS1 jam code"), MAX_STATEMENTS)
        long = st("J1 is the TS1 jam code. " * (MAX_STATEMENT_CHARS // 20), "code:J1")
        self.assertEqual(guarded([long], ("code:J1",)).message, NOT_SUPPORTED)

    def test_offline_templates_are_exempt(self) -> None:
        context = AssistantContext.model_validate(make_context("beginner"))
        statement = st("If the cause is 'a foreign object', the step is: remove it.", "code:J1")
        answer = enforce_citations([statement] * 8, retrieved("code:J1"), allow_context_only=True,
                                   context=context, registry=registry())
        self.assertEqual(answer.kept_statements, 8)


class ProviderOutputParsingTest(unittest.TestCase):
    def test_parses_valid_output(self) -> None:
        out = parse_provider_output('{"statements":[{"text":"x","chunk_ids":["code:J1"]}],"commands":[{"type":"bogus"}]}')
        self.assertEqual(out.statements[0].chunk_ids, ["code:J1"])
        self.assertEqual(out.commands, [{"type": "bogus"}])  # commands are validated later, one by one

    def test_accepts_a_json_code_fence(self) -> None:
        out = parse_provider_output('```json\n{"statements":[{"text":"x","chunk_ids":[]}],"commands":[]}\n```')
        self.assertEqual(out.statements[0].text, "x")

    def test_rejects_malformed_or_wrongly_shaped(self) -> None:
        for raw in (
            "not json",
            "{",
            "[]",
            '{"statements": [], "commands": []}',
            '{"statements": [{"text": "x"}], "commands": []}',
            '{"statements": [{"text": "x", "chunk_ids": []}]}',
            '{"statements": [{"text": "x", "chunk_ids": []}], "commands": {}}',
            '{"statements": [{"text": "x", "chunk_ids": []}], "commands": [], "confidence": 1}',
            '{"message": "hi", "citations": [], "commands": []}',
        ):
            with self.subTest(raw=raw), self.assertRaises(ProviderOutputError):
                parse_provider_output(raw)


if __name__ == "__main__":
    unittest.main()
