"""What stands in front of every route: who may call, how often, how much, for how long, and one log line.

The service is meant for the computer it runs on. Requests from it need no token. Anything from
another computer needs ``BOWLINGSIM_API_TOKEN`` as a bearer token, and so does adding documents.
"""

from __future__ import annotations

import asyncio
import hmac
import ipaddress
import json
import logging
import re
import threading
import time
import uuid
from collections import OrderedDict
from collections.abc import Awaitable, Callable, MutableMapping, Sequence
from typing import Any

from fastapi import HTTPException, Request

from backend.config import Settings

logger = logging.getLogger("bowlingsim.backend.request")

MAX_BODY_BYTES = 1_000_000
LOCAL_NAMES = frozenset({"127.0.0.1", "localhost", "::1", "[::1]"})
_REQUEST_ID = re.compile(r"^[A-Za-z0-9._-]{8,64}$")

Message = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]


class JsonLines(logging.Formatter):
    """One JSON object per line. Fields come from ``extra={"fields": {...}}``."""

    def format(self, record: logging.LogRecord) -> str:
        entry: dict[str, Any] = {
            "time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S") + f".{int(record.msecs):03d}", "level": record.levelname.lower(),
            "logger": record.name, "message": record.getMessage(),
        }
        entry |= getattr(record, "fields", {})
        if record.exc_info:
            entry["exception"] = self.formatException(record.exc_info)
        return json.dumps(entry, ensure_ascii=False, default=str)


def configure_logging() -> None:
    """Gives the backend's own loggers JSON lines, unless whoever started it set up logging already.

    uvicorn's own line for each request stays off: it prints the query string, and that can hold a question.
    """
    logging.getLogger("uvicorn.access").disabled = True
    root = logging.getLogger("bowlingsim")
    if any(not isinstance(handler, logging.NullHandler) for handler in root.handlers) or logging.getLogger().handlers:
        return
    handler = logging.StreamHandler()
    handler.setFormatter(JsonLines())
    root.addHandler(handler)
    root.setLevel(logging.INFO)
    root.propagate = False


class RequestGuard:
    """ASGI middleware: request id, body limit, deadline and one structured log line.

    The line names the path but never the query string or the body, because those can hold a
    question. A route in a worker thread cannot be interrupted, so at the deadline the caller gets
    504 and the late answer is thrown away. A stream that has begun is not cut here.
    """

    def __init__(self, app: Any, deadline_s: Callable[[], float], max_body: int = MAX_BODY_BYTES) -> None:
        self.app = app
        self._deadline_s = deadline_s
        self._max_body = max_body

    async def __call__(self, scope: MutableMapping[str, Any], receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        headers = {key.decode("latin-1").lower(): value.decode("latin-1") for key, value in scope.get("headers", [])}
        given = headers.get("x-request-id", "")
        request_id = given if _REQUEST_ID.match(given) else uuid.uuid4().hex
        begin = time.perf_counter()
        status = 0
        late = False

        async def answer(message: Message) -> None:
            nonlocal status
            if late:
                return
            if message["type"] == "http.response.start":
                status = int(message["status"])
                message = {**message, "headers": [*message.get("headers", []), (b"x-request-id", request_id.encode())]}
            await send(message)

        async def refuse(code: int, detail: str) -> None:
            body = json.dumps({"detail": detail}).encode()
            await answer({"type": "http.response.start", "status": code,
                          "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(body)).encode())]})
            await answer({"type": "http.response.body", "body": body})

        size = 0

        async def limited() -> Message:
            nonlocal size
            message = await receive()
            if message["type"] == "http.request":
                size += len(message.get("body", b""))
                if size > self._max_body:
                    raise HTTPException(413, f"A request may hold {self._max_body} bytes")
            return message

        try:
            declared = headers.get("content-length", "0")
            if declared.isdigit() and int(declared) > self._max_body:
                await refuse(413, f"A request may hold {self._max_body} bytes")
                return
            deadline = self._deadline_s()
            task = asyncio.ensure_future(self.app(scope, limited, answer))
            try:
                done, _ = await asyncio.wait({task}, timeout=deadline)
            except asyncio.CancelledError:
                task.cancel()
                raise
            if not done and status == 0:
                await refuse(504, f"The request took longer than {deadline:g} s")
                late = True
                task.add_done_callback(_ignore)
                return
            await task
        finally:
            logger.info("%s %s", scope["method"], scope["path"], extra={"fields": {
                "request_id": request_id, "method": scope["method"], "path": _template(scope), "status": status or 500,
                "ms": round((time.perf_counter() - begin) * 1000.0, 1), "client": "local" if is_local(scope.get("client")) else "remote",
            }})


def _template(scope: MutableMapping[str, Any]) -> str:
    """The route with its placeholders, "/api/v1/lanes/{lane_id}/status". A route of an included router knows only its own end."""
    given = str(scope["path"]).split("/")
    named = str(getattr(scope.get("route"), "path", scope["path"])).split("/")
    return "/".join([*given[: max(1, len(given) - len(named) + 1)], *named[1:]])


def _ignore(task: asyncio.Future[Any]) -> None:
    if not task.cancelled() and task.exception() is not None:
        logger.warning("A request that had run out of time also failed: %s", type(task.exception()).__name__)


def is_local(client: Sequence[Any] | None) -> bool:
    if client is None:
        return False
    try:
        return ipaddress.ip_address(client[0]).is_loopback
    except ValueError:
        return False


class RateLimit:
    """A token bucket for each caller: a short burst, then an even pace."""

    CALLERS = 512

    def __init__(self, per_minute: int, clock: Callable[[], float] = time.monotonic) -> None:
        self.per_second = per_minute / 60.0
        self.burst = max(5.0, per_minute / 6.0)
        self._clock = clock
        self._callers: OrderedDict[str, tuple[float, float]] = OrderedDict()
        self._lock = threading.Lock()

    def wait_for(self, caller: str) -> float:
        """0 when the call may go ahead, else the seconds until it may."""
        now = self._clock()
        with self._lock:
            left, then = self._callers.pop(caller, (self.burst, now))
            left = min(self.burst, left + (now - then) * self.per_second)
            allowed = left >= 1.0
            self._callers[caller] = (left - 1.0 if allowed else left, now)
            while len(self._callers) > self.CALLERS:
                self._callers.popitem(last=False)
            return 0.0 if allowed else (1.0 - left) / self.per_second


def has_token(request: Request, token: str | None) -> bool:
    scheme, _, given = request.headers.get("authorization", "").partition(" ")
    return token is not None and scheme.lower() == "bearer" and hmac.compare_digest(given.strip().encode(), token.encode())


def check_caller(request: Request, token: str | None, trusted: tuple[str, ...] = ()) -> None:
    """This computer, or a bearer token. The Host header has to be local too: otherwise a web page
    could point its own domain at 127.0.0.1 and talk to the service through the visitor's browser."""
    if has_token(request, token):
        return
    client = request.client
    here = is_local(client) or (client is not None and _in_networks(client.host, trusted))
    if here and (request.url.hostname or "") in LOCAL_NAMES:
        return
    raise HTTPException(401, "Requests from another computer need the API token", headers={"WWW-Authenticate": "Bearer"})


class Gate:
    """In front of every route of the service, so that none can be forgotten: who may call, and how often."""

    def __init__(self, settings: Callable[[], Settings]) -> None:
        self._settings = settings
        self._paces: dict[str, RateLimit] = {}

    def check(self, request: Request) -> None:
        settings = self._settings()
        check_caller(request, settings.api_token, settings.trusted_networks)
        self._limit("all", settings.requests_per_minute, request)

    def question(self, request: Request) -> None:
        """A question can cost money, so it has a pace of its own."""
        self._limit("chat", self._settings().chats_per_minute, request)

    def _limit(self, kind: str, per_minute: int, request: Request) -> None:
        pace = self._paces.setdefault(kind, RateLimit(per_minute))
        wait = pace.wait_for(request.client.host if request.client is not None else "unknown")
        if wait > 0.0:
            raise HTTPException(429, "Too many requests", headers={"Retry-After": str(max(1, round(wait)))})


def _in_networks(host: str, networks: tuple[str, ...]) -> bool:
    try:
        address = ipaddress.ip_address(host)
        return any(address in ipaddress.ip_network(network, strict=False) for network in networks)
    except ValueError:
        return False
