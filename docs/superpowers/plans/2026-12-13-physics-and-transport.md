# BowlingSim2027 physics and mechanical simulation implementation plan

**Goal** — Make the GS-X respond to the actual ball, pin, drive and sensor state while preserving the existing lanes, scoring, repairs and fault definitions.

**Architecture** — Keep Godot 4.7.2, Jolt at 120 Hz and the lane pair event log. Separate contact and drive calculations from accelerated controller time. Sample authored linkages at the physical stroke position. Report switch evidence to Nexgen and draw indicators from its response.

**Spec** — [Simulation contract](../../SPEC.md), [GS references](../../GS_SERIES_REFERENCE.md) and the December 13 physics overhaul request.

## Audit

- The pit collector follows a scored delivery and scheduled return traffic. Hand-released balls lack the same path. Guided travel needs load, power and entrance checks.
- PinDeck parks unclaimed pins even though the machine contains two overflow chutes. Distinguish a rejected pin from a pin physically wedged at a station.
- Rigid-body scoring already uses distinct pins. The shot model starts with side spin alone and changes friction at one lane depth. Check inertia, rolling loss and preview consistency against the live ball.
- MotionDriver advances clip time independently of load. A staged guard jam already finds an accurate contact time, but an ordinary loose body cannot make this sensor fail on its own.
- The core already supports independent seeded per-lane/pair F6 conditions, retries and multiple sensor failures. Retain electrical faults, avoid manufacturing new codes, and add an independent mechanical condition control.
- HUD and repair screens do not expose live force, travel or collision data.

## Implementation and review

1. [x] Reproduce a ball released into either pit, then add powered pickup, rolling and mutual exclusion in BallReturn and PairReturn. Test more than one body, power interruptions, scoring isolation and BA.
2. [x] Reproduce a distributor miss. Add continuous, guarded overflow travel on each side in PinDeck. Test body identity, inventory, power and holder timeout.
3. [x] Compare spin, weight, oil and stopping in BowlingBall, Bowler and Pin tests. Expose release and surface controls with a matching prediction.
4. [x] Exercise an actual loose body under the sweep. Constrain travel before penetration and feed measured G state through NexgenCycle. Exercise remaining travel, partial clearance, simultaneous lanes, loss of power, retry and replay.
5. [x] Couple table and sweep progress to a fixed-step shaft model with finite torque, load and wear. Store per-lane condition in the existing F6 profile. Test speed, interruptions, limits, seeded variation and compatibility with old profiles.
6. [x] Add opt-in F3 instrumentation and F4 shot setup. Inspect real colliders, centers, velocities, drive status, switches, history and frame cost. Check finished panels in a rendered scene.
7. [x] Run deterministic stress, long-duration, game, core and contract suites. Document manual references, specific estimates, unsupported modes and measured outcomes. Package and launch the verified build.

The highest risks are a rolling ball counted as a delivery, an overflow duplicating a pin, a nominal cycle falsely stopping, losing a jam on reset, and a stopped or overloaded drive moving a mechanism. Exercise these through real scenes and the headless runner. Do not replace the shared working tree or discard unrelated changes.
