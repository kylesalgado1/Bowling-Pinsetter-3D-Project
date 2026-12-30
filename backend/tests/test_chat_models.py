"""What goes to Claude, to Gemini and to a local model, and what comes back, against stand-ins on this computer."""

from __future__ import annotations

import dataclasses
import json
import os
import re
import threading
import time
import unittest
from collections.abc import Callable, Sequence
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from unittest import mock

from backend.config import DEFAULT_CLAUDE_MODEL, DEFAULT_CLAUDE_URL, DEFAULT_GEMINI_MODEL, Settings
from backend.orchestrator import wanted
from backend.orchestrator.pieces import Pieces
from backend.orchestrator.prompt import SYSTEM, schema
from backend.providers.base import ProviderError, ProviderTimeoutError
from backend.providers.chat import REST_S, ChatModel, ClaudeChat, GeminiChat, OllamaChat, Usage, make_chat_model
from backend.tests.support import offline_settings

KEY = "test-key-that-must-not-leak"
ANSWER = json.dumps({"statements": [{"kind": "documented", "text": "The sweep did not lower.", "evidence": ["D1"]}], "actions": [], "follow_ups": []})

Reply = Callable[[BaseHTTPRequestHandler], None]


class StandIn:
    """A small HTTP server that remembers what it was asked and answers as the test says."""

    def __init__(self, *replies: Reply) -> None:
        self.requests: list[tuple[str, dict[str, str], dict[str, Any]]] = []
        replies_left = list(replies)
        stand_in = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                stand_in.requests.append((self.path, {name.lower(): value for name, value in self.headers.items()}, body))
                try:
                    replies_left.pop(0)(self)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def log_message(self, format: str, *args: Any) -> None:
                pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._server.daemon_threads = True
        self.url = f"http://127.0.0.1:{self._server.server_address[1]}"
        threading.Thread(target=self._server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()

    def close(self) -> None:
        self._server.shutdown()
        self._server.server_close()


def status(code: int, message: str) -> Reply:
    def reply(handler: BaseHTTPRequestHandler) -> None:
        body = json.dumps({"error": {"code": code, "message": message, "status": "X"}}).encode()
        handler.send_response(code)
        handler.send_header("Content-Type", "application/json")
        handler.send_header("Content-Length", str(len(body)))
        handler.end_headers()
        handler.wfile.write(body)
    return reply


def _lines(kind: str, lines: Sequence[str], before: float = 0.0, silence_after: int | None = None) -> Reply:
    def reply(handler: BaseHTTPRequestHandler) -> None:
        time.sleep(before)
        handler.send_response(200)
        handler.send_header("Content-Type", kind)
        handler.end_headers()
        for n, line in enumerate(lines):
            if n == silence_after:
                time.sleep(1.5)
            handler.wfile.write(line.encode())
            handler.wfile.flush()
    return reply


def claude(*texts: str, stop: str = "end_turn", **how: Any) -> Reply:
    """As Anthropic's service streams it: a thought of which nothing is told, then the words."""
    def begins(index: int, block: dict[str, Any]) -> dict[str, Any]:
        return {"type": "content_block_start", "index": index, "content_block": block}

    def goes_on(index: int, delta: dict[str, Any]) -> dict[str, Any]:
        return {"type": "content_block_delta", "index": index, "delta": delta}

    used = {"input_tokens": 300, "cache_creation_input_tokens": 100, "cache_read_input_tokens": 1400, "output_tokens": 1}
    events: list[dict[str, Any]] = [
        {"type": "message_start", "message": {"id": "m", "type": "message", "role": "assistant", "model": "some-claude", "content": [], "stop_reason": None, "stop_sequence": None, "usage": used}},
        begins(0, {"type": "thinking", "thinking": "", "signature": ""}), goes_on(0, {"type": "signature_delta", "signature": "x"}), {"type": "content_block_stop", "index": 0}, begins(1, {"type": "text", "text": ""})]
    words = [goes_on(1, {"type": "text_delta", "text": text}) for text in texts]
    ends = [{"type": "content_block_stop", "index": 1}, {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None}, "usage": {"output_tokens": 100}}, {"type": "message_stop"}]
    # All that comes before the first word is one piece, so that ``silence_after`` counts words.
    lines = ["".join(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n" for event in piece) for piece in (events, *([word] for word in words), ends)]
    return _lines("text/event-stream", lines, **how)


def gemini(*texts: str, finish: str | None = "STOP", **how: Any) -> Reply:
    chunks = [{"candidates": [{"content": {"role": "model", "parts": [{"text": text}]}, "index": 0}]} for text in texts]
    if finish is not None:
        chunks.append({"candidates": [{"content": {"role": "model", "parts": [{"text": ""}]}, "finishReason": finish, "index": 0}],
                       "usageMetadata": {"promptTokenCount": 1800, "candidatesTokenCount": 60, "thoughtsTokenCount": 40, "totalTokenCount": 1900}})  # type: ignore[dict-item]
    return _lines("text/event-stream", [f"data: {json.dumps(chunk)}\r\n\r\n" for chunk in chunks], **how)


def ollama(*texts: str, **how: Any) -> Reply:
    parts: list[dict[str, Any]] = [{"message": {"role": "assistant", "content": text}, "done": False} for text in texts]
    parts.append({"message": {"role": "assistant", "content": ""}, "done": True, "prompt_eval_count": 1500, "eval_count": 70})
    return _lines("application/x-ndjson", [json.dumps(part) + "\n" for part in parts], **how)


class ModelCase(unittest.TestCase):
    def stand_in(self, *replies: Reply) -> StandIn:
        server = StandIn(*replies)
        self.addCleanup(server.close)
        return server

    @staticmethod
    def read(model: ChatModel, within_s: float = 10.0) -> tuple[str, Usage | None]:
        text, usage = "", None
        for part in model.stream(SYSTEM, "EVIDENCE …\n\nQUESTION\nWhat does 75 mean?", schema([]), within_s):
            if isinstance(part, Usage):
                usage = part
            else:
                text += part
        return text, usage


class ClaudeTest(ModelCase):
    def model(self, *replies: Reply, silence_s: float = 5.0, **given: Any) -> tuple[ClaudeChat, StandIn]:
        server = self.stand_in(*replies)
        patience = mock.patch("backend.providers.chat.CLAUDE_SILENCE_S", silence_s)
        patience.start()
        self.addCleanup(patience.stop)
        return ClaudeChat(dataclasses.replace(offline_settings(), anthropic_api_key=KEY, provider="claude", claude_base_url=server.url, **given)), server

    def test_what_is_sent(self) -> None:
        # Another program's settings must not send the key elsewhere, nor send another key along.
        with mock.patch.dict(os.environ, {"ANTHROPIC_BASE_URL": "http://127.0.0.1:1", "ANTHROPIC_AUTH_TOKEN": "another", "ANTHROPIC_API_KEY": "another"}):
            model, server = self.model(claude(ANSWER))
            self.assertEqual(self.read(model), (ANSWER, Usage(1800, 100, 1400)))
        (path, headers, body), = server.requests
        self.assertEqual((path, headers["authorization"], headers.get("x-api-key")), ("/v1/messages", f"Bearer {KEY}", None))
        self.assertNotIn(KEY, path + json.dumps(body), "the key travels in its header only")
        self.assertEqual(set(body), {"model", "max_tokens", "messages", "system", "output_config", "stream"}, "no tools, and nothing that this model refuses, such as a temperature")
        self.assertEqual((body["model"], body["output_config"]["effort"], [message["role"] for message in body["messages"]]), (DEFAULT_CLAUDE_MODEL, "low", ["user"]))
        self.assertIn("You are the maintenance assistant", body["system"][0]["text"])
        self.assertEqual(body["system"][0]["cache_control"], {"type": "ephemeral"})

    def test_the_shape_of_the_answer(self) -> None:
        def objects(shape: Any) -> list[dict[str, Any]]:
            inside = [found for value in (shape.values() if isinstance(shape, dict) else shape if isinstance(shape, list) else ()) for found in objects(value)]
            return [shape, *inside] if isinstance(shape, dict) and shape.get("type") == "object" else inside

        limited = {"type": "object", "properties": {"names": {"type": "array", "maxItems": 3, "items": {"type": "string"}}}, "required": ["names"]}
        for asked in (schema([]), limited, wanted.SCHEMA):
            model, server = self.model(claude(ANSWER))
            list(model.stream("s", "p", asked, 10.0))
            sent = server.requests[0][2]["output_config"]["format"]
            self.assertEqual((sent["type"], sent["schema"]["required"]), ("json_schema", asked["required"]))
            self.assertTrue(all(shape["additionalProperties"] is False for shape in objects(sent["schema"])))
            self.assertNotIn("maxItems", json.dumps(sent))
        self.assertIn("maxItems", json.dumps(limited), "the original stays as it was")
        self.assertTrue(ClaudeChat.fixed_schema, "each new schema would be prepared first, and every question would wait for it")

    def test_a_quick_decision_never_thinks_long(self) -> None:
        model, server = self.model(claude(ANSWER), claude(ANSWER), claude_effort="high", claude_model="another-claude")
        list(model.stream("s", "p", schema([]), 10.0))
        list(model.stream("s", "p", schema([]), 10.0, brief=True))
        self.assertEqual([(body["model"], body["output_config"]["effort"]) for _, _, body in server.requests], [("another-claude", "high"), ("another-claude", "low")])

    def test_the_answer_is_handed_on_while_it_arrives(self) -> None:
        cut = ANSWER.index('"actions"')
        model, _ = self.model(claude(ANSWER[:cut], ANSWER[cut:], silence_after=2))
        pieces, begin = Pieces(), time.perf_counter()
        for part in model.stream("s", "p", schema([]), 10.0):
            if isinstance(part, str) and pieces.feed(part):
                break
        self.assertLess(time.perf_counter() - begin, 1.0, "the statement was there before the second half")

    def test_silence_ends_the_wait(self) -> None:
        for reply in (claude(ANSWER, before=1.5), claude(ANSWER, silence_after=1), claude(ANSWER[:20], ANSWER[20:], silence_after=2)):
            model, _ = self.model(reply, silence_s=0.6)
            begin = time.perf_counter()
            with self.assertRaises(ProviderTimeoutError):
                self.read(model)
            self.assertLess(time.perf_counter() - begin, 1.4)

    def test_without_internet_only_the_first_question_waits(self) -> None:
        model, server = self.model(claude(ANSWER, before=1.0), claude(ANSWER), silence_s=0.6)
        with self.assertRaises(ProviderTimeoutError):
            self.read(model)
        with self.assertRaisesRegex(ProviderError, "a moment ago"):
            self.read(model)
        self.assertEqual(len(server.requests), 1)
        with mock.patch("backend.providers.chat.time.monotonic", return_value=time.monotonic() + REST_S):
            self.assertEqual(self.read(model)[0], ANSWER, "after a while it is asked again")
        # A question that had less time than usual says nothing about the internet, and neither does a long thought.
        for reply, within_s in ((claude(ANSWER, before=1.0), 0.2), (claude(ANSWER, silence_after=1), 10.0)):
            model, _ = self.model(reply, claude(ANSWER), silence_s=0.6)
            with self.assertRaises(ProviderTimeoutError):
                self.read(model, within_s)
            self.assertEqual(self.read(model)[0], ANSWER)

    def test_refusals_of_the_service(self) -> None:
        for code in (400, 401, 403, 404, 429, 500, 529):
            model, server = self.model(status(code, f"no, {KEY} is wrong"), claude(ANSWER))
            with self.subTest(code), self.assertRaises(ProviderError) as raised:
                self.read(model)
            self.assertIn(str(code), str(raised.exception))
            self.assertNotIn(KEY, str(raised.exception))
            self.assertEqual(len(server.requests), 1, "no silent repeats: they would cost the player time and money")
            self.assertEqual(self.read(model)[0], ANSWER, "the service was there, so the next question goes to it")

    def test_an_answer_that_is_none(self) -> None:
        for stop in ("refusal", "max_tokens", "schema_enforcement_failed"):
            model, _ = self.model(claude(ANSWER[:40], stop=stop))
            with self.subTest(stop), self.assertRaisesRegex(ProviderError, stop):
                self.read(model)
        broken = 'event: error\ndata: {"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}\n\n'
        model, _ = self.model(_lines("text/event-stream", [broken]))
        with self.assertRaisesRegex(ProviderError, "overloaded_error"):
            self.read(model)

    def test_nobody_is_there(self) -> None:
        given = dataclasses.replace(offline_settings(), anthropic_api_key=KEY, claude_base_url="http://127.0.0.1:1")
        model = ClaudeChat(given)
        with self.assertRaisesRegex(ProviderError, "cannot be reached"):
            self.read(model)
        with mock.patch.dict(os.environ, {"ANTHROPIC_API_KEY": "another"}), self.assertRaisesRegex(ProviderError, "not configured"):
            self.read(ClaudeChat(offline_settings()))
        self.assertNotIn(KEY, repr(vars(model)["_client"]) + str(given) + repr(given))


class GeminiTest(ModelCase):
    def model(self, *replies: Reply, timeout_s: float = 0.6) -> tuple[GeminiChat, StandIn]:
        server = self.stand_in(*replies)
        return GeminiChat(dataclasses.replace(offline_settings(), gemini_api_key=KEY, provider="gemini", gemini_base_url=server.url, provider_timeout_s=timeout_s)), server

    def test_what_is_sent(self) -> None:
        model, server = self.model(gemini(ANSWER))
        self.assertEqual(self.read(model), (ANSWER, Usage(1800, 100)))
        (path, headers, body), = server.requests
        self.assertRegex(path, rf"^/v1\w*/models/{re.escape(DEFAULT_GEMINI_MODEL)}:streamGenerateContent\?alt=sse$")
        self.assertEqual(headers["x-goog-api-key"], KEY)
        self.assertNotIn(KEY, path + json.dumps(body), "the key travels in its header only")
        config = body["generationConfig"]
        self.assertEqual((config["responseMimeType"], config["responseJsonSchema"]["required"]), ("application/json", ["look_up", "statements", "actions", "follow_ups"]))
        self.assertEqual(list(config["thinkingConfig"].values()), ["LOW"])
        self.assertFalse({"temperature", "topP", "topK", "candidateCount"} & set(config), "Google advises against these from Gemini 3.5 on")
        self.assertIn("You are the maintenance assistant", body["systemInstruction"]["parts"][0]["text"])
        self.assertEqual([content["role"] for content in body["contents"]], ["user"], "no prefilled answer")
        self.assertNotIn("tools", body)

    def test_the_answer_is_handed_on_while_it_arrives(self) -> None:
        cut = ANSWER.index('"actions"')
        model, _ = self.model(gemini(ANSWER[:cut], ANSWER[cut:], silence_after=1), timeout_s=5.0)
        pieces, begin = Pieces(), time.perf_counter()
        for part in model.stream("s", "p", schema([]), 10.0):
            if isinstance(part, str) and pieces.feed(part):
                break
        self.assertLess(time.perf_counter() - begin, 1.0, "the statement was there before the second half")

    def test_silence_ends_the_wait(self) -> None:
        for reply in (gemini(ANSWER, before=1.5), gemini(ANSWER[:20], ANSWER[20:], silence_after=1)):
            model, _ = self.model(reply)
            begin = time.perf_counter()
            with self.assertRaises(ProviderTimeoutError):
                self.read(model)
            self.assertLess(time.perf_counter() - begin, 1.4)

    def test_without_internet_only_the_first_question_waits(self) -> None:
        model, server = self.model(gemini(ANSWER, before=1.0), gemini(ANSWER))
        with self.assertRaises(ProviderTimeoutError):
            self.read(model)
        begin = time.perf_counter()
        for _ in range(3):
            with self.assertRaisesRegex(ProviderError, "a moment ago"):
                self.read(model)
        self.assertLess(time.perf_counter() - begin, 0.1)
        self.assertEqual(len(server.requests), 1)
        with mock.patch("backend.providers.chat.time.monotonic", return_value=time.monotonic() + REST_S):
            self.assertEqual(self.read(model)[0], ANSWER, "after a while it is asked again")
        # A question that had less time than usual says nothing about the internet, and neither does an answer that breaks off.
        for reply, within_s in ((gemini(ANSWER, before=1.0), 0.2), (gemini(ANSWER[:20], ANSWER[20:], silence_after=1), 10.0)):
            model, _ = self.model(reply, gemini(ANSWER))
            with self.assertRaises(ProviderTimeoutError):
                self.read(model, within_s)
            self.assertEqual(self.read(model)[0], ANSWER)

    def test_refusals_of_the_service(self) -> None:
        for code in (400, 401, 403, 404, 429, 500, 503):
            model, server = self.model(status(code, f"no, {KEY} is wrong"))
            with self.subTest(code), self.assertRaises(ProviderError) as raised:
                self.read(model)
            self.assertIn(str(code), str(raised.exception))
            self.assertNotIn(KEY, str(raised.exception))
            self.assertEqual(len(server.requests), 1, "no silent repeats: they would cost the player time and money")

    def test_a_schema_that_is_too_complex(self) -> None:
        model, server = self.model(status(400, "The specified schema produces a constraint that has too many states"), gemini(ANSWER))
        with self.assertLogs("bowlingsim.backend.providers.chat", "WARNING"):
            self.assertEqual(self.read(model)[0], ANSWER)
        self.assertEqual(["responseJsonSchema" in body["generationConfig"] for _, _, body in server.requests], [True, False])

    def test_an_answer_with_nothing_in_it(self) -> None:
        for reply in (gemini(finish="SAFETY"), _lines("text/event-stream", ['data: {"promptFeedback": {"blockReason": "OTHER"}}\r\n\r\n'])):
            model, _ = self.model(reply)
            with self.assertRaisesRegex(ProviderError, "empty"):
                self.read(model)

    def test_nobody_is_there(self) -> None:
        model = GeminiChat(dataclasses.replace(offline_settings(), gemini_api_key=KEY, gemini_base_url="http://127.0.0.1:1"))
        with self.assertRaisesRegex(ProviderError, "cannot be reached"):
            self.read(model)
        with self.assertRaisesRegex(ProviderError, "not configured"):
            self.read(GeminiChat(offline_settings()))
        self.assertNotIn(KEY, repr(vars(model)["_client"]) + str(dataclasses.replace(offline_settings(), gemini_api_key=KEY)))


class OllamaTest(ModelCase):
    def model(self, url: str) -> OllamaChat:
        return OllamaChat(dataclasses.replace(offline_settings(), local_model="some-model", local_model_url=url + "/"))

    def test_a_model_on_this_computer(self) -> None:
        server = self.stand_in(ollama(ANSWER[:30], ANSWER[30:]))
        self.assertEqual(self.read(self.model(server.url)), (ANSWER, Usage(1500, 70)))
        (path, _, body), = server.requests
        self.assertEqual((path, body["model"], body["stream"], body["think"], body["options"]["temperature"]), ("/api/chat", "some-model", True, False, 0))
        self.assertEqual((body["format"]["type"], [message["role"] for message in body["messages"]]), ("object", ["system", "user"]))

    def test_its_failures(self) -> None:
        for reply, why in ((status(404, "model not found"), "status 404"), (_lines("application/x-ndjson", ['{"error": "out of memory"}\n']), "reported an error"), (_lines("text/plain", ["<html>"]), "cannot be reached")):
            with self.subTest(why), self.assertRaisesRegex(ProviderError, why):
                self.read(self.model(self.stand_in(reply).url))
        with self.assertRaises(ProviderTimeoutError):
            self.read(self.model(self.stand_in(ollama(ANSWER, before=1.5)).url), within_s=0.4)
        with self.assertRaisesRegex(ProviderError, "cannot be reached"):
            self.read(self.model("http://127.0.0.1:1"))


class ChoiceTest(unittest.TestCase):
    def test_which_model_answers(self) -> None:
        def chosen(**given: Any) -> str | None:
            model = make_chat_model(dataclasses.replace(offline_settings(), **given))
            return model.name if model is not None else None
        self.assertIsNone(chosen())
        self.assertEqual(chosen(local_model="some-model"), "local")
        self.assertEqual(chosen(provider="gemini", gemini_api_key=KEY, local_model="some-model"), "gemini")
        self.assertEqual(chosen(provider="claude", anthropic_api_key=KEY, gemini_api_key=KEY, local_model="some-model"), "claude")
        self.assertIsNone(chosen(provider="gemini"), "without a key the records speak")
        self.assertIsNone(chosen(provider="claude", gemini_api_key=KEY))
        self.assertIsNone(chosen(provider="offline", anthropic_api_key=KEY, gemini_api_key=KEY), "switched off is switched off")

    def test_settings(self) -> None:
        given = Settings.from_env({"BOWLINGSIM_LOCAL_MODEL": " qwen ", "BOWLINGSIM_LOCAL_MODEL_URL": "http://127.0.0.1:9"}, env_file=None)
        self.assertEqual((given.local_model, given.local_model_url), ("qwen", "http://127.0.0.1:9"))
        self.assertIsNone(Settings.from_env({}, env_file=None).local_model)
        for environment, provider in (({}, "offline"), ({"GEMINI_API_KEY": KEY}, "gemini"), ({"ANTHROPIC_API_KEY": KEY, "GEMINI_API_KEY": KEY}, "claude"),
                                      ({"ANTHROPIC_API_KEY": KEY, "GEMINI_API_KEY": KEY, "BOWLINGSIM_PROVIDER": "Gemini"}, "gemini"), ({"ANTHROPIC_API_KEY": KEY, "BOWLINGSIM_PROVIDER": "offline"}, "offline")):
            self.assertEqual(Settings.from_env(environment, env_file=None).provider, provider, environment)
        plain = Settings.from_env({}, env_file=None)
        self.assertEqual((plain.claude_model, plain.claude_effort, plain.claude_base_url), (DEFAULT_CLAUDE_MODEL, "low", DEFAULT_CLAUDE_URL))
        changed = Settings.from_env({"BOWLINGSIM_CLAUDE_MODEL": "another", "BOWLINGSIM_CLAUDE_EFFORT": "Medium", "ANTHROPIC_BASE_URL": "http://elsewhere"}, env_file=None)
        self.assertEqual((changed.claude_model, changed.claude_effort, changed.claude_base_url), ("another", "medium", DEFAULT_CLAUDE_URL))
        with self.assertLogs("bowlingsim.backend.config", "WARNING"):
            self.assertEqual(Settings.from_env({"BOWLINGSIM_CLAUDE_EFFORT": "enormous"}, env_file=None).claude_effort, "low")


if __name__ == "__main__":
    unittest.main()
