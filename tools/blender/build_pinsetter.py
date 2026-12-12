"""Build assets/blender/pinsetter.blend: the GS pinsetter and its Nexgen controller, one object (or
sub-hierarchy) per registry component.

    blender --background --python tools/blender/build_pinsetter.py
    blender --background --python tools/blender/build_pinsetter.py -- --only table,sweep --out-dir /tmp/x

Each subsystem is a module in tools/blender/pinsetter/ with ``build(ctx)``; MODULES fixes the order
(parents before children, wiring last because cables run between parts of other subsystems).
``--only`` builds the frame plus the named modules and defers everything else, into ``--out-dir``
(blend and build record), for working on one subsystem; the default builds everything into assets/.
The shared layout (where each subsystem sits) is pinsetter/layout.py.
"""

from __future__ import annotations

import argparse
import importlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from bslib import registry as reg  # noqa: E402
from bslib.build import AssetBuilder, script_args  # noqa: E402
from bslib.cli import run  # noqa: E402
from bslib.lanegeo import lane_frame  # noqa: E402
from pinsetter.common import Ctx  # noqa: E402
from pinsetter.layout import Layout  # noqa: E402

# (module, the component-ID prefixes or exact IDs it owns)
MODULES: list[tuple[str, tuple[str, ...]]] = [
    ("frame", ("pinsetter.",)),
    ("table", ("table.",)),
    ("tower", ("tower.",)),
    ("switch_cluster", ("switch_cluster.",)),
    ("sweep", ("sweep.",)),
    # The pin release levers keep their table. ID but sit on the distributor pin stations (registry parent
    # distributor.pin_station.NN), which exist only once the distributor is built.
    ("distributor", ("distributor.", "table.pin_release_lever.")),
    ("shark", ("shark.",)),
    ("elevator", ("elevator.",)),
    ("ball_return", ("ball_return.", "ball_accelerator.")),
    ("ball_detector", ("ball_detector.",)),
    ("controls_power", ("controls.", "power.")),
    ("nexgen", ("nexgen.",)),
    ("safety_controller", ("safety_controller.",)),
    ("wiring", ("wiring.",)),
]


def owner_module(component_id: str) -> str:
    """The module that builds ``component_id``: the one with the longest matching prefix."""
    best: tuple[int, str] | None = None
    for name, prefixes in MODULES:
        for p in prefixes:
            if component_id.startswith(p) and (best is None or len(p) > best[0]):
                best = (len(p), name)
    if best is None:
        raise KeyError(f"no pinsetter module owns {component_id}")
    return best[1]


def main() -> None:
    parser = argparse.ArgumentParser(prog="build_pinsetter.py")
    parser.add_argument("--only", help="comma-separated module names (the frame is always built)")
    parser.add_argument("--out-dir", type=Path, help="write the blend and build record here instead of assets/")
    args = parser.parse_args(script_args())

    names = [m for m, _ in MODULES]
    only: set[str] | None = None
    if args.only:
        only = {s.strip() for s in args.only.split(",") if s.strip()}
        unknown = only - set(names)
        if unknown:
            raise SystemExit(f"unknown modules: {sorted(unknown)}; choose from {names}")
        only.add("frame")
    if only is not None and args.out_dir is None:
        raise SystemExit("--only needs --out-dir: a partial build must never overwrite assets/")

    out_blend = args.out_dir / "pinsetter.blend" if args.out_dir else None
    b = AssetBuilder("pinsetter", out_blend=out_blend, records_dir=args.out_dir)
    ctx = Ctx(b=b, f=lane_frame(b._dimensions), L=Layout.from_dimensions(b._dimensions), only=only)
    ctx.L.record_dimensions(b)

    for name in names:
        if only is not None and name not in only:
            continue
        module = importlib.import_module(f"pinsetter.{name}")
        module.build(ctx)

    # Coverage: every component homed in pinsetter.glb is built or deferred with a reason.
    expected = reg.components_for_asset("pinsetter", b.registry, b.manifest)
    built = set(b.records["objects"])
    missing = []
    for cid in expected:
        if cid in built or cid in b.records["deferred"]:
            continue
        if only is not None and owner_module(cid) not in only:
            b.defer(cid, f"partial build (--only {','.join(sorted(only))}): module {owner_module(cid)} not run")
            continue
        missing.append(cid)
    if missing:
        raise SystemExit(f"{len(missing)} pinsetter components were neither built nor deferred: {missing}")
    b.finish()
    print(f"pinsetter: {len(built)} objects recorded, {len(b.records['deferred'])} deferred, "
          f"{len(b.records['animations'])} animations")


if __name__ == "__main__":
    run(main)
