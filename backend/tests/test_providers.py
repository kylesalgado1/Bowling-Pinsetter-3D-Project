"""Providers: fallback on every failure, Gemini without key/network, offline determinism, settings."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import math
import unittest
from typing import Any
from unittest import mock

from backend.assistant.citations import MAX_STATEMENTS
from backend.assistant import validation
from backend.assistant.service import AssistantService
from backend.config import DEFAULT_EMBEDDING_MODEL, DEFAULT_GEMINI_MODEL, DEFAULT_PROVIDER_TIMEOUT_S, Settings, parse_env_file
from backend.providers.base import Provider, ProviderError, ProviderPrompt, ProviderTimeoutError
from backend.providers.factory import make_provider
from backend.providers.gemini import GEMINI_MAX_OUTPUT_TOKENS, GeminiProvider
from backend.providers.offline import OfflineFallbackProvider
from backend.schemas.models import AssistantQuery, AssistantResponse
from backend.tests.support import REPO_ROOT, make_context, offline_settings, query, registry, store, temp_dir


class FakeProvider(Provider):
    name = "fake"

    def __init__(self, behaviour: str) -> None:
        self.behaviour = behaviour
        self.calls = 0

    def generate(self, prompt: ProviderPrompt) -> str:
        self.calls += 1
        if self.behaviour == "timeout":
            raise ProviderTimeoutError("too slow")
        if self.behaviour == "error":
            raise ProviderError("outage")
        if self.behaviour == "bug":
            raise KeyError("provider bug")
        if self.behaviour == "malformed":
            return "Sure! J1 means the table jammed."
        if self.behaviour == "wrong_shape":
            return json.dumps({"message": "J1 is a jam", "citations": [], "commands": []})
        if self.behaviour == "context_laundering":
            statements = [
                {"text": "The TS1 switch costs 40 dollars.", "chunk_ids": ["context:snapshot"]},
                {"text": "Your display shows J1, the TS1 jam code.", "chunk_ids": ["context:snapshot", "code:J1"]},
            ]
            return json.dumps({"statements": statements, "commands": []})
        if self.behaviour == "empty_statements":
            return json.dumps({"statements": [], "commands": []})
        if self.behaviour == "flood":
            statements = [{"text": f"J1 is the TS1 jam code ({n}).", "chunk_ids": ["code:J1"]} for n in range(50)]
            return json.dumps({"statements": statements, "commands": []})
        statement = {"text": "J1 is the TS1 jam code.", "chunk_ids": ["code:J1"]}
        return json.dumps({"statements": [statement], "commands": [{"type": "clear_highlights"}]})


class BrokenOffline(OfflineFallbackProvider):
    def generate(self, prompt: ProviderPrompt) -> str:
        raise RuntimeError("offline broken")


def run(
    provider: Provider, question: str = "What does J1 mean?", fallback: OfflineFallbackProvider | None = None
) -> AssistantResponse:
    service = AssistantService(registry(), provider, store(), fallback=fallback)
    return service.answer(AssistantQuery.model_validate(query(question)))


class FallbackTest(unittest.TestCase):
    def test_healthy_provider_answers_and_is_named(self) -> None:
        response = run(FakeProvider("ok"))
        self.assertEqual(response.provider, "fake")
        self.assertEqual(response.message, "J1 is the TS1 jam code.")
        self.assertEqual(response.citations[0].page, "6-12")

    def test_model_cannot_cite_only_the_snapshot(self) -> None:
        response = run(FakeProvider("context_laundering"))
        self.assertEqual(response.provider, "fake")
        self.assertEqual(
            response.message, "not supported by available documentation. Your display shows J1, the TS1 jam code."
        )
        self.assertEqual([c.page for c in response.citations], ["6-12"])

    def test_failures_fall_back_to_offline(self) -> None:
        for behaviour in ("timeout", "error", "bug", "malformed", "wrong_shape", "empty_statements"):
            with self.subTest(behaviour=behaviour):
                response = run(FakeProvider(behaviour))
                self.assertEqual(response.provider, "offline_fallback")
                self.assertIn("J1", response.message)
                self.assertTrue(response.citations)

    def test_failure_while_checking_the_answer_falls_back_to_offline(self) -> None:
        real = validation.validate_commands
        calls = {"n": 0}

        def fail_once(*args: Any, **kwargs: Any) -> Any:
            calls["n"] += 1
            if calls["n"] == 1:
                raise TypeError("cannot use 'list' as a set element")
            return real(*args, **kwargs)

        with mock.patch("backend.assistant.service.validate_commands", side_effect=fail_once):
            response = run(FakeProvider("ok"))
        self.assertEqual(calls["n"], 2)
        self.assertEqual(response.provider, "offline_fallback")
        self.assertIn("J1", response.message)
        self.assertTrue(response.citations)

    def test_failure_in_both_answer_checks_gives_minimal_safe_response(self) -> None:
        with mock.patch("backend.assistant.service.enforce_citations", side_effect=RuntimeError("bug")):
            response = run(FakeProvider("ok"))
        self.assertEqual(response.provider, "offline_fallback")
        self.assertEqual(response.message, "not supported by available documentation.")
        self.assertEqual(response.commands, [])

    def test_model_answer_is_capped(self) -> None:
        response = run(FakeProvider("flood"))
        self.assertEqual(response.provider, "fake")
        self.assertEqual(response.message.count("J1 is the TS1 jam code"), MAX_STATEMENTS)

    def test_offline_failure_gives_minimal_safe_response(self) -> None:
        response = run(FakeProvider("error"), fallback=BrokenOffline(registry()))
        self.assertEqual(response.provider, "offline_fallback")
        self.assertEqual(response.commands, [])
        self.assertEqual(response.citations, [])
        self.assertEqual(response.message, "not supported by available documentation.")

    def test_offline_is_deterministic(self) -> None:
        reg = registry()
        service_a = AssistantService(reg, OfflineFallbackProvider(reg), store())
        service_b = AssistantService(reg, OfflineFallbackProvider(reg), store())
        for level in ("beginner", "intermediate", "expert"):
            for question in ("What should I inspect first?", "What's next?", "Where is the TS1 switch?"):
                q = AssistantQuery.model_validate({"question": question, "context": make_context(level)})
                first = service_a.answer(q).model_dump_json()
                self.assertEqual(first, service_a.answer(q).model_dump_json())
                self.assertEqual(first, service_b.answer(q).model_dump_json())

    def test_offline_answers_named_codes_and_symptoms(self) -> None:
        offline = OfflineFallbackProvider(registry())
        response = run(offline, "What does code 61 mean?")
        self.assertTrue(response.message.startswith("Code 61 (B Found)"))
        response = run(offline, "Why does the ball not return?")
        self.assertTrue(response.message.startswith("Problem 1 (no error code): Ball does not return."))
        self.assertEqual([c.page for c in response.citations], ["6-13"])
        self.assertEqual(run(offline, "hello there").message, "not supported by available documentation.")

    def test_offline_uses_no_network(self) -> None:
        code = (
            "import socket\n"
            "def _blocked(*a, **k):\n"
            "    raise AssertionError('network used')\n"
            "socket.socket.connect = _blocked\n"
            "socket.create_connection = _blocked\n"
            "from backend.tests.support import query, registry, store\n"
            "from backend.assistant.service import AssistantService\n"
            "from backend.providers.offline import OfflineFallbackProvider\n"
            "from backend.schemas.models import AssistantQuery\n"
            "import sys\n"
            "svc = AssistantService(registry(), OfflineFallbackProvider(registry()), store())\n"
            "r = svc.answer(AssistantQuery.model_validate(query('What should I inspect first?')))\n"
            "assert r.provider == 'offline_fallback'\n"
            "assert 'google.genai' not in sys.modules\n"
        )
        result = subprocess.run([sys.executable, "-c", code], cwd=REPO_ROOT, capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)


class GeminiProviderTest(unittest.TestCase):
    def settings(self, key: str | None, timeout: float = 8.0) -> Settings:
        return Settings(gemini_api_key=key, provider="gemini", provider_timeout_s=timeout)

    def test_without_key_raises_provider_error_without_importing_sdk(self) -> None:
        code = (
            "import sys\n"
            "from backend.config import Settings\n"
            "from backend.providers.gemini import GEMINI_MAX_OUTPUT_TOKENS, GeminiProvider\n"
            "from backend.providers.base import ProviderError\n"
            "assert 'google.genai' not in sys.modules\n"
            "p = GeminiProvider(Settings(gemini_api_key=None, provider='gemini'))\n"
            "try:\n"
            "    p.generate(None)\n"
            "except ProviderError:\n"
            "    pass\n"
            "else:\n"
            "    raise AssertionError('no error')\n"
            "assert 'google.genai' not in sys.modules\n"
        )
        env = {k: v for k, v in os.environ.items() if k != "GEMINI_API_KEY"}
        result = subprocess.run([sys.executable, "-c", code], cwd=REPO_ROOT, capture_output=True, text=True,
                                timeout=60, env=env)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_without_key_the_pipeline_falls_back(self) -> None:
        response = run(GeminiProvider(self.settings(None)))
        self.assertEqual(response.provider, "offline_fallback")

    def test_timeout_raises_quickly(self) -> None:
        class Slow(GeminiProvider):
            def _get_client(self) -> Any:
                return object()

            def _call(self, prompt: ProviderPrompt) -> str:
                time.sleep(3)
                return "{}"

        provider = Slow(self.settings("test-key", timeout=0.2))
        started = time.monotonic()
        with self.assertRaises(ProviderTimeoutError):
            provider.generate(None)  # type: ignore[arg-type]
        self.assertLess(time.monotonic() - started, 1.5)
        started = time.monotonic()
        response = run(provider)
        self.assertEqual(response.provider, "offline_fallback")
        self.assertLess(time.monotonic() - started, 1.5)

    def test_sdk_errors_become_provider_errors(self) -> None:
        class Failing(GeminiProvider):
            def _get_client(self) -> Any:
                return object()

            def _call(self, prompt: ProviderPrompt) -> str:
                raise ConnectionError("network down")

        with self.assertRaises(ProviderError):
            Failing(self.settings("test-key")).generate(None)  # type: ignore[arg-type]

    def test_success_with_fake_client(self) -> None:
        sent: dict[str, Any] = {}

        class FakeModels:
            def generate_content(self, *, model: str, contents: str, config: Any) -> Any:
                sent.update(model=model, contents=contents, mime=config.response_mime_type,
                            system=config.system_instruction, max_tokens=config.max_output_tokens,
                            thinking=config.thinking_config.thinking_level.value,
                            sampling=(config.temperature, config.top_p, config.top_k))
                return type("R", (), {"text": json.dumps(
                    {"statements": [{"text": "J1 is the TS1 jam.", "chunk_ids": ["code:J1"]}], "commands": []})})()

        class FakeClient:
            models = FakeModels()

        class Faked(GeminiProvider):
            def _get_client(self) -> Any:
                return FakeClient()

        response = run(Faked(self.settings("test-key")))
        self.assertEqual(response.provider, "gemini")
        self.assertEqual(response.message, "J1 is the TS1 jam.")
        self.assertEqual(sent["mime"], "application/json")
        self.assertEqual(sent["max_tokens"], GEMINI_MAX_OUTPUT_TOKENS)
        self.assertEqual(sent["model"], DEFAULT_GEMINI_MODEL)
        self.assertEqual(sent["thinking"], "LOW")
        self.assertEqual(sent["sampling"], (None, None, None), "Google removed these for current models")
        self.assertIn("SOURCES:", sent["contents"])
        self.assertIn("not supported by available documentation", sent["system"])

    def test_repr_never_shows_the_key(self) -> None:
        settings = self.settings("super-secret-key")
        self.assertNotIn("super-secret-key", repr(settings))
        self.assertNotIn("super-secret-key", repr(GeminiProvider(settings)))


class FactoryAndSettingsTest(unittest.TestCase):
    def test_make_provider(self) -> None:
        reg = registry()
        self.assertIsInstance(make_provider(offline_settings(), reg), OfflineFallbackProvider)
        self.assertIsInstance(make_provider(Settings(provider="gemini", gemini_api_key=None), reg), OfflineFallbackProvider)
        self.assertIsInstance(make_provider(Settings(provider="gemini", gemini_api_key="k"), reg), GeminiProvider)

    def test_settings_defaults_from_environ(self) -> None:
        s = Settings.from_env(environ={}, env_file=None)
        self.assertEqual(s.provider, "offline")
        self.assertIsNone(s.gemini_api_key)
        self.assertEqual((s.gemini_model, s.embedding_model, s.gemini_base_url), (DEFAULT_GEMINI_MODEL, DEFAULT_EMBEDDING_MODEL, None))
        self.assertEqual(s.provider_timeout_s, 8.0)
        self.assertEqual(s.index_path, REPO_ROOT / "data" / "documentation" / "gs_chunks.sqlite")
        s = Settings.from_env(environ={"GEMINI_API_KEY": "k"}, env_file=None)
        self.assertEqual(s.provider, "gemini")
        s = Settings.from_env(environ={"GEMINI_API_KEY": "k", "BOWLINGSIM_PROVIDER": "offline",
                                       "BOWLINGSIM_PROVIDER_TIMEOUT_S": "2.5",
                                       "BOWLINGSIM_GEMINI_MODEL": "gemini-x"}, env_file=None)
        self.assertEqual((s.provider, s.provider_timeout_s, s.gemini_model), ("offline", 2.5, "gemini-x"))
        s = Settings.from_env(environ={"BOWLINGSIM_PROVIDER_TIMEOUT_S": "soon"}, env_file=None)
        self.assertEqual(s.provider_timeout_s, 8.0)

    def test_env_file_never_overrides_real_environment(self) -> None:
        env_file = temp_dir() / ".env"
        env_file.write_text(
            "# comment\nexport GEMINI_API_KEY='from-file'\nBOWLINGSIM_GEMINI_MODEL=file-model # note\n"
            "BOWLINGSIM_PROVIDER=\"gemini\"\nnot a line\n",
            encoding="utf-8",
        )
        s = Settings.from_env(environ={"BOWLINGSIM_GEMINI_MODEL": "env-model"}, env_file=env_file)
        self.assertEqual(s.gemini_api_key, "from-file")
        self.assertEqual(s.gemini_model, "env-model")
        self.assertEqual(s.provider, "gemini")
        self.assertEqual(parse_env_file("A=1\n=2\nB\nC = ' x '\n"), {"A": "1", "C": " x "})

    def test_quoted_env_value_with_inline_comment(self) -> None:
        self.assertEqual(parse_env_file('GEMINI_API_KEY="abc123"  # my key'), {"GEMINI_API_KEY": "abc123"})
        self.assertEqual(parse_env_file("K='a#b'"), {"K": "a#b"})
        self.assertEqual(parse_env_file("K='a #b' # note"), {"K": "a #b"})
        self.assertEqual(parse_env_file("K=plain # note"), {"K": "plain"})
        self.assertEqual(parse_env_file('K="unterminated'), {"K": '"unterminated'})

    def test_non_finite_timeouts_use_the_default(self) -> None:
        for raw in ("nan", "inf", "-inf", "0", "-2"):
            with self.subTest(raw=raw):
                s = Settings.from_env(environ={"BOWLINGSIM_PROVIDER_TIMEOUT_S": raw}, env_file=None)
                self.assertEqual(s.provider_timeout_s, DEFAULT_PROVIDER_TIMEOUT_S)
                self.assertTrue(math.isfinite(s.provider_timeout_s))


if __name__ == "__main__":
    unittest.main()
