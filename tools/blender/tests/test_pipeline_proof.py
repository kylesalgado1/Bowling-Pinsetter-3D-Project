"""Pipeline proof: build a test part in Blender, export it, validate it, then break it on purpose.

Run: .venv/bin/python -m unittest discover -s tools/blender/tests -v
Needs Blender (PATH, $BLENDER, or /Applications/Blender.app).
"""

from __future__ import annotations

import copy
import shutil
import tempfile
import unittest
from pathlib import Path
from typing import Any, Callable

import helpers as h

import validate_assets as va  # noqa: E402  (helpers put tools/blender on sys.path)
from bslib import registry as reg  # noqa: E402
from bslib import sidecar as sc  # noqa: E402


@unittest.skipIf(h.blender_bin() is None, "Blender not installed")
class PipelineProofTest(unittest.TestCase):
    tmp: Path
    glb: Path
    records: Path
    gltf: dict[str, Any]
    rest: bytes

    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp = Path(tempfile.mkdtemp(prefix="bowlingsim-proof-"))
        cls.glb = h.build_proof(cls.tmp)
        cls.records = cls.tmp / "build_records"
        cls.gltf, cls.rest = h.read_chunks(cls.glb)

    @classmethod
    def tearDownClass(cls) -> None:
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def validate(self, glb: Path) -> list[str]:
        rep = va.validate("proof", glb, self.records / "proof.json", fixture=True,
                          manifest=reg.load_manifest(), registry=reg.load_registry())
        return rep.errors

    def mutated(self, change: Callable[[dict[str, Any]], None], *, keep_sidecar: bool = False) -> Path:
        """A copy of the proof GLB with ``change`` applied to its JSON; the sidecar is regenerated
        unless ``keep_sidecar`` (so a test isolates one failure)."""
        gltf = copy.deepcopy(self.gltf)
        change(gltf)
        out_dir = Path(tempfile.mkdtemp(dir=self.tmp))
        out = out_dir / "proof.glb"
        h.write_glb(out, gltf, self.rest)
        if keep_sidecar:
            shutil.copy(sc.sidecar_path_for(self.glb), sc.sidecar_path_for(out))
        else:
            reg.write_json(sc.sidecar_path_for(out), sc.build_sidecar("proof", out))
        return out

    def node(self, gltf: dict[str, Any], name: str) -> dict[str, Any]:
        return next(n for n in gltf["nodes"] if n["name"] == name)

    def assert_error(self, glb: Path, fragment: str) -> None:
        errors = self.validate(glb)
        self.assertTrue(any(fragment in e for e in errors), f"expected an error containing {fragment!r}, got {errors}")

    # -- the proof passes ---------------------------------------------------------------------
    def test_proof_validates(self) -> None:
        self.assertEqual(self.validate(self.glb), [])

    def test_extras_carry_component_ids(self) -> None:
        for node in self.gltf["nodes"]:
            owner = reg.parse_object_name(node["name"]).owner
            self.assertEqual(node["extras"]["component_id"], owner, node["name"])

    def test_export_settings(self) -> None:
        used = set(self.gltf.get("extensionsUsed", []))
        self.assertFalse(used & va.FORBIDDEN_EXTENSIONS)
        self.assertNotIn("cameras", self.gltf)
        for node in self.gltf["nodes"]:
            self.assertNotIn("matrix", node)
            self.assertNotIn("scale", node, f"{node['name']}: scale must be applied")

    def test_axes_are_converted(self) -> None:
        # build_proof puts table.switch_a at Blender (0.5, 1.0, 0.8) -> glTF (0.5, 0.8, -1.0).
        t = self.node(self.gltf, "table.switch_a")["translation"]
        for got, want in zip(t, (0.5, 0.8, -1.0)):
            self.assertAlmostEqual(got, want, places=5)

    def test_animation_name_and_target(self) -> None:
        anims = {a["name"]: a for a in self.gltf.get("animations", [])}
        self.assertEqual(set(anims), {"table.switch_a_actuator__press"})
        target = self.gltf["nodes"][anims["table.switch_a_actuator__press"]["channels"][0]["target"]["node"]]
        self.assertEqual(target["name"], "table.switch_a_actuator")
        # The node itself exports in its rest pose (no rotation), the action holds the motion.
        self.assertNotIn("rotation", target)

    def test_sidecar_matches_glb(self) -> None:
        side = reg.load_json(sc.sidecar_path_for(self.glb))
        self.assertEqual(side, sc.build_sidecar("proof", self.glb))
        paths = {n["path"]: n for n in side["nodes"]}
        self.assertEqual(paths["table.switch_a/table.switch_a_actuator"]["component_id"], "table.switch_a_actuator")
        self.assertEqual(paths["table.switch_a/table.switch_a__col-convcolonly"]["godot_path"],
                         "table_switch_a/table_switch_a__col")

    def test_mirror_and_group_are_recorded(self) -> None:
        rec = reg.load_json(self.records / "proof.json")
        self.assertEqual(rec["objects"]["table.spotting_tongs"]["group_of"], ["table.spotting_tong.01"])
        piv = rec["pivots"]["table.spotting_tong.01"]
        self.assertEqual(piv["driven_by"], "fixture")
        self.assertEqual(piv["mirror"]["node"], "table.spotting_tong.01__mirror")
        self.assertEqual(piv["mirror"]["factor"], -1.0)
        self.assertEqual(piv["mirror"]["origin"], [0.92, 1.0, 0.8])
        paths = {n["path"]: n for n in reg.load_json(sc.sidecar_path_for(self.glb))["nodes"]}
        mirror = paths["table.spotting_tongs/table.spotting_tong.01__mirror"]
        self.assertEqual((mirror["role"], mirror["component_id"]), ("mirror", "table.spotting_tong.01"))
        col = paths["table.spotting_tongs/table.spotting_tong.01__mirror/table.spotting_tong.01__mirror_col-convcolonly"]
        self.assertEqual(col["role"], "collision")
        self.assertEqual(col["godot_path"], "table_spotting_tongs/table_spotting_tong_01__mirror/table_spotting_tong_01__mirror_col")

    # -- every rule catches its failure ---------------------------------------------------------
    def test_mirror_under_its_owner_fails(self) -> None:
        def reparent(j: dict[str, Any]) -> None:
            names = [n["name"] for n in j["nodes"]]
            mirror = names.index("table.spotting_tong.01__mirror")
            self.node(j, "table.spotting_tongs")["children"].remove(mirror)
            self.node(j, "table.spotting_tong.01").setdefault("children", []).append(mirror)
        self.assert_error(self.mutated(reparent), "must be a sibling of its owner")

    def test_moved_mirror_hinge_fails(self) -> None:
        def move(j: dict[str, Any]) -> None:
            self.node(j, "table.spotting_tong.01__mirror")["translation"][0] += 0.01
        self.assert_error(self.mutated(move), "mirror hinge")

    def test_rotated_mirror_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.spotting_tong.01__mirror").__setitem__(
            "rotation", [0.0, 0.3826834, 0.0, 0.9238795]))
        self.assert_error(glb, "static node has rotation")

    def test_mirror_without_collision_fails(self) -> None:
        def drop(j: dict[str, Any]) -> None:
            mirror = self.node(j, "table.spotting_tong.01__mirror")
            mirror["children"] = []
            self.node(j, "table.spotting_tong.01__mirror_col-convcolonly")["name"] = "orphan"
        self.assert_error(self.mutated(drop), "needs exactly one __mirror_col")

    def test_missing_group_member_fails(self) -> None:
        def drop(j: dict[str, Any]) -> None:
            names = [n["name"] for n in j["nodes"]]
            self.node(j, "table.spotting_tongs")["children"].remove(names.index("table.spotting_tong.01"))
            self.node(j, "table.spotting_tong.01")["name"] = "orphan"
        self.assert_error(self.mutated(drop), "group_of member table.spotting_tong.01 is not modelled")

    def test_unapplied_scale_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_a").__setitem__("scale", [2.0, 1.0, 1.0]))
        self.assert_error(glb, "is not applied")

    def test_wrong_component_id_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_a")["extras"].__setitem__("component_id", "table.switch_st"))
        self.assert_error(glb, "extras.component_id")

    def test_unknown_name_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_st").__setitem__("name", "table.switch_zz"))
        self.assert_error(glb, "not in data/components/components.json")

    def test_blender_duplicate_name_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_st").__setitem__("name", "table.switch_st.001"))
        self.assert_error(glb, "Blender duplicate")

    def test_bad_helper_suffix_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_a__mesh_01").__setitem__("name", "table.switch_a__extra"))
        self.assert_error(glb, "helper suffix")

    def test_static_rotation_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_st").__setitem__("rotation", [0.0, 0.0, 0.3826834, 0.9238795]))
        self.assert_error(glb, "static node has rotation")

    def test_missing_collision_fails(self) -> None:
        def drop(j: dict[str, Any]) -> None:
            st = self.node(j, "table.switch_st")
            col = next(i for i, n in enumerate(j["nodes"]) if n["name"] == "table.switch_st__col-colonly")
            st["children"] = [c for c in st["children"] if c != col]
            j["nodes"][col]["name"] = "orphan"  # unreachable now; also reported as such
        self.assert_error(self.mutated(drop), "needs exactly one __col")

    def test_moved_pivot_fails(self) -> None:
        def move(j: dict[str, Any]) -> None:
            self.node(j, "table.switch_a_actuator")["translation"][1] += 0.01
        self.assert_error(self.mutated(move), "from the recorded")

    def test_rotated_axis_fails(self) -> None:
        # 90 degrees about glTF Y turns the recorded X axis into Z.
        glb = self.mutated(lambda j: self.node(j, "table.switch_a_actuator").__setitem__("rotation", [0.0, 0.7071068, 0.0, 0.7071068]))
        self.assert_error(glb, "rotation axis now points")

    def test_pivot_away_from_part_fails(self) -> None:
        # Move the mesh far from its origin: the origin is no longer on the part.
        def shift(j: dict[str, Any]) -> None:
            mesh = self.node(j, "table.switch_a_actuator")["mesh"]
            for prim in j["meshes"][mesh]["primitives"]:
                acc = j["accessors"][prim["attributes"]["POSITION"]]
                acc["min"] = [acc["min"][0] + 1.0, acc["min"][1], acc["min"][2]]
                acc["max"] = [acc["max"][0] + 1.0, acc["max"][1], acc["max"][2]]
        self.assert_error(self.mutated(shift), "away from the part's geometry")

    def test_shared_mesh_between_components_fails(self) -> None:
        def share(j: dict[str, Any]) -> None:
            self.node(j, "table.switch_st")["mesh"] = self.node(j, "table.switch_a")["mesh"]
        self.assert_error(self.mutated(share), "shared by different components")

    def test_flat_mesh_fails(self) -> None:
        def flatten(j: dict[str, Any]) -> None:
            mesh = self.node(j, "table.switch_st")["mesh"]
            for prim in j["meshes"][mesh]["primitives"]:
                acc = j["accessors"][prim["attributes"]["POSITION"]]
                acc["max"] = [acc["max"][0], acc["min"][1], acc["max"][2]]
        self.assert_error(self.mutated(flatten), "mesh is flat")

    def test_draco_fails(self) -> None:
        glb = self.mutated(lambda j: j.__setitem__("extensionsUsed", ["KHR_draco_mesh_compression"]))
        self.assert_error(glb, "forbidden extension")

    def test_bad_animation_name_fails(self) -> None:
        glb = self.mutated(lambda j: j["animations"][0].__setitem__("name", "press"))
        self.assert_error(glb, "<component_id>__<action>")

    def test_godot_loop_suffix_fails(self) -> None:
        def rename(j: dict[str, Any]) -> None:
            j["animations"][0]["name"] = j["animations"][0]["name"] + "_cycle"
        self.assert_error(self.mutated(rename), "_loop/_cycle")

    def test_animation_on_other_component_fails(self) -> None:
        def retarget(j: dict[str, Any]) -> None:
            idx = next(i for i, n in enumerate(j["nodes"]) if n["name"] == "table.switch_st")
            j["animations"][0]["channels"][0]["target"]["node"] = idx
        self.assert_error(self.mutated(retarget), "not its owner")

    def test_stale_sidecar_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_st").__setitem__("translation", [0.7, 0.81, -1.0]),
                           keep_sidecar=True)
        self.assert_error(glb, "sha256 mismatch")

    def test_helper_not_under_owner_fails(self) -> None:
        def move_helper(j: dict[str, Any]) -> None:
            names = [n["name"] for n in j["nodes"]]
            helper = names.index("table.switch_a__mesh_01")
            owner = self.node(j, "table.switch_a")
            owner["children"].remove(helper)
            self.node(j, "table.switch_st")["children"].append(helper)
        self.assert_error(self.mutated(move_helper), "direct child of its owner")

    def test_godot_name_collision_fails(self) -> None:
        glb = self.mutated(lambda j: self.node(j, "table.switch_a__mesh_01").__setitem__("name", "table.switch_a__col-colonly"))
        errors = self.validate(glb)
        self.assertTrue(any("same Godot node name" in e for e in errors), errors)


if __name__ == "__main__":
    unittest.main()
