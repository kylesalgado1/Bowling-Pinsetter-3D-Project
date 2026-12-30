# ADR 0012: How a question puts something on the screen

- Status: accepted (2026-12-24)
- Approval: Kyle's brief of 2026-12-23 asks for a restricted set of visual actions that the application validates before it runs them, that can be undone, and that never touch a machine.
- Code: `backend/orchestrator/` (`wish.py`, `wanted.py`, `actions.py`), `godot/scripts/assistant/assistant_actions.gd`, `godot/scripts/ui/assistant/` (`part_labels.gd`, `shown_strip.gd`), `godot/scripts/ui/workstation/` (`lane_figures.gd`, `switches_panel.gd`, `cycle_panel.gd`, `history_panel.gd`, `stop_list.gd`)
- Tests: `backend/tests/test_wishes.py`, `test_wordings.py`, `test_wanted.py`, `godot/tests/game/test_assistant_actions.gd`, `test_assistant_views.gd`

## Context
"Can you show me where the affected sensor is?" At first the language model proposed an action at the end of its answer (ADR 0010, 0011). That came after four to eight seconds, sometimes not at all, and never without a model. A technician who asks to be shown something wants to see it, not to read about it first.

## Decision

### 1. Ten names, and the application looks them up
The brief names eight actions. `show_cycle_timeline` and `show_diagnostic_overlay` come from its list of examples. A part or a sensor may carry a lane, because the same switch exists on four machines. The table stands in the backend and in the game, and a test compares the two. Nothing is evaluated, and anything that is not in the table is refused.

### 2. An order is read apart from the answer
`wish.py` reads by rules what a message wants to see. The application then fills in the part, the lane and the page, checks the result, and shows it before the first word of the answer. This works without a language model.

"The affected sensor" is the contact that the error code on the display itself names. If the player's own machine runs and another one has stopped, the stopped one is meant.

### 3. The model may name the thing, never the action
Rules do not hold every wording. Two sets of requests that the author had not written showed it: about half of them were read at once, and mending the rules after the first set did not make the second better. So `wanted.py` lets the model read the message where the rules find nothing. It answers with one name from a closed list, such as "past errors" or "the switch behind the error". It names no part, lane or page, and what comes of it passes the same checks.

- Where the rules see an order and cannot tell what is ordered, the thing is shown at once.
- Where they see no order, it becomes a button under the answer. The model alone sees orders in questions that only want words, about one time in seven.
- A page that only the model sees is never opened by itself, because the rules know every word for a manual.
- A model that has just failed is not asked again.

### 4. At once only on order, otherwise a button
An answer that orders nothing gets one button for what it is about. An action that was ordered is only ever shown, never switched off by asking twice.

### 5. What cannot be shown is told
A lane without an error code has no affected sensor, and nobody knows a "switch Q". The notice `not_shown` says so. Nothing else is opened in its place, and the name is never taken for another word for the part spoken of before (`called` in `wish.py`, `may_mean` in `subject.py`).

An instrument shows one lane at a time. Whoever asks for the readings of two lanes is asked to name one. When one message orders several things, each half keeps the lane that it names: "mark the pin holders of lane 2 and open the readings of lane 3".

### 6. The level counts
At Expert the game marks only the parts that the player names, or the contact of the displayed code when the player asks for it. There are no possible causes and no button that gives a hint. The application checks this, whatever the model says, and a test lets a model ask for every thing on every level.

### 7. Everything can be taken back, in any order
Each action remembers how the screen was. A line "On screen" in the panel lists what is shown, and each entry can be taken back alone or all together. What the player has changed since stays as it is. Marks go when the case closes, as they did before.

### 8. A mark has a name and a way to it
The outline alone says little on a machine with 312 parts. `PartLabels` writes the lane, the part, the reading of a contact and the distance beside it. If the part is out of sight or behind an open instrument, an arrow shows the way. Ten parts of a kind get one name. This layer lies under every panel and takes no click.

The names follow the camera, so they must cost little. The layer is drawn again only when something in its picture has changed: the view, a reading, a mark or a panel in front of it. The ring around a place is a stored picture (`Ink.sight`), and all the grounds are drawn before all the words, because the graphics chip starts a new order at each change between the two. The instruments write their words last for the same reason.

### 9. Nothing reaches a machine
The actions call the highlight service, the instruments, the information card and the page viewer. The state of the machines is only read, through the snapshot that the level allows. Two proofs are part of the tools:

- `trace_simulation.tscn -- --assistant` shows and takes back all ten actions on all four lanes during a recorded run. The result is bit for bit the one without the assistant.
- `test_no_action_reaches_a_machine` sends 4,000 random and hostile requests and compares the whole state of the four machines before and after.

## Consequences
- An ordinary request costs no time. An unusual one costs one short call of the model, about 0.3 seconds with `qwen3:30b`.
- Without a model, an unusual request is answered in words and nothing opens.
- The rules were read against both sets, so these can no longer measure them. The next measurement needs new requests, written by a rule that does not hand the writer the words of the brief.
- `data/schemas/ai_response.schema.json` still describes the older route with its own commands. A schema for the ten actions would be a new contract file, which needs Kyle's word.
