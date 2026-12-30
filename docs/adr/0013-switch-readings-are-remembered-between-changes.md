# ADR 0013: Switch readings are remembered between changes

- Status: accepted (2026-12-24)
- Approval: Kyle's brief of 2026-12-23 asks for optimisation in Milestone 12 and forbids changes to sensor triggering conditions, controller logic and error-code logic. This change leaves all of them as they are.
- Code: `godot/scripts/core/component_store.gd` (`conditions`, `switch_ids`, `is_switch`), `godot/scripts/core/sensor_model.gd` (`local_reading`, `_forced_reading`)
- Test: `godot/tests/core/test_reading_cache.gd`
- **This is the only edit of the whole project inside the existing sensor code.**

## Context
With all four machines cycling, the slowest frames are the ones in which physics takes longer than the 8.3 ms of a tick. A profile showed where that time goes. `SensorModel.recompute()` runs in only 18% of the ticks and took about 13 ms of script time each time under the profiler. That made it the spike.

Two things were done again for every one of the 27 switches in every call:

- `ComponentStore.switch_ids()` built its list from all 312 components, although no component ever becomes a switch or stops being one.
- `active_rules()` copied every rule that belongs to a switch and tested its conditions against the store, although the conditions had not changed since the last call.

## Decision
1. The list of switches is built once, when the store is.
2. The store counts how often a condition has changed (`conditions`). Every written field counts except the reading of a switch itself, because no rule reads one.
3. The model keeps the first rule that holds for each switch until that number changes. Then it forgets all of them and looks again.

The rules, their order, their conditions and what a reading is made of are untouched. `active_rules()`, which the diagnostic code also uses, still looks at everything each time.

## What shows that nothing else changed
- `test_reading_cache.gd` compares the remembered reading of every switch with a fresh look at all rules: for every condition of every part that a rule reads, and after each of 2,000 random steps. It also checks that no rule reads a switch.
- All 380 tests of the logic core pass.
- Two recorded scenarios are bit for bit what the project recorded before the redesign: 75 seconds of bowling and 90 seconds of a jam, its repair and a service round, with 993 moving bodies, every contact, every fault and the logs of the four controllers.
- The full game suite has no test that is worse than before the project.

## Consequences
- The simulation needs 9.2% fewer instructions for the same 50 seconds.
- Whoever adds a rule that depends on the reading of another switch has to count those writes too. `test_no_rule_reads_a_switch` fails when somebody does.
- The rest of a tick's time is spent in code that the brief protects: the contact and force scripts of the pins, belts and links, and the physics engine. The report of Milestone 12 lists them as findings.
