"""The files around the service: Docker Compose, the image, .env and the README agree with the code."""

from __future__ import annotations

import re
import unittest
from pathlib import Path
from unittest import mock

from backend.api.reference import TARGET, reference
from backend.config import REPO_ROOT, parse_env_file
from backend.db import setup_env
from backend.tests.support import temp_dir

BACKEND = REPO_ROOT / "backend"
COMPOSE = (REPO_ROOT / "docker-compose.yml").read_text(encoding="utf-8")
# Read by Docker Compose or by tools around the service, not by config.py.
AROUND = {"BOWLINGSIM_DB_PORT", "BOWLINGSIM_DB_PASSWORD", "BOWLINGSIM_PORT", "BOWLINGSIM_SUBNET", "TZ"}


class Containers(unittest.TestCase):
    def test_every_port_listens_on_this_computer_only(self) -> None:
        """Behind Docker every caller looks alike, so a port on another address would let strangers in without a token."""
        published = [line for block in re.findall(r"^    ports:\n((?:      .*\n)+)", COMPOSE, re.MULTILINE) for line in re.findall(r'- "([^"]+)"', block)]
        self.assertEqual(len(published), 2)
        for port in published:
            self.assertTrue(port.startswith("127.0.0.1:"), port)
        self.assertNotIn("network_mode: host", COMPOSE)

    def test_no_manual_and_no_secret_can_get_into_the_image(self) -> None:
        """Only the folder backend/ is handed to the build, and nothing in it is a manual or a .env."""
        self.assertIn("build: ./backend", COMPOSE)
        copied = re.findall(r"^COPY (.+)$", (BACKEND / "Dockerfile").read_text(encoding="utf-8"), re.MULTILINE)
        self.assertEqual(copied, ["requirements.txt backend/requirements.txt", ". backend"])
        ignored = (BACKEND / ".dockerignore").read_text(encoding="utf-8").splitlines()
        self.assertIn(".env*", ignored)
        self.assertEqual([path for path in BACKEND.rglob("*") if path.suffix in (".pdf", ".sqlite")], [])

    def test_the_container_may_write_nowhere_but_in_tmp(self) -> None:
        for line in ("read_only: true", "cap_drop: [ALL]", '"no-new-privileges:true"', "./data:/srv/data:ro", "./docs:/srv/docs:ro"):
            self.assertIn(line, COMPOSE)
        self.assertRegex((BACKEND / "Dockerfile").read_text(encoding="utf-8"), r"(?m)^USER bowlingsim$")


class Settings(unittest.TestCase):
    def test_every_setting_is_described(self) -> None:
        read = set(re.findall(r'"((?:BOWLINGSIM|GEMINI|ANTHROPIC)_[A-Z_]+)"', (BACKEND / "config.py").read_text(encoding="utf-8")))
        example = set(parse_env_file((BACKEND / ".env.example").read_text(encoding="utf-8")))
        table = set(re.findall(r"`((?:BOWLINGSIM|GEMINI|ANTHROPIC)_[A-Z_]+|TZ)`", (BACKEND / "README.md").read_text(encoding="utf-8")))
        self.assertEqual(read - table, set())
        # The address of a stand-in for Claude or Gemini is for tests and proxies.
        self.assertEqual(read - example, {"BOWLINGSIM_GEMINI_BASE_URL", "BOWLINGSIM_CLAUDE_BASE_URL"})
        self.assertEqual(example - read, AROUND)

    def test_the_time_zone_of_this_computer(self) -> None:
        with mock.patch.dict("os.environ", {"TZ": ""}), mock.patch.object(Path, "resolve", return_value=Path("/var/db/timezone/zoneinfo/America/New_York")):
            self.assertEqual(setup_env.time_zone(), "America/New_York")
        with mock.patch.dict("os.environ", {"TZ": ""}), mock.patch.object(Path, "resolve", return_value=Path("/etc/localtime")):
            self.assertEqual(setup_env.time_zone(), "UTC")

    def test_setup_never_changes_a_value(self) -> None:
        first = setup_env.wanted({})
        self.assertIn(first["BOWLINGSIM_DB_PASSWORD"], first["BOWLINGSIM_DATABASE_URL"])
        self.assertEqual((first["ANTHROPIC_API_KEY"], first["GEMINI_API_KEY"]), ("", ""))
        again = setup_env.wanted(first)
        self.assertEqual(again["BOWLINGSIM_DB_PASSWORD"], first["BOWLINGSIM_DB_PASSWORD"])
        self.assertEqual(setup_env.missing_from(first), {})

    def test_setup_fills_a_copied_example_and_closes_the_file(self) -> None:
        """Whoever began without a database has copied the example, where every password is an empty line."""
        path = temp_dir() / ".env"
        path.write_text((BACKEND / ".env.example").read_text(encoding="utf-8").replace("ANTHROPIC_API_KEY=\n", "ANTHROPIC_API_KEY=mine\n"), encoding="utf-8")
        path.chmod(0o644)
        with mock.patch.object(setup_env, "DEFAULT_ENV_FILE", path), mock.patch("builtins.print") as said:
            self.assertEqual(setup_env.main(), 0)
            text = path.read_text(encoding="utf-8")
            values = parse_env_file(text)
            self.assertEqual(setup_env.main(), 0)
        self.assertEqual(path.read_text(encoding="utf-8"), text, "the second call changes nothing")
        for name in ("BOWLINGSIM_DB_PASSWORD", "BOWLINGSIM_READER_PASSWORD", "BOWLINGSIM_API_TOKEN", "BOWLINGSIM_DATABASE_URL", "TZ"):
            self.assertTrue(values[name], name)
            self.assertEqual(text.count(f"\n{name}="), 1, name)
        self.assertIn(values["BOWLINGSIM_DB_PASSWORD"], values["BOWLINGSIM_DATABASE_URL"])
        self.assertEqual((values["ANTHROPIC_API_KEY"], values["GEMINI_API_KEY"], values["BOWLINGSIM_DB_PORT"]), ("mine", "", "5434"))
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        spoken = " ".join(str(call) for call in said.call_args_list)
        for name in ("BOWLINGSIM_DB_PASSWORD", "BOWLINGSIM_READER_PASSWORD", "BOWLINGSIM_API_TOKEN"):
            self.assertNotIn(values[name], spoken)


class Reference(unittest.TestCase):
    def test_the_description_of_the_api_is_up_to_date(self) -> None:
        self.assertEqual(TARGET.read_text(encoding="utf-8"), reference(), "run: python -m backend.api.reference")

    def test_every_route_and_every_event_is_described(self) -> None:
        text = reference()
        for path in ("/health", "/api/v1/lanes/{lane_id}/status", "/api/v1/telemetry", "/api/v1/documents/search", "/api/v1/chat/stream", "/assistant/query"):
            self.assertRegex(text, rf"(?m)^### (GET|POST) {re.escape(path)}$")
        linked, there = set(re.findall(r"\]\(#([a-z]+)\)", text)), {name.lower() for name in re.findall(r"(?m)^### ([A-Za-z]+)$", text)}
        self.assertEqual(linked - there, set())
        sent = set(re.findall(r'Event\("([a-z_]+)"', (BACKEND / "orchestrator" / "service.py").read_text(encoding="utf-8")))
        self.assertGreaterEqual(len(sent), 7)
        self.assertLessEqual(sent, set(re.findall(r"(?m)^\| `([a-z_]+)` \| ", text)))


if __name__ == "__main__":
    unittest.main()
