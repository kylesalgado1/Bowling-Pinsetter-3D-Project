# Milestone 11: ask to be shown

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. Language model: `qwen3:30b` on this computer. Gemini is built in and has never been asked, because there is no key here.

## The result first

"Can you show me where the affected sensor is?" now marks the switch on the machine **before the first word of the answer appears**. The assistant can show ten things and nothing else. None of them can reach a machine, and each can be taken back.

![The affected sensor, marked on the machine](images/m11_affected_sensor.jpg)

Lane 1 has stopped with J1. The ring, the name and the distance stand on the jam switch TS1, and the label tells that it is closed. The line "On screen" in the panel lists what is shown. A click on an entry takes it back.

## The ten things

| You ask | The game does | Its name in the registry |
|---|---|---|
| Where is the sweep motor on lane 2? | Outlines the part and writes its name and distance beside it | `highlight_component` |
| Show me switch G on lane 3 | The same, with the reading of the switch | `highlight_sensor` |
| Show me the information card of the sweep motor | Opens the card of the part | `show_component_information` |
| Open the dashboard of lane 3 | Opens the instrument with the live readings | `open_lane_dashboard` |
| Show me the fault history of lane 1 | Opens the log of the stops, of earlier sessions too | `show_fault_history` |
| Open the manual page for J1 | Opens page 52 of the Operation Manual at the entry | `open_manual_reference` |
| Show me the activity of switch SM over time | Shows when the switch was closed, with its line marked | `show_sensor_timeline` |
| Show the machine cycle of lane 2 as a timeline | Draws the cycle that runs now, over the ones before | `show_cycle_timeline` |
| Show me the possible causes on the machine | Outlines what the simulator already suspects | `show_diagnostic_overlay` |
| Clear all highlights | Removes the marks | `clear_highlights` |

I asked exactly these ten in the made-up bowling centre, and each did what stands beside it. The cycle and the possible causes are my additions to the list of eight functions in the brief, because the brief names both among its examples.

![Four of the instruments](images/m11_instruments.jpg)

If the part is out of sight or behind an open instrument, an arrow shows the way. One message may order several things, each on its own lane:

![Ten pin holders of lane 2 and a switch over time](images/m11_two_orders.jpg)

An answer to a question that orders nothing gets a button instead, such as "Possible causes on lane 1" under "Why did lane 1 stop?". Nothing opens unless you press it.

What cannot be shown is told. "Show me switch Q" gets "No part here is known as "switch Q", so nothing is shown". Nothing else is marked in its place, not even the part you spoke of before.

## Why it cannot do harm

| The AI must never | What prevents it |
|---|---|
| Run GDScript or commands of the operating system | An action is one of ten names in a table. Its arguments are looked up in lists of parts, switches, lanes and pages. Nothing is evaluated |
| Change physics, collision shapes, moving parts, controllers or time, reset a machine, switch off a safety device | No such action exists. The ten call the outline, the instruments, the card and the page viewer, and read the state of the machines |
| Give repair instructions that are not verified | Actions carry no text of the model. The game writes every label itself |

The backend checks each action, and the game checks it again. Two proofs are part of the project now:

- **4,000 random and hostile requests** were sent to the game. The state of all four machines was the same before and after.
- **About 2,000 actions were shown and taken back during the recorded simulation.** The recording is bit for bit the one without the assistant.

At the Expert level the game gives no hints. It marks only what you name, and the switch of the displayed code when you ask for it. A test lets a model ask for each thing at each level and finds nothing given away.

## How well requests are understood

Requests are read by rules, so they work without a language model. Two sets were written by the local model and run once each, before I looked at them:

| Kind of request | First set: shown, of the valid ones | Second set: shown / as a button / nothing |
|---|---|---|
| Part | 3 of 8 | 7 / 0 / 1 |
| Switch or sensor | 5 of 8 | 3 / 3 / 2 |
| The affected sensor | 4 of 4 | 0 / 0 / 8 |
| Information card | 2 of 7 | 0 / 0 / 8 |
| Lane instruments | 7 of 8 | 2 / 2 / 4 |
| Past stops | 0 of 8 | 5 / 0 / 1 |
| Manual page | 3 of 8 | 4 / 0 / 4 |
| Switch over time | none valid | 6 / 0 / 2 |
| Machine cycle | 3 of 8 | 8 / 0 / 0 |
| Possible causes | none valid | 1 / 4 / 3 |
| Clear the marks | 8 of 8 | 7 / 0 / 1 |
| Asks for nothing to be shown | 8 of 8 left alone | 8 of 8 left alone |

**About half are shown at once.** After the first set I repaired what had failed, and the second set came out no better. Its texts resemble each other within a kind, so each line of it tests roughly one wording, and I give no total for it. All requests are in [m11_unseen_requests.json](data/m11_unseen_requests.json).

More rules would not have helped, so the language model now reads what the rules do not understand. It picks one thing from a closed list and names no part, lane or page. Its choice is shown at once only where the rules already see an order. Otherwise it becomes a button. On the first set, with the rules as they were, the wanted thing was shown or offered in 73 of 75 cases instead of 52. **That is not a measure:** I had seen the set, and the same model had written it. The measure belongs to Milestone 12, with new requests from another source.

In 8 of the 75 something else was shown at once too, with and without the model.

## Completion report

1. **Implemented.** The ten actions with their checks in the backend and in the game, names and arrows on marked parts, the list "On screen" with a way back for each entry, the history of a switch and of the cycle, the log over earlier sessions, orders read by rules, and the model as a second reader.
2. **Files.** New: `wish.py`, `wanted.py` in `backend/orchestrator/` with `test_wishes.py` and `test_wanted.py`. In the game `part_names.gd`, `part_labels.gd`, `shown_strip.gd`, `stop_list.gd`, `test_assistant_actions.gd`, `test_assistant_views.gd` and `tools/assistant_marks.gd`. [ADR 0012](../adr/0012-how-a-question-puts-something-on-the-screen.md). Changed: `actions.py`, `gather.py`, `prompt.py`, `question.py`, `service.py`, `subject.py` in the backend, `offline.py` and `offline_assistant.gd` of the simple assistant, `assistant_actions.gd`, `assistant_stream.gd`, `answer_log.gd`, `assistant_panel.gd`, `ui_root.gd`, `ink.gd`, six files of the instruments, and the picture, benchmark and recording tools. In `machine_markers.gd` I split two functions so that the names can share them. The mechanic's own yellow markers look as before.
3. **Why this way.** An order is carried out before the answer is written, because somebody who asks to be shown something wants to see it first. The model may name a thing, but never a part or a page, so its mistakes stay small. The nine decisions are in ADR 0012.
4. **Performance.** Other programs share this computer, and the same version gave between 48 and 90 frames per second in separate runs. So I measured in pairs within one run: a few seconds without the assistant, a few seconds with it, and so on.

   | Loss of frame rate, medium preset | Machines at rest | Four machines cycling |
   |---|---|---|
   | The assistant answers one question after the other | 3.5% (6.6 to 1.2) | 3.7% (9.1 to -1.4) |
   | The most I could put on the screen: an answer, two instruments and 18 marked parts | 5.8% (8.3 to -4.6) | 14.1% (27.5 to 3.1) |

   These are medians of 28 pairs at rest and 8 with four machines. In brackets stands their middle half, and a negative value means that the pair ran faster with the assistant. **In normal use the median lies below the target of 5%, in the extreme case it does not.** The spread is wide: other programs and some of my own tests ran at the same time. I measure all four values again in Milestone 12 with none of mine running.

   The work of the processor for each frame does not depend on other programs. It grows by 1.2 to 1.5% while the assistant answers and by 3.0 to 3.2% with everything on the screen. It was worse at first, 4.6 to 5.7%, because labels were drawn anew in every frame and the dials in hundreds of pieces. Now they are drawn from stored pictures and only when something has changed.

   With nothing shown, the game does 0.07 to 0.3% more work than after Milestone 10. With everything shown it uses about 1,050 MB of memory instead of about 1,000 MB.
5. **Tests.** All 523 backend and contract tests pass, four of them written for Milestone 12 already, and so do the 8 with the real game, service and database.

   The full game suite has 1,211 tests: 1,114 pass, 90 fail and 7 pass only when run alone. Before the project 92 failed. **One test is worse than before the project, the same one as in Milestone 10:** `test_fault_to_resume_through_player_input_backend_on`. It fails when it runs alone, on the original version too. When its whole file runs, it passes and other tests of the file fail instead: two on the original and one on the new version, the same in two runs of each. The first thing that fails in it is the machine's cycle after the first ball, before the assistant is asked.

   After that run I changed how labels and dials are drawn, and repeated the ten test files that touch them. Nothing new failed.
6. **Physics preserved.** The recorded simulation (75 seconds, 2,033 bodies, four machines) is bit for bit the same as before the project, in both loading orders, without the assistant and while it shows and takes back things all the time. No file of the physics, the controllers or the machine logic was touched.
7. **Limits.**
   - Without a language model about half of the unusual requests open nothing. They are answered in words.
   - Gemini is unmeasured.
   - "The belt from the drive motor to the distributor shafts" marks the whole distributor and not the belt.
   - The mechanic's own yellow marker can lie behind the open panel of the assistant.
8. **Unrelated issues.** None new.
9. **Next.** Milestone 12: a new set of more than 100 questions, the failure tests, the slowest frames, and the reports on architecture, performance and AI quality.
