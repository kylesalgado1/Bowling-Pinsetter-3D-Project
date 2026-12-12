"""Track 0 contract tests.

They check that every data file validates against its JSON Schema, that every
component ID used anywhere exists in data/components/components.json, and that
the shared files agree with each other.

Run: .venv/bin/python -m unittest discover -s tests/contract -t . -v
"""

from __future__ import annotations

import copy
import hashlib
import json
import re
import unittest
from collections.abc import Iterator
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "data"
SCHEMAS = DATA / "schemas"
DOCS = ROOT / "docs"

ID_PATTERN = re.compile(r"^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(\.[0-9]{2})?$")
GS_DOC_ID = "GS-TS-47-902739-000"
GS_PDF = DATA / "documentation" / f"{GS_DOC_ID}.pdf"
OSM_DOC_ID = "bb_osm_47_902735_000"      # Operations & Service Manual 47-902735-000 (data/documentation/SOURCES.md)
PARTS_DOC_ID = "bb_parts_47_902712_000"  # Service Parts Catalog 47-902712-000 (data/documentation/SOURCES.md)
# GS-X Operation Manual 47-902005-GBR (registered 2026-12-11 with Kyle's approval; SOURCES.md).
OM_DOC_ID = "bb_om_47_902005_gbr"


def known_doc_ids() -> set[str]:
    """The documents data/ may cite: error_codes.json's document and other_documents."""
    return {ERROR_CODES["document"]["doc_id"]} | {d["doc_id"] for d in ERROR_CODES.get("other_documents", [])}


# OSM: printed S-N is PDF page N + OSM_PDF_OFFSET[S] (checked against the page footers, SOURCES.md).
OSM_PDF_OFFSET = {1: 24, 2: 60, 3: 86, 4: 136, 5: 160, 6: 212, 7: 234, 8: 272}
OSM_PAGES = 290
# GS-X OM: printed page N is PDF page N (62 pages, no front matter offset; SOURCES.md).
OM_PAGES = 62
# Parts catalog: printed <N><letter> is PDF page N + PARTS_PDF_OFFSET[letter] (SOURCES.md).
PARTS_PDF_OFFSET = {"F": 76, "J": 160, "N": 276}
PARTS_PAGES = 344

# Table 6-1 (p.6-5): every code the manual lists, checked page by page in Track 0.
TABLE_6_1_CODES: frozenset[str] = frozenset(
    ["P0"]
    + [f"{n:02d}" for n in range(1, 11)]
    + [str(n) for n in range(50, 60)]
    + [str(n) for n in range(60, 68)]
    + [str(n) for n in range(70, 77)]
    + [str(n) for n in range(90, 96)]
    + ["EJ", "EL", "J1", "J2", "BA"]
)

# SPEC section 8 gameplay probabilities per eligible event.
SPEC_PROBABILITIES: dict[str, float] = {"P0": 0.001, "J1": 0.005, "J2": 0.003, "EL": 0.002, "EJ": 0.004, "BA": 0.001}
SPEC_PROBABILITIES.update({f"{n:02d}": 0.0015 for n in range(1, 11)})
SPEC_PROBABILITIES.update({str(n): 0.0002 for n in range(50, 60)})
SPEC_PROBABILITIES.update({str(n): 0.0005 for n in list(range(60, 68)) + list(range(70, 77))})
SPEC_PROBABILITIES.update({str(n): 0.0002 for n in range(90, 96)})

# Which schema each data file must satisfy. Any other JSON under data/ fails the test.
DATA_SCHEMAS: list[tuple[str, str]] = [
    ("components/components.json", "component.schema.json"),
    ("error_codes/*.json", "error_code.schema.json"),
    ("machine_states.json", "machine_state.schema.json"),
    ("probabilities/*.json", "probability_config.schema.json"),
    ("repair_procedures/*.json", "repair_procedure.schema.json"),
]

# Keys whose values are component IDs, anywhere in any data file.
COMPONENT_KEYS = {"component_id", "parent_id", "target_component_id", "actuator_component_id"}
COMPONENT_LIST_KEYS = {"component_ids"}

# Docs whose backticked component IDs must exist in the registry.
CONTRACT_DOCS = ["ASSET_CONTRACT.md", "EVENTS.md", "MACHINE_STATES.md"]
FILE_EXTENSIONS = {"glb", "gltf", "json", "md", "blend", "py", "gd", "pdf", "png", "tscn", "txt", "env"}


def load_json(path: Path) -> Any:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def load_schemas() -> tuple[dict[str, dict[str, Any]], Registry]:
    schemas: dict[str, dict[str, Any]] = {}
    registry: Registry = Registry()
    for path in sorted(SCHEMAS.glob("*.schema.json")):
        schema = load_json(path)
        schemas[path.name] = schema
        registry = registry.with_resource(schema["$id"], Resource.from_contents(schema))
    return schemas, registry


SCHEMA_MAP, REGISTRY = load_schemas()


def validator(schema_name: str) -> Draft202012Validator:
    return Draft202012Validator(SCHEMA_MAP[schema_name], registry=REGISTRY)


def schema_errors(instance: Any, schema_name: str) -> list[str]:
    return [
        f"{'/'.join(str(p) for p in error.absolute_path) or '<root>'}: {error.message}"
        for error in validator(schema_name).iter_errors(instance)
    ]


def data_files() -> Iterator[tuple[Path, str]]:
    for pattern, schema_name in DATA_SCHEMAS:
        for path in sorted(DATA.glob(pattern)):
            yield path, schema_name


def walk_component_ids(node: Any, where: str) -> Iterator[tuple[str, str]]:
    if isinstance(node, dict):
        for key, value in node.items():
            if key in COMPONENT_KEYS and isinstance(value, str):
                yield value, f"{where}/{key}"
            elif key in COMPONENT_LIST_KEYS and isinstance(value, list):
                for item in value:
                    if isinstance(item, str):
                        yield item, f"{where}/{key}"
            else:
                yield from walk_component_ids(value, f"{where}/{key}")
    elif isinstance(node, list):
        for index, item in enumerate(node):
            yield from walk_component_ids(item, f"{where}[{index}]")


def doc_component_ids(text: str) -> set[str]:
    found: set[str] = set()
    for token in re.findall(r"`([^`\s]+)`", text):
        base = token.split("__", 1)[0]
        if ID_PATTERN.match(base) and base.rsplit(".", 1)[-1] not in FILE_EXTENSIONS:
            found.add(base)
    return found


def citations_of(node: Any, doc_id: str) -> Iterator[dict[str, Any]]:
    """Every citation of `doc_id` anywhere in a parsed JSON document."""
    if isinstance(node, dict):
        if node.get("doc_id") == doc_id and "page" in node:
            yield node
        for value in node.values():
            yield from citations_of(value, doc_id)
    elif isinstance(node, list):
        for item in node:
            yield from citations_of(item, doc_id)


def checked_json_files() -> Iterator[Path]:
    """The schema-mapped data files plus data/documentation/fault_facts.json (its citations are
    checked since 2026-12-11, Kyle approved)."""
    for path, _ in data_files():
        yield path
    facts = DATA / "documentation" / "fault_facts.json"
    if facts.exists():
        yield facts


def event_names() -> list[str]:
    text = (DOCS / "EVENTS.md").read_text(encoding="utf-8")
    return re.findall(r"^\| `([a-z][a-z0-9_]*)` \|", text, flags=re.MULTILINE)


COMPONENTS: dict[str, Any] = load_json(DATA / "components" / "components.json")
REGISTRY_IDS: set[str] = {c["id"] for c in COMPONENTS["components"]}
ERROR_CODES: dict[str, Any] = load_json(DATA / "error_codes" / "error_codes.json")
MACHINE: dict[str, Any] = load_json(DATA / "machine_states.json")


class SchemaFilesTest(unittest.TestCase):
    def test_every_schema_is_valid_draft_2020_12(self) -> None:
        self.assertGreaterEqual(len(SCHEMA_MAP), 8)
        for name, schema in SCHEMA_MAP.items():
            with self.subTest(schema=name):
                Draft202012Validator.check_schema(schema)

    def test_required_schemas_exist(self) -> None:
        expected = {
            "common.schema.json", "component.schema.json", "error_code.schema.json", "root_cause.schema.json",
            "repair_procedure.schema.json", "probability_config.schema.json", "machine_state.schema.json",
            "ai_response.schema.json",
        }
        self.assertEqual(expected - set(SCHEMA_MAP), set())

    def test_every_ref_resolves(self) -> None:
        def refs(node: Any) -> Iterator[str]:
            if isinstance(node, dict):
                for key, value in node.items():
                    if key == "$ref" and isinstance(value, str):
                        yield value
                    else:
                        yield from refs(value)
            elif isinstance(node, list):
                for item in node:
                    yield from refs(item)

        for name, schema in SCHEMA_MAP.items():
            resolver = REGISTRY.resolver(base_uri=schema["$id"])
            for ref in refs(schema):
                with self.subTest(schema=name, ref=ref):
                    resolver.lookup(ref)


class DataFilesTest(unittest.TestCase):
    def test_every_data_file_has_a_schema(self) -> None:
        mapped = {path for path, _ in data_files()}
        for path in DATA.rglob("*.json"):
            if SCHEMAS in path.parents or (DATA / "documentation") in path.parents:
                continue
            with self.subTest(file=str(path.relative_to(ROOT))):
                self.assertIn(path, mapped, "no schema is assigned to this data file")

    def test_every_data_file_validates(self) -> None:
        files = list(data_files())
        self.assertGreaterEqual(len(files), 3)
        for path, schema_name in files:
            with self.subTest(file=str(path.relative_to(ROOT))):
                self.assertEqual(schema_errors(load_json(path), schema_name), [])


class ComponentRegistryTest(unittest.TestCase):
    def test_ids_are_unique_and_follow_the_grammar(self) -> None:
        ids = [c["id"] for c in COMPONENTS["components"]]
        self.assertEqual(len(ids), len(set(ids)), "duplicate component IDs")
        for cid in ids:
            with self.subTest(id=cid):
                self.assertRegex(cid, ID_PATTERN)

    def test_subsystem_matches_first_segment(self) -> None:
        for component in COMPONENTS["components"]:
            with self.subTest(id=component["id"]):
                self.assertEqual(component["subsystem"], component["id"].split(".")[0])

    def test_parents_exist_and_form_no_cycle(self) -> None:
        parents = {c["id"]: c["parent_id"] for c in COMPONENTS["components"]}
        for cid in parents:
            seen: set[str] = set()
            current: str | None = cid
            with self.subTest(id=cid):
                while current is not None:
                    self.assertNotIn(current, seen, "parent cycle")
                    seen.add(current)
                    self.assertIn(current, parents, "parent_id not in registry")
                    current = parents[current]

    def test_documented_entries_cite_a_known_document(self) -> None:
        known_docs = known_doc_ids()
        for component in COMPONENTS["components"]:
            with self.subTest(id=component["id"]):
                if component["status"] == "documented":
                    self.assertTrue(component["doc_refs"])
                else:
                    self.assertEqual(component["doc_refs"], [], "TODO(UNVERIFIED) entries carry no citation")
                for ref in component["doc_refs"]:
                    self.assertIn(ref["doc_id"], known_docs)

    def test_gs_pdf_page_matches_printed_label(self) -> None:
        # GS Section 6: printed label 6-N is PDF page N.
        def citations(node: Any) -> Iterator[dict[str, Any]]:
            if isinstance(node, dict):
                if node.get("doc_id") == GS_DOC_ID and "page" in node:
                    yield node
                for value in node.values():
                    yield from citations(value)
            elif isinstance(node, list):
                for item in node:
                    yield from citations(item)

        for path in checked_json_files():
            for citation in citations(load_json(path)):
                with self.subTest(file=path.name, page=citation["page"]):
                    section, number = (int(part) for part in citation["page"].split("-"))
                    self.assertEqual(section, 6)
                    self.assertTrue(1 <= number <= 21)
                    if "pdf_page" in citation:
                        self.assertEqual(citation["pdf_page"], number)


    def test_citations_name_a_known_document(self) -> None:
        def docs(node: Any) -> Iterator[str]:
            if isinstance(node, dict):
                # A located citation; an unlocated fact says doc_id "TODO(UNVERIFIED)" (CLAUDE.md).
                if "doc_id" in node and "page" in node and node["doc_id"] != "TODO(UNVERIFIED)":
                    yield node["doc_id"]
                for value in node.values():
                    yield from docs(value)
            elif isinstance(node, list):
                for item in node:
                    yield from docs(item)

        for path in checked_json_files():
            for doc_id in docs(load_json(path)):
                with self.subTest(file=path.name, doc_id=doc_id):
                    self.assertIn(doc_id, known_doc_ids())

    def test_osm_citations_carry_the_right_pdf_page(self) -> None:
        # The OSM's sections restart their page numbers, so every OSM citation must give pdf_page.
        def citations(node: Any) -> Iterator[dict[str, Any]]:
            if isinstance(node, dict):
                if node.get("doc_id") == OSM_DOC_ID and "page" in node:
                    yield node
                for value in node.values():
                    yield from citations(value)
            elif isinstance(node, list):
                for item in node:
                    yield from citations(item)

        for path in checked_json_files():
            for citation in citations(load_json(path)):
                with self.subTest(file=path.name, page=citation["page"]):
                    section, number = (int(part) for part in citation["page"].split("-"))
                    self.assertIn(section, OSM_PDF_OFFSET)
                    self.assertIn("pdf_page", citation)
                    self.assertEqual(citation["pdf_page"], number + OSM_PDF_OFFSET[section])
                    self.assertLessEqual(citation["pdf_page"], OSM_PAGES)

    def test_other_documents_are_registered(self) -> None:
        self.assertEqual({d["doc_id"] for d in ERROR_CODES["other_documents"]}, {OSM_DOC_ID, PARTS_DOC_ID, OM_DOC_ID})
        for document in ERROR_CODES["other_documents"]:
            with self.subTest(doc_id=document["doc_id"]):
                self.assertRegex(document["sha256"], r"^[0-9a-f]{64}$")
                self.assertEqual(document["local_path"], f"data/documentation/{document['doc_id']}.pdf")

    def test_om_citations_carry_the_printed_page(self) -> None:
        # GS-X OM: printed page N is PDF page N; pdf_page is required (added 2026-12-11, Kyle approved).
        for path in checked_json_files():
            for citation in citations_of(load_json(path), OM_DOC_ID):
                with self.subTest(file=path.name, page=citation["page"]):
                    self.assertRegex(citation["page"], r"^[0-9]{1,2}$")
                    self.assertIn("pdf_page", citation)
                    self.assertEqual(citation["pdf_page"], int(citation["page"]))
                    self.assertTrue(1 <= citation["pdf_page"] <= OM_PAGES)

    def test_parts_citations_carry_the_right_pdf_page(self) -> None:
        # Parts catalog: printed <N><letter>; pdf_page is required and follows the section offset
        # (added 2026-12-11, Kyle approved).
        for path in checked_json_files():
            for citation in citations_of(load_json(path), PARTS_DOC_ID):
                with self.subTest(file=path.name, page=citation["page"]):
                    match = re.fullmatch(r"([0-9]{1,3})([A-Z])", citation["page"])
                    self.assertIsNotNone(match)
                    assert match is not None
                    self.assertIn(match.group(2), PARTS_PDF_OFFSET)
                    self.assertIn("pdf_page", citation)
                    self.assertEqual(citation["pdf_page"], int(match.group(1)) + PARTS_PDF_OFFSET[match.group(2)])
                    self.assertLessEqual(citation["pdf_page"], PARTS_PAGES)

    def test_other_documents_match_their_checked_files(self) -> None:
        for document in ERROR_CODES["other_documents"]:
            pdf = ROOT / document["local_path"]
            with self.subTest(doc_id=document["doc_id"]):
                if not pdf.exists():
                    self.skipTest(f"{pdf.relative_to(ROOT)} is not present; see data/documentation/SOURCES.md")
                self.assertEqual(hashlib.sha256(pdf.read_bytes()).hexdigest(), document["sha256"])


class ReferenceIntegrityTest(unittest.TestCase):
    def test_every_component_id_in_data_exists(self) -> None:
        for path, _ in data_files():
            for cid, where in walk_component_ids(load_json(path), path.name):
                with self.subTest(id=cid, at=where):
                    self.assertIn(cid, REGISTRY_IDS)

    def test_every_component_id_in_contract_docs_exists(self) -> None:
        for doc in CONTRACT_DOCS:
            for cid in sorted(doc_component_ids((DOCS / doc).read_text(encoding="utf-8"))):
                with self.subTest(doc=doc, id=cid):
                    self.assertIn(cid, REGISTRY_IDS)


class ErrorCodeRegistryTest(unittest.TestCase):
    def test_codes_match_table_6_1_exactly(self) -> None:
        codes = [c["code"] for c in ERROR_CODES["codes"]]
        self.assertEqual(len(codes), len(set(codes)), "duplicate codes")
        self.assertEqual(set(codes), TABLE_6_1_CODES)
        for code in codes:
            self.assertIsInstance(code, str)

    def test_standard_code_equals_key_unless_absent(self) -> None:
        for entry in ERROR_CODES["codes"]:
            with self.subTest(code=entry["code"]):
                if entry["standard_code"] is not None:
                    self.assertEqual(entry["standard_code"], entry["code"])
        ba = next(e for e in ERROR_CODES["codes"] if e["code"] == "BA")
        self.assertIsNone(ba["standard_code"], "BA has no standard code (Table 6-1, p.6-12)")

    def test_cause_ids_unique_within_a_code(self) -> None:
        for entry in ERROR_CODES["codes"]:
            ids = [c["cause_id"] for c in entry["causes"]]
            with self.subTest(code=entry["code"]):
                self.assertEqual(len(ids), len(set(ids)))

    def test_probabilities_are_the_spec_gameplay_values(self) -> None:
        for entry in ERROR_CODES["codes"]:
            with self.subTest(code=entry["code"]):
                self.assertEqual(entry["probability_source"], "gameplay_assumption")
                self.assertAlmostEqual(entry["base_probability"], SPEC_PROBABILITIES[entry["code"]])

    def test_diagnostic_only_codes_state_their_enable_condition(self) -> None:
        for entry in ERROR_CODES["codes"]:
            with self.subTest(code=entry["code"]):
                is_detect = entry["code"] in {str(n) for n in range(50, 60)}
                self.assertEqual(entry["type"] == "diagnostic_only", is_detect)
                if is_detect:
                    self.assertIn("Enable 50 Err", entry["enable_condition"])

    def test_sources_point_at_the_code_description_pages(self) -> None:
        for entry in ERROR_CODES["codes"]:
            with self.subTest(code=entry["code"]):
                self.assertEqual(entry["source"]["doc_id"], ERROR_CODES["document"]["doc_id"])
                self.assertIn(entry["source"]["page"], {"6-8", "6-9", "6-10", "6-11", "6-12"})

    def test_verified_entries_are_tied_to_the_checked_file(self) -> None:
        document = ERROR_CODES["document"]
        if any(e["extraction_status"] == "verified" for e in ERROR_CODES["codes"]):
            self.assertRegex(document.get("sha256", ""), r"^[0-9a-f]{64}$")
        if not GS_PDF.exists():
            self.skipTest(f"{GS_PDF.relative_to(ROOT)} is not present; download it from document.url")
        self.assertEqual(hashlib.sha256(GS_PDF.read_bytes()).hexdigest(), document["sha256"])

    def test_invalid_state_signatures_match_machine_states(self) -> None:
        states = {s.get("error_code"): s for s in MACHINE["states"] if s["kind"] == "invalid"}
        for entry in ERROR_CODES["codes"]:
            code = entry["code"]
            with self.subTest(code=code):
                if code in {str(n) for n in range(90, 96)}:
                    signature = entry["state_signature"]
                    state = states[code]["switch_signature"]
                    self.assertEqual(state["st"], signature["st_switch"])
                    self.assertEqual(state["a"], signature["a_switch"])
                    self.assertEqual(state["g"], signature["g_switch"])
                    self.assertEqual(state["sm"], signature["sm_switch"])
                    self.assertEqual(signature["a_switch"] == "closed", signature["table_position"] == "home")
                    self.assertEqual(signature["g_switch"] == "closed", signature["sweep_position"] == "down")
                else:
                    self.assertNotIn("state_signature", entry)


class MachineStatesTest(unittest.TestCase):
    def test_state_and_switch_ids_are_unique(self) -> None:
        for key, field in (("states", "state_id"), ("switches", "switch_id"), ("transitions", "transition_id"), ("interlocks", "interlock_id")):
            ids = [item[field] for item in MACHINE[key]]
            with self.subTest(list=key):
                self.assertEqual(len(ids), len(set(ids)))

    def test_transitions_connect_known_states_with_known_events(self) -> None:
        states = {s["state_id"] for s in MACHINE["states"]}
        events = set(event_names())
        for transition in MACHINE["transitions"]:
            with self.subTest(transition=transition["transition_id"]):
                self.assertIn(transition["from"], states)
                self.assertIn(transition["to"], states)
                self.assertIn(transition["trigger_event"], events, "event missing from docs/EVENTS.md")

    def test_switch_signatures_name_known_switches(self) -> None:
        switches = {s["switch_id"] for s in MACHINE["switches"]}
        for state in MACHINE["states"]:
            for switch_id in state.get("switch_signature", {}):
                with self.subTest(state=state["state_id"], switch=switch_id):
                    self.assertIn(switch_id, switches)

    def test_invalid_states_map_one_to_one_to_codes_90_to_95(self) -> None:
        codes = sorted(s["error_code"] for s in MACHINE["states"] if s["kind"] == "invalid")
        self.assertEqual(codes, [str(n) for n in range(90, 96)])


class EventsContractTest(unittest.TestCase):
    def test_event_names_are_unique_snake_case(self) -> None:
        names = event_names()
        self.assertGreaterEqual(len(names), 10)
        self.assertEqual(len(names), len(set(names)), "duplicate event names")
        for required in ("ball_detected", "pins_settled", "component_state_changed", "fault_raised"):
            self.assertIn(required, names)


class SchemaRejectsBadDataTest(unittest.TestCase):
    """The schemas must refuse the mistakes the contract forbids."""

    def code_entry(self) -> dict[str, Any]:
        return copy.deepcopy(next(e for e in ERROR_CODES["codes"] if e["code"] == "J1"))

    def registry_with(self, entry: dict[str, Any]) -> dict[str, Any]:
        doc = copy.deepcopy(ERROR_CODES)
        doc["codes"] = [entry]
        return doc

    def test_numeric_code_is_rejected(self) -> None:
        entry = self.code_entry()
        entry["code"] = 1
        self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_missing_required_field_is_rejected(self) -> None:
        entry = self.code_entry()
        del entry["source"]
        self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_unknown_field_is_rejected(self) -> None:
        entry = self.code_entry()
        entry["fix_error_button"] = True
        self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_bad_component_ids_are_rejected(self) -> None:
        for bad in ("table", "table.pinholder.01.switch", "Table.assembly", "table.pinholder.7", "deck-plate.x"):
            entry = self.code_entry()
            entry["causes"][0]["component_ids"] = [bad]
            with self.subTest(id=bad):
                self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_probability_above_one_is_rejected(self) -> None:
        entry = self.code_entry()
        entry["base_probability"] = 1.5
        self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_integer_citation_page_is_rejected(self) -> None:
        entry = self.code_entry()
        entry["source"]["page"] = 12
        self.assertTrue(schema_errors(self.registry_with(entry), "error_code.schema.json"))

    def test_documented_component_needs_a_citation(self) -> None:
        doc = copy.deepcopy(COMPONENTS)
        doc["components"][0]["doc_refs"] = []
        doc["components"][0]["status"] = "documented"
        self.assertTrue(schema_errors(doc, "component.schema.json"))

    def test_ai_response_accepts_the_closed_command_set(self) -> None:
        response = {
            "message": "Switch SM is made with the sweep forward.",
            "citations": [{"doc_id": GS_DOC_ID, "page": "6-12", "section": "Section 6: Error Code Description and Causes"}],
            "commands": [
                {"type": "focus_camera", "component_id": "sweep.assembly"},
                {"type": "highlight", "component_ids": ["sweep.switch_sm"], "role": "suspected"},
                {"type": "show_info", "component_id": "sweep.switch_sm"},
                {"type": "show_repair_step", "step_id": "check_sm_switch"},
                {"type": "demonstrate_normal_operation", "component_id": "sweep.assembly"},
                {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "6-12"},
                {"type": "clear_highlights"},
            ],
            "provider": "offline_fallback",
        }
        self.assertEqual(schema_errors(response, "ai_response.schema.json"), [])

    def test_ai_response_rejects_unknown_commands_and_red_highlights(self) -> None:
        base = {"message": "x", "citations": [], "commands": []}
        bad_commands = [
            {"type": "run_gdscript", "code": "queue_free()"},
            {"type": "highlight", "component_ids": ["sweep.switch_sm"], "role": "confirmed"},
            {"type": "focus_camera", "component_id": "sweep"},
            {"type": "clear_highlights", "extra": 1},
        ]
        for command in bad_commands:
            with self.subTest(command=command):
                self.assertTrue(schema_errors({**base, "commands": [command]}, "ai_response.schema.json"))

    def test_repair_procedure_schema_accepts_an_ordered_gated_procedure(self) -> None:
        procedure_file = {
            "schema_version": 1,
            "code": "J1",
            "procedures": [{
                "procedure_id": "j1_foreign_object",
                "cause_id": "foreign_object",
                "title": "Remove an object stuck in the table",
                "safety_prerequisites": [{"safety_flag": "mechanic_stop_switch_off", "value": True}],
                "steps": [{
                    "step_id": "remove_object",
                    "order": 1,
                    "description": "Remove the stuck object from the table.",
                    "precondition": {"safety_flag": "mechanic_stop_switch_off", "value": True},
                    "tool": None,
                    "target_component_id": "table.swing_shaft",
                    "interaction_type": "clear_obstruction",
                    "validation": {"component_id": "table.swing_shaft", "field": "obstruction", "op": "eq", "value": "none"},
                    "source": {"doc_id": GS_DOC_ID, "page": "6-12", "section": "Section 6: Error Code Description and Causes"},
                }],
                "verification": [{"component_id": "table.switch_ts1", "field": "sensor_state", "op": "eq", "value": "open"}],
                "source": "TODO(UNVERIFIED)",
            }],
        }
        self.assertEqual(schema_errors(procedure_file, "repair_procedure.schema.json"), [])
        broken = copy.deepcopy(procedure_file)
        broken["procedures"][0]["steps"][0]["interaction_type"] = "fix_error"
        self.assertTrue(schema_errors(broken, "repair_procedure.schema.json"))

    def test_probability_config_rejects_unlabeled_values(self) -> None:
        good = {
            "schema_version": 1, "source": "gameplay_assumption", "label": "Gameplay values, not Brunswick failure rates",
            "base_probabilities": {"J1": 0.005, "01": 0.0015}, "mode_multipliers": {"free_bowling": 0.0, "center_operations": 1.0},
        }
        self.assertEqual(schema_errors(good, "probability_config.schema.json"), [])
        for mutate in (
            lambda d: d.update(source="brunswick"),
            lambda d: d["base_probabilities"].update({"1": 0.1}),
            lambda d: d["base_probabilities"].update({"J1": -0.1}),
        ):
            bad = copy.deepcopy(good)
            mutate(bad)
            self.assertTrue(schema_errors(bad, "probability_config.schema.json"))


if __name__ == "__main__":
    unittest.main()
