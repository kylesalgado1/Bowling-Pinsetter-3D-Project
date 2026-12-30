"""Connections to PostgreSQL.

Two small pools share one server. ``write()`` uses the backend's own role. ``read()`` uses
``bowlingsim_reader``, which can only select from the ``assistant`` schema, only in read-only
transactions and only for two seconds: everything the assistant looks up goes through it.

PostgreSQL is optional. After a failed connection every call on that pool raises
:class:`DatabaseUnavailable` at once for a few seconds, instead of making each caller wait. The two
pools fail separately, so trouble on the assistant's side never holds up telemetry.

A call can block for two seconds. Use it from threads and plain ``def`` routes, never in ``async def``.
"""

from __future__ import annotations

import atexit
import logging
import threading
import time
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any

import psycopg
from psycopg.conninfo import conninfo_to_dict, make_conninfo
from psycopg_pool import ConnectionPool, PoolClosed, PoolTimeout

from backend.config import Settings

logger = logging.getLogger("bowlingsim.backend.db")
# The pool logs every failed attempt. One line for each outage is enough (_mark_down).
logging.getLogger("psycopg.pool").setLevel(logging.ERROR)

READER_ROLE = "bowlingsim_reader"
CONNECT_TIMEOUT_S = 2.0
RETRY_AFTER_S = 5.0
SUSPICIOUS_S = 0.25  # A connection normally takes a few milliseconds. After this the server itself is asked.
Connection = psycopg.Connection[tuple[Any, ...]]


class DatabaseUnavailable(RuntimeError):
    """PostgreSQL is not configured, not reachable or not migrated."""


class Database:
    def __init__(self, settings: Settings) -> None:
        self._url = settings.database_url
        self._reader_password = settings.reader_password
        self._pools: dict[str, ConnectionPool[Connection]] = {}
        self._lock = threading.Lock()
        self._down_until: dict[bool, float] = {False: 0.0, True: 0.0}
        self._proven: dict[bool, bool] = {False: False, True: False}
        self.last_error: str = "" if self._url else "BOWLINGSIM_DATABASE_URL is not set"
        atexit.register(self.close)

    @property
    def configured(self) -> bool:
        return self._url is not None

    def _conninfo(self, reader: bool) -> str:
        if self._url is None:
            raise DatabaseUnavailable("BOWLINGSIM_DATABASE_URL is not set")
        options: dict[str, Any] = {"connect_timeout": int(CONNECT_TIMEOUT_S), "application_name": "bowlingsim"}
        if reader:
            if self._reader_password is None:
                raise DatabaseUnavailable("BOWLINGSIM_READER_PASSWORD is not set")
            options |= {"user": READER_ROLE, "password": self._reader_password, "application_name": "bowlingsim-assistant"}
        return make_conninfo(self._url, **options)

    def _pool(self, reader: bool) -> ConnectionPool[Connection]:
        name = "read" if reader else "write"
        with self._lock:
            if name not in self._pools:
                self._pools[name] = ConnectionPool(
                    self._conninfo(reader), min_size=0, max_size=6, max_idle=120.0, timeout=CONNECT_TIMEOUT_S,
                    reconnect_timeout=2 * RETRY_AFTER_S, check=ConnectionPool.check_connection, open=True, name=f"bowlingsim-{name}",
                )
            return self._pools[name]

    @contextmanager
    def _use(self, reader: bool) -> Iterator[Connection]:
        if time.monotonic() < self._down_until[reader]:
            raise DatabaseUnavailable(self.last_error)
        # The pool waits its whole timeout even when the server refuses at once. So the first call, and
        # the first after an outage, asks the server directly.
        if not self._proven[reader]:
            refusal = self._refusal(reader)
            if refusal is not None:
                self._mark_down(reader, refusal)
                raise DatabaseUnavailable(self.last_error)
            self._proven[reader] = True
        pool = self._pool(reader)
        connection = self._take(pool, reader)
        self.last_error = ""
        try:
            with connection.transaction():
                yield connection
        except psycopg.errors.UndefinedTable as error:
            raise DatabaseUnavailable(f"{error.diag.message_primary}; run python -m backend.db.migrate") from error
        except psycopg.OperationalError as error:
            # A statement that ran out of time is the query's own fault. A broken connection is the server's.
            if not connection.broken:
                raise
            self._mark_down(reader, error)
            raise DatabaseUnavailable(self.last_error) from error
        finally:
            pool.putconn(connection)

    def _take(self, pool: ConnectionPool[Connection], reader: bool) -> Connection:
        try:
            return pool.getconn(timeout=SUSPICIOUS_S)
        except (PoolTimeout, PoolClosed, psycopg.OperationalError) as error:
            refusal = self._refusal(reader)
            if refusal is not None:
                self._mark_down(reader, refusal)
                raise DatabaseUnavailable(self.last_error) from error
        try:
            return pool.getconn()
        except (PoolTimeout, PoolClosed, psycopg.OperationalError) as error:
            raise DatabaseUnavailable("every connection is in use") from error

    def _refusal(self, reader: bool) -> Exception | None:
        """Tells a busy pool from a server that is gone: why one more connection fails, or None."""
        try:
            psycopg.connect(self._conninfo(reader)).close()
        except psycopg.OperationalError as error:
            return error
        return None

    def _mark_down(self, reader: bool, error: Exception) -> None:
        self.last_error = f"{type(error).__name__}: {str(error).splitlines()[0] if str(error) else 'no connection'}"
        self._down_until[reader] = time.monotonic() + RETRY_AFTER_S
        self._proven[reader] = False
        logger.warning("PostgreSQL is unavailable for %s: %s", "the assistant" if reader else "telemetry", self.last_error)

    def write(self) -> Any:
        """A transaction with the backend's own role."""
        return self._use(False)

    def read(self) -> Any:
        """A read-only transaction with the assistant's role."""
        return self._use(True)

    def check(self) -> None:
        """Raises when nothing could be stored now."""
        with self.write() as connection:
            connection.execute("SELECT 1 FROM lanes LIMIT 1")

    def is_up(self) -> bool:
        try:
            self.check()
            return True
        except (DatabaseUnavailable, psycopg.Error):
            return False

    def retry_now(self) -> None:
        self._down_until = {False: 0.0, True: 0.0}

    def close(self) -> None:
        atexit.unregister(self.close)
        with self._lock:
            for pool in self._pools.values():
                pool.close(timeout=2.0)
            self._pools.clear()

    @property
    def target(self) -> str:
        """Host and database for a log line, without the password."""
        if self._url is None:
            return "none"
        info = conninfo_to_dict(self._url)
        return f"{info.get('host', 'local')}:{info.get('port', 5432)}/{info.get('dbname', '')}"
