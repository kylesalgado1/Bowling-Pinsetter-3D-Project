"""Backend settings, read from the environment after loading a repo-root ``.env``.

The ``.env`` file is optional and gitignored. Values already present in the
real environment always win over ``.env`` values. Secrets are never logged:
``Settings.__repr__`` masks the API key.
"""

from __future__ import annotations

import logging
import math
import os
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal

logger = logging.getLogger("bowlingsim.backend.config")

REPO_ROOT: Path = Path(__file__).resolve().parents[1]
DEFAULT_DATA_DIR: Path = REPO_ROOT / "data"
DEFAULT_DOCS_DIR: Path = REPO_ROOT / "docs"
DEFAULT_ENV_FILE: Path = REPO_ROOT / ".env"

# The model name is configuration, not code. Check it against Google's current
# model list (https://ai.google.dev/gemini-api/docs/models) before relying on it;
# override with BOWLINGSIM_GEMINI_MODEL.
DEFAULT_GEMINI_MODEL: str = "gemini-2.5-flash"
DEFAULT_PROVIDER_TIMEOUT_S: float = 8.0

ProviderKind = Literal["gemini", "offline"]


def parse_env_file(text: str) -> dict[str, str]:
    """Parse a tiny ``KEY=VALUE`` dotenv dialect.

    Supports blank lines, ``#`` comments (also after a value), an optional
    ``export`` prefix and single or double quotes around the value. A quoted
    value ends at its closing quote, so ``KEY="abc"  # note`` is ``abc`` and
    ``KEY='a#b'`` is ``a#b``. Anything else is ignored.
    """
    values: dict[str, str] = {}
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export ") :].strip()
        key, sep, value = line.partition("=")
        key = key.strip()
        if not sep or not key or not key.replace("_", "").isalnum():
            continue
        value = value.strip()
        closing = value.find(value[0], 1) if value and value[0] in ("'", '"') else -1
        if closing > 0:
            value = value[1:closing]
        else:
            comment_at = value.find(" #")
            if comment_at >= 0:
                value = value[:comment_at].rstrip()
        values[key] = value
    return values


def load_env_file(path: Path) -> dict[str, str]:
    """Return the values of a dotenv file, or an empty dict if it is absent."""
    if not path.is_file():
        return {}
    try:
        return parse_env_file(path.read_text(encoding="utf-8"))
    except OSError as exc:
        logger.warning("Could not read %s: %s", path, exc)
        return {}


@dataclass(frozen=True)
class Settings:
    """Runtime configuration. Build it with :meth:`Settings.from_env`."""

    gemini_api_key: str | None = field(default=None, repr=False)
    provider: ProviderKind = "offline"
    gemini_model: str = DEFAULT_GEMINI_MODEL
    provider_timeout_s: float = DEFAULT_PROVIDER_TIMEOUT_S
    data_dir: Path = DEFAULT_DATA_DIR
    docs_dir: Path = DEFAULT_DOCS_DIR
    index_path: Path = DEFAULT_DATA_DIR / "documentation" / "gs_chunks.sqlite"

    def __repr__(self) -> str:
        key_state = "set" if self.gemini_api_key else "unset"
        return (
            f"Settings(provider={self.provider!r}, gemini_model={self.gemini_model!r}, "
            f"gemini_api_key=<{key_state}>, provider_timeout_s={self.provider_timeout_s}, "
            f"data_dir={str(self.data_dir)!r}, index_path={str(self.index_path)!r})"
        )

    @property
    def verification_log_path(self) -> Path:
        return self.docs_dir / "VERIFICATION_LOG.md"

    @classmethod
    def from_env(
        cls,
        environ: Mapping[str, str] | None = None,
        env_file: Path | None = DEFAULT_ENV_FILE,
    ) -> Settings:
        """Read settings from ``environ`` (default ``os.environ``) plus ``env_file``.

        Real environment values are never overridden by the file. Pass
        ``env_file=None`` to skip the file (tests do).
        """
        merged: dict[str, str] = load_env_file(env_file) if env_file is not None else {}
        merged.update(dict(os.environ if environ is None else environ))

        api_key = merged.get("GEMINI_API_KEY", "").strip() or None

        provider_raw = merged.get("BOWLINGSIM_PROVIDER", "").strip().lower()
        provider: ProviderKind
        if provider_raw == "gemini":
            provider = "gemini"
        elif provider_raw == "offline":
            provider = "offline"
        else:
            if provider_raw:
                logger.warning("Unknown BOWLINGSIM_PROVIDER %r; choosing by API key", provider_raw)
            provider = "gemini" if api_key else "offline"

        model = merged.get("BOWLINGSIM_GEMINI_MODEL", "").strip() or DEFAULT_GEMINI_MODEL

        timeout_s = DEFAULT_PROVIDER_TIMEOUT_S
        timeout_raw = merged.get("BOWLINGSIM_PROVIDER_TIMEOUT_S", "").strip()
        if timeout_raw:
            try:
                timeout_s = float(timeout_raw)
            except ValueError:
                logger.warning("Invalid BOWLINGSIM_PROVIDER_TIMEOUT_S %r; using %s", timeout_raw, timeout_s)
            if not math.isfinite(timeout_s) or timeout_s <= 0:
                logger.warning("BOWLINGSIM_PROVIDER_TIMEOUT_S must be a positive finite number; using default")
                timeout_s = DEFAULT_PROVIDER_TIMEOUT_S

        data_raw = merged.get("BOWLINGSIM_DATA_DIR", "").strip()
        data_dir = _resolve(data_raw) if data_raw else DEFAULT_DATA_DIR

        index_raw = merged.get("BOWLINGSIM_INDEX_PATH", "").strip()
        index_path = _resolve(index_raw) if index_raw else data_dir / "documentation" / "gs_chunks.sqlite"

        return cls(
            gemini_api_key=api_key,
            provider=provider,
            gemini_model=model,
            provider_timeout_s=timeout_s,
            data_dir=data_dir,
            docs_dir=DEFAULT_DOCS_DIR,
            index_path=index_path,
        )


def _resolve(raw: str) -> Path:
    path = Path(raw).expanduser()
    return path if path.is_absolute() else (REPO_ROOT / path).resolve()
