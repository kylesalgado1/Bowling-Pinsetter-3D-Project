# Pin transfers in the GS-X simulator

> See [Rigid-body machine](RIGID_MACHINE.md) for the current simulation. This document includes earlier guide models and benchmark results from before the transfer changes. The pictures and the row about stations show the earlier pin table. [ADR 0015](adr/0015-the-belts-carry-every-pin.md) describes the current one.

In Sandbox, select a lane with **F2** and open **F3**. A stalled distributor load is a useful first body to inspect. Select another with **F7** or point and press **F10**. Compare the pin speed with belt slip and pull. The belt can move while the load is stationary. A holder can be waiting even though there are two pins right above it.

| Two stock pins wedge together | After pulling Pin22 by hand |
|---|---|
| ![Pin21 at zero speed, with belt slip and Pin22 in the way](images/gs-transfer-jam.png) | ![Pin21 loaded into 05, Pin22 held and 06 still open](images/gs-transfer-recovered.png) |

The images come from the mounted game on Metal. A test harness opened holders 05 and 06 together and let two spare pins converge. The highlighted pin stopped. Its belt slipped at 1.30 m/s with 5.4 N of estimated pull. Removing the other body through the game's hand interaction allowed the first to seat. The remaining open holder still needed a pin. No fault was drawn. F3 hides the blocking body's identity in Expert. A blocked hull query can stop a guided body even when the rigid-body contact counter reads zero.

## What moves a pin

Godot advances the scene at 120 Hz. Jolt handles free motion and collisions. After a pin rolls off the shovel, the C++ extension integrates guided motion using the same elapsed time. The Godot body is kinematic during these constrained transfers. The solver uses the incoming velocities, belt traction, gravity and contact reactions to advance the load. A [per-lane bridge](../godot/scripts/bowling/pin_transfer.gd) supplies the live rig, collision queries, inventory and electrical interlocks. Each active load has its own motion state. Rust receives the existing request and switch events and owns deadlines, error codes and restart decisions.

| Transfer | How the model can fail |
|---|---|
| [Pit band and shovel](../native/physics/pickup.cpp) | A glancing hit on the pit curtain loses speed and spin while the pin touches the sheet. A skewed pin can roll under guide forces or crowd a neighbour. A blocked pin can miss the rising scoop and wait for another shovel. Roll over the retaining lip depends on cam angle, gravity, inertia and friction. |
| [Turn wedges and shark](../native/physics/upper_belt.cpp) | The count rod, moving fin and available bows affect the route. A hand return retains its lateral deflection through the turn. An obstructed load can stay against the guide without earning another count. |
| [Station and holder](../native/physics/transfer.cpp) | A matching stock position has priority. General stock can cross to a nearby eligible holder. Each proposed pose must clear the pin envelope. A rolling obstruction can back up the feed or knock the load free. A vacancy is reserved while the pin travels. Only capture closes the physical switch. |
| [Overflow sleeve](../native/physics/overflow.cpp) | When no reachable bow is open, the outside belt drives the load to the lip. Gravity can keep the pin moving after the motor stops. A blockage removes its speed and holds the last clear pose. |
| [Deck and respot](../native/physics/bodies.cpp) | An opened grip releases the supported body with its actual tilt, offset, speed and spin. A near-contact sole loses inward speed at set-down. A displaced pin can land off spot or fall. A failed coil can leave the pin in its holder. |

Guided belt motion limits traction to the friction coefficient times the normal load. Turning the pin also costs rotational kinetic energy. On a straight slide at angle θ below horizontal the acceleration is `g (sin θ − μ cos θ)`. Belt and slide trials in the transfer solver and sleeve use steps of at most 1/480 s. A rejected pose cannot accumulate distance to spend on restart. During a station transfer the solver samples the live impulse and its moment about the pin's centre of mass. A small transverse impact excites damped movement. A sufficiently energetic strike releases the same body into Jolt, clears its reservation and leaves the holder switch open.

## Calibration and limits

The [circulation sources](NATIVE_CIRCULATION.md#evidence-and-calibration) cover shovels, turn wedges, guide sequencing, stations, ejectors and overflow. The [body and circuit sources](NATIVE_BODIES.md) cover pin dimensions, mass, grip operation and switches. The following numerical values are simulator estimates. They have no physical machine calibration.

* The curtain uses 60 N·s/m of estimated drag at a 90 mm effective arm. Jolt resolves the normal impact. During contact the extra linear and angular velocity factors are `exp(−c Δt / m)` and `exp(−c r² Δt / I)`. The sheet only wraps when the centre of mass is above the measured hem. The four-lane test compares a direct hit, a brush under the hem and a pose 80 mm clear of the curtain. A pin that rebounds onto the deck remains live deadwood.
* The band limits each pin to 12 N of drive thrust. Gravity rolls the pin down the [fixed ramp](NATIVE_INTAKE.md#loading-the-elevator) to the elevator shovel. The side guides can exert up to 24 N. The shovel lip has 18 mm of travel.
* The transfer uses a 32 mm retaining height for the energy threshold. A displacement over 40 mm or an axis dot product below 0.96 also breaks capture. The sleeve uses 24 N of preload per belt, 0.045 sliding resistance and a 2.5 m/s travel limit.
* The [native intake](NATIVE_INTAKE.md) applies forces to free bodies in a dense pile or bridging a gutter. The imported steel guides retain fixed geometry. Initial overlap with a support may be corrected when switching collision envelopes. The stock crossover is an approximation. Enclosing distributor and table shells are represented by the guide during loading. The actual pin, other loads, loose tools and external barriers remain in the contact checks.
* Each holder has two independently obstructable jaws. They must close under spring force before the loaded switch is reported. Setup, save restoration and exercise staging can place inventory directly. Saves omit in-flight solver state and contact caches. Upper belt runs flex under load. Individual moving steel inlet wedges remain open work.

## Four-lane checks before the belt and jaw update

For current seating times and recovery with individual jaws see [intake verification](NATIVE_INTAKE.md#verification).

On the Apple M5 Pro with Godot 4.7.2, the [mounted transfer benchmark](../godot/tools/benchmark_transfers.gd) followed all 88 original bodies, their owner lanes, holder contacts and rack masks every tick. In the old build the first spare moved 309.74 mm in one tick. In the native build each spare moved through 29 intermediate samples and reached holder 01 on tick 33 (275 ms). The longest step was 19.02 mm.

A second pass placed a 32 mm thick barrier below each moving spare on tick 6. Lanes 01 and 03 used the loose-object collision layer. Lanes 02 and 04 used the world layer. No load overlapped its barrier. Each holder 02 switch closed 16 ticks after the obstacle left that lane.

| Lane | Longest standstill in ticks | Barrier removed | Same pin seated |
|---|---:|---:|---:|
| 01 | 78 | 111 | 127 |
| 02 | 93 | 126 | 142 |
| 03 | 108 | 141 | 157 |
| 04 | 123 | 156 | 172 |

The [four-lift test](../godot/tests/game/test_native_circulation_lifts.gd) requested a rack on every lane and interrupted 03 under load. The other lifts continued. All four ended with ten pins standing and ten holders loaded. The [60-second hall run](../godot/tools/benchmark_hall.gd) also exercised two scored deliveries, two returns, a tool jam in the 03–04 accelerator at tick 1,506, a BA trip at 1,993, removal and restart. At the cutoff all four rack masks were 1023, all 88 bodies were present and the four displays were clear. The machines had counted 82 EC passages. The latest refills were still underway with 7, 3, 2 and 2 holders occupied. The unattended lanes had already refilled once and started another rack.

Other checks include [missed scoops and curtain contact](../godot/tests/game/test_native_pickup.gd), [head-first falls and rebounds](../godot/tests/game/test_bowling_resets.gd), [blocked overflow](../godot/tests/game/test_native_overflow.gd), [energy and timestep checks](../godot/tests/game/test_transfer_solver.gd) and [mounted impacts and hand removal](../godot/tests/game/test_transfer_impact.gd). At the same 3.6 m/s transverse speed, a 20 g projectile left the pin captured and a 1 kg projectile knocked it free. The impact test observes the actual collision and the released body's momentum.

## Regression record

The native game checks passed **876 tests in 110 scripts** with 48,455 assertions. This combines headless groups and successful reruns of affected scripts. The two full games took 20 and 19 deliveries. A separate run with C++ disabled passed 46 tests in seven scripts, including checks that the optional solvers stay disabled. The native core passed 374 tests with 40,130 assertions. All 15 Rust tests, Clippy with warnings treated as errors, and the four-drive C++ numerical test passed.

The macOS export and both extension libraries contain arm64 and x86_64 slices. Strict deep signature verification passed with local signing. The launched Apple Silicon instance loaded both libraries from the application bundle. Intel execution remains untested. The separate 120-frame headless startup check reported no script errors. Verbose shutdown listed 18 unclaimed Godot `StringName` entries, including the nine extension classes. The initial native build reported 15. The cause remains unverified.

## Reproduce

Run from the repository root with the [native toolchain](ENVIRONMENT.md#native-toolchain). The benchmark prints a JSON result and fails on lost inventory, premature switch closure, a discontinuity, a missing jam or a missed restart.

```bash
engine="$(godot/tools/setup.sh | tail -n1)"
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_transfers.tscn
"$engine" --headless --fixed-fps 120 --path godot res://tools/benchmark_hall.tscn
godot/tests/run_tests.sh -gselect=test_transfer
godot/tests/run_tests.sh -gselect=test_native_pickup
godot/tests/run_tests.sh -gselect=test_native_overflow
```
