"""The committed Track 2 assets: every manifest GLB validates, every dimension has a source, and
assets/DIMENSIONS.md is current. Runs in the venv (no Blender needed).

    .venv/bin/python -m unittest discover -s tools/blender/tests -v
"""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import validate_assets as va  # noqa: E402
from bslib import registry as reg  # noqa: E402

ASSUMPTION = "gameplay_assumption"


GS_TS_DOC_ID = "GS-TS-47-902739-000"


def is_source(src: Any, source_ids: set[str]) -> bool:
    if src == ASSUMPTION:
        return True
    if not isinstance(src, dict) or not str(src.get("page", "")).strip() or not str(src.get("section", "")).strip():
        return False
    if "doc_id" in src:
        # GS-TS is cited by its data/documentation doc_id; the other Brunswick documents by their source_id
        return src["doc_id"] in source_ids or src["doc_id"] == GS_TS_DOC_ID
    return src.get("source_id") in source_ids


class AssetTests(unittest.TestCase):
    manifest: dict[str, Any]
    registry: dict[str, Any]
    dims: dict[str, Any]

    @classmethod
    def setUpClass(cls) -> None:
        cls.manifest = reg.load_manifest()
        cls.registry = reg.load_registry()
        cls.dims = reg.load_json(reg.DIMENSIONS_PATH)

    def test_every_manifest_asset_validates(self) -> None:
        for asset, spec in self.manifest["assets"].items():
            with self.subTest(asset=asset):
                glb = reg.REPO_ROOT / spec["glb"]
                self.assertTrue(glb.exists(), f"{spec['glb']} is missing: build and export it")
                self.assertTrue((reg.REPO_ROOT / spec["blend"]).exists(), f"{spec['blend']} is missing")
                self.assertTrue((reg.REPO_ROOT / spec["builder"]).exists(), f"{spec['builder']} is missing")
                rep = va.validate(asset, glb, reg.BUILD_RECORDS_DIR / f"{asset}.json", fixture=False,
                                  manifest=self.manifest, registry=self.registry)
                self.assertEqual(rep.errors, [], "\n".join(rep.errors))

    def test_every_registry_component_has_a_home(self) -> None:
        for cid in self.registry:
            with self.subTest(component=cid):
                self.assertIn(reg.home_asset_of(cid, self.registry, self.manifest), self.manifest["assets"])

    def test_every_dimension_has_a_source(self) -> None:
        source_ids = set(self.dims["sources"])
        for key, d in self.dims["dimensions"].items():
            with self.subTest(dimension=key):
                self.assertIsInstance(d.get("value"), (int, float))
                self.assertTrue(is_source(d.get("source"), source_ids), f"{key}: {d.get('source')!r}")

    def test_build_records_cite_or_assume(self) -> None:
        source_ids = set(self.dims["sources"])
        for path in sorted(reg.BUILD_RECORDS_DIR.glob("*.json")):
            rec = reg.load_json(path)
            for owner, obj in rec["objects"].items():
                with self.subTest(record=path.name, object=owner):
                    self.assertTrue(is_source(obj.get("source"), source_ids), repr(obj.get("source")))
            for owner, piv in rec["pivots"].items():
                with self.subTest(record=path.name, pivot=owner):
                    self.assertTrue(is_source(piv.get("motion_source"), source_ids), repr(piv.get("motion_source")))
            for name, anim in rec["animations"].items():
                with self.subTest(record=path.name, animation=name):
                    self.assertTrue(is_source(anim.get("motion_source"), source_ids))
                    self.assertNotEqual(anim.get("motion_source"), ASSUMPTION,
                                        "animations exist only for motions a document describes")
            for key in rec["dimensions_used"]:
                with self.subTest(record=path.name, dimension=key):
                    self.assertIn(key, self.dims["dimensions"])

    def test_dimensions_md_is_current(self) -> None:
        proc = subprocess.run([sys.executable, str(HERE.parent / "gen_dimensions_md.py"), "--check"],
                              capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)


if __name__ == "__main__":
    unittest.main()
