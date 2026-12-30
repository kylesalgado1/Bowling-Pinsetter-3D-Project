"""Writes a .env with random local passwords, once.

    python -m backend.db.setup_env

It never changes an existing value and never prints a secret. An empty line, as in backend/.env.example,
counts as missing. The keys for Claude and Gemini are left empty for the person who owns them to fill in.
"""

from __future__ import annotations

import os
import secrets
import sys
from pathlib import Path

from backend.config import DEFAULT_ENV_FILE, load_env_file, parse_env_file

PORT = 5434


def time_zone() -> str:
    """The zone of this computer, such as America/New_York. A container knows it only when told, and
    without it "today" and "yesterday" would begin at the wrong hour."""
    if os.environ.get("TZ"):
        return os.environ["TZ"]
    _, found, name = str(Path("/etc/localtime").resolve()).partition("zoneinfo/")
    return name if found else "UTC"


def wanted(existing: dict[str, str]) -> dict[str, str]:
    owner = existing.get("BOWLINGSIM_DB_PASSWORD") or secrets.token_urlsafe(24)
    port = existing.get("BOWLINGSIM_DB_PORT") or str(PORT)
    return {
        "BOWLINGSIM_DB_PASSWORD": owner,
        "BOWLINGSIM_DB_PORT": port,
        "BOWLINGSIM_DATABASE_URL": f"postgresql://bowlingsim:{owner}@127.0.0.1:{port}/bowlingsim",
        "BOWLINGSIM_READER_PASSWORD": secrets.token_urlsafe(24),
        "BOWLINGSIM_API_TOKEN": secrets.token_urlsafe(24),
        "ANTHROPIC_API_KEY": "",
        "GEMINI_API_KEY": "",
        "TZ": time_zone(),
    }


def missing_from(existing: dict[str, str]) -> dict[str, str]:
    return {name: value for name, value in wanted(existing).items() if name not in existing or (value and not existing[name])}


def filled(text: str, values: dict[str, str]) -> str:
    """The text of a .env with these settings, each where it stood empty, or else at the end."""
    lines = text.splitlines()
    for name, value in values.items():
        places = [n for n, line in enumerate(lines) if name in parse_env_file(line)]
        if places:
            lines[places[-1]] = f"{name}={value}"
        else:
            lines.append(f"{name}={value}")
    return "\n".join(lines) + "\n"


def main() -> int:
    existing = load_env_file(DEFAULT_ENV_FILE)
    missing = missing_from(existing)
    if not missing:
        print(f"{DEFAULT_ENV_FILE} already has every setting.")
        return 0
    text = DEFAULT_ENV_FILE.read_text(encoding="utf-8") if DEFAULT_ENV_FILE.exists() else ""
    descriptor = os.open(DEFAULT_ENV_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    # The mode above counts for a new file only. A copied example keeps the rights it had.
    os.fchmod(descriptor, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write(filled(text, missing))
    print(f"Added to {DEFAULT_ENV_FILE}: {', '.join(missing)}")
    if "ANTHROPIC_API_KEY" in missing:
        print("ANTHROPIC_API_KEY is empty. Put your own key there, and Claude writes the answers.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
