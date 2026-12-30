# Brunswick GS-Series — Interactive 3D Bowling & AI Mechanic Simulator

You are my senior partner for software engineering, game development, mechanical simulation, and 3D design.
Read this whole document before acting. It is the complete specification. Sections 1–26 are requirements. The **"How to execute"** block right below tells you how to work through them.

---

## How to execute (read first)

1. **Don't build everything at once.** Follow the roadmap in §24 one phase at a time. Start with Phase 1 only.
2. **Use plan mode first.** Inspect the repo, then propose a plan for the current phase and **wait for my approval** before any large change.
3. **Save this spec** as `docs/SPEC.md`. Create a short `CLAUDE.md` in the repo root that summarizes the hard rules (§0), the architecture (§22), and the test commands, so they persist across sessions.
4. Ask **one** focused question only when truly blocked. Otherwise state the assumption briefly and continue.
5. **After each task, report:** what changed, test results, unverified items/TODOs, recommended next step. Keep it short.
6. Commit after each coherent, tested unit. Don't push unless I ask.

## §0. Hard rules (apply to every section)

- **Never invent Brunswick facts.** Error definitions, causes, components, locations, cycles, and repair procedures must come from official documentation in `data/documentation/`. Unsupported items are marked `TODO(UNVERIFIED)` or `"source": "gameplay_assumption"`.
- **Every fact carries provenance:** `{doc_id, page, section}` or `"gameplay_assumption"`.
- **Godot is authoritative** for machine state, component state, sensors, safety, diagnostics, repair validation, and progression. The AI only explains and requests visualizations.
- **No fakes:** no prerecorded animations standing in for results, no "Fix Error" button, no controller reset that clears a mechanical fault, no geometry that only looks right from one angle, no single-mesh pinsetter.
- **The core game works fully offline** without any AI provider.
- **No error code counts as "supported"** until its generation → diagnosis → repair → verification → recovery workflow passes automated tests.
- **Secrets:** read `GEMINI_API_KEY` from env/`.env` (gitignored). Never hardcode or commit keys.
- **Code quality:** production-quality, modular, statically typed GDScript and typed Python. No placeholders unless scaffolding is requested. No unnecessary dependencies or abstractions.

---

## §1. Vision

A realistic, fully interactive bowling center simulator built with Godot 4 and Blender. It combines:
- **Wii Sports Bowling:** fun, responsive bowling (no copyrighted assets).
- **Car Mechanic Simulator:** hands-on physical inspection and repair.
- **Industrial digital twin:** components, sensors, operating cycles.
- **Brunswick service documentation:** accurate codes and troubleshooting.
- **AI assistance:** contextual diagnosis, camera guidance, highlighting, repair coaching.

It must be one functional simulation, not disconnected prototypes or static demos.

## §2. Official documentation

- Primary reference (download into `data/documentation/`; if you can't download it, stop and ask me to place it there):
  https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf
- Identify the other official docs we need (assembly diagrams, parts catalogs, schematics, operating cycles, switch/sensor configs, Nexgen electronics, maintenance procedures). List them for me. Don't invent their contents.
- Study the documentation before implementing any mechanical behavior.

## §3. Technology stack

| Tool | Role |
|---|---|
| Godot 4 (pin the exact 4.x version) | Engine, rendering, physics, gameplay, camera, simulation |
| GDScript (statically typed) | Gameplay and simulation logic |
| Blender + Blender Python | Assets, animation, automated naming/export validation |
| GLB / glTF 2.0 | Blender → Godot pipeline |
| Python 3.12+ | Diagnostic backend |
| FastAPI + Pydantic v2 + Uvicorn | Godot ↔ AI backend API (localhost) |
| Gemini via official `google-genai` SDK | Default AI provider (model name in config) |
| SQLite (stdlib) | Documentation chunks for RAG, persistent records |
| JSON + JSON Schema | Error codes, probabilities, components, repairs |
| Python `unittest`; GUT (headless) for Godot | Tests |
| Claude Code | Development |

The AI provider must be interchangeable (Gemini, local Qwen via Ollama, others) without redesign. Adding one touches only `backend/providers/`.

## §4. Bowling environment

Build **one** complete lane before adding more. Include: approach, foul line, accurate lane geometry and markings, gutters, 10 regulation-style pins, balls of several weights, ball rack, working ball return, scoring monitors, masking unit, rear mechanic walkway, GS-Series pinsetter, Nexgen controller, tools and storage.
The player moves freely between the customer area and the mechanic area.
Blender assets need accurate dimensions and proportions, materials, lighting, mechanical connections, internal mechanisms, and moving parts. Every component must look consistent from front, rear, side, overhead, and internal views.

## §5. Bowling gameplay

- Controls: starting position, ball selection, direction, power, spin, hook. Mouse, keyboard, and controller all supported.
- Physics: real ball–pin and pin–pin collisions, falling pins, gutter balls, foul detection.
- Scoring: strikes, spares, opens, full 10 frames, all 10th-frame rules.
- The ball's physical result drives the actual pinsetter cycle. No faked outcomes.

## §6. Pinsetter mechanical simulation

- Independently modeled, animated, interactive components: setting table, 10 pinholders, spotting tongs, sweep, distributor, shark, pin elevator, ball accelerator, tower, switch cluster, motors, belts, shafts, gears, linkages, sensors, connectors, Nexgen controller. Use the manual's terminology.
- **Component IDs:** stable and lowercase, `<subsystem>.<component>[.<index>]` (e.g. `deck.pinholder.07`). Registered in `data/components/components.json`.
- **Per-component state:** position, rotation, operational status, sensor state, obstruction, mechanical condition, electrical condition, connection status, fault status. Changes go only through the component's API and emit signals.
- **Deterministic state machine** based on the documented GS operating cycles. Cite the source pages in code. Physics feeds it events; it never reads per-frame physics directly.
- Pins physically travel deck → pit → elevator → distributor → setting table → deck.
- Components interact according to their real mechanical relationships.

## §7. Error code registry

- **Starting hypothesis (verify each against the manual):** P0, 01–10, 50–59, 60–67, 70–76, 90–95, J1, J2, EL, EJ, BA.
- Produce `docs/VERIFICATION_LOG.md` covering each code: found or not, page, diagnostic-only or normal, and any codes the brief missed.
- Store codes as **strings** so leading zeros survive (`"01"`).
- Each verified code includes: official definition, machine model and electronics version, base probability, eligible states, documented causes (one code can have several), affected component IDs, sensor conditions, expected mechanical behavior, generation conditions, diagnostic procedure, safety prerequisites, repair procedure, verification conditions, doc references.

## §8. Fault probability system

Initial **gameplay** values per eligible event. These are not real Brunswick failure rates; label them that way in data and UI:

| Code | Probability |
|---|---:|
| P0 | 0.10% |
| 01–10 | 0.15% each |
| 50–59 | 0.02% each |
| 60–67 | 0.05% each |
| 70–76 | 0.05% each |
| 90–95 | 0.02% each |
| J1 | 0.50% |
| J2 | 0.30% |
| EL | 0.20% |
| EJ | 0.40% |
| BA | 0.10% |

**Selection algorithm** (document it in an ADR and unit-test it):
1. Evaluate only on machine **events**, never per frame.
2. Eligible set = codes whose eligible states include the current state, minus diagnostic-only codes outside diagnostic mode, minus codes incompatible with faults already active.
3. `p_i = clamp(base_p_i × mode_multiplier, 0, 1)`. Validate `Σp_i ≤ 1`; if it's larger, raise an error. Never normalize silently.
4. `p_none = 1 − Σp_i`. Draw one `u ∈ [0,1)` from a **seeded RNG** and select by cumulative distribution. At most one new fault per event.

Also: keep probabilities in config files, validate every value, support training multipliers, forced codes and causes for developers, and deterministic seeds. Normal gameplay keeps faults rare enough that bowling stays fun.

## §9. Customer-caused incidents

Simulate premature deliveries, multiple balls arriving during unexpected states, interrupted cycles, pin and ball-return obstructions, unusual pin movement, heavy use, wear, misalignment, electrical and sensor failures.
Customer actions change the real machine state, and the result comes from the physical interaction plus the documented conditions. An incident maps to an error code only when the mechanical link is justified. **Same fault engine as random faults.**

## §10. Fault generation and root causes

Pipeline: find eligible codes → evaluate probabilities → choose a documented cause → modify component state → update sensors → **the diagnostic engine derives the code from those states** (no code is ever displayed directly) → Nexgen shows it → the cycle stops or changes as documented.

Keep these separate:
`displayed_code`, `actual_fault`, `suspected_causes`, `confirmed_root_cause`, `affected_components`, `completed_inspections`, `repair_progress`, `verification_status`.
The true fault is always kept separate from what the player has discovered. The same code can need different repairs on different occasions.

## §11. Mechanic mode

No separate minigame. The player physically walks to the rear of **the same lane**. Workflow:
observe code → inspect Nexgen → reach the mechanic area → complete safety/isolation → inspect components → find the cause → pick tools → interact physically → repair → reinstall → verify sensors and mechanics → test cycle → restore operation → return the lane → resume the game.
There is no generic "Fix Error" button. The player performs the repair.

## §12. Physical repair interactions

A reusable interaction system: select, inspect from any angle, inspection tools, find obstructions, remove/reinstall, check connectors, replace switches, inspect belts, make documented adjustments, operate the Nexgen panel, verify sensors, run test cycles.
Where it fits: mouse dragging, rotation, tool selection, snapping, attach/detach, inspection cameras, close-ups, exploded views, adjustable positions, tool animations.
Repair procedures live in data as ordered steps (precondition, tool, target, interaction, validation predicate). Block invalid actions and give the reason. The selected difficulty determines whether a missing safety step blocks an interaction (§19). **A controller reset clears only the display; an unresolved fault comes back.**

## §13. AI mechanic assistant

Lives in the Godot UI as a collapsible side panel. It is not a generic chatbot.
Context it receives: lane, active code, machine state, sensor readings, **inspected** component conditions, player location, camera target, selected tool, completed steps, repair progress, available docs, assistance level.
Example questions: "What does this code mean?", "Why did the machine stop?", "Where is the component?", "Show me the switch", "Highlight possible causes", "What should I inspect first?", "Which tool?", "What's next?", "Why is the error still active?", "Did I fix it?", "How does this normally work?", "Show normal vs faulty."

## §14. AI camera and highlighting requests

The AI can request: smooth camera moves and rotation, component zoom and close-ups, component/sensor/assembly highlighting, labels, arrows, exploded views, normal-operation demos, fault comparisons. All of these reference stable component IDs.
The camera avoids clipping, and the player can interrupt it at any time. The AI never moves the player or mechanical parts and never performs repairs.

## §15. Highlight colors (one shared service)

**Red** = confirmed faulty · **Yellow** = suspected · **Blue** = current repair step · **Green** = inspected and verified · **Neutral outline** = selected.
Use subtle outlines and overlays, not heavy glow. Each suspect can be inspected individually. The AI can never mark something red unless the diagnostic engine confirmed it. Beginner mode has an explicit, optional "reveal root cause" toggle.

## §16. Guided repair example (J1)

Nexgen shows J1 → the player asks why → the AI retrieves the definition and evaluates the evidence → the camera moves → suspects turn yellow → the player inspects → the engine evaluates → the confirmed cause turns red → the AI explains the documented step → the target turns blue → the player interacts → Godot validates → green after verification → test cycle → the simulator decides whether it's resolved → bowling resumes.
The AI adapts to the player's actual progress, explains why a wrong action doesn't help, and **never advances a step before Godot validates it.**

## §17. Documentation retrieval (RAG)

Store chunks in SQLite with: title, version, page, section, machine model, related codes, component IDs, diagnostic conditions, repair procedures.
Every technical claim must cite a source. Uncited claims are replaced with "not supported by available documentation."
The AI cannot: invent definitions, components, procedures, or causes; bypass safety; change state; declare a repair successful; or see hidden fault data beyond the permitted assistance level.
Keep deterministic diagnostics and validation **separate** from language generation.

## §18. AI ↔ Godot API

**Flow:** Godot builds a context snapshot → **Godot removes hidden data based on the assistance level** (`actual_fault` is never sent unless reveal is enabled) → `POST /assistant/query` → retrieval → provider → backend validates → Godot validates again → allowed commands run.

**Response schema** (Pydantic, mirrored as JSON Schema in `data/schemas/`):
```json
{
  "message": "string",
  "citations": [{"doc_id": "str", "page": 0, "section": "str"}],
  "commands": [
    {"type": "focus_camera", "component_id": "sweep.assembly"},
    {"type": "highlight", "component_ids": ["..."], "role": "suspected|repair_step|selected"},
    {"type": "show_info", "component_id": "..."},
    {"type": "show_repair_step", "step_id": "..."},
    {"type": "demonstrate_normal_operation", "component_id": "..."},
    {"type": "show_doc_reference", "doc_id": "...", "page": 0},
    {"type": "clear_highlights"}
  ]
}
```
Command types are a closed set. Drop and log unknown types and unknown IDs. No arbitrary GDScript, Python, shell, or scene edits.
**Providers:** abstract `generate()` interface; `GeminiProvider`; `OfflineFallbackProvider` (deterministic, template plus retrieval). Timeouts, outages, malformed JSON, and network errors fall back to the offline provider, and the UI shows which provider answered.

## §19. Assistance levels

- **Beginner:** auto camera, suspect highlighting, optional reveal, step-by-step, tool suggestions, instant feedback, verification help, full chat.
- **Intermediate:** code shown, optional hints, suspect highlighting, independent inspection, limited guidance, confirmation only after enough inspection.
- **Expert:** realistic controller info, docs access, no auto reveal or highlighting (unless the scenario allows), independent diagnosis/tools/repair/verification, restricted chat.

Difficulty also governs simulated safety procedures. Beginner allows skipped steps without reminders. Intermediate records skipped steps and shows non-blocking feedback. Expert enforces the full procedure. Only Expert trips the simulated pair when the player crosses the front beam. Changing levels preserves the equipment state and earlier repairs. Every level checks the actual fault, tools, physical access and verified restart.

## §20. Game modes (shared architecture)

- **Free Bowling:** faults off or reduced.
- **Bowling Center Operations:** normal probabilities plus customer incidents; the player switches to mechanic and back.
- **Mechanic Training:** pick a code and practice it.
- **Expert Challenge:** unknown fault; track diagnostic accuracy, completion, and safety compliance.
- **Sandbox:** edit probabilities, choose codes and causes, adjust conditions, trigger faults, inspect sensors, watch cycles, try repair approaches. Sandbox tools stay separate from normal controls.

## §21. UI and UX

- **Bowling HUD:** frame, score, ball weight, direction, power, spin, lane status.
- **Mechanic HUD:** active code, Nexgen panel, selected component and tool, inspection, repair progress, safety status, verification status, AI panel.
- Contextual actions: Show component · Highlight suspect · Explain error · Show normal operation · Next repair step · Verify inspection · Open service manual · Clear highlights.
- The chat panel never blocks the model, and the player can keep interacting while reading. The style is consistent and professional, closer to an industrial tool than a generic dashboard, with no clutter or flashy effects.

## §22. Blender pipeline and software architecture

**Blender:** the object name = the component ID, also stored as a custom property (→ glTF `extras`). Verify that Godot imports extras as node metadata; if it doesn't, use a sidecar JSON mapping. Each component has its own geometry, a correct origin/pivot, consistent scale, collision shapes, a parent/child hierarchy, materials, animation data, and registry metadata. Blender Python scripts automate naming, export, and validation. Optimize without losing mechanical detail.

**Godot:** a `ComponentRegistry` autoload resolves components by ID. **No hardcoded node paths.** Prefer signals over polling. Keep autoloads minimal (registry, event bus, config).

**Proposed layout** (inspect the existing repo first and adapt):
```text
brunswick-simulator/
├── CLAUDE.md
├── assets/{blender,models,materials,animations,audio}/
├── tools/blender/
├── godot/
│   ├── scenes/{bowling_center,bowling_lane,pinsetter,interface}/
│   ├── scripts/{bowling,scoring,mechanics,sensors,diagnostics,faults,
│   │           repairs,safety,interaction,camera,highlighting,assistant}/
│   └── tests/
├── backend/{api,diagnostics,retrieval,assistant,providers,schemas,tests}/
├── data/{schemas,error_codes,components,probabilities,repair_procedures,documentation}/
└── docs/{adr/,SPEC.md,ENVIRONMENT.md,VERIFICATION_LOG.md,MACHINE_STATES.md}
```
`data/` is shared by Godot and the backend. Avoid duplicated logic, oversized controllers, global state, tight AI–gameplay coupling, and fake state transitions.

## §23. Testing

- **Godot (headless GUT):** scoring including 10th-frame cases, state transitions, component registration, sensors, safety gating, invalid interactions, wrong repairs, repair validation, reset-doesn't-fix, error recovery, camera targeting, highlight commands, save/load.
- **Backend (`unittest`):** schema validation, probability math (sum check, `p_none`, multipliers, clamping), seed reproducibility, eligibility, diagnostic-only restriction, multiple causes, command validation, citation enforcement, doc references, API failure → fallback, offline assistant, hidden-info filtering.
- Every scenario reproducible from `(seed, event_log)`.
- Record run commands in `docs/ENVIRONMENT.md`.

## §24. Roadmap (finish and validate each phase before the next)

1. **Foundation:** docs intake, verification log, environment, Godot and backend skeletons with passing tests, JSON Schemas, machine states doc, component IDs, Blender→Godot round-trip proof, ADRs (probability algorithm, AI boundary, ID convention).
2. **Playable bowling:** lane, physics, controls, scoring, full games.
3. **Pinsetter:** model, animations, relationships, normal cycle, sensors.
4. **Fault engine:** verified registry, probabilities, eligible selection, causes, customer incidents.
5. **Mechanic mode:** inspection, tools, interactions, safety, verification. **One error code end-to-end first.**
6. **AI assistant:** FastAPI, retrieval, Gemini and offline providers, live context, validated commands, camera/highlight, guided repair.
7. **Error coverage:** expand code by code, each fully tested.
8. **Polish:** difficulty levels, all modes, visuals, realism, performance, chat UX, integration tests.

## §25. Safety and accuracy

This is a training and entertainment simulator, not a replacement for manufacturer-approved technician training. Show this in-app and in the README. Represent safety and isolation procedures at every level and enforce them on Expert (§19). The UI always distinguishes: official procedures · simplified interactions · gameplay assumptions · artificial probabilities · AI explanations · verified results. Never claim real-world failure rates.

## §26. Final quality bar

The player walks in, picks a ball, bowls, hits a fault (random or mechanically justified), becomes the mechanic, consults the assistant, identifies the root cause visually, performs the repair physically, verifies it, and goes back to bowling, all as one cohesive experience.
Priorities: mechanical correctness → gameplay → diagnostics → physical repairs → AI visualization → architecture → realism → performance.
Inspect and reuse existing work before replacing it. Make justified decisions, flag missing documentation, explain important tradeoffs, and avoid scope creep. The goal is a production-quality portfolio project covering 3D simulation, industrial systems, game physics, probabilistic fault modeling, interactive maintenance, architecture, and context-aware AI.

---

**Start now:** do the "How to execute" steps for **Phase 1 only**, then present your Phase 1 plan and wait for my approval.
