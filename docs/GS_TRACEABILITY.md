# GS-X diagnostic traceability

[Open the per-code matrix](GS_TRACEABILITY.csv). Import `code` as text to retain the leading zeros. The matrix covers all 47 entries in the [fault registry](../data/error_codes/error_codes.json), the separate PF power indication and one reference-only indication, IL.

This is a **virtual training model**. The recovery examples describe game interactions. They omit physical hazards and site procedures and must never be used to service equipment.

## Configuration and evidence

The target is **GS-X with Nexgen**, the **4.95.21** option set, OOR enabled, 50-series checking enabled in cycling diagnostics, PF enabled and selected Advanced (CE) guarding features. Service pp. 3-23–3-24 establish these options and the minimum software revision for PF. This is a chosen configuration. No installed controller serial number, firmware image or measured cam timing has been verified. Mechanical references come from the base/fixed edition. The CE manual governs simulated safety power.

Each source column lists **printed pages** separated by spaces. The [document inventory](../data/documentation/SOURCES.md) gives hashes and PDF offsets.

| Matrix column | Brunswick source and edition | What it establishes |
|---|---|---|
| `service_dec2017` | [Operations & Service Manual 47-902735-000](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), January 2018, cited sections revised December 2017 | §2 switch and drive behavior, §3 setup, §4 cycles, §6 Tables 6-1 and 6-2 and causes |
| `ce_aug2019` | [GS-X Advanced (CE) Operation Manual 47-902005-GBR](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf), August 2019 | Safety power pp. 15–17, recovery pp. 35–40, diagnostics p. 45, Tables 1 and 2 pp. 46–47, causes pp. 48–52 |
| `troubleshooting_undated` | [Standalone Troubleshooting 47-902739-000](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf), revision unprinted | Registry source. Tables on pp. 6-5–6-6 and detailed conditions on pp. 6-8–6-12. PF and IL are absent. |

The `inputs` column names components from the [component catalog](../data/components/components.json), including contextual switches. Read `trigger` with `documented_timing`. A switch at rest has no meaning without the corresponding command or test. For 90–95, read the four states in **A, G, SM, ST** order, even though the standalone table prints ST first. A closed contact means table up, guard down, sweep forward or tongs open respectively.

## Operating conditions

[Drive health and maintenance](DRIVE_CONDITIONS.md) maps operating exposure and supply protection to the affected contacts. [Mounted tests](../godot/tests/game/test_operating_conditions.gd) cover a J2 reversal opening F2 followed by 60 on detection, a sweep binding under wear, and distributor overheating followed by six seconds without EC. [Return tests](../godot/tests/core/test_accelerator_heat.gd) cover residual heat, two lanes, AS faults and retries.

## Recovery and simulation limits

The `simulation` and `virtual_recovery` columns describe modeling choices and representative repairs. The [procedures](../data/repair_procedures/) use the file name `<code>.json` for each fault. They give interaction targets, cause variants, reference prerequisites, adjustments and verification predicates.

**Gameplay exception.** A stop switch is sufficient for service on a simulated lane, even on Expert. The shared accelerator grip and AS/P1 field service require a deliberate stop on both lanes. Main power and lockout remain optional in the game. The CE manual documents separate isolation and recovery procedures on pp. 17 and 35–40. After simulated work, restore guards and interlocks. If power was interrupted, restore safety power and acknowledge PF where displayed. Recheck the indicated contact or drive under the appropriate command. A reset alone leaves physical and electrical conditions intact.

In Training, a completed station repair or available supply can satisfy the initial restart check before the next pin arrives. Likewise, a healthy elevator drive and completed repair can pass before the next roller pulse. The running watchdogs still require actual holder closure and EC pulses. An unresolved timed retry remains pending while the controller waits for new evidence. In Manual mode the affected holder must close or the elevator must supply an accepted EC pulse even after a completed repair. [Controller setup and tests](NATIVE_CONTROLLER.md) describe both modes.

| Indication | Source interpretation and limits |
|---|---|
| 01–10 | Service p. 6-8 gives 90 seconds. The default Training profile uses 40 seconds. Manual uses 90 seconds. One outstanding request belongs to each holder. Service p. 2-15 also links open count wiring with 03, 06, 09 and 10. The example cases exercise blocked stations. Mechanic Training also has a broken holder switch and a dead holder solenoid. |
| 50–59 | Service pp. 2-10 and 6-9 compare the initial holder position with its reading at B. A loaded holder opens on contact and an empty one closes. 50 means position 10. The missed pin must be expected on a diagnostic rack. Manual reports at the sample, an inference because the manual specifies no delay. Training waits 40 seconds. |
| P0 | Service pp. 2-9 and 4-15 and CE p. 46 also use PO. The model follows first-ball recovery. Service p. 4-23 describes a different second-ball double-detection path. Automatic scorer correction and that alternate recovery are outside this model. |
| 60–67, 70–76 | Mounted drives use live cam, guard and tong observations. Standstill checks the next edge. Exact cam dwell, filtering and brake response remain estimates. For 75 the service summary on p. 6-5 says A in the description. Service pp. 2-6 and 6-11, standalone p. 6-5 and CE p. 46 identify G. The game tests the descent limit. The manual gives only an approximate response interval. |
| 90–95 | Service pp. 6-6 and 6-12 connect these signatures to incomplete clearing. A simulated adjustment restores a consistent pose. Individual hand movements of all coupled mechanisms are omitted. |
| EL, EJ | EL uses five continuous seconds of closure (service pp. 2-15, 6-5 and 6-12). EJ uses six seconds without an EC pulse under drive (pp. 2-5 and 6-12). The simulated drive command also arms EJ when a failed motor cannot turn. |
| J1, J2 | Service pp. 2-13–2-14 describe reversal after contact until C closes or 1.5 seconds elapse. This is a motor response, separate from the fault trigger. A [live lift](STROKE_FEEDBACK.md) backs off to C or the time limit. The initiating contact is latched even when released. A staged contact without a moving return stops directly. |
| BA | Service pp. 2-26 and 6-12 describe common drive overload or AS loss. CE p. 40 covers the pair return. Pairs 01–02 and 03–04 have separate drives. The four-second cold stall, 20-second full cooldown, preheated exercises, five-second STOP reset and lane-specific entry indication are game choices. A common AS trip affects the pair. |
| PF, IL | CE pp. 15–17 and 36 describe interrupted safety power. The simulated Nexgen display goes blank without power and shows PF on restoration. IL appears in the 2018 and 2019 display tables. Its exact energized input, timing and clearing logic for this configuration are unverified. The IL row links to **interlock power-cut behavior only**. The F3 instrumentation identifies the open pair interlock separately from the unpowered LCD. |

## Following a row into the code

1. Resolve `native` under [native/src](../native/src/) and `godot` under [godot/scripts/core](../godot/scripts/core/). A space separates multiple modules and `#` identifies a function. The paths identify decision points in the controller and corresponding Godot input or fallback logic. [LaneSimulation](../godot/scripts/core/lane_simulation.gd) coordinates the restart and [RepairValidator](../godot/scripts/core/repair_validator.gd) checks repair evidence.
2. Resolve `core_test` under [godot/tests/core](../godot/tests/core/). The named test is a focused example. [Service recurrence](../godot/tests/core/test_service_recurrence.gd) additionally exercises healthy cycles, failed repairs, resets, retry, repair and a new occurrence for every registry entry, plus repeated PF acknowledgement. It checks one representative cause per code. [Scene service](../godot/tests/game/test_nexgen_service.gd) exercises both start keys and the panel repair workflow across the 47 entries, with every cause that Mechanic Training offers. The ball exercises of BA have [their own tests](../godot/tests/game/test_ba_scene.gd).
3. Run `.venv/bin/python -m unittest tests.contract.test_gs_traceability` to check coverage, inputs, source links and code targets. Run `godot/tests/core/run_tests.sh`, `godot/tests/run_tests.sh` and `cargo test --manifest-path native/Cargo.toml` for behavior. Static trace checks cannot establish fidelity to proprietary firmware.
