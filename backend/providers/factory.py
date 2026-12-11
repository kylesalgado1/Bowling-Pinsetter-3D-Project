"""Choose the configured provider."""

from __future__ import annotations

import logging

from backend.config import Settings
from backend.diagnostics.registry import DataRegistry
from backend.providers.base import Provider
from backend.providers.gemini import GeminiProvider
from backend.providers.offline import OfflineFallbackProvider

logger = logging.getLogger("bowlingsim.backend.providers")


def make_provider(settings: Settings, registry: DataRegistry) -> Provider:
    """Gemini when configured with a key, otherwise the deterministic offline provider."""
    if settings.provider == "gemini":
        if settings.gemini_api_key:
            return GeminiProvider(settings)
        logger.warning("BOWLINGSIM_PROVIDER=gemini but GEMINI_API_KEY is not set; using the offline provider")
    return OfflineFallbackProvider(registry)
