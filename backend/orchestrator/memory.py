"""What was said before in a conversation.

The last turns of recent conversations stay in memory, so a follow-up question needs no database.
Every finished answer is also written to PostgreSQL in the background, which lets a conversation go on
after a restart. Without PostgreSQL the assistant only forgets when the service stops.
"""

from __future__ import annotations

import logging
import queue
import threading
from collections import OrderedDict, deque
from collections.abc import Callable
from concurrent.futures import Future
from dataclasses import dataclass, field
from typing import Any
from uuid import UUID, uuid4

import psycopg
from psycopg.types.json import Jsonb

from backend.db.database import Database, DatabaseUnavailable
from backend.orchestrator.prompt import Turn
from backend.orchestrator.subject import Subject

logger = logging.getLogger("bowlingsim.backend.orchestrator.memory")

TURNS = 4
CHATS = 200
WAITING = 100
# How long a deletion may wait for the answers that are still to be stored before it.
FORGET_WITHIN_S = 4.0

_SAVE_CHAT = """INSERT INTO chat_sessions (chat_id, session_id, lane_id)
    VALUES (%(chat_id)s, (SELECT session_id FROM simulation_sessions WHERE session_id = %(session_id)s), %(lane_id)s)
    ON CONFLICT (chat_id) DO UPDATE SET updated_at = now(), lane_id = coalesce(excluded.lane_id, chat_sessions.lane_id), session_id = coalesce(excluded.session_id, chat_sessions.session_id)"""
_SAVE_MESSAGE = """INSERT INTO chat_messages (chat_id, role, body, citations, actions, evidence, provider, latency_ms)
    VALUES (%(chat_id)s, %(role)s, %(body)s, %(citations)s, %(actions)s, %(evidence)s, %(provider)s, %(latency_ms)s)"""
_LOAD = """SELECT role, body, citations, actions, evidence, provider, latency_ms, created_at FROM chat_messages
    WHERE chat_id = %(chat_id)s ORDER BY message_id DESC LIMIT %(limit)s"""


@dataclass
class Chat:
    chat_id: UUID
    turns: deque[Turn] = field(default_factory=lambda: deque(maxlen=TURNS))
    subject: Subject | None = None
    forgotten: bool = False


@dataclass(frozen=True)
class Exchange:
    """One question with its finished answer, ready to be stored."""

    chat_id: UUID
    session_id: UUID | None
    lane_id: int | None
    question: str
    answer: str
    citations: list[dict[str, Any]]
    actions: list[dict[str, Any]]
    evidence: list[dict[str, Any]]
    provider: str
    latency_ms: int


class Memory:
    def __init__(self, database: Database) -> None:
        self._database = database
        self._chats: OrderedDict[UUID, Chat] = OrderedDict()
        self._lock = threading.Lock()
        self._waiting: queue.Queue[Exchange | Callable[[], None] | None] = queue.Queue(maxsize=WAITING)
        self._writer: threading.Thread | None = None

    def open(self, chat_id: UUID | None) -> Chat:
        """The conversation with this id, or a new one."""
        with self._lock:
            chat = self._chats.get(chat_id) if chat_id is not None else None
            if chat is not None:
                self._chats.move_to_end(chat.chat_id)
                return chat
        chat = Chat(chat_id or uuid4())
        if chat_id is not None:
            for question, answer in self._earlier(chat_id):
                chat.turns.append(Turn(question, answer))
        with self._lock:
            chat = self._chats.setdefault(chat.chat_id, chat)
            while len(self._chats) > CHATS:
                self._chats.popitem(last=False)
        return chat

    def _earlier(self, chat_id: UUID) -> list[tuple[str, str]]:
        try:
            messages = self.messages(chat_id, 2 * TURNS)
        except (DatabaseUnavailable, psycopg.Error):
            return []
        return [(ask["body"], reply["body"]) for ask, reply in zip(messages, messages[1:], strict=False) if ask["role"] == "user" and reply["role"] == "assistant"]

    def messages(self, chat_id: UUID, limit: int = 100) -> list[dict[str, Any]]:
        """A stored conversation, oldest message first."""
        names = ("role", "body", "citations", "actions", "evidence", "provider", "latency_ms", "created_at")
        with self._database.write() as connection:
            rows = connection.execute(_LOAD, {"chat_id": chat_id, "limit": limit}).fetchall()
        return [dict(zip(names, row, strict=True)) for row in rows][::-1]

    def add(self, chat: Chat, subject: Subject, exchange: Exchange) -> None:
        with self._lock:
            if chat.forgotten:
                # The player stopped this answer and deleted the conversation before the last statement was read.
                return
            chat.turns.append(Turn(exchange.question, exchange.answer))
            chat.subject = subject
        self._later(exchange)

    def forget(self, chat_id: UUID) -> None:
        """Clears a conversation here and in the database, or raises DatabaseUnavailable when the stored copy is still there."""
        with self._lock:
            chat = self._chats.pop(chat_id, None)
            if chat is not None:
                chat.forgotten = True
        if not self._database.configured:
            return
        gone: Future[None] = Future()

        def delete() -> None:
            try:
                with self._database.write() as connection:
                    connection.execute("DELETE FROM chat_sessions WHERE chat_id = %s", (chat_id,))
            except (DatabaseUnavailable, psycopg.Error) as error:
                gone.set_exception(error)
            else:
                gone.set_result(None)

        # In line with the answers, so none of this conversation is stored after it.
        if not self._later(delete):
            raise DatabaseUnavailable("too much is waiting to be stored")
        try:
            gone.result(timeout=FORGET_WITHIN_S)
        except TimeoutError as error:
            raise DatabaseUnavailable("the deletion takes too long") from error

    # ------------------------------------------------------------------ the writer

    def _later(self, job: Exchange | Callable[[], None]) -> bool:
        if not self._database.configured:
            return False
        with self._lock:
            if self._writer is None:
                self._writer = threading.Thread(target=self._write, name="chat-writer", daemon=True)
                self._writer.start()
        try:
            self._waiting.put_nowait(job)
        except queue.Full:
            logger.warning("A chat message was not stored: too many are waiting")
            return False
        return True

    def _write(self) -> None:
        while (job := self._waiting.get()) is not None:
            try:
                if isinstance(job, Exchange):
                    self._store(job)
                else:
                    job()
            except (DatabaseUnavailable, psycopg.Error) as error:
                logger.warning("A chat message was not stored: %s", type(error).__name__)
            finally:
                self._waiting.task_done()

    def _store(self, exchange: Exchange) -> None:
        with self._database.write() as connection:
            connection.execute(_SAVE_CHAT, {"chat_id": exchange.chat_id, "session_id": exchange.session_id, "lane_id": exchange.lane_id})
            empty = {"chat_id": exchange.chat_id, "citations": Jsonb([]), "actions": Jsonb([]), "evidence": Jsonb([]), "provider": None, "latency_ms": None}
            connection.execute(_SAVE_MESSAGE, empty | {"role": "user", "body": exchange.question})
            connection.execute(_SAVE_MESSAGE, empty | {"role": "assistant", "body": exchange.answer, "citations": Jsonb(exchange.citations), "actions": Jsonb(exchange.actions),
                                                       "evidence": Jsonb(exchange.evidence), "provider": exchange.provider, "latency_ms": exchange.latency_ms})

    def flush(self) -> None:
        """Waits until everything said so far is stored."""
        self._waiting.join()

    def close(self) -> None:
        with self._lock:
            writer, self._writer = self._writer, None
        if writer is not None:
            self._waiting.put(None)
            writer.join(timeout=5.0)
