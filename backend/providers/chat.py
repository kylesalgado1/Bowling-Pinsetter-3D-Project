"""Language models that write their answer piece by piece.

Claude or Gemini, whichever has a key. A model on this computer, served by Ollama, answers only when
one is named and there is no key. All of them get the same text and the same shape to fill in, and none
can do more than write: the checks and all actions live in backend/orchestrator.
"""

from __future__ import annotations

import json
import logging
import time
from collections.abc import Iterator, Mapping
from dataclasses import dataclass
from typing import Any, Protocol

import httpx

from backend.config import Settings
from backend.providers.base import ProviderError, ProviderTimeoutError
from backend.providers.gemini import thinking_for

logger = logging.getLogger("bowlingsim.backend.providers.chat")

MAX_OUTPUT_TOKENS = 4096
CONNECT_S = 3.0
# So long Claude or Gemini is left alone after it could not be reached. Without internet every question would wait for it in vain.
REST_S = 15.0
# Claude always thinks before its first word, and what it thinks counts as written.
CLAUDE_OUTPUT_TOKENS = 8192
CLAUDE_SILENCE_S = 25.0
# A model on this computer first reads the whole evidence, which takes it longer.
LOCAL_TIMEOUT_S = 90.0
LOCAL_CONTEXT = 24_576


@dataclass(frozen=True)
class Usage:
    """The last thing a model hands over: how many tokens it read and wrote, and how many of those that it read came from its cache, which costs a fraction."""

    read: int = 0
    written: int = 0
    cached: int = 0

    def __add__(self, other: Usage) -> Usage:
        return Usage(self.read + other.read, self.written + other.written, self.cached + other.cached)


class ChatModel(Protocol):
    name: str
    model: str
    # Whether the service prepares every new schema first, so that one that changes with each question would make each question wait.
    fixed_schema: bool
    # Whether it can take the list of what stands on which page of the manuals with every question, about ten thousand tokens.
    long_prompts: bool

    def stream(self, system: str, prompt: str, schema: Mapping[str, Any], within_s: float, brief: bool = False) -> Iterator[str | Usage]:
        """The answer's text as it arrives, then the usage. Raises ProviderError, at the latest after ``within_s`` of silence.
        ``brief`` asks for a quick decision and not for an answer that somebody reads."""
        ...


class ClaudeChat:
    """Claude, through Anthropic's own library. The key goes to the address in the settings and nowhere else."""

    name = "claude"
    fixed_schema = True
    long_prompts = True

    def __init__(self, settings: Settings) -> None:
        self._key = settings.anthropic_api_key
        self._base_url = settings.claude_base_url
        self.model = settings.claude_model
        self._effort = settings.claude_effort
        self._client: Any = None
        self._rests_until = 0.0

    def _connected(self) -> Any:
        if not self._key:
            raise ProviderError("ANTHROPIC_API_KEY is not configured")
        if self._client is None:
            import anthropic

            # One try for each question. A repeat would cost the player time and money without a word about it.
            self._client = anthropic.Anthropic(api_key=self._key, base_url=self._base_url, max_retries=0)
        return self._client

    def stream(self, system: str, prompt: str, schema: Mapping[str, Any], within_s: float, brief: bool = False) -> Iterator[str | Usage]:
        client = self._connected()
        import anthropic

        if time.monotonic() < self._rests_until:
            raise ProviderError("Claude could not be reached a moment ago")
        silence_s = min(CLAUDE_SILENCE_S, within_s)
        reached = False
        heard = time.monotonic()
        try:
            with client.messages.stream(
                model=self.model, max_tokens=CLAUDE_OUTPUT_TOKENS, messages=[{"role": "user", "content": prompt}],
                # The instructions are the same for every question, so they are read from the cache after the first one.
                system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
                output_config={"effort": "low" if brief else self._effort, "format": {"type": "json_schema", "schema": _closed(schema)}},
                timeout=anthropic.Timeout(silence_s, connect=CONNECT_S),
            ) as stream:
                for event in stream:
                    reached = True
                    if event.type == "text":
                        heard = time.monotonic()
                        yield event.text
                    elif time.monotonic() - heard > silence_s:
                        # While it thinks, events arrive that hold no word of the answer.
                        raise ProviderTimeoutError(f"Claude was silent for {silence_s:g} s")
                message = stream.get_final_message()
        except ProviderError:
            raise
        except anthropic.APIStatusError as error:
            raise ProviderError(f"Claude answered with status {error.status_code} ({error.error_code or error.type})") from error
        except Exception as error:
            silent = isinstance(error, anthropic.APITimeoutError)
            if not reached and (not silent or silence_s >= CLAUDE_SILENCE_S):
                self._rests_until = time.monotonic() + REST_S
            if silent:
                raise ProviderTimeoutError(f"Claude was silent for {silence_s:g} s") from error
            raise ProviderError(f"Claude cannot be reached ({type(error).__name__})") from error
        if message.stop_reason != "end_turn":
            # Declined, cut off, or not in the shape that was asked for.
            raise ProviderError(f"Claude ended with {message.stop_reason}")
        used, cached = message.usage, message.usage.cache_read_input_tokens or 0
        yield Usage(used.input_tokens + (used.cache_creation_input_tokens or 0) + cached, used.output_tokens, cached)


def _closed(schema: Any) -> Any:
    """A schema as Claude takes it: every object holds what is named and nothing else, and no list has a longest length. The instructions and the checks say how many."""
    if isinstance(schema, Mapping):
        told = {name: _closed(value) for name, value in schema.items() if name != "maxItems"}
        return {**told, "additionalProperties": False} if told.get("type") == "object" else told
    return [_closed(value) for value in schema] if isinstance(schema, list) else schema


class GeminiChat:
    name = "gemini"
    fixed_schema = False
    long_prompts = True

    def __init__(self, settings: Settings) -> None:
        self._key = settings.gemini_api_key
        self._base_url = settings.gemini_base_url
        self.model = settings.gemini_model
        self._timeout_s = settings.provider_timeout_s
        self._client: Any = None
        self._rests_until = 0.0

    def _connected(self) -> Any:
        if not self._key:
            raise ProviderError("GEMINI_API_KEY is not configured")
        if self._client is None:
            from google import genai
            from google.genai import types

            # The timeout counts for each wait on the network, not for the whole answer.
            options = types.HttpOptions(timeout=int(self._timeout_s * 1000), retry_options=types.HttpRetryOptions(attempts=1), base_url=self._base_url)
            self._client = genai.Client(api_key=self._key, http_options=options)
        return self._client

    def stream(self, system: str, prompt: str, schema: Mapping[str, Any], within_s: float, brief: bool = False) -> Iterator[str | Usage]:
        from google.genai import errors, types

        client = self._connected()
        if time.monotonic() < self._rests_until:
            raise ProviderError("Gemini could not be reached a moment ago")
        silence_s = min(self._timeout_s, within_s)

        def ask(shape: Mapping[str, Any] | None) -> Iterator[Any]:
            # Stateless, and without temperature, top_p and top_k, which Google advises against from Gemini 3.5 on.
            config = types.GenerateContentConfig(system_instruction=system, response_mime_type="application/json", response_json_schema=shape,
                                                 thinking_config=thinking_for(self.model), max_output_tokens=MAX_OUTPUT_TOKENS,
                                                 http_options=types.HttpOptions(timeout=max(1, int(silence_s * 1000))))
            yield from client.models.generate_content_stream(model=self.model, contents=prompt, config=config)

        usage = Usage()
        begun = False
        try:
            for shape in (schema, None):
                try:
                    for chunk in ask(shape):
                        text = chunk.text
                        if chunk.usage_metadata is not None:
                            usage = Usage(chunk.usage_metadata.prompt_token_count or 0, (chunk.usage_metadata.candidates_token_count or 0) + (chunk.usage_metadata.thoughts_token_count or 0))
                        if text:
                            begun = True
                            yield text
                    break
                except errors.ClientError as error:
                    # The service may find the schema too complex. The instructions describe the same shape in words.
                    if error.code != 400 or begun or shape is None or "schema" not in str(error).lower():
                        raise
                    logger.warning("Gemini refused the answer schema; asking without it")
        except errors.APIError as error:
            raise ProviderError(f"Gemini answered with status {error.code}") from error
        except Exception as error:  # The SDK has changed its HTTP library before, so its errors are told by name.
            silent = "Timeout" in type(error).__name__
            if not begun and (not silent or silence_s >= self._timeout_s):
                self._rests_until = time.monotonic() + REST_S
            if silent:
                raise ProviderTimeoutError(f"Gemini was silent for {silence_s:g} s") from error
            raise ProviderError(f"Gemini cannot be reached ({type(error).__name__})") from error
        if not begun:
            raise ProviderError("Gemini returned an empty answer")
        yield usage


class OllamaChat:
    """A model that Ollama serves on this computer. Nothing leaves the computer."""

    name = "local"
    fixed_schema = False
    long_prompts = False

    def __init__(self, settings: Settings) -> None:
        if settings.local_model is None:
            raise ProviderError("BOWLINGSIM_LOCAL_MODEL is not configured")
        self.model = settings.local_model
        self._url = settings.local_model_url.rstrip("/")

    def stream(self, system: str, prompt: str, schema: Mapping[str, Any], within_s: float, brief: bool = False) -> Iterator[str | Usage]:
        body = {
            "model": self.model, "stream": True, "think": False, "format": dict(schema), "keep_alive": "30m",
            "options": {"temperature": 0, "num_ctx": LOCAL_CONTEXT, "num_predict": MAX_OUTPUT_TOKENS},
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": prompt}],
        }
        try:
            with httpx.Client(timeout=httpx.Timeout(min(LOCAL_TIMEOUT_S, within_s), connect=CONNECT_S)) as client, client.stream("POST", f"{self._url}/api/chat", json=body) as reply:
                if reply.status_code != 200:
                    raise ProviderError(f"The local model answered with status {reply.status_code}")
                for line in reply.iter_lines():
                    if not line:
                        continue
                    part = json.loads(line)
                    if part.get("error"):
                        raise ProviderError("The local model reported an error")
                    text = part.get("message", {}).get("content", "")
                    if text:
                        yield text
                    if part.get("done"):
                        yield Usage(part.get("prompt_eval_count", 0), part.get("eval_count", 0))
                        return
        except httpx.TimeoutException as error:
            raise ProviderTimeoutError("The local model took too long") from error
        except (httpx.HTTPError, OSError, ValueError) as error:
            raise ProviderError(f"The local model cannot be reached ({type(error).__name__})") from error


def make_chat_model(settings: Settings) -> ChatModel | None:
    """Claude or Gemini with a key, else the local model if one is named, else none: then records are shown as they are."""
    if settings.provider == "claude" and settings.anthropic_api_key:
        return ClaudeChat(settings)
    if settings.provider == "gemini" and settings.gemini_api_key:
        return GeminiChat(settings)
    if settings.local_model:
        return OllamaChat(settings)
    return None
