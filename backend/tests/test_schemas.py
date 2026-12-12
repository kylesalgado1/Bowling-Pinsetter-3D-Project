"""Response models mirror data/schemas/ai_response.schema.json."""

from __future__ import annotations

import json
import unittest
from typing import Any

from jsonschema import Draft202012Validator
from pydantic import ValidationError
from referencing import Registry, Resource

from backend.schemas.models import COMMAND_ADAPTER, COMMAND_TYPES, AssistantResponse, Citation
from backend.tests.support import GS_DOC_ID, SCHEMAS_DIR

ALL_COMMANDS: list[dict[str, Any]] = [
    {"type": "focus_camera", "component_id": "table.swing_shaft"},
    {"type": "highlight", "component_ids": ["table.swing_shaft", "table.assembly"], "role": "suspected"},
    {"type": "highlight", "component_ids": ["table.switch_ts1"], "role": "repair_step"},
    {"type": "highlight", "component_ids": ["table.pinholder.07"], "role": "selected"},
    {"type": "show_info", "component_id": "table.switch_ts1"},
    {"type": "show_repair_step", "step_id": "remove_stuck_object"},
    {"type": "demonstrate_normal_operation", "component_id": "table.switch_ts1"},
    {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": "6-12"},
    {"type": "clear_highlights"},
]


def response_validator() -> Draft202012Validator:
    registry: Registry = Registry()
    schemas: dict[str, Any] = {}
    for path in SCHEMAS_DIR.glob("*.schema.json"):
        schema = json.loads(path.read_text(encoding="utf-8"))
        schemas[path.name] = schema
        registry = registry.with_resource(schema["$id"], Resource.from_contents(schema))
    return Draft202012Validator(schemas["ai_response.schema.json"], registry=registry)


class ResponseSchemaTest(unittest.TestCase):
    validator: Draft202012Validator

    @classmethod
    def setUpClass(cls) -> None:
        cls.validator = response_validator()

    def assert_valid(self, payload: Any) -> None:
        errors = [e.message for e in self.validator.iter_errors(payload)]
        self.assertEqual(errors, [], payload)

    def test_full_response_validates_against_json_schema(self) -> None:
        response = AssistantResponse(
            message="Code J1 (TS1 Jam).",
            citations=[
                Citation(doc_id=GS_DOC_ID, page="6-12", section="Section 6: Error Code Description and Causes", pdf_page=12),
                Citation(doc_id=GS_DOC_ID, page="6-3", section="Section 6: Bowling in Progress"),
            ],
            commands=[COMMAND_ADAPTER.validate_python(c) for c in ALL_COMMANDS],
            provider="offline_fallback",
        )
        payload = json.loads(response.model_dump_json(exclude_none=True))
        self.assert_valid(payload)
        self.assertNotIn("pdf_page", payload["citations"][1])

    def test_pdf_page_none_would_break_schema_so_it_is_excluded(self) -> None:
        citation = Citation(doc_id=GS_DOC_ID, page="6-3", section="s")
        with_none = {"message": "", "citations": [citation.model_dump()], "commands": [], "provider": "x"}
        self.assertTrue(list(self.validator.iter_errors(with_none)))
        self.assert_valid({"message": "", "citations": [citation.model_dump(exclude_none=True)], "commands": [], "provider": "x"})

    def test_every_command_type_round_trips(self) -> None:
        seen: set[str] = set()
        for raw in ALL_COMMANDS:
            command = COMMAND_ADAPTER.validate_python(raw)
            dumped = COMMAND_ADAPTER.dump_python(command, mode="json")
            self.assertEqual(dumped, raw)
            self.assertEqual(COMMAND_ADAPTER.validate_json(json.dumps(dumped)), command)
            self.assert_valid({"message": "m", "citations": [], "commands": [dumped], "provider": "p"})
            seen.add(raw["type"])
        self.assertEqual(seen, set(COMMAND_TYPES))

    def test_command_set_matches_json_schema(self) -> None:
        schema = json.loads((SCHEMAS_DIR / "ai_response.schema.json").read_text(encoding="utf-8"))
        schema_types = {branch["properties"]["type"]["const"] for branch in schema["$defs"]["command"]["oneOf"]}
        self.assertEqual(schema_types, set(COMMAND_TYPES))

    def test_confirmed_role_is_rejected(self) -> None:
        raw = {"type": "highlight", "component_ids": ["table.swing_shaft"], "role": "confirmed"}
        with self.assertRaises(ValidationError):
            COMMAND_ADAPTER.validate_python(raw)
        self.assertTrue(list(self.validator.iter_errors({"message": "", "citations": [], "commands": [raw]})))

    def test_unknown_type_and_extra_keys_are_rejected(self) -> None:
        for raw in (
            {"type": "run_gdscript", "code": "queue_free()"},
            {"type": "focus_camera", "component_id": "table.swing_shaft", "speed": 3},
            {"type": "focus_camera", "component_id": "Table.Swing"},
            {"type": "highlight", "component_ids": [], "role": "suspected"},
            {"type": "show_doc_reference", "doc_id": GS_DOC_ID, "page": 12},
            {"type": "show_repair_step", "step_id": "Bad-Step"},
        ):
            with self.subTest(raw=raw), self.assertRaises(ValidationError):
                COMMAND_ADAPTER.validate_python(raw)

    def test_citation_rules(self) -> None:
        with self.assertRaises(ValidationError):
            Citation(doc_id=GS_DOC_ID, page="p.12", section="s")
        with self.assertRaises(ValidationError):
            Citation(doc_id=GS_DOC_ID, page="6-12a", section="s")
        # GS-X OM ("38") and parts catalog ("36N") labels are valid (2026-12-11).
        Citation(doc_id="bb_om_47_902005_gbr", page="38", section="s", pdf_page=38)
        Citation(doc_id="bb_parts_47_902712_000", page="36N", section="s", pdf_page=312)
        with self.assertRaises(ValidationError):
            Citation(doc_id=GS_DOC_ID, page="6-12", section="s", pdf_page=0)
        with self.assertRaises(ValidationError):
            Citation.model_validate({"doc_id": GS_DOC_ID, "page": "6-12", "section": "s", "url": "x"})

    def test_response_forbids_extra_keys(self) -> None:
        with self.assertRaises(ValidationError):
            AssistantResponse.model_validate(
                {"message": "", "citations": [], "commands": [], "provider": "p", "actual_fault": "J1"}
            )


if __name__ == "__main__":
    unittest.main()
