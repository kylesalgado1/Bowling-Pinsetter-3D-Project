"""Backend settings, read from the environment after loading a repo-root ``.env``.

The ``.env`` file is optional and gitignored. Values already present in the
real environment always win over ``.env`` values. Secrets are never logged:
``Settings.__repr__`` masks the API keys.
"""

from __future__ import annotations

import logging
import math
import os
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal, cast, get_args

logger = logging.getLogger("bowlingsim.backend.config")

REPO_ROOT: Path = Path(__file__).resolve().parents[1]
DEFAULT_DATA_DIR: Path = REPO_ROOT / "data"
DEFAULT_DOCS_DIR: Path = REPO_ROOT / "docs"
DEFAULT_ENV_FILE: Path = REPO_ROOT / ".env"

# Model names are configuration, not code. Checked on 2026-12-23 against Google's model list and its
# deprecations page (https://ai.google.dev/gemini-api/docs/deprecations): gemini-2.5-flash, the earlier
# default, was retired on 2026-12-01. Override with BOWLINGSIM_GEMINI_MODEL and BOWLINGSIM_EMBEDDING_MODEL.
DEFAULT_GEMINI_MODEL: str = "gemini-3.8-flash"
# Checked on 2026-12-24 against https://platform.claude.com/docs/en/about-claude/models/overview.
DEFAULT_CLAUDE_MODEL: str = "claude-opus-5-6"
# Where the Claude key is sent, said here so that no variable of another program can send it elsewhere.
DEFAULT_CLAUDE_URL: str = "https://api.anthropic.com"
DEFAULT_EMBEDDING_MODEL: str = "gemini-embedding-2"
DEFAULT_PROVIDER_TIMEOUT_S: float = 8.0
DEFAULT_RETENTION_DAYS: int = 90

ProviderKind = Literal["claude", "gemini", "offline"]
Effort = Literal["low", "medium", "high"]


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
    anthropic_api_key: str | None = field(default=None, repr=False)
    provider: ProviderKind = "offline"
    claude_model: str = DEFAULT_CLAUDE_MODEL
    # How long Claude thinks before it writes an answer.
    claude_effort: Effort = "low"
    claude_base_url: str = DEFAULT_CLAUDE_URL
    gemini_model: str = DEFAULT_GEMINI_MODEL
    embedding_model: str = DEFAULT_EMBEDDING_MODEL
    # Another address for the Gemini API, such as a proxy. The tests put a stand-in there.
    gemini_base_url: str | None = None
    provider_timeout_s: float = DEFAULT_PROVIDER_TIMEOUT_S
    # A model that Ollama serves on this computer. The chat uses it only when one is named and there is no key.
    local_model: str | None = None
    local_model_url: str = "http://127.0.0.1:11434"
    data_dir: Path = DEFAULT_DATA_DIR
    docs_dir: Path = DEFAULT_DOCS_DIR
    index_path: Path = DEFAULT_DATA_DIR / "documentation" / "gs_chunks.sqlite"
    # PostgreSQL. Without a URL the backend keeps only the live state in memory and stores nothing.
    database_url: str | None = field(default=None, repr=False)
    reader_password: str | None = field(default=None, repr=False)
    # Telemetry older than this is deleted. 0 keeps everything.
    retention_days: int = DEFAULT_RETENTION_DAYS
    # Needed on requests from another computer, and for adding documents. Loopback needs none otherwise.
    api_token: str | None = field(default=None, repr=False)
    requests_per_minute: int = 1200
    chats_per_minute: int = 30
    request_timeout_s: float = 30.0
    # Networks that count as this computer. Docker needs one: requests that arrive through its
    # loopback-only port come from the bridge's own address.
    trusted_networks: tuple[str, ...] = ()

    def __repr__(self) -> str:
        def told(value: str | None) -> str:
            return f"<{'set' if value else 'unset'}>"

        return (
            f"Settings(provider={self.provider!r}, claude_model={self.claude_model!r}, anthropic_api_key={told(self.anthropic_api_key)}, "
            f"gemini_model={self.gemini_model!r}, gemini_api_key={told(self.gemini_api_key)}, database={told(self.database_url)}, "
            f"api_token={told(self.api_token)}, provider_timeout_s={self.provider_timeout_s}, "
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

        gemini_key = merged.get("GEMINI_API_KEY", "").strip() or None
        claude_key = merged.get("ANTHROPIC_API_KEY", "").strip() or None

        provider_raw = merged.get("BOWLINGSIM_PROVIDER", "").strip().lower()
        provider: ProviderKind = "claude" if claude_key else "gemini" if gemini_key else "offline"
        if provider_raw in get_args(ProviderKind):
            provider = cast(ProviderKind, provider_raw)
        elif provider_raw:
            logger.warning("Unknown BOWLINGSIM_PROVIDER %r; choosing by API key", provider_raw)

        effort: Effort = "low"
        effort_raw = merged.get("BOWLINGSIM_CLAUDE_EFFORT", "").strip().lower()
        if effort_raw in get_args(Effort):
            effort = cast(Effort, effort_raw)
        elif effort_raw:
            logger.warning("Unknown BOWLINGSIM_CLAUDE_EFFORT %r; using %s", effort_raw, effort)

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
            gemini_api_key=gemini_key,
            anthropic_api_key=claude_key,
            provider=provider,
            claude_model=merged.get("BOWLINGSIM_CLAUDE_MODEL", "").strip() or DEFAULT_CLAUDE_MODEL,
            claude_effort=effort,
            claude_base_url=merged.get("BOWLINGSIM_CLAUDE_BASE_URL", "").strip() or DEFAULT_CLAUDE_URL,
            gemini_model=model,
            embedding_model=merged.get("BOWLINGSIM_EMBEDDING_MODEL", "").strip() or DEFAULT_EMBEDDING_MODEL,
            gemini_base_url=merged.get("BOWLINGSIM_GEMINI_BASE_URL", "").strip() or None,
            provider_timeout_s=timeout_s,
            local_model=merged.get("BOWLINGSIM_LOCAL_MODEL", "").strip() or None,
            local_model_url=merged.get("BOWLINGSIM_LOCAL_MODEL_URL", "").strip() or "http://127.0.0.1:11434",
            data_dir=data_dir,
            docs_dir=DEFAULT_DOCS_DIR,
            index_path=index_path,
            database_url=merged.get("BOWLINGSIM_DATABASE_URL", "").strip() or None,
            reader_password=merged.get("BOWLINGSIM_READER_PASSWORD", "").strip() or None,
            retention_days=int(_number(merged, "BOWLINGSIM_RETENTION_DAYS", DEFAULT_RETENTION_DAYS, 0)),
            api_token=merged.get("BOWLINGSIM_API_TOKEN", "").strip() or None,
            requests_per_minute=int(_number(merged, "BOWLINGSIM_REQUESTS_PER_MINUTE", 1200, 1)),
            chats_per_minute=int(_number(merged, "BOWLINGSIM_CHATS_PER_MINUTE", 30, 1)),
            request_timeout_s=_number(merged, "BOWLINGSIM_REQUEST_TIMEOUT_S", 30.0, 0.1),
            trusted_networks=tuple(n.strip() for n in merged.get("BOWLINGSIM_TRUSTED_NETWORKS", "").split(",") if n.strip()),
        )


def _number(values: Mapping[str, str], name: str, default: float, least: float) -> float:
    raw = values.get(name, "").strip()
    if not raw:
        return default
    try:
        number = float(raw)
    except ValueError:
        number = math.nan
    if not math.isfinite(number) or number < least:
        logger.warning("Invalid %s %r; using %s", name, raw, default)
        return default
    return number


def _resolve(raw: str) -> Path:
    path = Path(raw).expanduser()
    return path if path.is_absolute() else (REPO_ROOT / path).resolve()
