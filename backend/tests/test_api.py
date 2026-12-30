"""HTTP API: /health and /assistant/query, offline mode without a key, 422 on bad requests."""

from __future__ import annotations

import dataclasses
import json
import os
import subprocess
import sys
import unittest

from fastapi.testclient import TestClient

from backend.api.app import create_app
from backend.config import DEFAULT_GEMINI_MODEL, Settings
from backend.providers.base import Provider, ProviderError, ProviderPrompt
from backend.tests.support import ALL_DOC_IDS, GS_DOC_ID, REPO_ROOT, local_client, make_context, offline_settings, query, store, temp_dir
from backend.tests.test_schemas import response_validator


class OutageProvider(Provider):
    name = "gemini"

    def generate(self, prompt: ProviderPrompt) -> str:
        raise ProviderError("service unavailable")


class UnhashableTypeProvider(Provider):
    """A model answer whose command ``type`` is a list or an object."""

    name = "gemini"

    def __init__(self, bad_type: object) -> None:
        self.bad_type = bad_type

    def generate(self, prompt: ProviderPrompt) -> str:
        return json.dumps({
            "statements": [{"text": "J1 is the TS1 jam code.", "chunk_ids": ["code:J1"]}],
            "commands": [{"type": self.bad_type}, {"type": "clear_highlights"}],
        })


class ApiTest(unittest.TestCase):
    client: TestClient

    @classmethod
    def setUpClass(cls) -> None:
        # Many questions in one breath, which the default pace would slow down.
        cls.client = local_client(create_app(settings=dataclasses.replace(offline_settings(), chats_per_minute=6000), store=store()))

    def test_health_in_offline_mode(self) -> None:
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["status"], "ok")
        self.assertEqual(body["provider"], "offline_fallback")
        self.assertNotIn("model", body)
        self.assertGreater(body["index"]["chunks"], 400)
        self.assertEqual(body["index"]["pdf_text_pages"], [])
        self.assertEqual(body["documents"], ALL_DOC_IDS)

    def test_j1_beginner_query(self) -> None:
        response = self.client.post("/assistant/query", json=query("What should I inspect first?", "beginner"))
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()
        errors = [e.message for e in response_validator().iter_errors(body)]
        self.assertEqual(errors, [])
        self.assertEqual(body["provider"], "offline_fallback")
        self.assertTrue(body["citations"])
        for citation in body["citations"]:
            self.assertEqual(citation["doc_id"], GS_DOC_ID)
        highlight = [c for c in body["commands"] if c["type"] == "highlight"]
        self.assertEqual(highlight[0]["role"], "suspected")
        self.assertIn("table.swing_shaft", highlight[0]["component_ids"])

    def test_every_level_returns_schema_valid_bodies(self) -> None:
        validator = response_validator()
        for level in ("beginner", "intermediate", "expert"):
            for question in ("What does this code mean?", "What's next?", "Where is the TS1 switch?", "Did I fix it?"):
                response = self.client.post("/assistant/query", json=query(question, level))
                with self.subTest(level=level, question=question):
                    self.assertEqual(response.status_code, 200, response.text)
                    self.assertEqual([e.message for e in validator.iter_errors(response.json())], [])

    def test_422_on_hidden_data_or_bad_requests(self) -> None:
        leaked = query("What is wrong?")
        leaked["context"]["actual_fault"] = {"code": "J1", "cause_id": "ts1_short"}
        self.assertEqual(self.client.post("/assistant/query", json=leaked).status_code, 422)
        bad_level = query("q", "expert", permissions={"highlight_suspects": True, "auto_camera": False,
                                                      "step_guidance": False, "reveal_root_cause": False})
        self.assertEqual(self.client.post("/assistant/query", json=bad_level).status_code, 422)
        revealed = query("q", "intermediate", revealed_fault={"code": "J1", "cause_id": "ts1_short"})
        self.assertEqual(self.client.post("/assistant/query", json=revealed).status_code, 422)
        self.assertEqual(self.client.post("/assistant/query", json={"context": make_context()}).status_code, 422)
        self.assertEqual(self.client.post("/assistant/query", content=b"not json",
                                          headers={"content-type": "application/json"}).status_code, 422)

    def test_provider_outage_is_reported(self) -> None:
        client = local_client(create_app(settings=offline_settings(), provider=OutageProvider(), store=store()))
        body = client.post("/assistant/query", json=query("What does J1 mean?")).json()
        self.assertEqual(body["provider"], "offline_fallback")
        self.assertIn("J1", body["message"])

    def test_unhashable_command_type_is_dropped_not_a_500(self) -> None:
        bad_types: list[object] = [[], {"a": 1}]
        for bad in bad_types:
            with self.subTest(type=bad):
                client = local_client(create_app(settings=offline_settings(), provider=UnhashableTypeProvider(bad),
                                                 store=store()))
                response = client.post("/assistant/query", json=query("What does J1 mean?"))
                self.assertEqual(response.status_code, 200, response.text)
                body = response.json()
                self.assertEqual(body["provider"], "gemini")
                self.assertEqual(body["message"], "J1 is the TS1 jam code.")
                self.assertEqual(body["commands"], [{"type": "clear_highlights"}])

    def test_gemini_health_reports_model_without_calling_it(self) -> None:
        settings = Settings(gemini_api_key="test-key", provider="gemini", index_path=store().path)
        body = local_client(create_app(settings=settings, store=store())).get("/health").json()
        self.assertEqual(body["provider"], "gemini")
        self.assertEqual(body["model"], DEFAULT_GEMINI_MODEL)

    def test_index_is_built_lazily_when_missing(self) -> None:
        index_path = temp_dir() / "lazy" / "gs_chunks.sqlite"
        client = local_client(create_app(settings=offline_settings(index_path)))
        self.assertFalse(index_path.exists())
        body = client.get("/health").json()
        self.assertTrue(index_path.exists())
        self.assertEqual(body["status"], "ok")
        self.assertGreater(body["index"]["chunks"], 400)
        response = client.post("/assistant/query", json=query("Why did the machine stop?"))
        self.assertEqual(response.status_code, 200)

    def test_importing_the_module_does_no_io(self) -> None:
        index_path = temp_dir() / "never" / "gs_chunks.sqlite"
        env = {k: v for k, v in os.environ.items() if k != "GEMINI_API_KEY"}
        env["BOWLINGSIM_INDEX_PATH"] = str(index_path)
        code = "import backend.api.app as m; import json; print(json.dumps(type(m.app).__name__))"
        result = subprocess.run([sys.executable, "-c", code], cwd=REPO_ROOT, capture_output=True, text=True,
                                timeout=60, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), "FastAPI")
        self.assertFalse(index_path.parent.exists())


if __name__ == "__main__":
    unittest.main()
