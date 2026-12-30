"""PostgreSQL: migrations, reference data, the assistant's read-only role and retention."""

from __future__ import annotations

import re
import tempfile
import time
import unittest
from datetime import UTC, datetime, timedelta
from pathlib import Path
from unittest import mock

import psycopg

from backend.config import Settings
from backend.db import migrate as migration
from backend.db.database import Database, DatabaseUnavailable
from backend.telemetry.store import prune
from backend.tests.db_support import DatabaseCase, Recording, store_all
from backend.tests.support import DATA_DIR, REPO_ROOT, registry

BRIEF_TABLES = {
    "lanes", "machines", "components", "sensors", "sensor_readings", "machine_states", "error_codes", "fault_events", "maintenance_records",
    "simulation_sessions", "documents", "document_chunks", "embeddings", "chat_sessions", "chat_messages",
}


class MigrationTest(DatabaseCase):
    def test_every_table_exists_with_a_primary_key(self) -> None:
        with self.database.write() as connection:
            keyed = {row[0] for row in connection.execute(
                "SELECT table_name FROM information_schema.table_constraints WHERE constraint_type = 'PRIMARY KEY' AND table_schema = 'public'")}
        self.assertLessEqual(BRIEF_TABLES, keyed)

    def test_running_again_changes_nothing(self) -> None:
        with psycopg.connect(str(self.settings.database_url), autocommit=True) as connection:
            before = connection.execute("SELECT count(*) FROM components").fetchone()
            self.assertEqual(migration.migrate(connection), [])
            migration.load_reference_data(connection, DATA_DIR)
            self.assertEqual(connection.execute("SELECT count(*) FROM components").fetchone(), before)

    def test_a_file_changed_after_it_ran_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            for path in migration.files():
                (Path(folder) / path.name).write_bytes(path.read_bytes() + b"\n-- changed")
            with mock.patch.object(migration, "FOLDER", Path(folder)), psycopg.connect(str(self.settings.database_url), autocommit=True) as connection:
                with self.assertRaisesRegex(migration.MigrationError, "changed after it was applied"):
                    migration.migrate(connection)

    def test_reference_data_matches_the_data_files(self) -> None:
        self.assertEqual(self.one("SELECT count(*) FROM components"), len(registry().components))
        self.assertEqual(self.one("SELECT count(*) FROM error_codes"), len(registry().error_codes))
        self.assertEqual(self.one("SELECT count(*) FROM documents"), 4)
        self.assertEqual(self.one("SELECT count(*) FROM lanes"), 4)
        self.assertEqual(self.one("SELECT array_agg(pair ORDER BY lane_id) FROM lanes"), [1, 1, 2, 2])
        self.assertEqual(self.one("SELECT applies_to FROM documents WHERE document_id = 'GS-TS-47-902739-000'"), ["GS-Series", "GS-X"])
        self.assertEqual(self.one("SELECT applies_to FROM documents WHERE document_id = 'bb_om_47_902005_gbr'"), ["GS-X"])

    def test_what_counts_as_a_stop_is_the_same_in_the_game(self) -> None:
        script = (REPO_ROOT / "godot/scripts/ui/workstation/machine_status.gd").read_text(encoding="utf-8")
        found = re.search(r"const STOPPED: Array\[StringName\] = \[(.*?)\]", script, re.DOTALL)
        assert found is not None
        in_game = set(re.findall(r'&"([a-z0-9_]+)"', found.group(1)))
        with self.database.write() as connection:
            here = {row[0] for row in connection.execute("SELECT state_id FROM state_kinds WHERE stopped")}
        self.assertEqual(here, in_game)


class ReaderTest(DatabaseCase):
    """The assistant's role with its own read-only default switched off, as an attacker would do first."""

    def refused(self, statement: str) -> None:
        with self.assertRaises((psycopg.errors.InsufficientPrivilege, psycopg.errors.ObjectNotInPrerequisiteState)):
            with self.database.read() as connection:
                connection.execute("SET TRANSACTION READ WRITE")
                connection.execute(statement)

    def test_reads_only_the_assistant_schema(self) -> None:
        with self.database.read() as connection:
            self.assertEqual(connection.execute("SELECT count(*) FROM assistant.lanes").fetchone(), (4,))
            for view in ("search_terms", "embedding_models", "documents"):
                connection.execute(f"SELECT count(*) FROM assistant.{view}")
        for table in sorted(BRIEF_TABLES | {"schema_migrations", "embedding_models", "search_terms"}):
            with self.subTest(table=table):
                self.refused(f"SELECT * FROM public.{table}")

    def test_cannot_change_or_reach_anything(self) -> None:
        for statement in (
            "INSERT INTO public.lanes VALUES (9, 'x', 5)", "UPDATE assistant.sessions SET mode = 'x'", "DELETE FROM assistant.sessions",
            "TRUNCATE public.fault_events", "DROP VIEW assistant.faults", "CREATE TABLE public.x (a int)", "CREATE TEMP TABLE x (a int)",
            "CREATE FUNCTION public.f() RETURNS int LANGUAGE sql AS 'SELECT 1'", "SELECT pg_read_file('/etc/passwd')",
            "COPY (SELECT 1) TO PROGRAM 'id'", "SET ROLE bowlingsim", "ALTER ROLE bowlingsim_reader SUPERUSER", "SELECT * FROM public.chat_messages",
        ):
            with self.subTest(statement=statement):
                self.refused(statement)

    def test_transactions_start_read_only_and_statements_end_after_two_seconds(self) -> None:
        with self.database.read() as connection:
            self.assertEqual(connection.execute("SHOW transaction_read_only").fetchone(), ("on",))
            # Two names, not one name with a comma in it.
            self.assertEqual(connection.execute("SELECT current_schemas(false)").fetchone(), (["assistant", "public"],))
        begin = time.perf_counter()
        with self.assertRaises(psycopg.errors.QueryCanceled), self.database.read() as connection:
            connection.execute("SELECT pg_sleep(10)")
        self.assertLess(time.perf_counter() - begin, 4.0)
        # A slow query is not an outage: the next one runs at once.
        with self.database.read() as connection:
            connection.execute("SELECT 1")


class RetentionTest(DatabaseCase):
    def test_old_sessions_leave_with_everything_recorded_in_them(self) -> None:
        old = Recording(start=datetime.now(UTC) - timedelta(days=120))
        old.add(1, 1, "fault", code="J1")
        fresh = Recording()
        fresh.add(1, 1, "fault", code="J1")
        store_all(self.database, old, fresh)
        self.assertEqual(self.one("SELECT count(*) FROM fault_events"), 2)
        self.assertEqual(prune(self.database, 90), 1)
        self.assertEqual(self.one("SELECT array_agg(DISTINCT session_id) FROM fault_events"), [fresh.id])


class OutageTest(unittest.TestCase):
    def test_without_a_server_every_call_fails_fast(self) -> None:
        database = Database(Settings(database_url="postgresql://nobody@127.0.0.1:1/none", reader_password="x"))
        self.addCleanup(database.close)
        with self.assertLogs("bowlingsim.backend.db", "WARNING"):
            with self.assertRaises(DatabaseUnavailable), database.write():
                pass
        begin = time.perf_counter()
        for _ in range(50):
            with self.assertRaises(DatabaseUnavailable), database.write():
                pass
        self.assertLess(time.perf_counter() - begin, 0.1)
        self.assertFalse(database.is_up())

    def test_without_a_url_nothing_is_tried(self) -> None:
        database = Database(Settings())
        self.assertFalse(database.configured)
        with self.assertRaisesRegex(DatabaseUnavailable, "not set"), database.read():
            pass


if __name__ == "__main__":
    unittest.main()
