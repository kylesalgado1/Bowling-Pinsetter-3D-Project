"""Shared fixtures for the backend tests (no network, no API key, no PDF needed)."""

from __future__ import annotations

import atexit
import copy
import logging
import shutil
import tempfile
from functools import cache
from pathlib import Path
from typing import Any

from backend.config import DEFAULT_DATA_DIR, DEFAULT_DOCS_DIR, Settings
from backend.diagnostics.registry import DataRegistry
from backend.retrieval.build_index import build_index
from backend.retrieval.store import ChunkStore

REPO_ROOT: Path = DEFAULT_DATA_DIR.parent
DATA_DIR: Path = DEFAULT_DATA_DIR
SCHEMAS_DIR: Path = DATA_DIR / "schemas"
VERIFICATION_LOG: Path = DEFAULT_DOCS_DIR / "VERIFICATION_LOG.md"
GS_DOC_ID = "GS-TS-47-902739-000"
OSM_DOC_ID = "bb_osm_47_902735_000"
PARTS_DOC_ID = "bb_parts_47_902712_000"
ALL_DOC_IDS = sorted([GS_DOC_ID, OSM_DOC_ID, PARTS_DOC_ID])
CITED_ONLY = {OSM_DOC_ID: "cited_only", PARTS_DOC_ID: "cited_only"}
GS_PDF: Path = DATA_DIR / "documentation" / f"{GS_DOC_ID}.pdf"

# Dropped commands and fallbacks log warnings by design; keep the test output readable.
logging.getLogger("bowlingsim").addHandler(logging.NullHandler())

_TMP_ROOT = Path(tempfile.mkdtemp(prefix="bowlingsim_backend_tests_"))
atexit.register(shutil.rmtree, _TMP_ROOT, True)


def temp_dir() -> Path:
    return Path(tempfile.mkdtemp(dir=_TMP_ROOT))


@cache
def registry() -> DataRegistry:
    return DataRegistry(DATA_DIR)


@cache
def index_path_no_pdf() -> Path:
    path = _TMP_ROOT / "index_no_pdf.sqlite"
    build_index(path, registry(), VERIFICATION_LOG, use_pdf=False)
    return path


@cache
def store() -> ChunkStore:
    return ChunkStore(index_path_no_pdf())


def offline_settings(index_path: Path | None = None) -> Settings:
    return Settings(
        gemini_api_key=None,
        provider="offline",
        data_dir=DATA_DIR,
        docs_dir=DEFAULT_DOCS_DIR,
        index_path=index_path or index_path_no_pdf(),
    )


def j1_suspects() -> list[dict[str, Any]]:
    return [
        {"code": "J1", "cause_id": c.cause_id, "component_ids": list(c.component_ids)}
        for c in registry().error_codes["J1"].causes
    ]


BASE_CONTEXT: dict[str, Any] = {
    "lane_id": "lane_01",
    "assistance_level": "beginner",
    "machine_state": "stopped_fault",
    "displayed_code": "J1",
    "trouble_light": True,
    "sensor_readings": {"table.switch_ts1": "closed", "table.switch_a": "closed"},
    "safety": {"mechanic_stop_switch_off": True, "stop_run_at_stop": False, "isolated": True},
    "inspected_components": [],
    "suspected_causes": [],
    "confirmed_root_cause": None,
    "completed_steps": [],
    # What Godot's AssistanceFilter sends for a fresh J1 case: one entry for every procedure of the
    # code (RepairValidator.repair_progress), so the list cannot single out the actual cause.
    "repair_progress": [
        {"procedure_id": "j1_foreign_object", "completed": 0, "total": 1},
        {"procedure_id": "j1_ts1_adjust", "completed": 0, "total": 1},
        {"procedure_id": "j1_ts1_short", "completed": 0, "total": 2},
    ],
    "verification_status": "none",
    "player_location": "mechanic_area",
    "camera_target": None,
    "selected_tool": None,
    "available_docs": [GS_DOC_ID],
    "permissions": {
        "highlight_suspects": True,
        "auto_camera": True,
        "step_guidance": True,
        "reveal_root_cause": False,
    },
    "revealed_fault": None,
}


def make_context(level: str = "beginner", **overrides: Any) -> dict[str, Any]:
    """A snapshot that satisfies the level rules; overrides are applied last."""
    ctx = copy.deepcopy(BASE_CONTEXT)
    ctx["assistance_level"] = level
    confirmed = overrides.get("confirmed_root_cause", None)
    if level == "beginner":
        ctx["suspected_causes"] = j1_suspects()
        ctx["permissions"] = {
            "highlight_suspects": True,
            "auto_camera": True,
            "step_guidance": True,
            "reveal_root_cause": bool(overrides.pop("reveal", False)),
        }
    elif level == "intermediate":
        ctx["suspected_causes"] = j1_suspects()
        ctx["permissions"] = {
            "highlight_suspects": True,
            "auto_camera": False,
            "step_guidance": confirmed is not None,
            "reveal_root_cause": False,
        }
    else:
        ctx["suspected_causes"] = []
        ctx["permissions"] = {
            "highlight_suspects": False,
            "auto_camera": False,
            "step_guidance": False,
            "reveal_root_cause": False,
        }
    overrides.pop("reveal", None)
    ctx.update(overrides)
    return ctx


def query(question: str, level: str = "beginner", **overrides: Any) -> dict[str, Any]:
    return {"question": question, "context": make_context(level, **overrides)}
