# Architecture

BowlingSim2027 is a bowling centre with four Brunswick GS-Series pinsetters, simulated in Godot. Since December 2026 an assistant can answer questions about the machines, the manuals and the past, and show things in the hall. This page tells how the parts fit together and what keeps the assistant away from the machines.

```mermaid
flowchart TD
    subgraph game["The game: one program, works alone"]
        sim["Godot 3D simulator<br/>scenes, player, repairs (GDScript)"]
        physics["Mechanics and contacts<br/>C++20 extension and Jolt, 120 Hz"]
        control["Lane controllers and watchdogs<br/>Rust extension"]
        ui["Workstation and chatbot<br/>ten instruments (GDScript)"]
        tele["Telemetry recorder and client<br/>bounded queue, own thread"]
        sim <--> physics
        sim <--> control
        sim -- "signals, read only" --> tele
        ui -- "marks, instruments, pages" --> sim
    end
    subgraph service["The backend: optional, a program of its own (Python, FastAPI)"]
        api["Routes and guards<br/>backend/api"]
        live["Live picture of four lanes<br/>backend/telemetry"]
        orch["Orchestrator<br/>reads the question, gathers evidence"]
        sql["SQL retrieval<br/>13 fixed queries, read only"]
        rag["RAG retrieval<br/>words, meaning, names"]
        ground["Grounded context<br/>numbered pieces of evidence"]
        model["Claude or Gemini<br/>writes the draft"]
        check["Response validation<br/>every statement, every action"]
        docs["Document processing<br/>page, section, table"]
    end
    subgraph store["PostgreSQL 18 with pgvector: optional"]
        hist[("History<br/>sessions, stops, cycles, contacts")]
        lib[("Library<br/>1,088 passages with vectors")]
    end
    manuals["Four official Brunswick manuals<br/>PDF, checked by sha256"]

    tele -- "batches, once a second" --> api
    ui -- "question, filtered snapshot" --> api
    api --> live
    api --> orch
    api -- "own writer thread" --> hist
    orch --> sql --> hist
    orch --> rag --> lib
    orch --> live
    manuals --> docs --> lib
    sql --> ground
    rag --> ground
    live --> ground
    ground --> model --> check
    check -- "checked statements and actions" --> ui
```

The assistant changes nothing in the simulation, the C++ mechanics, the Rust controllers or their timing: a recording made while it shows things is bit for bit the one made without it. Everything on the right of the telemetry arrow can be missing, and the game goes on.

## The parts

| Part | Where | Runs in | May it change a machine? |
|---|---|---|---|
| Simulator: scenes, player, repairs, scoring | `godot/scripts/{core,game,bowling,mechanics,player}` | The game, 120 physics ticks a second | It is the machine |
| Mechanics and contact models | `native/physics` (C++20), Jolt | The physics tick | It is the machine |
| Lane controller, watchdogs, diagnostics | `native/src` (Rust), `godot/scripts/core` | The physics tick | It is the machine |
| Look of the hall, light, graphics presets | `godot/scripts/game` (`surface_library`, `center_lighting`, `center_fitout`, `render_budget`), `godot/shaders`, `godot/materials` | Drawing | No. No collision shape, body or joint was added |
| Workstation: ten instruments | `godot/scripts/ui/workstation` | Drawing | No, it reads |
| Telemetry recorder and client | `godot/scripts/telemetry` | Recorder in the game, client in its own thread | No, it listens to signals that were there before |
| Chatbot and its actions | `godot/scripts/assistant`, `godot/scripts/ui/assistant` | The game, network in its own thread | No. Ten actions that mark, open or clear something on the screen |
| Backend | `backend/` | A process of its own | No. It has no route or message that could |
| Database | `docker-compose.yml`, `backend/db` | A container | No |

## Three clocks that never wait for each other

1. **The physics tick**, 120 times a second in the game. Nothing in it reads a file, a socket or a database.
2. **The telemetry.** The recorder writes entries to a queue that holds at most 4,096. A thread sends them once a second. When the backend is away it tries again after 0.5 to 15 seconds, and when the queue is full the oldest entries go first and are counted.
3. **The backend.** It answers the game as soon as a batch is checked. Its own thread writes to PostgreSQL. When the database is away, up to 20,000 entries wait.

[ADR 0008](adr/0008-the-history-lives-in-postgresql.md) has the reasons and the numbers.

## The way of a question

1. **The game** sends the words, the lane where the player stands, the selected part and a snapshot. The snapshot has passed the filter of the level, so what a level hides is never sent ([ADR 0004](adr/0004-context-snapshot-and-value-domains.md)).
2. **Reading** (`question.py`, `subject.py`, `wish.py`). Rules find lanes, codes, parts, periods and orders to show something. What stays open is asked back or filled in from the conversation.
3. **Showing.** What the message orders to be shown is checked and sent first, before any model is asked ([ADR 0012](adr/0012-how-a-question-puts-something-on-the-screen.md)).
4. **Gathering** (`gather.py`, `look_up.py`). The manuals are searched and queries are chosen by rules. A model may then ask for more before it answers: pages, searches, the 13 fixed queries and live readings, by name and at most twice ([ADR 0014](adr/0014-claude-answers-or-looks-things-up.md)). It never writes SQL.
5. **Writing.** The model gets numbered pieces of evidence and a list of what stands on which page, and answers in a fixed JSON form. Each statement says what it is and which pieces it rests on.
6. **Checking** (`checks.py`). Every number, code, part, lane and page of a statement has to be in its pieces. A statement that fails is dropped. The model may write one of the first ones once more, and the application never changes a word itself ([ADR 0010](adr/0010-how-the-assistant-answers.md)).
7. **The game** checks every action again and draws the statements with their stamps.

Without a model, steps 1 to 4 still work and the matching records and pages are shown as they are. Without the backend, the older assistant answers from `data/`.

## What keeps the assistant harmless

| Rule of the brief | How it is kept | Where it is tested |
|---|---|---|
| Never change a machine, clear an error, override safety | No route, message or action for it exists. An order to do so is declined | `test_no_action_reaches_a_machine`, `test_chat_hidden`, the recordings with the assistant at work |
| Never run code or commands | An action is one of ten names. Arguments are looked up in lists. Nothing is evaluated | `test_wishes`, `test_assistant_actions` |
| Read-only database, limited, with a time limit | Role `bowlingsim_reader`: read-only transactions, 16 views of the schema `assistant`, 2 seconds, row limits, checked parameters | `test_database`, `test_intelligence` |
| No invented source | Citations are places of stored passages, looked up again after writing | `test_statements`, `backend/evaluation/answers.py` |
| Key only on the backend | `.env` on the computer of the backend. The game knows an address and no key | `test_deployment`, `test_providers` |
| Hidden causes stay hidden | Filtered in the game, and again in the backend by a fence for each level | `test_chat_hidden`, `test_hidden_info` |

## When something is away

| Away | What still works | What the player reads |
|---|---|---|
| Claude or Gemini, or the internet | Everything but the wording: records and pages are shown themselves. After a failed connection the language model is left alone for 15 seconds | "The language model did not answer. These are the matching records and pages themselves." |
| PostgreSQL | The present state of the lanes. Entries wait for its return | "The recorded history cannot be reached, so nothing about the past can be looked up." |
| The manuals | Live state, history, and the meaning of a code from the game's own checked list | "No manual is loaded, so no page can be searched or opened." |
| The backend | The whole game, and the first assistant with the data in the game | The panel says that the full assistant is not there |
| Fresh telemetry | Everything, with a warning | "The live readings are old. The game may be closed or paused." |

`tests/integration/test_failures.py` causes each of these with the real game and compares its recording, bit for bit, with an undisturbed one.

## Decisions

| ADR | About |
|---|---|
| [0002](adr/0002-ai-boundary.md) | The boundary around the first assistant |
| [0003](adr/0003-core-layering.md), [0005](adr/0005-timers-driven-parts-and-the-lane-pair.md), [0006](adr/0006-gsx-safety-power-controller.md) | The machine itself |
| [0007](adr/0007-the-next-rack-waits-above-the-table.md) | The next ten pins wait above the table |
| [0008](adr/0008-the-history-lives-in-postgresql.md) | History in PostgreSQL |
| [0009](adr/0009-how-the-manuals-are-searched.md) | Search in the manuals |
| [0010](adr/0010-how-the-assistant-answers.md) | How an answer is written and checked |
| [0011](adr/0011-the-assistant-inside-the-game.md) | The assistant in the game |
| [0012](adr/0012-how-a-question-puts-something-on-the-screen.md) | Orders to show something |
| [0013](adr/0013-switch-readings-are-remembered-between-changes.md) | The one change inside the sensor code |
| [0014](adr/0014-claude-answers-or-looks-things-up.md) | Claude writes the answers and may look things up first |
| [0015](adr/0015-the-belts-carry-every-pin.md) | The belts carry every pin over the table, without barriers |
| [0016](adr/0016-a-stuck-pin-stops-the-elevator.md) | A pin stuck underneath or at the top stops the elevator (EJ) |
| [0017](adr/0017-a-button-for-each-cause.md) | Mechanic Training has a button for each cause of a code |

The contracts between the parts are in [ASSET_CONTRACT.md](ASSET_CONTRACT.md), [EVENTS.md](EVENTS.md), [MACHINE_STATES.md](MACHINE_STATES.md) and `data/schemas/`. [API.md](API.md) describes the routes and [DEPLOYMENT.md](DEPLOYMENT.md) how to start everything.
