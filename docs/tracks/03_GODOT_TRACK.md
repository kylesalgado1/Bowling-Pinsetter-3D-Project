# Track 3 — Godot (scenes, physics, interaction, UI, integration)

**Run this after Tracks 1 and 2 have delivered** (at least the logic core and the lane/pin GLBs).
Read `CLAUDE.md`, `docs/SPEC.md`, all contract files, and the existing `godot/scripts/core/` API first. Use plan mode and wait for my approval.
Stay in `godot/` and do **not** edit `scripts/core/` or `tests/core/`. If the core API is missing something, stop and tell me what Track 1 needs to add.

This track turns logic and assets into a game. It **calls** the core logic classes and must never duplicate their rules.

## Deliverables (in order)
1. **Project setup:** pin the Godot 4.x version, install GUT, and create autoloads `ComponentRegistry` (resolves imported nodes by `component_id` metadata, or the sidecar fallback; no hardcoded node paths), `EventBus`, and `Config`.
2. **Bowling (SPEC §4–§5):** lane scene, ball and pin physics tuned for realistic collisions, throwing controls (position, ball choice, direction, power, spin, hook) for mouse, keyboard, and controller. Detect gutter, foul, and pins settled, then emit `docs/EVENTS.md` events into the core `Scoring` and `MachineStateMachine`. Bowling HUD.
3. **Pinsetter (SPEC §6):** bind GLB nodes to `ComponentState`. Drive animations from state-machine transitions. Pins physically travel the pin path. Sensors in the scene report to the core.
4. **Mechanic mode (SPEC §10–§12):** walk freely to the rear of the same lane. Interaction system: select, inspect, rotate, tools, remove/reinstall, attach/detach, close-up and exploded views. Every action goes through `SafetyState` and `RepairValidator`, and blocked actions show their reason. Nexgen panel UI. Mechanic HUD.
5. **Highlighting (SPEC §15):** one service with red, yellow, blue, green, and neutral. Subtle outlines.
6. **Camera (SPEC §14):** smooth, collision-aware focus on a component ID, which the player can always interrupt.
7. **AI panel (SPEC §13, §18, §21):** collapsible side panel. Send the `AssistanceFilter` snapshot to the backend over `HTTPRequest`. **Validate commands again** before running them. Fall back to the offline assistant when the backend is down. Show which provider answered.
8. **Modes and levels (SPEC §19–§20):** Free Bowling, Center Operations, Mechanic Training, Expert Challenge, Sandbox (with separate tools). Beginner, Intermediate, and Expert change only the assistance.

## Tests
GUT headless: component registration from imported GLBs, events reaching the core, interaction blocking, camera targeting, highlight commands, malformed AI commands rejected, save/load, and one full integration run: bowl → fault → repair → verify → resume.

## Done when
A player can bowl a full game, hit a forced fault, repair it physically in mechanic mode, verify it, and resume, all with the AI backend both on and off. Report changes, test results, and the next step.
