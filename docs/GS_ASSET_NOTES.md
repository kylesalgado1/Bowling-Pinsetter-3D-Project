# GS-X machinery geometry

The Blender source builds a machine in lane coordinates. Godot installs two machines per pair, keeps the pair equipment on the odd carrier and mounts the second door and lock opposite the first. A second complete accelerator in an even lane would block the ball path.

## Drawing register

Page references are printed page labels. PDF page numbers below are one-based. The drawings were inspected visually. Dimensions taken from schematic proportions carry no manufacturer tolerance.

| Brunswick publication | Drawings used | Consequence for this build |
|---|---|---|
| [GS-Series Operations & Service Manual, 47-902735-000, January 2018](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf) | Safety pp. 8, 10 (PDF 10, 12), Figs. 1-1, 1-2 through 1-5, 1-7, 1-8 | Orientation, paired access, cushion and shock, pit band, ball entry into the shared accelerator, elevator and distributor. |
| Same manual | Figs. 1-9, 1-12, 1-25, 1-29, 1-30, 2-18, 2-22, 5-19 | Elevated count switch, rod and shark wedges. Table, sweep, left motor bank, right switch cluster, stroke limiter and buffer. The plan view on p. 1-33 (PDF 57) fixes the motor order. |
| Same manual | Figs. 2-1, 2-5, 3-16, 5-7, 5-12 and 5-13 | Controls on the return side, separate machine harnesses, common controller, opposing leaves and lock units. |
| [GS-Series Service Parts Catalog, 47-902712-000, April 2021](https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf) | 4D–5D, 9D, 11D (PDF 56–57, 61, 63), 5G, 35G, 4H–5H | Shared casing and beam, handed doors, drive-frame plates, front diagonals and mounting points. |
| Same catalog | 10G–11G (PDF 112–113, April 2019), 5N, 36N–37N (PDF 281, 312–313) | Item 1 lists a 10 × 6 × 875 mm belt. The driven pulley has four webs. The removable rear panel combines the upper mesh and lower sheet of 5N into one game object with quick-lock hardware. |
| [GS-X Advanced Guarding Operation Manual, 47-902005-GBR, August 2019](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf) | pp. 12, 15–17, 38 | One safety controller per pair. Separate incoming and outgoing power glands, common photosensors across the masking panels and removable elevator guard. |
| [GS pre-installation manual, 10-095400-041, May 2018](https://brunswickbowling.com/uploads/document-library/Installation-Documents/Pre-Installation-Manuals/Pinsetters/Service-Preinstallation-Manual_GS-Pinsetter_10-095400-041-Rev-5-8-2018.pdf) | pp. 26–27, Detail A | Existing power drop offsets and floor datum. Drop box now meets the game's 4.45 m ceiling. |

## Fit and handedness

Plan schematic in metres, viewed from above. Positive X is the bowler's right. Positive Y points toward the rear in Blender. In Godot the same direction is negative Z.

```text
                      rear service aisle
        elevator       ladder        elevator
        pit band   →   doors   ←     pit band
        distributor    drum          distributor
        table          shared        table
        sweep          belt          sweep
        Nexgen         return        terminal
           0           0.930          1.860  x
                      foul line
```

* Partner spacing of 1.860 m, 3.520 m pair pitch, 0.7961 m side-frame half-width and a 28.5° door swing are fitted simulation choices. The nominal 268 mm frame gap includes plate margins and local hardware. Each pit floor reaches the shared axis. The masking panels remain independent.
* Drivers stay left in both machines. Reflect only the handed pit pieces. The separate cushion shock travels with the return side, while the rear band roller and distributor jackshaft stay in the same plane. Both accelerator drums and the track share the pair centreline. The rear drum contains the accelerator motor.
* The table and sweep use the catalog belt size. Equal external tangent lengths and two different wrap angles set shaft separation. The 30 and 80 mm pulley radii, inner-face interpretation of nominal length and V profile are assumptions. Cooling fins, fan guards, frame sections and motor mounts use fitted proportions.
* The terminal behind each front crossmember is a routing approximation. Each loom has independent levels. Short moving pigtails stand in for flexible cables. Wiring meshes have no load-bearing role. The safety controller is offset 510 mm from the odd centre for ladder clearance. This installation combines base machine and advanced guarding features. Rear doors and masking interlock mounting geometry remain absent.

## Verification and limits

Run from the repository root.

```sh
tools/blender/build_all.sh pinsetter lane
.venv/bin/python -m unittest discover -s tools/blender/tests -v
blender --background --factory-startup --python tools/blender/tests/check_pair_clearance.py
```

The builder validates 294 components, 272 collision shapes, 134 animations and 13 driven materials on the pinsetter. Blender renders from the left and both oblique directions were checked. Static mesh overlap review identified a lead crossing the raised sweep and a jackshaft adjustment screw touching the V-belt. Both were rerouted. Mounts, gears, belts and shafts retain intended contact.

The paired entry probe uses the actual lane GLB and animated Blender geometry, including collision helpers. A 217.043 mm sphere is blocked with the door shut. The open-door test samples a curved approach from the band to the centreline with the partner door closed. It also checks all 40 frames of the swing against the static accelerator. This caught a strike against the far rod and led to trimming the leaf bottom. The probe ends before the powered run and does not establish a free rigid-body trajectory.

The machine retains simplified carrier paths, gear reductions, bolt linkage, springs and belt animation. Pins move through the stations and from the band to the elevator by contact and gravity, see [Rigid-body machine](RIGID_MACHINE.md) and [ADR 0015](adr/0015-the-belts-carry-every-pin.md). The counter lever is static even though its switch state can change. The elevated count-switch body and stroke-limiter supports improve the visible installation. They do not model flex or internal solenoid dynamics. See [asset build notes](../assets/README.md) for the remaining motion limits and [dimension provenance](../assets/DIMENSIONS.md) for source values.
