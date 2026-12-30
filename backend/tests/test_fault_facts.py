"""Source-tagged fault facts for EL, EJ and BA (data/documentation/fault_facts.json).

The assistant must keep manual facts, field experience and inferred facts apart, and say
"unspecified in manual" for what no source gives.
"""

from __future__ import annotations

import re
import unittest
from typing import Any

from fastapi.testclient import TestClient

from backend.api.app import create_app
from backend.assistant.citations import ProviderStatement, enforce_citations
from backend.assistant.policy import build_policy
from backend.assistant.prompt import build_prompt
from backend.assistant.service import AssistantService, context_chunk
from backend.diagnostics.fault_facts import SOURCE_TAGS, FaultFact, FaultFacts
from backend.providers.offline import OfflineFallbackProvider
from backend.retrieval.chunks import CONTEXT_CHUNK_ID, FACTS_DOC_ID, Chunk
from backend.retrieval.fact_chunks import _fact_chunk, fact_chunk_id, fact_chunks, unspecified_chunk_id
from backend.schemas.models import AssistantContext, AssistantQuery, AssistantResponse
from backend.tests.support import (DATA_DIR, GS_DOC_ID, OM_DOC_ID, OSM_DOC_ID, expected_pdf_page, local_client, make_context,
                                   offline_settings, registry, store)

KYLE_NOTE = "supplied by Kyle 2026-12-11; page not yet located"
# Kyle's GS-X facts, located 2026-12-11 (docs/VERIFICATION_LOG.md).
KYLE_LOCATED = {
    "ej_trigger_kyle": (OSM_DOC_ID, "2-5"),
    "ej_causes_kyle": (OM_DOC_ID, "52"),
    "ej_shuts_off_kyle": (OSM_DOC_ID, "2-5"),
    "ej_clear_kyle": (OM_DOC_ID, "38"),
    "el_trigger_kyle": (OSM_DOC_ID, "2-15"),
    "el_switch_function_kyle": (OSM_DOC_ID, "2-15"),
    "ba_overload_kyle": (OSM_DOC_ID, "2-26"),
}
PAGE_LABEL = r"^([0-9]+-[0-9]+|[0-9]{1,3}|[0-9]{1,3}[A-Z])$"


def unlocated_fact() -> FaultFact:
    """A synthetic manual fact whose page is not located (none is left in the data)."""
    raw = {"codes": {"BA": {"facts": [{
        "fact_id": "ba_unlocated_example", "kind": "fact", "source_tag": "manual",
        "text": "The controller monitors the overload through the AS cable.",
        "source": {"doc_id": "TODO(UNVERIFIED)", "page": "TODO(UNVERIFIED)", "note": KYLE_NOTE},
    }]}}}
    entry = FaultFacts.from_json(raw).for_code("BA")
    assert entry is not None
    return entry.facts[0]
FACT_CODES = ("EL", "EJ", "BA")


def code_context(code: str, level: str = "beginner", **overrides: Any) -> dict[str, Any]:
    """A snapshot for a stopped `code` case: suspects are every cause of the code (beginner and
    intermediate), repair_progress lists every procedure of the code."""
    info = registry().error_codes[code]
    suspects = [{"code": code, "cause_id": c.cause_id, "component_ids": list(c.component_ids)} for c in info.causes]
    progress = [
        {"procedure_id": p.procedure_id, "completed": 0, "total": len({s.order for s in p.steps})}
        for p in registry().procedures_for_code(code)
    ]
    base: dict[str, Any] = {
        "displayed_code": code,
        "sensor_readings": {},
        "repair_progress": progress,
    }
    base.update(overrides)
    ctx = make_context(level, **base)
    ctx["suspected_causes"] = suspects if level != "expert" else []
    return ctx


def st(text: str, *ids: str) -> ProviderStatement:
    return ProviderStatement(text=text, chunk_ids=list(ids))


def with_facts(code: str, *store_ids: str) -> dict[str, Chunk]:
    chunks = {c.chunk_id: c for c in store().get_many(store_ids)}
    chunks.update({c.chunk_id: c for c in fact_chunks(registry(), [code])})
    chunks[CONTEXT_CHUNK_ID] = context_chunk()
    return chunks


class FaultFactsFileTest(unittest.TestCase):
    def test_every_fact_is_tagged_and_sourced(self) -> None:
        facts = registry().fault_facts
        self.assertEqual(sorted(facts.codes), sorted(FACT_CODES))
        for code in FACT_CODES:
            entry = facts.for_code(code)
            assert entry is not None
            self.assertTrue(entry.facts, code)
            for fact in entry.facts:
                label = f"{code}:{fact.fact_id}"
                self.assertIn(fact.source_tag, SOURCE_TAGS, label)
                self.assertIn(fact.kind, ("fact", "clear"), label)
                if re.search(r"\bCauses:", fact.text):
                    self.assertTrue(fact.cause_ids, f"{label}: a cause list is scoped by its causes")
                for cause_id in fact.cause_ids:
                    self.assertIsNotNone(registry().cause(code, cause_id), label)
                if fact.source_tag != "manual":
                    self.assertIsNone(fact.page, f"{label}: a non-manual fact has no document page")
                    self.assertIsNone(fact.doc_id, label)
                elif fact.located:
                    doc_id = str(fact.doc_id)
                    self.assertIn(doc_id, registry().documents, label)
                    self.assertTrue(registry().is_valid_doc_page(doc_id, str(fact.page)), label)
                    self.assertEqual(fact.pdf_page, expected_pdf_page(doc_id, str(fact.page)), f"{label}: printed page vs PDF page")
                    if fact.fact_id in KYLE_LOCATED:
                        self.assertEqual((doc_id, fact.page), KYLE_LOCATED[fact.fact_id], label)
                else:
                    self.assertEqual(fact.page, "TODO(UNVERIFIED)", label)
                    self.assertEqual(fact.note, KYLE_NOTE, label)

    def test_each_code_separates_manual_field_and_inferred(self) -> None:
        facts = registry().fault_facts
        ej = facts.for_code("EJ")
        el = facts.for_code("EL")
        ba = facts.for_code("BA")
        assert ej is not None and el is not None and ba is not None
        self.assertTrue(ej.by_tag("field_experience"))
        self.assertTrue(ba.by_tag("field_experience"))
        self.assertTrue(el.by_tag("field_experience"))
        self.assertEqual([f.fact_id for f in el.by_tag("inferred")], ["el_inferred_ss"])
        self.assertEqual([f.fact_id for f in el.by_tag("generic")], ["el_clear_generic"])
        self.assertEqual(el.clear_flow_tag, "generic")
        self.assertEqual(ej.clear_flow_tag, "manual")
        self.assertEqual(ba.clear_flow_tag, "field_experience")
        for code, entry in (("EJ", ej), ("EL", el), ("BA", ba)):
            located = [f for f in entry.by_tag("manual") if f.located]
            self.assertTrue(located, f"{code}: the local manual covers it (p.6-12)")
            for item in entry.unspecified:
                self.assertTrue(item.text.endswith("unspecified in manual."), item.text)
        self.assertEqual([u.field_name for u in ej.unspecified], ["machine_response.other_motors_stopped"])
        self.assertEqual([u.field_name for u in el.unspecified], ["machine_response", "clear_flow.specific"])
        self.assertEqual([u.field_name for u in ba.unspecified], ["trigger.limit_s", "overload_sensor"])
        self.assertIsNone(el.raw["machine_response"], "EL's machine response is null")
        self.assertIsNone(ba.raw["trigger"]["limit_s"], "BA has no timing")
        self.assertIsNone(ej.raw["machine_response"]["other_motors_stopped"])

    def test_kyles_facts_are_located(self) -> None:
        for code in FACT_CODES:
            entry = registry().fault_facts.for_code(code)
            assert entry is not None
            for fact in entry.facts:
                if fact.fact_id in KYLE_LOCATED:
                    self.assertTrue(fact.located, fact.fact_id)
                    self.assertEqual(fact.source_tag, "manual", fact.fact_id)

    def test_aliases(self) -> None:
        aliases = {a["canonical"]: a for a in registry().fault_facts.aliases}
        self.assertEqual(aliases["shark_switch"]["component_id"], "shark.pin_count_switch")
        self.assertIn("SS", aliases["shark_switch"]["aliases"])
        self.assertEqual(aliases["shark_switch"]["source_tag"], "inferred")
        self.assertEqual(aliases["shark_solenoid_linkage"]["component_id"], "shark.solenoid_linkage")
        self.assertIn("shark switch actuator link", aliases["shark_solenoid_linkage"]["aliases"])
        self.assertEqual(aliases["elevator_top_bracket"]["component_id"], "elevator.top_bracket")
        self.assertEqual(aliases["elevator_rear_guard"]["component_id"], "elevator.rear_guard")
        for alias in aliases.values():
            if alias.get("component_id") is not None:
                self.assertTrue(registry().has_component(alias["component_id"]), alias["canonical"])

    def test_a_missing_or_bad_file_gives_no_facts(self) -> None:
        self.assertEqual(FaultFacts.load(DATA_DIR / "no_such_dir").codes, {})
        bad = FaultFacts.from_json({"codes": {"EJ": {"facts": [{"fact_id": "x", "text": "t", "source_tag": "rumour"}]}}})
        entry = bad.for_code("EJ")
        assert entry is not None
        self.assertEqual(entry.facts, (), "an unknown source tag is dropped")


class FactChunkTest(unittest.TestCase):
    def test_only_located_manual_facts_are_document_chunks(self) -> None:
        for chunk in fact_chunks(registry(), FACT_CODES):
            self.assertTrue(chunk.supports_statements)
            if chunk.source_tag == "manual" and chunk.doc_id != FACTS_DOC_ID:
                self.assertTrue(chunk.is_document_chunk, chunk.chunk_id)
                self.assertRegex(chunk.page, PAGE_LABEL)
                self.assertTrue(registry().is_valid_doc_page(chunk.doc_id, chunk.page), chunk.chunk_id)
            else:
                self.assertFalse(chunk.is_document_chunk, chunk.chunk_id)
                self.assertEqual(chunk.doc_id, FACTS_DOC_ID)

    def test_cause_facts_follow_the_allowed_causes(self) -> None:
        all_ids = {c.chunk_id for c in fact_chunks(registry(), ["EJ"])}
        none_allowed = {c.chunk_id for c in fact_chunks(registry(), ["EJ"], frozenset())}
        self.assertIn(fact_chunk_id("EJ", "ej_field_pin_locations"), all_ids)
        self.assertNotIn(fact_chunk_id("EJ", "ej_field_pin_locations"), none_allowed)
        self.assertNotIn(fact_chunk_id("EJ", "ej_causes"), none_allowed)
        self.assertIn(fact_chunk_id("EJ", "ej_trigger_kyle"), none_allowed, "code-level facts stay")
        self.assertIn(unspecified_chunk_id("EJ", "machine_response.other_motors_stopped"), none_allowed)
        one = {c.chunk_id for c in fact_chunks(registry(), ["EJ"], frozenset({("EJ", "pin_caught")}))}
        self.assertIn(fact_chunk_id("EJ", "ej_field_pin_locations"), one)
        self.assertNotIn(fact_chunk_id("EJ", "ej_causes"), one, "lists causes not in play")

    def test_j1_has_no_fact_chunks(self) -> None:
        self.assertEqual(fact_chunks(registry(), ["J1", "J2"]), [])


class FactCitationGuardTest(unittest.TestCase):
    def guard(self, statement: ProviderStatement, code: str = "EJ") -> Any:
        ctx = AssistantContext.model_validate(code_context(code))
        return enforce_citations([statement], with_facts(code, f"code:{code}"), context=ctx, registry=registry())

    def test_a_field_experience_statement_survives_with_no_document_citation(self) -> None:
        answer = self.guard(st(
            "From field experience, a pin can jam at the bottom of the elevator.",
            fact_chunk_id("EJ", "ej_field_pin_locations"),
        ))
        self.assertEqual(answer.replaced_statements, 0, answer.message)
        self.assertEqual(answer.citations, [], "field experience is never a document citation")

    def test_field_experience_must_be_labelled(self) -> None:
        answer = self.guard(st("A pin can jam at the bottom of the elevator.", fact_chunk_id("EJ", "ej_field_pin_locations")))
        self.assertEqual(answer.replaced_statements, 1)

    def test_field_experience_cannot_pass_as_the_manual(self) -> None:
        answer = self.guard(st(
            "The manual says, from field experience, that a pin jams at the bottom of the elevator.",
            fact_chunk_id("EJ", "ej_field_pin_locations"),
        ))
        self.assertEqual(answer.replaced_statements, 1)

    def test_inferred_must_be_labelled(self) -> None:
        fid = fact_chunk_id("EL", "el_inferred_ss")
        self.assertEqual(self.guard(st("SS is the shark switch.", fid), "EL").replaced_statements, 1)
        self.assertEqual(self.guard(st("It is inferred that SS is the shark switch.", fid), "EL").replaced_statements, 0)
        self.assertEqual(
            self.guard(st("The manual says it is inferred that SS is the shark switch.", fid), "EL").replaced_statements, 1
        )

    def test_unspecified_must_be_said(self) -> None:
        uid = unspecified_chunk_id("EJ", "machine_response.other_motors_stopped")
        self.assertEqual(self.guard(st("Only the distributor motor stops.", uid)).replaced_statements, 1)
        kept = self.guard(st("Which other motors stop is unspecified in manual.", uid))
        self.assertEqual(kept.replaced_statements, 0)

    def test_located_manual_fact_becomes_a_citation(self) -> None:
        answer = self.guard(st("EC must be pulsed at least once every 6 seconds.", fact_chunk_id("EJ", "ej_trigger_local")))
        self.assertEqual(answer.replaced_statements, 0)
        self.assertEqual([(c.doc_id, c.page) for c in answer.citations], [(GS_DOC_ID, "6-12")])

    def test_unlocated_manual_fact_must_say_so(self) -> None:
        chunk = _fact_chunk(registry(), unlocated_fact())
        self.assertEqual(chunk.doc_id, FACTS_DOC_ID)
        chunks = with_facts("BA", "code:BA")
        chunks[chunk.chunk_id] = chunk
        ctx = AssistantContext.model_validate(code_context("BA"))
        bare = enforce_citations(
            [st("The manual says the controller monitors the overload through the AS cable.", chunk.chunk_id)],
            chunks, context=ctx, registry=registry(),
        )
        self.assertEqual(bare.replaced_statements, 1, "no page to show, so it must say the page is not located")
        answer = enforce_citations(
            [st("A manual (page not yet located) says the controller monitors the overload through the AS cable.", chunk.chunk_id)],
            chunks, context=ctx, registry=registry(),
        )
        self.assertEqual(answer.replaced_statements, 0)
        self.assertEqual(answer.citations, [], "no page to cite yet")

    def test_a_located_gsx_fact_is_cited_when_its_document_is_available(self) -> None:
        fid = fact_chunk_id("EJ", "ej_clear_om")
        ctx = AssistantContext.model_validate(code_context("EJ", available_docs=[GS_DOC_ID, OM_DOC_ID]))
        answer = enforce_citations(
            [st("Remove the guard from the back of the elevator assembly.", fid)],
            with_facts("EJ", "code:EJ"), context=ctx, registry=registry(),
        )
        self.assertEqual(answer.replaced_statements, 0, answer.message)
        self.assertEqual([(c.doc_id, c.page, c.pdf_page) for c in answer.citations], [(OM_DOC_ID, "38", 38)])

    def test_an_sop_chunk_does_not_back_a_manual_claim_on_field_experience(self) -> None:
        ctx = AssistantContext.model_validate(code_context("EJ"))
        chunks = with_facts("EJ", "code:EJ", "sop:step_1")
        fid = fact_chunk_id("EJ", "ej_field_pin_locations")
        text = "The manual says, from field experience, that a pin jams at the bottom of the elevator."
        with_sop = enforce_citations([st(text, fid, "sop:step_1")], chunks, context=ctx, registry=registry())
        self.assertEqual(with_sop.replaced_statements, 1)


CLEAR_FACTS = {"EJ": "ej_clear_kyle", "EL": "el_clear_generic", "BA": "ba_field_clear"}
CAUSE_LIST_FACTS = {"EJ": ["ej_causes", "ej_causes_kyle"], "EL": ["el_causes"], "BA": ["ba_causes"]}
INTENT_QUESTIONS = (
    "Why did the machine stop?",
    "What's next?",
    "Did I fix it?",
    "Where is it?",
    "How does this normally work?",
    "What should I inspect first?",
    "What tool do I need?",
)


class FactAnswerTest(unittest.TestCase):
    service: AssistantService

    @classmethod
    def setUpClass(cls) -> None:
        cls.service = AssistantService(registry(), OfflineFallbackProvider(registry()), store())

    def ask(self, question: str, code: str, level: str = "beginner") -> AssistantResponse:
        return self.service.answer(AssistantQuery.model_validate({"question": question, "context": code_context(code, level)}))

    def test_offline_meaning_separates_sources(self) -> None:
        for code in FACT_CODES:
            response = self.ask(f"What does {code} mean?", code)
            message = response.message
            self.assertIn("The manual (GS-TS-47-902739-000 p.6-12) says:", message, code)
            self.assertNotIn("page not yet located", message, code)
            self.assertIn(f"The manual ({OSM_DOC_ID} p.", message, code)
            self.assertIn("From field experience (not in the manual):", message, code)
            self.assertIn("unspecified in manual", message, code)
            for citation in response.citations:
                self.assertRegex(citation.page, PAGE_LABEL)
                self.assertNotEqual(citation.doc_id, FACTS_DOC_ID)
        el = self.ask("What does EL mean?", "EL").message
        self.assertIn("Inferred, not stated in the manual:", el)
        self.assertIn("Generic clear flow", el)
        ba = self.ask("What does BA mean?", "BA").message
        self.assertIn("wait 5 seconds", ba)
        self.assertIn("AcelOff", ba)

    def test_expert_gets_no_cause_specific_facts(self) -> None:
        ctx = AssistantContext.model_validate(code_context("EJ", "expert"))
        policy = build_policy(ctx, registry(), "What does EJ mean?")
        ids = {c.chunk_id for c in self.service.retrieve("What does EJ mean?", ctx, policy)}
        self.assertNotIn(fact_chunk_id("EJ", "ej_field_pin_locations"), ids)
        self.assertIn(fact_chunk_id("EJ", "ej_trigger_kyle"), ids)
        beginner = AssistantContext.model_validate(code_context("EJ"))
        ids = {c.chunk_id for c in self.service.retrieve("What does EJ mean?", beginner, build_policy(beginner, registry()))}
        self.assertIn(fact_chunk_id("EJ", "ej_field_pin_locations"), ids)

    def test_hidden_levels_get_no_cause_list_and_no_clear_steps(self) -> None:
        for code in FACT_CODES:
            for level in ("expert", "intermediate"):
                ctx = AssistantContext.model_validate(code_context(code, level))
                self.assertFalse(ctx.permissions.step_guidance)
                question = f"What does {code} mean?"
                policy = build_policy(ctx, registry(), question)
                ids = {c.chunk_id for c in self.service.retrieve(question, ctx, policy)}
                self.assertNotIn(fact_chunk_id(code, CLEAR_FACTS[code]), ids, f"{code} {level}")
                if level == "expert":
                    for fact_id in CAUSE_LIST_FACTS[code]:
                        self.assertNotIn(fact_chunk_id(code, fact_id), ids, f"{code} {level}")
                message = self.ask(question, code, level).message
                self.assertNotIn("wait 5 seconds", message, f"{code} {level}")
                self.assertNotIn("lock out power", message, f"{code} {level}")
                self.assertNotIn("Generic clear flow", message, f"{code} {level}")
                if level == "expert":
                    self.assertNotIn("Causes:", message, f"{code} {level}")

    def test_a_confirmed_cause_brings_its_field_experience(self) -> None:
        ctx = code_context("EJ", "intermediate", confirmed_root_cause={"code": "EJ", "cause_id": "pin_caught"})
        ctx["permissions"]["step_guidance"] = True
        query = AssistantQuery.model_validate({"question": "What does EJ mean?", "context": ctx})
        message = self.service.answer(query).message
        self.assertIn("From field experience (not in the manual):", message)
        self.assertIn("green circle sticker", message)
        self.assertIn("lock out power", message, "step guidance with a confirmed cause: the clear flow is given")

    def test_every_intent_answers_for_every_level(self) -> None:
        provider = OfflineFallbackProvider(registry())
        for code in FACT_CODES:
            for level in ("beginner", "intermediate", "expert"):
                ctx = AssistantContext.model_validate(code_context(code, level))
                for question in INTENT_QUESTIONS:
                    with self.subTest(code=code, level=level, question=question):
                        policy = build_policy(ctx, registry(), question)
                        chunks = self.service.retrieve(question, ctx, policy)
                        provider.answer(build_prompt(question, ctx, chunks, policy))  # never raises
                        response = self.service.answer(AssistantQuery(question=question, context=ctx))
                        self.assertEqual(response.provider, "offline_fallback")
                        self.assertTrue(response.message)
                stopped = self.ask("Why did the machine stop?", code, level).message
                self.assertNotEqual(stopped.strip(), "not supported by available documentation.", f"{code} {level}")

    def test_facts_reach_the_prompt_with_their_tags(self) -> None:
        ctx = AssistantContext.model_validate(code_context("EL"))
        policy = build_policy(ctx, registry(), "Why did it stop?")
        chunks = self.service.retrieve("Why did it stop?", ctx, policy)
        prompt = build_prompt("Why did it stop?", ctx, chunks, policy)
        self.assertIn("[INFERRED]", prompt.user_prompt)
        self.assertIn("[FIELD EXPERIENCE]", prompt.user_prompt)
        self.assertIn("[UNSPECIFIED IN MANUAL]", prompt.user_prompt)
        self.assertIn(f"[MANUAL, {OSM_DOC_ID} p.2-15]", prompt.user_prompt)
        self.assertIn(f"[MANUAL, {GS_DOC_ID} p.6-12]", prompt.user_prompt)
        self.assertIn("unspecified in manual", prompt.system_instruction)

    def test_facts_are_there_without_the_index(self) -> None:
        service = AssistantService(registry(), OfflineFallbackProvider(registry()), None)
        ctx = AssistantContext.model_validate(code_context("EJ"))
        chunks = service.retrieve("What does EJ mean?", ctx, build_policy(ctx, registry()))
        self.assertTrue(any(c.kind == "fault_fact" for c in chunks))


class FaultFactsRouteTest(unittest.TestCase):
    client: TestClient

    @classmethod
    def setUpClass(cls) -> None:
        cls.client = local_client(create_app(settings=offline_settings(), store=store()))

    def test_grouped_by_source_tag(self) -> None:
        body = self.client.get("/fault_facts/EJ").json()
        self.assertEqual(body["code"], "EJ")
        self.assertTrue(body["manual"])
        self.assertTrue(body["field_experience"])
        self.assertEqual(body["unspecified_in_manual"], ["Which motors stop beyond the distributor motor: unspecified in manual."])
        for fact in body["field_experience"]:
            self.assertEqual(fact["source_tag"], "field_experience")
            self.assertNotIn("page", fact["source"])
        kyle = [f for f in body["manual"] if f["fact_id"] in KYLE_LOCATED]
        self.assertEqual(len(kyle), 4)
        for fact in kyle:
            self.assertEqual((fact["source"]["doc_id"], fact["source"]["page"]), KYLE_LOCATED[fact["fact_id"]])
        self.assertFalse([f for f in body["manual"] if f["source"].get("page") == "TODO(UNVERIFIED)"])
        el = self.client.get("/fault_facts/EL").json()
        self.assertEqual([f["fact_id"] for f in el["inferred"]], ["el_inferred_ss"])

    def test_unknown_and_factless_codes(self) -> None:
        self.assertEqual(self.client.get("/fault_facts/ZZ").status_code, 404)
        j1 = self.client.get("/fault_facts/J1").json()
        self.assertEqual(j1["manual"], [])
        self.assertEqual(j1["unspecified_in_manual"], [])
        self.assertTrue(re.search(r"\S", j1["title"]))


if __name__ == "__main__":
    unittest.main()
