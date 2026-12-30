"""Starts the real pieces for the integration tests: the backend in its own process, and the game.

Everything runs on this computer: the backend on a free port with a throwaway database, a stand-in for
Gemini, and Godot headless at a fixed 120 Hz with its own HOME, so no save or setting of the player is touched.
"""

from __future__ import annotations

import http.server
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

REPO = Path(__file__).resolve().parents[2]
PROJECT = REPO / "godot"


def godot_binary() -> Path:
    if override := os.environ.get("GODOT"):
        return Path(override)
    cache = Path(os.environ.get("BOWLINGSIM_CACHE", Path.home() / ".cache" / "bowlingsim2027"))
    if sys.platform == "darwin":
        return cache / "godot-4.7.2" / "Godot.app" / "Contents" / "MacOS" / "Godot"
    return cache / "godot-4.7.2" / "Godot_v4.7.2-stable_linux.x86_64"


def need_godot() -> None:
    if not godot_binary().exists():
        raise unittest.SkipTest("Godot is not installed (docs/ENVIRONMENT.md)")


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return int(probe.getsockname()[1])


def fetch(url: str, body: dict[str, Any] | None = None, timeout: float = 5.0) -> tuple[int, Any]:
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data, {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as answer:
            return answer.status, json.load(answer)
    except urllib.error.HTTPError as error:
        with error:
            return error.code, json.loads(error.read() or b"null")


class Backend:
    """The FastAPI service in its own process, as a player would run it."""

    def __init__(self, **environment: str) -> None:
        self.port = free_port()
        self.url = f"http://127.0.0.1:{self.port}"
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log", prefix="backend-")  # noqa: SIM115 - closed in stop()
        self.environment = {**os.environ, "ANTHROPIC_API_KEY": "", "GEMINI_API_KEY": "", "BOWLINGSIM_PROVIDER": "offline", "BOWLINGSIM_DATABASE_URL": "", **environment}
        self.process: subprocess.Popen[bytes] | None = None

    def start(self) -> Backend:
        self.process = subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "backend.api.app:app", "--host", "127.0.0.1", "--port", str(self.port)],
            cwd=REPO, env=self.environment, stdout=self.log, stderr=subprocess.STDOUT,
        )
        until = time.monotonic() + 30
        while time.monotonic() < until:
            try:
                if fetch(self.url + "/health")[0] == 200:
                    return self
            except OSError:
                time.sleep(0.1)
        self.log.seek(0)
        raise AssertionError(f"the backend did not start:\n{self.log.read()[-2000:]}")

    def crash(self) -> None:
        """Ends it as a crash does, in the middle of whatever it is doing. ``start`` brings it back at the same address."""
        assert self.process is not None
        self.process.kill()
        self.process.wait(timeout=20)
        self.process = None

    def stop(self) -> None:
        if self.process is not None:
            self.process.terminate()
            self.process.wait(timeout=20)
            self.process = None
        self.log.close()


class StandInForGemini:
    """Speaks like Gemini and repeats the beginning of the first pages it was given, so an answer passes the checks
    of the service. ``mood`` says how it does today:

        well      it answers at once
        slow      it stops after the first statement until ``go_on`` is called
        refuses   it answers 503, as an overloaded service does
        silent    it takes the question and never answers, as a lost connection does
    """

    def __init__(self) -> None:
        self.mood = "well"
        self.asked = 0
        self._held = threading.Event()
        stand_in = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                stand_in.asked += 1
                mood, held = stand_in.mood, stand_in._held
                if mood == "silent":
                    held.wait(60)
                    return
                if mood == "refuses":
                    self.send_response(503)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                first, rest = stand_in._answer(body)
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                try:
                    self._send(first)
                    if mood == "slow" and rest:
                        held.wait(60)
                    self._send(rest, "STOP")
                except OSError:
                    pass  # the service has gone away

            def _send(self, text: str, finish: str | None = None) -> None:
                candidate: dict[str, Any] = {"content": {"role": "model", "parts": [{"text": text}]}, "index": 0} | ({"finishReason": finish} if finish else {})
                self.wfile.write(f"data: {json.dumps({'candidates': [candidate]})}\r\n\r\n".encode())
                self.wfile.flush()

            def log_message(self, *_: Any) -> None:
                pass

        self._server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._server.daemon_threads = True
        self.url = f"http://127.0.0.1:{self._server.server_address[1]}"
        threading.Thread(target=self._server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True).start()

    @property
    def settings(self) -> dict[str, str]:
        """The environment of a backend that uses it. The key is no key."""
        return {"BOWLINGSIM_PROVIDER": "gemini", "GEMINI_API_KEY": "stand-in", "BOWLINGSIM_GEMINI_BASE_URL": self.url, "BOWLINGSIM_GEMINI_MODEL": "stand-in"}

    def go_on(self, mood: str = "well") -> None:
        self.mood = mood
        held, self._held = self._held, threading.Event()
        held.set()

    def stop(self) -> None:
        self.go_on()
        self._server.shutdown()
        self._server.server_close()

    @staticmethod
    def _answer(body: dict[str, Any]) -> tuple[str, str]:
        """The answer in two halves, the first one ending with a whole statement."""
        wants = body["generationConfig"].get("responseJsonSchema", {}).get("required", [])
        if "statements" not in wants:
            return json.dumps({"queries": [], "looks_for": "", "asks_for": "", "show": "words"}), ""
        given = body["contents"][0]["parts"][0]["text"]
        said = []
        for name, text in re.findall(r"^<([DHLS]\d+)>[^\n]*\n(.*?)\n</\1>", given, re.DOTALL | re.MULTILINE):
            line = next((line.strip() for line in text.split("\n") if len(line.split()) >= 5), "")
            if line:
                said.append(json.dumps({"kind": "documented" if name[0] == "D" else "simulated", "text": line[:300], "evidence": [name]}))
        first, rest = said[:1], said[1:3]
        return '{"lacks": [], "statements": [' + ", ".join(first), (", " if first and rest else "") + ", ".join(rest) + '], "actions": [], "follow_ups": []}'


class SilentServer:
    """Takes connections and never answers, the worst thing a backend can do to a game."""

    def __init__(self) -> None:
        self._socket = socket.create_server(("127.0.0.1", 0))
        self._held: list[socket.socket] = []
        self.url = f"http://127.0.0.1:{self._socket.getsockname()[1]}"
        threading.Thread(target=self._take, daemon=True).start()

    @property
    def connections(self) -> int:
        return len(self._held)

    def _take(self) -> None:
        while True:
            try:
                self._held.append(self._socket.accept()[0])
            except OSError:
                return

    def stop(self) -> None:
        self._socket.close()
        for held in self._held:
            held.close()


def _hang_up(end: socket.socket) -> None:
    try:
        end.shutdown(socket.SHUT_RDWR)
    except OSError:
        pass


class Relay:
    """A TCP relay in front of PostgreSQL that can be cut and joined again."""

    def __init__(self, host: str, port: int) -> None:
        self._target = (host, port)
        self._server = socket.create_server(("127.0.0.1", 0))
        self.port = int(self._server.getsockname()[1])
        self._pairs: list[socket.socket] = []
        self._cut = False
        threading.Thread(target=self._take, daemon=True).start()

    def _take(self) -> None:
        while True:
            try:
                near = self._server.accept()[0]
            except OSError:
                return
            if self._cut:
                near.close()
                continue
            far = socket.create_connection(self._target)
            self._pairs += [near, far]
            for source, sink in ((near, far), (far, near)):
                threading.Thread(target=self._copy, args=(source, sink), daemon=True).start()

    @staticmethod
    def _copy(source: socket.socket, sink: socket.socket) -> None:
        try:
            while data := source.recv(65536):
                sink.sendall(data)
        except OSError:
            pass
        for end in (source, sink):
            _hang_up(end)

    def cut(self) -> None:
        self._cut = True
        for end in self._pairs:
            _hang_up(end)
        time.sleep(0.05)  # lets the copying threads leave their sockets
        for end in self._pairs:
            end.close()
        self._pairs.clear()

    def join(self) -> None:
        self._cut = False

    def stop(self) -> None:
        self.cut()
        self._server.close()


class Game:
    """One headless Godot process."""

    TALK = "GS_TALK "

    def __init__(self, scene: str, *args: str, **environment: str) -> None:
        self.home = tempfile.TemporaryDirectory(prefix="bowlingsim-home-")
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log", prefix="game-")  # noqa: SIM115 - closed with the object
        self.process = subprocess.Popen(
            [str(godot_binary()), "--headless", "--fixed-fps", "120", "--path", str(PROJECT), scene, "--", *args],
            env={**os.environ, "HOME": self.home.name, **environment}, stdout=self.log, stderr=subprocess.STDOUT,
        )

    def heard(self, since: int = 0) -> list[dict[str, Any]]:
        """What tools/trace_talk.gd has told so far, from the given entry on."""
        lines = Path(self.log.name).read_text(errors="replace").split("\n")[:-1]
        return [json.loads(line.removeprefix(self.TALK)) for line in lines if line.startswith(self.TALK)][since:]

    def wait(self, limit_s: float) -> str:
        """The log, after the game has ended by itself."""
        try:
            code = self.process.wait(timeout=limit_s)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
            code = -1
        self.log.seek(0)
        text = self.log.read()
        self.log.close()
        self.home.cleanup()
        if code != 0:
            raise AssertionError(f"the game ended with {code}:\n{text[-3000:]}")
        return text
