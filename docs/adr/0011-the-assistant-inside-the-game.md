# ADR 0011: The assistant inside the game

- Status: accepted (2026-12-24)
- Approval: Kyle's brief of 2026-12-23 asks for a native Godot panel with streamed answers, citations that open, lane and part selection, and an approved list of actions. The AI must never touch a machine.
- Code: `godot/scripts/assistant/` (`chat_client.gd`, `event_stream.gd`, `assistant_stream.gd`, `assistant_actions.gd`), `godot/scripts/ui/assistant_panel.gd`, `godot/scripts/ui/assistant/`
- Tests: `godot/tests/game/test_chat_client.gd`, `test_answer_stream.gd`, `test_chat_panel.gd`, with a small web server of their own (`fake_backend.gd`)

## Context
The game already had an assistant: one question, one answer, from the backend's basic route or from the game's own data (ADR 0002). It works without a network, and four test files with 57 tests rest on it. The new service (ADR 0010) streams checked statements with their sources, remembers a conversation and knows the history of all four lanes, but it may be missing at any time.

## Decision

### 1. Two ways to an answer, in one panel
While the link to the backend stands, a question goes to the full assistant. If that fails before its first statement, the basic assistant gets the same question. Once a statement stands on the screen, nobody else answers it: the broken answer stays and says that it is not complete. A backend that is crowded is asked again by the player instead. The basic assistant keeps its files, its validator and its tests.

### 2. The stream is read in the frame, never in the physics step
Godot's `HTTPRequest` hands over an answer only when it is complete, so the stream uses `HTTPClient`, polled in `_process`. Nothing blocks: connecting, waiting and reading are steps with a time limit each. The node keeps working while the machines are paused, so a paused machine can be asked about.

### 3. A service log, not a chat
An answer is an entry in a log. Every statement has a stamp for its source: MANUAL, LIVE, RECORD, INFERRED, NOT FOUND, and a few rarer ones such as SIMULATOR for the simulator's own data. The printed page stands under it as a link. This makes the difference between a documented fact and a conclusion visible in every line, without reading a legend.

Text from the backend never becomes markup. It is escaped first, and only emphasis, lists and links to known manuals are built from it.

### 4. An action is a name that is looked up
Ten names stand in a closed table with the kind of each argument. The game checks the name, the arguments, the part, the lane, the page and the assistance level again, whatever the backend has checked. Nothing is evaluated.

An action runs by itself only if the player's own question asked for it ("show me the sweep motor"). Otherwise it is a button. Each one records how to undo itself, and undoing leaves alone what the player has changed since. No action can reach a machine: they call the workstation, the highlight service and the page viewer, and a test compares the state of all four machines before and after. How a question comes to such an action is told in ADR 0012.

### 5. The level decides what is sent and what stays readable
The snapshot is filtered for the assistance level before it leaves the game. A change of the level, the reveal switch or the session drops an answer on its way and begins a new conversation, because the old one may hold what the new level hides. For the same reason an earlier conversation opens only on the level and in the session it was held in.

### 6. A question says what it is about
It carries the lane, the plain name of the part and the session under which this game sends its readings. The session matters as soon as two games use one backend: without it, the records of one were told next to the readings of the other.

### 7. Typing belongs to the question
While the field has the keyboard, the panel is a modal of `UiRoot`, like every other panel with a text field, so no key moves the player or a machine. Sending, Esc and closing give back exactly the state of before, with the captured mouse too. The panel itself is not modal: the player can go on bowling beside it.

### 8. A page opens in words
A citation opens what the library has stored of the page, with the cited entry at the top and a mark beside it, and can be leafed through. The entry is found by the library's own heading. Where the game's data cites the page in other words, the entry with most of the sentence's rarer words comes to the top, without a mark. A backend test holds the wording of both sides together, because a first version compared the wrong fields and always opened at the top. The manuals themselves are not in the repo and are not shown as pictures, so drawings are missing, and the viewer says so.

## Consequences
- Two assistants live side by side. The older one costs nothing while it is not asked, and the game stays complete without a backend.
- `data/schemas/ai_response.schema.json` describes the basic route only. The names of the ten actions stand in `assistant_actions.gd` and in `backend/orchestrator/actions.py`, and a backend test compares the two lists. A schema for the new route would be a change to a contract file, which needs Kyle's word.
- The link to the backend is the one of the telemetry. With `BOWLINGSIM_TELEMETRY=0` there is none, and only the basic assistant answers.
- Conversations of earlier runs stay in the database and can be read over the API. The panel offers only those of this run.
