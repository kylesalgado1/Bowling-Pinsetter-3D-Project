# GS-X native physics engineering roadmap

This is the continuation record for BowlingSim2027. The simulator uses the existing four machines, Nexgen 4.95.21 option set and CE guarding profile. Lane 01 scores deliveries. All four lanes have working pin decks, service controls and circuits. Lanes 01–02 and 03–04 each share one return. All inputs, operator controls and diagnostic readings are virtual. No real machine interface is present.

## Current implementation

The default build loads two [GDExtensions](https://docs.godotengine.org/en/latest/tutorials/scripting/cpp/gdextension_cpp_example.html) into one Godot 4.7.2 process. The scene advances the 120 Hz simulation. Jolt resolves free rigid-body contact and continuous collision detection. C++ integrates the driven mechanisms, constraints and material response. The Rust controller processes requests, sensor evidence, watchdogs and recovery. GDScript connects these systems, including the existing virtual wiring, guide geometry, reservations and Jolt queries, saved state, UI and player interactions. No separate C library is required. This is a reduced mechanical model. Only the checks listed below have been exercised.

| Stage | Implemented and exercised | Where to continue |
|---|---|---|
| 1. Audit | Verified the four archived manufacturer PDF digests against [the source register](../data/documentation/SOURCES.md). Reviewed the existing controller, 3D rigs, paired returns, manuals and GDScript drive baseline. | [Traceability](GS_TRACEABILITY.md), [motion sources](GS_MOTION_SOURCES.md), [profile and earlier measurements](NATIVE_CONTROLLER.md) |
| 2. Native build | [CMake project](../native/physics/CMakeLists.txt) builds C++20 with a small [godot-cpp](https://github.com/godotengine/godot-cpp/tree/7d69bf214ce5f4bd2a75ce9047f606bdd536e679) 4.7 profile. [Installation](../native/physics/install.sh) pins and checks the source and ships the binding license. | Eleven registered [classes](../native/physics/extension.cpp). Same setup, tests and macOS export as Rust. |
| 3. Controller boundary | Rust selects enable and direction from controller state, axis and reversal. Shaft drive consumes the mask. Shark routing uses accepted physical count pulses. | [Rust bindings](../native/src/extension.rs), [motion adapter](../godot/scripts/mechanics/motion_driver.gd), [cycle interpreter](../godot/scripts/core/nexgen_cycle.gd) |
| 4. Drives | Effective torque versus speed, reflected inertia, acceleration, brake, coasting, slip, bearing loss, drive seizure, feed wear, thermal duty and directional fuse history. Jam and uncoupled belt have different speed and current. | [Mechanics](../native/physics/motor.hpp), [drive calibration](DRIVE_CONDITIONS.md), [standalone test](../native/physics/motor_test.cpp) |
| 5. Physical feedback | Travel probes, shaft cams, tong opening, detector fingers, two photocell edges per clean delivery, real EC passages, count rod, holder and AS circuits. Worn contacts can change while the shaft rests. | [Continuous feedback](STROKE_FEEDBACK.md), [electrical model](FIELD_SERVICE.md) |
| 6. Table and sweep | Imported linkage tracks follow the measured shaft. A failed limiter leaves the holder swing latched on a shallow SET. The sweep hinge integrates gravity and damping, respects swept obstruction checks and continues after clearance when the latch permits. | [Native linkage](../native/physics/drive.cpp), [mounted drive tests](../godot/tests/game/test_native_drives.gd), [guard contact](../godot/scripts/sensors/guard_contact.gd) |
| 7. Circulation | Eight chain strands carry 56 shovels on 1,792 individual links around 16 sprockets. C++ solves roller engagement, load and EC timing. Jolt uses 28 deforming upper runs across four lanes. All 80 holder jaws move independently. | [Belt contact](NATIVE_INTAKE.md#contact-on-the-upper-runs), [roller chains](NATIVE_CIRCULATION.md#roller-chains-and-sprockets), [physical transfers, tests and limits](NATIVE_TRANSFERS.md) |
| 8. Pit and returns | Distributor-fed band, cushion impulse, door hinges and locks, shared roller, nip, guided contact, residual heat, trapped inventory pin and tool, paired STOP requirement. | [Return model and rendered service evidence](NATIVE_RETURN.md) |
| 9. Ball and pin response | Release spin, mass properties, three covers, oil loss, friction, gutter and rolling resistance, compound pin bodies, real contact impulses, grip slip and displaced respot. | [Geometry, materials and tests](NATIVE_BODIES.md) |
| 10. Service | Persistent seated and withdrawn plugs, lead, terminal and contact defects, winding swaps, fuse groups, adjustable brackets, linkage and belt work. Repairs retain unrelated faults. The board shows addressable winding branches. | [Field workflow](FIELD_SERVICE.md), [mechanical service](MECHANICAL_SERVICE.md), [holder tests](../godot/tests/game/test_holder_service.gd) |
| 11. Inspection | F3 displays the active engines, measured positions, motor and return state, body center, contact locations, impulses, transfer slip, pull, blockage and timing. Outside Expert it also shows peak link tension per strand, belt sag and jaw forces. Shift+F3 shows switch history. | [Inspector](../godot/scripts/ui/physics_inspector.gd), [rendered check](images/gs-native-inspector.png) |
| 12–14. Measurements, regression and delivery | See the measurements and release record below. | Run the same workload on each supported device before changing scheduling. |

## Timing and ownership

1. The controller chooses a command on the existing cycle. Motor failure can remove useful torque without withdrawing the command. The host passes typed flags, scalar values, vectors and compact numeric arrays. JSON stays in saves and reports.
2. The native drive integrates each accepted interval in steps up to 1/480 s. Only a single mechanical backend runs. Each lane owns its linkage and local bodies. The pair owns a single return state. A STOP on just one lane can leave the shared pulley moving.
3. C++ samples mounted animation tracks as constrained geometry at the new shaft position. The adapter subdivides long moves so that narrow cam windows are observed. The probes measure the resulting carriage, guard and grip positions. The contact model applies the local circuit, terminal and bracket state. The Rust controller evaluates those readings. A native mechanics class never writes a fault number.
4. Deterministic controller replay uses accepted events and simulation time. Physics checkpoints include optional drive, limiter, guard velocity, return and surface state. A mounted fresh deck supplies its own initial holder levels. Automatic release opens the holder immediately. In Training the 40 s interval starts with a request or a blocked transfer, leaving time for ordinary travel through the pit. Manual starts its 90 s clock on demand at release. An unmounted controller retains the legacy defaults. Legacy saves without added fields use their original defaults. Jolt contact caches, all in-flight transfers and arbitrary debris are outside the checkpoint. Replay of sensor evidence does not guarantee identical trajectories on different hardware.

### How to inspect

Start Sandbox as a mechanic. **F3** opens the inspector, **F2** selects a lane, **F7** cycles bodies and **F10** selects under the crosshair. **Shift+F3** switches to timing. With the inspector active, `[` toggles quarter speed, `]` executes one 120 Hz tick and pauses, and `\` toggles pause. Close F3 to restore time control. These controls act on the entire hall, including both return pairs. **F4** changes a shot and cover. **F9** opens the drive panel. **E** selects a component and **F → Field service** offers the meter, connector and available repairs.

Use **STOP on both associated lanes** before grabbing any stationary ball inside a shared accelerator, regardless of the BA cause. The grip rule is independent of the reset delay. Other repairs use the existing service access and support rules. Expert suppresses automatic cause hints. A replacement lead cannot repair a terminal, a fuse cannot remove a short and an empty guard cannot restore a failed switch.

## Provenance and remaining uncertainty

* **Manufacturer documented.** The [Operations & Service Manual](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf#page=78) identifies the coils and their resistance classes at 2-18, limiter plate and swing latch at 2-21, holder grippers and shark action at 2-23/24, motors and brakes at 2-25/26, CPU groups at 3-17 and circuits at 3-44 and 3-47. [Field references](FIELD_SERVICE.md#manufacturer-evidence) link the service guide, guarding guide, parts catalog and cable diagrams. The left-hand fuse list is ambiguous. The simulation keeps independent left limiter and release links. No inferred fuse number is displayed.
* **Derived.** Torque at rated output is power times efficiency divided by angular speed. The model uses reflected payload inertia, integrates net torque and converts angular displacement into track progress. Contact speeds include angular velocity at the contact radius. See the subsystem notes for inertia fitting, conservation checks and force laws.
* **Estimated.** The equivalent shaft uses a 2.5% speed reserve, 78% efficiency, 0.32 and 0.65 kg·m² unloaded sweep and table inertias, 0.16 and 0.095 m moment arms. The gravity hinge uses a 0.295 m effective length and 6 s⁻¹ damping. The limiter pulse window, local trip curves, contact and bearing losses, contact travel margins, bounce, grip stiffness, oil and surface coefficients have no plant calibration.
* **Approximated.** The imported constraints preserve the current rig. A loaded holder remains latched through a limited stroke. Position switching, spring travel, guide seating and gripper states are reduced models. Body force is the change in center momentum per tick. Contacts are Jolt samples on the selected body. Controller timing includes synchronous event listeners. It does not isolate Rust execution.
* **Unverified and open.** The two chains share a solution on common axles. Independent strand stretch, sprocket impacts, loose broken ends and flexible lower belt returns remain outside the model. External chain collisions use the rig envelopes. Other open areas include ball drilling and asymmetric core migration, articulated steel inlet wedges, a complete wire-by-wire cabinet and calibrated electrical transients. The delivery beam is on the scored lane. EC and count pulses reject defective contacts conservatively. Switch hysteresis and timing vary by mechanism. No physical calibration or certification has been performed.

### Transfer verification

[The four-lane pit test](NATIVE_INTAKE.md#verification) tracks the original 40 rack pins through the guides and elevator and checks all 88 identities at every tick. Free pins now receive native forces in the pit. The powered guides start at the measured arrival speed. Each receiver needs both jaws to close. All four lanes reached a full rack and ten loaded holders within 4,608 ticks (38.40 simulated seconds). The largest midpoint step at intake fell from 931.91 mm to 8.37 mm. F3 shows sag, tension, drive slip, jaw travel and squeeze force for the selected pin outside Expert. [Earlier transfer results](NATIVE_TRANSFERS.md) predate the independent arms.

The [lift benchmark](NATIVE_CIRCULATION.md#verification-and-performance) sampled each of the 56 shovel shafts at 896 positions. At the measured precision, every shaft stayed on its roller through both wraps. The [belt checks](NATIVE_INTAKE.md#verification) compare Jolt hits with native sag under alternating loads on every lane. On Metal the mounted cord and Jolt surface both deflected 1.698 mm under a pin and recovered to 1.011 mm under self-weight.

### Rendered verification

| AS withdrawn with a measured open circuit | Same plug seated |
|---|---|
| ![Disconnected AS plug with OL reading](images/gs-native-as-open.png) | ![Plug seated and still selectable](images/gs-native-as-seated.png) |

The Metal checks use in-game interactions and close-up inspection cameras. The [connector test](../godot/tests/game/test_service_connectors.gd) also checks the individual pick targets for 80 holder plugs. Normal player access is covered separately by walking, ladder, service reach and guard tests. A line of sight from an engineering camera alone does not establish that every fitting is reachable in every machine pose.

## Reproduction

Run from the repository root with the [native toolchain](ENVIRONMENT.md#native-toolchain), Godot export templates and the ordinary project virtual environment.

```bash
godot/tools/setup.sh
native/physics/test.sh
cargo test --locked --manifest-path native/Cargo.toml --all-targets
cargo clippy --locked --manifest-path native/Cargo.toml --features extension --all-targets -- -D warnings
.venv/bin/python -m unittest discover -s tests/contract -t .
.venv/bin/python -m unittest discover -s backend/tests -t .
BOWLINGSIM_NATIVE=0 godot/tests/core/run_tests.sh
godot/tests/core/run_tests.sh
godot/tests/run_tests.sh
GS_P95_BUDGET_US=8333 native/frames.sh --mechanics
engine="$(godot/tools/setup.sh | tail -n1)"
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_hall.tscn
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_transfers.tscn
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_pit.tscn
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_circulation.tscn
"$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot res://tools/capture_belts.tscn -- "$PWD/godot/build/physics-review/belts"
"$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot res://tools/capture_elevator_links.tscn -- "$PWD/godot/build/physics-review/links"
"$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot res://tools/capture_transfers.tscn -- "$PWD/godot/build/transfer-review"
"$engine" --windowed --resolution 1280x800 --path godot res://tools/benchmark_rendered.tscn
"$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot res://tools/capture_field.tscn -- "$PWD/godot/build/review"
"$engine" --windowed --resolution 1280x800 --fixed-fps 120 --path godot res://tools/capture_physics.tscn -- "$PWD/godot/build/review"
godot/tools/build_app.sh
codesign --verify --deep --strict godot/build/BowlingSim2027.app
open -n godot/build/BowlingSim2027.app
```

`BOWLINGSIM_CPP=0` retains Rust and uses the script mechanics. `BOWLINGSIM_NATIVE=0` selects the script controller as well. Running setup normally restores the default installation. The benchmark checks the actual loaded shaft, linkage, circulation, return and CPU paths and fails on missing strokes.

## Entry corner and mechanic grip, 19 December 2026

The [elevator contact checks](NATIVE_CIRCULATION.md#pin-contact-at-the-elevator) now distinguish a blocked approach and a side rub from an obstruction that stops a shovel. The [mechanic grip](../godot/tests/game/test_pin_grip.gd) lets the player scroll to change reach while turning or tilting a held pin. The [lower elevator repair tests](../godot/tests/game/test_ej_scene.gd) follow the same inventory pin through the rear opening on all four lanes, push it away again and release it at the actual grip pose.

## Deforming belts and roller chains, 19 December 2026

The tests ran on an Apple M5 Pro with Godot 4.7.2, Jolt and the native controller. The four-lane exchange covers both uninterrupted operation and a separate loaded stop on lane 03 while lane 04 continued to run. After restart each lane had ten standing pins, ten loaded holders and its original 22 pins.

| Check | Result |
|---|---|
| Game | 901 tests passed with 49,636 assertions across all 112 scripts, including corrected reruns. The two full games took 20 and 19 deliveries. The four-script selection for flexible belts, pickup, circulation and inspection passed all 34 tests with C++ disabled. |
| Core and backend | 374 core tests passed on each backend. All 15 Rust tests, Clippy with warnings as errors, 164 backend tests and 46 contract tests passed. |
| Standalone C++ | 432,000 four-drive ticks and 4,200 ticks for one full chain revolution. The link test checks pitch closure, roller engagement, indexing, counterweights, load torque and both EC edges. |
| Mounted lift | 50,176 sampled shaft positions. The four-lane pose update took a median 24.21 µs per step over three runs of 4,200 steps. This measurement excludes the controller, Jolt stepping and rendering. |
| Headless strokes | Each process completed 20 strokes on four lanes in 1,440 frames. The median C++ p95 of 5.323 ms passed the 8.333 ms budget. The median p99 was 9.937 ms, so individual frames still missed the budget. The script fallback measured 5.332 ms and 9.544 ms respectively. |
| [Hall recovery](NATIVE_INTAKE.md#verification) | In the separate 7,200-tick run, both balls returned and the 03–04 accelerator jam cleared after both lanes stopped, the tool was removed and the pair restarted. All 88 original pins were present. Headless p95 was 5.914 ms. |
| Metal Forward+ | The 1280 × 800 exchange rendered 1,726 frames in 11,986.6 ms, averaging 143.99 FPS. The 1,440 physics ticks averaged 120.13 Hz. The median frame took 6.841 ms and p95 took 12.218 ms. |
| macOS release | The ad hoc signature passed strict deep verification. The new Apple Silicon process displayed its window and loaded both bundled extensions. The executable and both libraries also contain Intel slices, inspected only. A separate 120-frame headless smoke test reported no script errors. Verbose shutdown reported the same 20 unclaimed Godot `StringName` entries as the previous build. |

## Initial native build before the transfer changes, 18 December 2026

Tests ran locally on an Apple M5 Pro. The project uses Godot 4.7.2, the Jolt 3D backend and a fixed 120 Hz clock. The native controller timing and threading comparisons in [NATIVE_CONTROLLER.md](NATIVE_CONTROLLER.md) remain historical baselines.

| Check | Result |
|---|---|
| Standalone C++ | One simulated hour for four drive profiles, 432,000 ticks. Checked work and energy, finite state, belt loss, locked rotor, coasting, heat, wear and independent directional protection. Passed again with AddressSanitizer and UndefinedBehaviorSanitizer. |
| Rust | 15 tests passed. Clippy with extension features and warnings as errors passed. |
| Core GUT | Native 374/374 with 40,130 assertions. All-script fallback 374/374 with 40,030 assertions. Includes training versus manual holder deadlines and controller replay. |
| Game GUT | 855 tests passed across all 106 scripts. Fixed-step headless groups, with the local offline-provider backend enabled for the assistant tests. The tally combines groups with their successful reruns after fixes. It includes complete games, shared returns, Expert repairs, standing and off-spot pins, service access, replays and interrupted cycles. The six targeted native and service suites also ran with C++ disabled. |
| Backend and contracts | 164 backend tests and 46 contract tests passed. |
| Metal | Inspected the disconnected AS lead, meter, reseated lead, motor service, controller connectors, shark, limiter, holder pair, EC access, jam removal and contact display. One paused single step advanced the hall clock by 8,333 µs. |
| Packaging | Both dylibs and the application contain arm64 and x86_64. Checked the two relative install names, packed binding license and strict deep signature verification. Local ad hoc signing only. The Intel slice was inspected but not executed. |

### Performance

The [20-stroke test](../godot/tools/benchmark_controller.gd) warms up for 120 ticks and times 1,440 complete headless frames including scene and engine work. Four simultaneous detection and respot cycles must each report all five actions. All measured runs produced 29 contact samples on each lane. The pre-migration run used Rust and the previous GDScript mechanics. The second comparison alternates the current mechanics with and without C++ while keeping Rust enabled. The median of each column comes from three separate processes. Percentiles refer to complete frame intervals in milliseconds.

| Rust controller with | Mean | p50 | p95 | p99 |
|---|---:|---:|---:|---:|
| Pre-migration mechanics | 1.896 | 1.372 | 5.489 | 10.335 |
| Current script fallback | 1.873 | 1.369 | 5.441 | 9.706 |
| Current C++ | 1.729 | 1.227 | 5.244 | 9.550 |

The median mean fell by about 8.8% from the earlier build and 7.7% against the current fallback. The latter comparison isolates the backend selection more closely. The regression gate on median p95 passed at 8.333 ms. **Some p99 intervals still exceed the 120 Hz budget.** The older Rust scheduling study is still relevant. No additional worker pool was introduced. Godot and Jolt retain their own scheduling. The shared return and sensor decisions remain ordered on the host tick.

The four-drive numerical test took 0.104 s with the release compiler. Apple Clang at `-O3` produced median 241 ns per four-drive tick and 236 ns with both loop and SLP vectorization disabled. The state-dependent integration loop stayed scalar. This small difference gives no evidence for hand-written SIMD in the motor solver. The binding caches track indices and object IDs at mount time. Oil cells persist across ticks and the inspector requests contact details only on a selected body. Some packed result arrays and scene queries still allocate. No allocation-free or fully parallel execution claim is made.

The [60-second hall scenario](../godot/tools/benchmark_hall.gd) ran two scored deliveries, simultaneous SET and circulation, two spare feeds, a loose tool jam on 03–04, dual STOP, removal and restart. The tool lodged at tick 1,506. Native overload followed at 1,993, with 9.35 A simulated stall current. The check recovered all four lanes, both scored deliveries returned, 84 EC pulses crossed the sensors and all 88 original pin IDs remained present. All four standing masks were 1023. Seven holders on lane 01 had already reloaded by the cutoff. The other three machines each had ten.

| One 7,200-tick run per backend | Mean ms | p50 ms | p95 ms | p99 ms |
|---|---:|---:|---:|---:|
| Rust with script mechanics | 1.874 | 1.435 | 5.531 | 7.611 |
| Rust with C++ | 1.824 | 1.403 | 5.619 | 7.306 |

This is a workload comparison. In the script run, the trip occurred at tick 1,997, the four chains crossed 92 EC contacts, and eight holders on lane 01 had reloaded. These mechanisms and trajectories differ. There is no blanket speedup across all percentiles.

### Rendered run and application launch

The [windowed benchmark](../godot/tools/benchmark_rendered.gd) ran a warm-up detection and respot on all four machines, then measured a second exchange using the normal Metal Forward+ clock at 1280 × 800. The M5 Pro rendered 1,661 frames in 11,999.657 ms, averaging **138.42 FPS**. The median frame interval was 6.898 ms and p95 was 11.693 ms. The hall advanced 1,440 physics ticks at **120.003 Hz**. The mixed jam and recovery scenario above was measured separately without rendering.

Launched the rebuilt macOS application in a separate instance and checked the title screen. The arm64 process loaded both `libgs_controller.dylib` and `libgs_physics.dylib` from the exported bundle. A separate verbose headless exit reported 15 unclaimed Godot `StringName` entries including engine and extension class names. The run reported no script errors or leaked objects. The cause of the exit diagnostic remains unverified.

## Next engineering checks

1. Profile the slowest simultaneous strokes. Measure contact queries and packed result allocations before changing lane scheduling. Keep decisions for each shared return ordered.
2. Compare projected belt loads with measured contact impulses, test unequal wear between strands and validate the shared stock bypass against the actual distributor runs. Compare effective pit guide reactions with independently articulated steel deflectors. Preserve the [rack, belt and jaw checks](NATIVE_INTAKE.md#verification).
3. Resolve the left-hand fuse ambiguity against a matching Nexgen revision before expanding cabinet coverage. Retain the distinction between measured circuit state in the game and estimated component properties.
4. Exercise the Intel slice on an Intel Mac and compare verbose teardown with a minimal build using the same Godot bindings.

