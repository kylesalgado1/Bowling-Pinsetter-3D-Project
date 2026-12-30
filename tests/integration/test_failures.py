"""What a player still has when something behind the game breaks: the model, the internet, the database, the
service itself, the manuals. With the real game, service and database, and a stand-in for Gemini.

    .venv/bin/python -m unittest tests.integration.test_failures -v

About three minutes. The game plays the recorded scenario while the test breaks one thing after the other and
asks the assistant in the game each time. In the end the recording has to be the same as that of a game in
which nobody asked and nothing broke.
"""

from __future__ import annotations

import json
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

from psycopg.conninfo import conninfo_to_dict, make_conninfo

from backend.providers.chat import REST_S
from backend.tests.db_support import LibraryCase, database_settings
from tests.integration.support import REPO, Backend, Game, Relay, StandInForGemini, fetch, need_godot

TRACE = "res://tools/trace_simulation.tscn"
TALK = "res://tools/trace_talk.tscn"
SCENARIO_S = 120

Told = list[dict[str, Any]]


class Conversation:
    """The game with somebody at its assistant."""

    def __init__(self, backend: Backend, folder: Path, *args: str) -> None:
        self.lines = folder / f"lines_{backend.port}.txt"
        self.lines.write_text("")
        self.game = Game(TALK, f"--commands={self.lines}", *args, BOWLINGSIM_TELEMETRY="1", BOWLINGSIM_BACKEND_URL=backend.url)
        self.seen = 0

    def say(self, line: str) -> None:
        self.seen = len(self.game.heard())
        with self.lines.open("a") as lines:
            lines.write(line + "\n")

    def until(self, what: str, done: Callable[[Told], bool], limit_s: float = 60.0) -> Told:
        """Everything the game has told since the last command, once ``done`` is content with it."""
        ends = time.monotonic() + limit_s
        while time.monotonic() < ends:
            told = self.game.heard(self.seen)
            if done(told):
                return told
            if self.game.process.poll() is not None:
                break
            time.sleep(0.05)
        raise AssertionError(f"{what}: it did not happen. The game told {self.game.heard(self.seen)[-8:]}")

    def linked(self, on: bool = True) -> None:
        self.until(f"the link is {on}", lambda told: any(entry.get("link") is on for entry in self.game.heard()) and [entry["link"] for entry in self.game.heard() if "link" in entry][-1] is on)

    def answer(self) -> tuple[dict[str, Any], Told]:
        told = self.until("an answer", lambda told: any("answer" in entry for entry in told), 90.0)
        return next(entry for entry in told if "answer" in entry), told

    def ask(self, question: str) -> tuple[dict[str, Any], Told]:
        self.say(f"ask {question}")
        return self.answer()


def notices(told: Told) -> set[str]:
    return {str(entry["code"]) for entry in told if entry.get("told") == "notice"}


def kinds(told: Told) -> list[str]:
    return [str(entry["kind"]) for entry in told if entry.get("told") == "statement"]


class EverythingBreaks(LibraryCase):
    """One game, and a failure after the other."""

    def test_the_game_goes_on(self) -> None:
        need_godot()
        folder = tempfile.TemporaryDirectory(prefix="failures-")
        self.addCleanup(folder.cleanup)
        place = Path(folder.name)
        parts = conninfo_to_dict(str(self.settings.database_url))
        relay = Relay(str(parts["host"]), int(str(parts["port"])))
        self.addCleanup(relay.stop)
        gemini = StandInForGemini()
        self.addCleanup(gemini.stop)
        # The pace of one player is 30 questions a minute. This test asks faster.
        backend = Backend(BOWLINGSIM_DATABASE_URL=make_conninfo(str(self.settings.database_url), host="127.0.0.1", port=relay.port),
                          BOWLINGSIM_READER_PASSWORD=str(self.settings.reader_password), BOWLINGSIM_CHATS_PER_MINUTE="600", **gemini.settings).start()
        self.addCleanup(backend.stop)
        alone = Game(TRACE, f"--out={place}/alone.json", f"--seconds={SCENARIO_S}", BOWLINGSIM_TELEMETRY="0")
        game = Conversation(backend, place, f"--out={place}/talked.json", f"--seconds={SCENARIO_S}")
        game.linked()
        report: list[tuple[str, dict[str, Any]]] = []

        def step(name: str, answer: dict[str, Any]) -> None:
            report.append((name, answer))
            print(f"  {name:28s} {answer['by']:6s} {answer['ms'] / 1000.0:5.1f} s, longest frame {answer['longest_frame_ms']:.0f} ms", flush=True)

        with self.subTest("everything works"):
            answer, told = game.ask("What does J1 mean?")
            step("everything works", answer)
            self.assertEqual((answer["by"], notices(told)), ("full", set()))
            self.assertIn("documented", kinds(told))

        with self.subTest("Gemini refuses"):
            gemini.mood = "refuses"
            answer, told = game.ask("What does switch SM do?")
            step("Gemini refuses", answer)
            self.assertEqual((answer["by"], notices(told)), ("full", {"model_failed"}))
            self.assertIn("documented", kinds(told), "the pages themselves are shown")

        with self.subTest("the internet is gone"):
            gemini.mood = "silent"
            answer, told = game.ask("What does the detect switch do?")
            step("the internet is gone", answer)
            self.assertEqual((answer["by"], notices(told)), ("full", {"model_failed"}))
            self.assertTrue(kinds(told))
            answer, told = game.ask("What does switch EC do?")
            step("still gone", answer)
            self.assertEqual((answer["by"], notices(told)), ("full", {"model_failed"}))
            self.assertLess(answer["ms"], 2000, "only the first question waits for it")
            gemini.go_on()
            time.sleep(REST_S)

        with self.subTest("a part that does not exist"):
            # After a question about a real one, which must not be marked in its place.
            answer, told = game.ask("What does switch SM do?")
            for order in ("Highlight the flux capacitor on lane 2", "Show me switch Q on lane 2"):
                answer, told = game.ask(order)
                step(order[:28], answer)
                self.assertIn("not_shown", notices(told))
                self.assertEqual([entry for entry in told if entry.get("asked") is True], [])
                self.assertEqual(answer["shown"], 0, "nothing is marked in its place")

        with self.subTest("PostgreSQL is gone"):
            relay.cut()
            answer, told = game.ask("How often did lane 2 stop today?")
            step("PostgreSQL is gone", answer)
            self.assertEqual(answer["by"], "full")
            self.assertIn("history", notices(told))
            answer, told = game.ask("What is lane 3 doing now?")
            step("the present without it", answer)
            self.assertEqual((answer["by"], notices(told) & {"live", "stale"}), ("full", set()))
            self.assertIn("simulated", kinds(told), "the live readings need no database")
            relay.join()
            until = time.monotonic() + 20
            while fetch(backend.url + "/api/v1/lanes/2/faults")[0] != 200:
                self.assertLess(time.monotonic(), until, "the database comes back by itself")
                time.sleep(0.2)
            answer, told = game.ask("How often did lane 2 stop today?")
            step("and back again", answer)
            self.assertNotIn("history", notices(told))

        with self.subTest("many questions at once"):
            gemini.mood = "slow"
            before = gemini.asked
            with ThreadPoolExecutor(8) as pool:
                asked = [pool.submit(self._ask_service, backend, f"What does code {code} mean?") for code in ("01", "02", "03", "04", "70", "75")]
                until = time.monotonic() + 20
                while gemini.asked < before + 4 or sum(future.done() for future in asked) < 2:
                    self.assertLess(time.monotonic(), until)
                    time.sleep(0.05)
                answer, told = game.ask("What does EL mean?")
                step("too many questions", answer)
                self.assertIn("too many questions", answer["outcome"])
                gemini.go_on()
                results = [future.result() for future in asked]
            self.assertEqual(sorted(status for status, _, _ in results), [200] * 4 + [503] * 2)
            for status, code, text in results:
                if status == 200:
                    self.assertEqual(json.loads(text.split("event: plan")[1].split("data: ")[1].split("\n")[0])["codes"], [code], "each answer belongs to its question")
            answer, told = game.ask("What does EL mean?")
            step("and a moment later", answer)
            self.assertEqual((answer["by"], answer["outcome"], notices(told)), ("full", "done", set()))

        with self.subTest("the game is paused"):
            gemini.mood = "slow"
            game.say("ask What does code 75 mean?")
            game.until("the first statement", lambda told: bool(kinds(told)))
            game.say("pause")
            game.until("the pause", lambda told: any(entry.get("paused") is True for entry in told))
            gemini.go_on()
            answer, _ = game.answer()
            step("paused in the middle", answer)
            self.assertEqual((answer["by"], answer["outcome"]), ("full", "done"), "the answer is read to its end")
            game.say("resume")

        with self.subTest("the service crashes"):
            gemini.mood = "slow"
            game.say("ask What does code 70 mean?")
            game.until("the first statement", lambda told: bool(kinds(told)))
            backend.crash()
            answer, _ = game.answer()
            step("the service crashes", answer)
            self.assertEqual(answer["by"], "part", "what was told stays, and that it broke off is said")
            self.assertNotEqual(answer["outcome"], "")
            gemini.go_on()
            answer, told = game.ask("What does J1 mean?")
            step("the basic assistant", answer)
            self.assertEqual(answer["by"], "basic")
            self.assertIn("J1", answer["answer"])
            backend.start()
            game.linked()
            answer, _ = game.ask("What does J1 mean?")
            step("the service is back", answer)
            self.assertEqual((answer["by"], answer["outcome"]), ("full", "done"))

        alone.wait(300)
        log = game.game.wait(300)
        with self.subTest("the recording"):
            sys.path.insert(0, str(REPO / "godot" / "tools"))
            from compare_traces import compare

            recorded = [json.loads((place / f"{name}.json").read_text()) for name in ("alone", "talked")]
            self.assertEqual(compare(*recorded), [], "bit for bit the game in which nobody asked and nothing broke")
            print(f"  the recording is the same: {recorded[1]['seconds']} s, {len(recorded[1]['events'])} events, {recorded[1]['movers']} moving bodies", flush=True)
            self.assertNotIn("SCRIPT ERROR", log)
        with self.subTest("old readings"):
            # The game has ended. After ten seconds its last readings are no longer the present.
            session = self.one("SELECT session_id FROM simulation_sessions ORDER BY started_at DESC LIMIT 1")
            time.sleep(max(0.0, 11.0))
            _, _, text = self._ask_service(backend, "What is lane 2 doing now?", str(session))
            self.assertIn('"stale"', text)

    @staticmethod
    def _ask_service(backend: Backend, question: str, session_id: str | None = None) -> tuple[int, str, str]:
        body = json.dumps({"question": question} | ({"session_id": session_id} if session_id else {})).encode()
        request = urllib.request.Request(backend.url + "/api/v1/chat/stream", body, {"Content-Type": "application/json"})
        code = question.split("code ")[-1].split()[0]
        try:
            with urllib.request.urlopen(request, timeout=90) as answer:
                return answer.status, code, answer.read().decode()
        except urllib.error.HTTPError as error:
            with error:
                return error.code, code, error.read().decode()


class NoManuals(unittest.TestCase):
    """A database in which nobody has put a manual yet."""

    def test_what_is_missing_is_said(self) -> None:
        need_godot()
        settings = database_settings("_no_manuals")
        folder = tempfile.TemporaryDirectory(prefix="no-manuals-")
        self.addCleanup(folder.cleanup)
        gemini = StandInForGemini()
        self.addCleanup(gemini.stop)
        backend = Backend(BOWLINGSIM_DATABASE_URL=str(settings.database_url), BOWLINGSIM_READER_PASSWORD=str(settings.reader_password), **gemini.settings).start()
        self.addCleanup(backend.stop)
        game = Conversation(backend, Path(folder.name), f"--out={folder.name}/trace.json", "--seconds=60")
        self.addCleanup(game.game.process.kill)
        game.linked()
        answer, told = game.ask("What does error code 75 mean?")
        self.assertEqual((answer["by"], notices(told)), ("full", {"no_manuals"}))
        self.assertIn("the sweep did not lower all the way", answer["answer"], "the game's own checked list of codes is still there")
        # The stamp under that answer names the page it was checked against.
        game.say("page GS-TS-47-902739-000/6-11")
        told = game.until("the page", lambda told: any("page" in entry for entry in told))
        self.assertEqual([entry["outcome"] for entry in told if "page" in entry], ["this manual is not loaded, so its pages cannot be shown"])
        answer, told = game.ask("Open page 52 of the operation manual")
        self.assertEqual((notices(told), answer["shown"]), ({"no_manuals"}, 0))
        answer, told = game.ask("What is lane 2 doing now?")
        self.assertEqual((notices(told), "simulated" in kinds(told)), (set(), True), "the present needs no manual")


class ANewSession(unittest.TestCase):
    def test_the_answer_of_the_old_one_is_dropped(self) -> None:
        need_godot()
        folder = tempfile.TemporaryDirectory(prefix="session-")
        self.addCleanup(folder.cleanup)
        gemini = StandInForGemini()
        self.addCleanup(gemini.stop)
        backend = Backend(**gemini.settings).start()
        self.addCleanup(backend.stop)
        game = Conversation(backend, Path(folder.name), f"--out={folder.name}/reset.json", "--seconds=60")
        self.addCleanup(game.game.process.kill)
        game.linked()
        gemini.mood = "slow"
        game.say("ask What is lane 2 doing now?")
        game.until("the first statement", lambda told: bool(kinds(told)))
        game.say("session")
        game.until("the drop", lambda told: any("dropped" in entry for entry in told))
        gemini.go_on()
        told = game.until("the session", lambda told: any("session" in entry for entry in told) and any("answer" in entry for entry in told))
        self.assertEqual([entry["session"] for entry in told if "session" in entry], [""])
        self.assertEqual([(entry["kind"], entry["by"]) for entry in told if "answer" in entry], [("dropped", "nobody")])
        game.linked()
        answer, _ = game.ask("What is lane 2 doing now?")
        self.assertEqual((answer["by"], answer["outcome"]), ("full", "done"))


if __name__ == "__main__":
    unittest.main()
