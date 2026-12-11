# ADR 0002: The AI boundary

- Status: accepted (Track 1, 2026-12-10)
- Implements: SPEC §13–§19
- Code: `godot/scripts/core/assistance_filter.gd`, `backend/`
- Tests: `godot/tests/core/test_assistance_filter.gd`, `backend/tests/`

## Decision
The AI explains and asks for visualisations. It decides nothing.

1. **Godot builds the context and filters it first.** `safety.isolated` means a stop flag is set **and** the machine is not cycling in diagnostics. The backend checks this against `machine_state`. `AssistanceFilter.build` builds the snapshot from an explicit whitelist of fields and never copies a dictionary whole. The actual fault, the chosen cause, the variant and the RNG draw are never included, with one exception: `revealed_fault`, which appears only at the beginner level with the reveal toggle on. Component conditions appear only for components the player has inspected or measured. At the expert level, `suspected_causes` is empty.
2. **The backend refuses anything outside the contract.** Every request model forbids extra keys, so a leaked `actual_fault` is a 422 error. The backend also rejects a `revealed_fault` outside beginner with reveal on, and permissions that do not match the assistance level.
3. **Retrieval comes before generation.** Chunks come mainly from the verified registry and the verification log. Raw PDF text is used only where the text layer is clean. Pages 6-8 to 6-21 are scrambled and page 6-5 is an unpaired table layout, so all of them are skipped. On page 6-6 the reversed lines are dropped. The skipped pages are recorded in the index.
4. **Citations are enforced.** The provider must return statements that each carry chunk IDs. The backend replaces any statement with no IDs, or with IDs it did not retrieve, by the sentence "not supported by available documentation.". Response citations come only from chunks that were actually cited. Citing a retrieved chunk is not enough on its own: a model statement must be about what it cites. A code it names must be covered by a cited chunk. A component it names must appear in a cited chunk. Success wording is refused unless `verification_status` is `passed`. Root-cause wording needs an engine-confirmed or revealed cause, and must cite that cause's chunk. Output is capped at 6 statements, 600 characters per statement and 12 IDs per highlight. Remaining gap: an invented claim that names no code, component, success or cause, and that cites an always-retrieved SOP chunk, still passes.
5. **Commands come from a closed set and are validated one by one.** Unknown types, unknown component IDs, unknown step IDs and unknown document references are dropped and logged. The other commands in the response survive.
6. **Commands are gated by the level's permissions.** Without `auto_camera`, the camera, info and demonstration commands may target only these components: one the question names, the camera target, an inspected component, or the displayed code's own switch. When the lane runs with a blank display there is no open case, so no repair-step command or suspect highlight is sent. A suspected highlight needs `highlight_suspects`, and its IDs must come from the suspected or confirmed causes. Repair-step commands need `step_guidance`. No highlight role can mark a part red: the "confirmed" colour comes only from Godot's diagnostic engine. Godot validates every command again before running it.
7. **Fallback.** On a timeout, a network or SDK error, malformed JSON or a wrongly shaped payload, the backend answers with the deterministic `OfflineFallbackProvider`. The response's `provider` field always names the provider that actually answered, and the core game never needs the backend.

## Consequences
- Language generation stays separate from diagnostics and validation. The AI can never advance a repair step, because only `RepairValidator` emits `repair_step_validated`.
- Adding a provider touches only `backend/providers/`.
