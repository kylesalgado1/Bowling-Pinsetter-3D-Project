# Milestone 10: the assistant inside the game

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. Language model: `qwen3:30b` on this computer. **Gemini is built in and has never been asked**, because there is no key here.

## The result first

The assistant of Milestone 9 can now be asked inside the game, while the machines run. **F1 or 9 opens it.** Every sentence carries a stamp that tells where it comes from, and a click on the stamp opens the page of the manual.

![An answer beside the machine that has stopped](images/m10_answer_in_the_hall.jpg)

| Stamp | Meaning |
|---|---|
| MANUAL | Stands in a Brunswick manual. The page is under the stamp |
| LIVE | Read from the machine now |
| RECORD | Recorded in this simulation earlier |
| INFERRED | The assistant's own conclusion |
| NOT FOUND | Neither the manuals nor the records tell it |
| BASIC | From the simple assistant that the game had before |

It is drawn as a service log and not as a chat with bubbles, so that a fact and a conclusion never look the same.

![Four views of the panel](images/m10_panel.jpg)

## What it can do

| Asked for in the brief | How it works here |
|---|---|
| Collapsible panel on the right, own shortcut | F1 or 9. Another key can be chosen in Set-up (0) |
| Streaming | Sentence by sentence, each one after its check |
| History, new and clear | The conversations of this run can be opened again. Clear asks first and deletes the stored copy too |
| Auto-scroll | Stays at the question. A button "Latest" appears when more has arrived below |
| Copy, suggested questions, loading and connection status | Under each answer, above the field, and in the head of the panel |
| Lane and part | Four lane buttons with their state, or HERE for the lane where you stand. Parts can be searched, or clicked in the hall |
| Clickable citations | Open the page at the cited entry, with a mark beside it. You can leaf through the manual |
| Size | Letters in steps, and the panel can be pulled wider |
| Error recovery | Without a backend the basic assistant takes over. An answer that breaks off stays and says that it is not complete |

Typing never moves the player and never operates a machine. Closing the panel gives back exactly the state of before, also the captured mouse. The machines keep running, and a paused simulation can be asked about too.

## The seven questions of the brief

Asked in one conversation in the real game, with lane 1 stopped by J1 and the switch TS1 selected:

| Question | Answer | Verdict |
|---|---|---|
| What is this? | Jam switch TS1 of the setting table, with its purpose from the manual | right |
| What does this component do? | The same | right |
| Is this sensor working? | Closed, and it has changed once. It does not say what follows from that | partly |
| What caused this error? | The three causes the manual names. It does not betray which one it is | right |
| Has this happened before? | Ten stops with J1 on lane 1. That agrees with the database, but it counts the present stop too and does not say so | partly |
| Why isn't it moving? | Stopped by the controller with J1, TS1 is closed | right |
| Show me the relevant manual section. | Opens page 52 at the entry on J1 | right |

Five are right and two partly right. All answers are in `m10_example_questions.json`, which is not in the repository because the answers quote the manuals. These seven are the brief's own examples and no measure for other questions. The measure is still the one of Milestone 9: 53% right on 80 unseen questions with the local model.

## Completion report

1. **Implemented.** Everything in the two tables above. An action that the assistant proposes, such as marking a part or opening an instrument, is checked by the game and can be taken back. Milestone 11 builds on that.
2. **Files.** New: 4 scripts in `godot/scripts/assistant/`, 10 in `godot/scripts/ui/assistant/`, `key_button.gd`, three test files with a small web server, [ADR 0011](../adr/0011-the-assistant-inside-the-game.md). Changed: `assistant_panel.gd` (rebuilt around the old basic assistant), `assistant_client.gd`, `assistant_command_runner.gd`, `bowling_center.gd`, `config.gd`, `workstation.gd`, `setup_panel.gd`, `ui_theme.gd`, the picture and benchmark tools. In the backend: `live.py`, `service.py`, `memory.py`, `chat.py`, `search.py`, `library.py` and their tests.
3. **Why this way.** Godot's `HTTPRequest` delivers an answer only when it is complete, so streaming needed a client of its own. It reads in the drawing frame and never in the physics step. The old assistant was kept because the game must stay complete without a backend. The eight decisions are in ADR 0011.
4. **Performance.**

   | Medium preset, middle value of 3 to 4 runs | Panel closed | Panel open | One answer after the other |
   |---|---|---|---|
   | Frames per second at rest | 121 | 119 | 119 |
   | Slowest 1% at rest | 75 | 75 | 76 |
   | Four machines cycling | 61 | 61 | 61 |
   | Slowest 1% then | 7 | 8 | 8 |
   | Memory | 984 MB | 989 MB | 990 MB |

   Two runs of the same setting differ by about 5% at rest. With four machines cycling they differ much more, from 34 to 65 frames per second, because other programs were running too. No cost of the panel can be seen within that. The target for Milestone 12 is less than 5%. At first a growing answer was drawn anew in every frame. Now its letters appear 30 times per second. For this table a small stand-in sent the answers, because the language model would have used the same graphics chip.

5. **Tests.** 49 new tests for the panel, the stream and the actions. All 473 backend and contract tests pass, and so do the 8 with the real game, service and database.

   The full game suite has 1,187 tests: 1,090 pass, 90 fail and 7 pass only when run alone. Before the project 92 failed. **One test is worse than in the recorded run before the project:** `test_fault_to_resume_through_player_input_backend_on`, which plays a whole fault and repair. It fails after the first ball, because the machine does not finish its cycle, and before the assistant is asked anything. I repeated it on the original game and on the new one. On its own it fails 5 of 5 times on both. Together with the other tests of its script it passes 3 of 3 times on both. So its result depends on what ran before it, and that was already so. I did not repair it.

   Four other tests pass only at the second try since Milestone 3, because the waiting rack changed the order in which the pins are loaded. For three of them I checked this three times with either order. Five went the other way, and I did not examine why.
6. **Physics preserved.** The recorded simulation (75 seconds, 2,033 bodies, four machines) is bit for bit the same as before, in the original loading order and with the waiting rack that Kyle asked for. No file of the physics, the controllers or the machine logic was touched.
7. **Limits.** Gemini is unmeasured. A mark always appears on the lane that is chosen in the panel, even when the question names another lane. Milestone 11 repairs that. The page viewer shows words and no drawings, because the manuals are kept out of the project folder. Conversations of earlier runs stay in the database and can only be read through the service. The slowest frames with four machines at once are still slow (about 8 per second). That comes from the physics, not from the panel, and is work for Milestone 12.
8. **Unrelated issues.** None new.
9. **Next.** Milestone 11: labels on the marked parts in the hall, the history of a switch, a list of everything that the assistant shows with one button to take it back, and proof that no action can reach a machine.

To try it with the local model, start the service and then the game:

```bash
BOWLINGSIM_LOCAL_MODEL=qwen3:30b .venv/bin/python -m uvicorn backend.api.app:app --port 8765
```
