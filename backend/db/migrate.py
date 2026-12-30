"""Applies the numbered SQL files in backend/db/migrations and loads the reference data.

    python -m backend.db.migrate            # migrate, set up the read-only role, load reference data
    python -m backend.db.migrate --status   # say what is applied

Each file runs once, in its own transaction, under a lock, and its hash is kept: a file that was
changed after it ran is refused. Reference data (lanes, machines, components, sensors, codes,
states, documents) is copied from the repository's data files on every run, so data/ stays the source.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Any

import psycopg
from psycopg import sql
from psycopg.types.json import Jsonb

from backend.config import Settings
from backend.db.database import READER_ROLE
from backend.diagnostics.registry import DataRegistry

logger = logging.getLogger("bowlingsim.backend.db.migrate")

FOLDER: Path = Path(__file__).parent / "migrations"
LOCK = 20270447
LANES = 4
# What the four machines are: docs/MACHINE_STATES.md, "GS-X Safety Power Controller" (approved 2026-12-11).
MACHINE = ("Brunswick", "GS-X", "Nexgen", "bb_om_47_902005_gbr")
# A manual titled for the GS-Series covers the GS-X, which is one of the series. The GS-X operator
# guide covers only that machine (docs/GS_TRACEABILITY.md lists which edition governs what).
APPLIES_TO: dict[str, list[str]] = {"GS-X": ["GS-X"], "GS-Series": ["GS-Series", "GS-X"]}
# Every kind of machine state in data/machine_states.json, and whether it counts as a stop. A machine
# clearing itself after a stop is not back in service yet. The same split as MachineStatus.STOPPED in
# the game (backend/tests/test_database.py compares the two).
IS_A_STOP: dict[str, bool] = {"operating": False, "diagnostic": False, "clearing": True, "stopped": True, "invalid": True}
Connection = psycopg.Connection[tuple[Any, ...]]


class MigrationError(RuntimeError):
    pass


def files() -> list[Path]:
    return sorted(FOLDER.glob("[0-9][0-9][0-9][0-9]_*.sql"))


def applied(connection: Connection) -> dict[str, str]:
    connection.execute(
        "CREATE TABLE IF NOT EXISTS schema_migrations (version text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())"
    )
    return {str(row[0]): str(row[1]) for row in connection.execute("SELECT version, sha256 FROM schema_migrations")}


def migrate(connection: Connection) -> list[str]:
    """Applies what is missing and returns the versions applied now."""
    done: list[str] = []
    with connection.transaction():
        connection.execute("SELECT pg_advisory_xact_lock(%s)", (LOCK,))
        before = applied(connection)
        for path in files():
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            if path.stem in before:
                if before[path.stem] != digest:
                    raise MigrationError(f"{path.name} was changed after it was applied. Add a new migration instead.")
                continue
            connection.execute(path.read_bytes())
            connection.execute("INSERT INTO schema_migrations (version, sha256) VALUES (%s, %s)", (path.stem, digest))
            done.append(path.stem)
            logger.info("Applied %s", path.stem)
    return done


def set_up_reader(connection: Connection, password: str) -> None:
    """The assistant's role: it can only read the views in the assistant schema."""
    role = sql.Identifier(READER_ROLE)
    with connection.transaction():
        exists = connection.execute("SELECT 1 FROM pg_roles WHERE rolname = %s", (READER_ROLE,)).fetchone()
        if exists is None:
            connection.execute(sql.SQL("CREATE ROLE {} LOGIN").format(role))
        connection.execute(sql.SQL(
            "ALTER ROLE {} NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS NOINHERIT CONNECTION LIMIT 12 PASSWORD {}"
        ).format(role, sql.Literal(password)))
        # These are defaults that a session could change. The grants below are the boundary.
        for name, value in (("default_transaction_read_only", "on"), ("statement_timeout", "2s"),
                            ("idle_in_transaction_session_timeout", "10s"), ("work_mem", "16MB")):
            connection.execute(sql.SQL("ALTER ROLE {} SET {} = {}").format(role, sql.Identifier(name), sql.Literal(value)))
        # A list of two names. One quoted string would be read as the name of a single schema.
        connection.execute(sql.SQL("ALTER ROLE {} SET search_path = assistant, public").format(role))
        connection.execute(sql.SQL("REVOKE ALL ON ALL TABLES IN SCHEMA public FROM {}").format(role))
        connection.execute("REVOKE CREATE ON SCHEMA public FROM PUBLIC")
        database = connection.execute("SELECT current_database()").fetchone()
        assert database is not None
        connection.execute(sql.SQL("REVOKE TEMPORARY ON DATABASE {} FROM PUBLIC").format(sql.Identifier(str(database[0]))))
        # Schema public holds the vector type and its operators. Its tables stay out of reach.
        connection.execute(sql.SQL("GRANT USAGE ON SCHEMA assistant, public TO {}").format(role))
        connection.execute(sql.SQL("GRANT SELECT ON ALL TABLES IN SCHEMA assistant TO {}").format(role))


def covered(title: str) -> str:
    """The machines a manual is for, as its own title says."""
    for name in APPLIES_TO:
        if name in title:
            return name
    raise MigrationError(f"No machine model in the document title {title!r}")


def _upsert(connection: Connection, table: str, columns: Sequence[str], rows: Sequence[Sequence[Any]], key: str) -> None:
    changes = sql.SQL(", ").join(sql.SQL("{0} = EXCLUDED.{0}").format(sql.Identifier(c)) for c in columns if c != key)
    statement = sql.SQL("INSERT INTO {} ({}) VALUES ({}) ON CONFLICT ({}) DO UPDATE SET {}").format(
        sql.Identifier(table), sql.SQL(", ").join(map(sql.Identifier, columns)),
        sql.SQL(", ").join(sql.Placeholder() for _ in columns), sql.Identifier(key), changes,
    )
    with connection.cursor() as cursor:
        cursor.executemany(statement, rows)


def _revision(part_number: str) -> str:
    """"47-902735-000 (January 2018)" says its edition in brackets. Some manuals print none."""
    start = part_number.find("(")
    edition = part_number[start + 1 : part_number.rfind(")")] if start >= 0 else ""
    return edition if any(ch.isdigit() for ch in edition) else "not printed"


def load_reference_data(connection: Connection, data_dir: Path) -> dict[str, int]:
    registry = DataRegistry(data_dir)
    codes = json.loads((data_dir / "error_codes" / "error_codes.json").read_text(encoding="utf-8"))
    components = json.loads((data_dir / "components" / "components.json").read_text(encoding="utf-8"))["components"]
    documents = [codes["document"], *codes["other_documents"]]
    machine = registry.machine_states
    with connection.transaction():
        _upsert(connection, "documents", ("document_id", "title", "part_number", "revision", "machine_model", "applies_to", "sha256", "page_count", "url"), [
            (d["doc_id"], d["title"], d["part_number"].split(" (")[0], _revision(d["part_number"]), covered(d["title"]), APPLIES_TO[covered(d["title"])],
             d["sha256"], d["page_count"], d.get("url")) for d in documents
        ], "document_id")
        _upsert(connection, "lanes", ("lane_id", "name", "pair"), [(n, f"Lane {n:02d}", (n + 1) // 2) for n in range(1, LANES + 1)], "lane_id")
        _upsert(connection, "machines", ("machine_id", "lane_id", "manufacturer", "model", "controller", "document_id"),
                [(n, n, *MACHINE) for n in range(1, LANES + 1)], "machine_id")
        _upsert(connection, "components", ("component_id", "display_name", "subsystem", "parent_id", "kind", "status", "doc_refs"), [
            (c["id"], c["display_name"], c["subsystem"], c.get("parent_id"), c["kind"], c["status"], Jsonb(c.get("doc_refs", []))) for c in components
        ], "component_id")
        _upsert(connection, "sensors", ("sensor_id", "short_name", "detects", "document_id", "page"), sensor_rows(registry), "sensor_id")
        _upsert(connection, "state_kinds", ("state_id", "display_name", "description", "stopped"), [
            (s["state_id"], s["display_name"], s.get("description", ""), IS_A_STOP[s["kind"]]) for s in machine["states"]
        ], "state_id")
        _upsert(connection, "error_codes", ("code", "standard_code", "extended_code", "title", "type", "document_id", "page", "section", "pdf_page"), [
            (c.code, c.standard_code, c.extended_code, c.title, c.type, c.source.doc_id, c.source.page, c.source.section, c.source.pdf_page)
            for c in registry.error_codes.values()
        ], "code")
    return {table: int(connection.execute(sql.SQL("SELECT count(*) FROM {}").format(sql.Identifier(table))).fetchone()[0])  # type: ignore[index]
            for table in ("documents", "lanes", "machines", "components", "sensors", "state_kinds", "error_codes")}


def sensor_rows(registry: DataRegistry) -> list[tuple[str, str, str, str | None, str | None]]:
    rows: list[tuple[str, str, str, str | None, str | None]] = []
    seen: set[str] = set()
    for switch in registry.machine_states.get("switches", []):
        source = switch.get("source") if isinstance(switch.get("source"), dict) else {}
        name = str(switch["switch_id"])
        short = name.upper() if len(name) <= 3 else name.replace("_", " ").capitalize()
        rows.append((switch["component_id"], short, switch.get("detects", ""), source.get("doc_id"), source.get("page")))
        seen.add(switch["component_id"])
    for component in registry.components.values():
        cid = component.component_id
        if cid in seen or not (cid.startswith("table.pinholder_switch.") or cid == "table.pin_detect_switch"):
            continue
        source_ref = component.doc_refs[0] if component.doc_refs else None
        holder = cid.rsplit(".", 1)[1]
        short, detects = (f"Holder {int(holder)}", "Closed while a pin is loaded in this holder.") if holder.isdigit() else ("Pin detect", component.display_name)
        rows.append((cid, short, detects, source_ref.doc_id if source_ref else None, source_ref.page if source_ref else None))
    return rows


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--status", action="store_true")
    options = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    settings = Settings.from_env()
    if settings.database_url is None:
        print("BOWLINGSIM_DATABASE_URL is not set. Run python3 -m backend.db.setup_env first.", file=sys.stderr)
        return 2
    try:
        with psycopg.connect(settings.database_url, autocommit=True, connect_timeout=5) as connection:
            if options.status:
                have = applied(connection)
                for path in files():
                    print(f"{'applied' if path.stem in have else 'missing':8s} {path.stem}")
                return 0 if all(path.stem in have for path in files()) else 1
            done = migrate(connection)
            print(f"{len(done)} migration(s) applied, {len(files())} in total")
            if settings.reader_password is None:
                print("BOWLINGSIM_READER_PASSWORD is not set: the assistant has no database access.", file=sys.stderr)
            else:
                set_up_reader(connection, settings.reader_password)
            print("Reference data:", ", ".join(f"{count} {table}" for table, count in load_reference_data(connection, settings.data_dir).items()))
    except (psycopg.Error, MigrationError) as error:
        print(f"Migration failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
