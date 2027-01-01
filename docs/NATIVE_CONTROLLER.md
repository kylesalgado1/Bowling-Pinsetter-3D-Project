# GS-X virtual controller

This build targets **GS-X with Nexgen**, selected Advanced (CE) guarding and the **4.95.21 or later option set**. That version establishes the PF option in the January 2018 [Operations & Service Manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), printed p. 3-24. No firmware image or installed machine was inspected. The simulator combines the base mechanical reference with the [August 2019 CE manual](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf) for the guarding profile. The [traceability guide](GS_TRACEABILITY.md) links each indication to its evidence, limitations and tests.

**Use only inside the simulator.** The Rust library has no device, network, PLC or industrial bus interface. The extension accepts in-process values and simulated time. The existing optional assistant remains separate from control decisions.

## Try a repair

1. Open **Mechanic Training**, select **09** and **Pin stuck at the station**, choose **Pin timing → Manual** and start as mechanic. The exercise blocks station 9. A throw is unnecessary.
2. Press **F3** to see the engine, profile and elapsed time for the oldest waiting holder. **F2** selects a lane. Holder 09 stays empty. After 90 simulated seconds the controller stops lane 01. The other machines retain their own timers.
3. Use the game's start key without correcting the obstruction. A retry gives the holder another interval. The station still blocks transfer. Use the [in-game maintenance controls](../godot/MAINTENANCE.md) to inspect and clear the station and restart the machine.
4. Verification remains pending until the matching holder contact closes. A different holder loading cannot pass the test. The [scene test](../godot/tests/game/test_manual_timing.gd) checks the retry and physical transfer with the original lane controls. For an elevator repair the evidence is an accepted EC pulse under drive.

| Pin timing | 01–10 | 50–59 | Recovery |
|---|---|---|---|
| Training, default | 40 s | 40 s after a miss | Automatic release opens the holder contact. Its Training timer starts on a requested or blocked transfer. A completed repair or available supply can satisfy the initial test before the next transfer. |
| Manual | 90 s per requested holder, service p. 6-8 | At the enabled diagnostic sample, inferred from p. 6-9 because no delay is given | A running retest requires holder closure or an accepted elevator pulse for those cases. |

Both profiles require 5 continuous seconds of pin-count closure for EL and 6 seconds without an accepted EC pulse under distributor command for EJ. The 4-second heating and 5-second dual-STOP wait for an accelerator are simulator choices. RESET acknowledges a display or requests a retest. It never edits a component's physical condition.

## Control boundary

Each [LaneSimulation](../godot/scripts/core/lane_simulation.gd) creates its own `GsLaneController` through [ControllerMonitors](../godot/scripts/core/controller_monitors.gd). The [GDExtension](../native/src/extension.rs) binds small typed methods to the scene-independent [Rust crate](../native/src/lib.rs). The same instance serves the state machine, the cycle and diagnostics. The existing GDScript interpreter remains available when the extension is absent or explicitly disabled.

| Responsibility | Implementation |
|---|---|
| Virtual hardware | The [C++20 extension](NATIVE_PHYSICS_ROADMAP.md) integrates loads, shafts, constrained linkages, transport and material response. Godot and Jolt retain the scene geometry, free-body contact solver and service interactions. The [stroke probes](STROKE_FEEDBACK.md) measure travel in thousandths of each mechanism's range. Electrical and directly observed switch levels take precedence over nominal cam positions. |
| Motion decisions | [Cycle](../native/src/cycle.rs) selects detection and checks grip coverage. [Motion](../native/src/motion.rs) resolves moving contact windows, the overdue edge at standstill and the C or 1.5 s reverse limit. Rust issues a drive-enable and direction mask. The scene samples the resulting mechanism after C++ integrates the shaft. [NexgenCycle](../godot/scripts/core/nexgen_cycle.gd) retains the expected contact, observed level and interrupted command. |
| Time and diagnostics | [Watchdogs](../native/src/watchdogs.rs) processes holder demand, count level, drive state, missed positions and qualified pulses. LanePair splits advances at the earliest deadline. The Rust lane resolves simultaneous readings in stable order. The extension receives no requested error code or scenario. |
| Stops and restart | [State](../native/src/state.rs) selects the next operating state using the qualified panel input and actual contact signature. [MachineStateMachine](../godot/scripts/core/machine_state_machine.gd) maps this to the registry transition and source. [RepairValidator](../godot/scripts/core/repair_validator.gd) checks the selected tool, procedure, isolation and component evidence. Rust decides when a timed case must wait for live feedback. Godot handles the display latch and progression. |
| Shared hardware | [LanePair](../godot/scripts/core/lane_pair.gd) settles lanes 01–02 and 03–04 independently. Each pair has one safety power controller and one accelerator. A common AS or thermal fault stops both. The optional lane-entry trip is a gameplay assumption. |
| Evidence and replay | The native transition log retains the last 256 transitions per lane with simulated milliseconds and sampled indications. The existing F6 history retains cause activations, observations and verification. The lane save records both ordered pair logs and `manual_timing`. Old saves default to Training and replay strokes without travel fields using nominal samples. |

Mounted strokes follow [live contacts](STROKE_FEEDBACK.md) before completion. The 256-change per-lane switch trace is separate from the native state transition history. The save includes the active shaft command and exercise. Cam widths, brake coefficients and standstill intervals are simulation estimates. Older recordings and staged exercises still accept peak and final travel or compressed strokes. IL identifies a pair interlock in the inspector. The CE power cut blanks the LCD. Input replay is deterministic. A fresh Jolt throw can differ in contact ordering.

## Build and verification

Use the pinned [Godot and GUT versions](ENVIRONMENT.md) and Cargo with Rust 1.94 or later. The first build needs the locked godot-rust packages. The library compiles without Godot for controller tests. The game setup builds the extension for the local macOS or Linux host and places its generated manifest and library under the ignored `godot/native/` directory. Re-run setup after editing the Rust source. Use the same host architecture as the editor.

```bash
godot/tools/setup.sh
cargo test --locked --manifest-path native/Cargo.toml --all-targets
cargo clippy --locked --manifest-path native/Cargo.toml --features extension --all-targets -- -D warnings
.venv/bin/python -m unittest discover -s tests/contract -t .
.venv/bin/python -m unittest discover -s backend/tests -t .
BOWLINGSIM_NATIVE=0 godot/tests/core/run_tests.sh
godot/tests/core/run_tests.sh
godot/tests/run_tests.sh
```

For an editor installation without Cargo, run `BOWLINGSIM_NATIVE=0 godot/tools/setup.sh`. Running setup normally restores the native installation. F3 identifies the active engine. The [core integration tests](../godot/tests/core/test_native_controller.gd) check that the selected engine actually loaded.

The existing universal macOS export also needs both Rust standard libraries. The project keeps the Godot, Rust and C++ binaries together in the locally signed app. Use `BOWLINGSIM_CPP=0` to isolate controller behavior with script mechanics.

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
godot/tools/build_app.sh
```

## Scheduling measurements before continuous motion

These baseline figures were recorded before moving contact windows and the switch trace were added.

**Keep four lanes on one controller thread.** On this machine, sending both pairs to workers and collecting the replies took much longer than processing four lanes in order. Rust binds directly to Godot and the scene already uses Jolt. The measurements give no reason to add a C++ bridge or dispatch scene nodes to worker threads.

Reproduce the measurements on a quiet host with `native/benchmark.sh` followed by `native/frames.sh`. These results were recorded on 2026-12-18 on an Apple M5 Pro running macOS 27.2.1, Rust 1.96.1 in release mode and Godot 4.7.2.

### Controller only

The [Rust harness](../native/examples/benchmark.rs) runs a synthetic four-lane signal trace with 10 ms of simulated time per tick. After 3,000 warmup ticks it measures 300,000 ticks. Two persistent workers each own a pair. The host supplies a single shared overload value to both lanes in each pair, collects results in lane order and waits for both pairs before the next tick. No scene nodes or physics objects cross a thread boundary.

| Host wall time in ns | Mean | p50 | p95 | p99 |
|---|---:|---:|---:|---:|
| Serial, four-lane tick | 82.3 | 83 | 125 | 167 |
| Workers, four-lane tick | 6,867.4 | 6,208 | 10,917 | 23,875 |
| Serial, dispatch to last sensor sample | 72.8 | 83 | 84 | 125 |
| Workers, dispatch to last sensor sample | 4,492.1 | 3,958 | 7,125 | 15,000 |
| Serial, tick producing a fault, through host receipt | 125.1 | 125 | 167 | 250 |
| Workers, tick producing a fault, through host receipt | 6,799.0 | 6,250 | 10,375 | 20,958 |

The 9,600 sensor probes are separate from the 290,400 whole-tick samples. Of those whole ticks, 2,400 reported faults. An empty clock measurement averaged 29.4 ns and had a median of 41 ns. The reported values include that cost. Small differences near that resolution are inconclusive.

Both schedules matched the expected indication on every lane and every tick, the full stream hash `eeb053f44f287521`, final states and retained histories. The maximum simulated timing error was **0 ms** for the tested transitions. EL occurred after 5,000 ms and EJ after 6,000 ms. The missed G sample and AS loss were recognized on the presenting tick. The trace aligns those deadlines to tick boundaries. The separate core tests check one millisecond before and at expiry.

| Strategy | Runs | Process CPU | CPU ms per run | Peak RSS |
|---|---:|---:|---:|---:|
| Serial | 30 | 98.6% | 23.33 | 4,944 KiB |
| Two pair workers | 1 | 143.4% | 2,710.00 | 4,752 KiB |

These separate process measurements include the test harness, checks, sample vectors and sorting. CPU uses one fully occupied core as 100%. The fast serial run repeats to improve the resolution of the operating system's CPU counter. Peak RSS includes allocator and executable overhead. The small difference does not establish a memory advantage.

### Simulation frame cost

The [Godot test scene](../godot/tools/benchmark_controller.gd) starts four simultaneous rack cycles and verifies that each finishes running, with 20 measured strokes in total. Each process warms up for 120 frames and records 1,440 wall-clock intervals between successive physics callbacks at a fixed simulated 120 Hz. Three processes per engine ran in the order Rust, GDScript, GDScript, Rust, Rust, GDScript.

| Engine | Three run means in ms | Median p50 in ms | Median p95 in ms | Median p99 in ms |
|---|---|---:|---:|---:|
| Rust, serial | 1.615, 1.624, 1.605 | 1.255 | 4.771 | 6.031 |
| GDScript fallback | 1.623, 1.724, 1.744 | 1.293 | 4.987 | 6.494 |

This headless measurement includes scene scheduling and physics. It excludes GPU rendering, monitor refresh and input latency. Percentiles are medians of three run-level percentiles. The modest differences in this scene are insufficient to predict a rendered frame-rate improvement. The worker experiment remains confined to the Rust harness.

## Continuous motion measurements

The same Apple M5 Pro headless scene ran again on 2026-12-18 with moving contacts. The [benchmark](../godot/tools/benchmark_controller.gd) now requires observations for all five commands on each lane. Every run recorded 29 motion observations per lane and completed all 20 strokes. The two engines used the same warmup, 1,440 intervals and alternating order as the baseline.

| Engine | Three run means in ms | Median p50 in ms | Median p95 in ms | Median p99 in ms |
|---|---|---:|---:|---:|
| Rust | 1.868, 1.798, 1.790 | 1.344 | 5.204 | 9.660 |
| GDScript | 1.834, 1.825, 1.797 | 1.330 | 5.301 | 9.931 |

Median p95 stayed within the 8.33 ms budget of a 120 Hz tick. Median p99 exceeded that budget on both engines. These measurements include physics and scene dispatch. They do not isolate the cost of one contact or measure rendered performance. The serial controller remains the default.
