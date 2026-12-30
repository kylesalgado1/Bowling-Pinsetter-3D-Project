"""Gemini provider using the ``google-genai`` SDK.

The SDK is imported lazily inside the provider, so importing this module never
touches the network or needs the SDK configured. The API key comes only from
:class:`backend.config.Settings` (``GEMINI_API_KEY`` in the environment or the
gitignored ``.env``); it is never logged.
"""

from __future__ import annotations

import concurrent.futures
import logging
from typing import Any

from backend.config import Settings
from backend.providers.base import Provider, ProviderError, ProviderPrompt, ProviderTimeoutError

logger = logging.getLogger("bowlingsim.backend.providers.gemini")

# Upper bound on one answer, so a runaway model cannot flood the side panel. Thinking tokens
# may count against this limit, so it is generous: a normal answer
# (at most 6 short statements plus commands) needs a few hundred tokens. A truncated answer is
# malformed JSON and falls back to the offline provider. gameplay_assumption.
GEMINI_MAX_OUTPUT_TOKENS = 4096


def thinking_for(model: str) -> Any:
    """Little thinking, so that an answer starts soon. Only Gemini 3 and later have levels."""
    from google.genai import types

    return types.ThinkingConfig(thinking_level=types.ThinkingLevel.LOW) if model.startswith("gemini-3") else None


class GeminiProvider(Provider):
    name = "gemini"

    def __init__(self, settings: Settings) -> None:
        self._api_key: str | None = settings.gemini_api_key
        self.model: str = settings.gemini_model
        self.timeout_s: float = settings.provider_timeout_s
        self._base_url: str | None = settings.gemini_base_url
        self._client: Any = None

    def __repr__(self) -> str:
        return f"GeminiProvider(model={self.model!r}, timeout_s={self.timeout_s})"

    def _get_client(self) -> Any:
        if not self._api_key:
            raise ProviderError("GEMINI_API_KEY is not configured")
        if self._client is None:
            try:
                from google import genai
                from google.genai import types
            except ImportError as exc:
                raise ProviderError(f"google-genai SDK unavailable: {exc}") from exc
            try:
                # HttpOptions.timeout is in milliseconds. Retries are limited to one
                # attempt so the SDK cannot exceed the timeout budget.
                http_options = types.HttpOptions(
                    timeout=int(self.timeout_s * 1000),
                    retry_options=types.HttpRetryOptions(attempts=1),
                    base_url=self._base_url,
                )
                self._client = genai.Client(api_key=self._api_key, http_options=http_options)
            except Exception as exc:  # SDK configuration errors have no common base class.
                raise ProviderError(f"Gemini client setup failed: {type(exc).__name__}") from exc
        return self._client

    def _call(self, prompt: ProviderPrompt) -> str:
        from google.genai import types

        client = self._get_client()
        config = types.GenerateContentConfig(
            system_instruction=prompt.system_instruction,
            response_mime_type="application/json",
            # Google advises against temperature, top_p and top_k from Gemini 3.5 on.
            thinking_config=thinking_for(self.model),
            max_output_tokens=GEMINI_MAX_OUTPUT_TOKENS,
        )
        response = client.models.generate_content(model=self.model, contents=prompt.user_prompt, config=config)
        text = getattr(response, "text", None)
        if not isinstance(text, str) or not text.strip():
            raise ProviderError("Gemini returned an empty response")
        return text

    def generate(self, prompt: ProviderPrompt) -> str:
        # Fail fast, before any thread or SDK import, when the key is missing.
        self._get_client()
        executor = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="gemini")
        future = executor.submit(self._call, prompt)
        try:
            return future.result(timeout=self.timeout_s)
        except concurrent.futures.TimeoutError as exc:
            future.cancel()
            raise ProviderTimeoutError(f"Gemini did not answer within {self.timeout_s} s") from exc
        except ProviderError:
            raise
        except Exception as exc:  # google.genai.errors.*, httpx errors, OS errors.
            logger.warning("Gemini call failed: %s", type(exc).__name__)
            raise ProviderError(f"Gemini call failed: {type(exc).__name__}") from exc
        finally:
            # Never wait for a hung call; the thread ends when the HTTP timeout fires.
            executor.shutdown(wait=False, cancel_futures=True)
