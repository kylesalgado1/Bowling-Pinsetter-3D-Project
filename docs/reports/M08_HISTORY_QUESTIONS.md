# Milestone 8: questions about the machines' history

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. PostgreSQL 18 in the container of milestone 5. Language model: `qwen3:30b` on this computer, because there is no Gemini key here.

## What it does

A technician asks in everyday words, and the answer comes out of the recorded history of the four lanes. The assistant never writes SQL. It can only choose among 13 queries that are fixed in the code:

| Asked about | Queries |
|---|---|
| Stops and error codes | the newest stops, how many per lane and code, which codes come back |
| What led to a stop | every contact, motor and state in the seconds before it, what each switch did, and how it stood at the stop |
| Service | repair steps, restart tests and their results |
| Performance | cycle times, time in service, stops per 100 cycles, repair times, motor starts and running time |
| The recording itself | the log in order of time, the last known state, from when to when there are records |

Each query has checked parameters and a limit of 200 rows. The database role behind it can only read 16 approved views, and any query is cut off after two seconds. Lane, error code, part and period are read from the question by the program, not by the language model, because the model made up codes and parts when it was allowed to fill them in.

## The ten questions from the brief

Asked on the final code. The history is a made-up month with 7 sessions, 28,230 entries and 139 stops, so that every right answer is known.

| Question | Answer |
|---|---|
| Why did Lane 03 stop? | Error code 70 at 15:29:37, what the code means and its possible causes, from page 50 of the operation manual |
| Which sensor failed to activate? | **Partly.** Code 01 stopped lane 2, and it comes when pin holder switch 1 is open. That is the simulator's rule for the code. The made-up month holds no reading of this switch, and the answer says that the records do not name the sensor |
| How many errors occurred on Lane 02? | 61 stops, 54 with code 75 and 7 with code 01 |
| Which pinsetter has the most recurring faults? | Lane 2 with 61 stops, then lanes 1, 3 and 4 with 47, 24 and 7 |
| What happened before the machine stopped? | **Partly.** The motors and switches of the last four seconds with their times, in order. The sentence about the start of the sweep was wrong and was left out |
| When was the sweep motor last serviced? | No repair step on it is recorded in the 7 sessions |
| Which lane has the longest average cycle time? | Lane 2 with 9.9 seconds |
| Compare the reliability of Lane 01 and Lane 04 | 9.7 against 1.1 stops per 100 cycles, 72.6% against 92.6% of the time in service |
| Show the last ten errors | All ten with lane, code and time |
| Has this error occurred before? (code 75) | 59 times, 54 on lane 2 and 5 on lane 1, between 27 November and 23 December |

Eight of ten are right and two are partly right. These questions were used while the service was built, so they show what it does and not how good it is. The full answers are in [m08_example_questions.json](data/m08_example_questions.json).

## How good it is

The target was 95% correct. It has three possible meanings, and only the first one is met.

| Measured | Result |
|---|---|
| **The queries return the right rows** | **520 of 520** |
| A fitting query is chosen for an unseen question | 56 of 64 (88%), or 44 of 64 (69%) by word rules alone |
| **The whole answer to an unseen question is right** | **31 of 64 (48%)**, and 17 more (27%) partly right |

- **Queries.** The same 520 requests were worked out a second time in plain Python, without SQL, and compared row by row. To see whether this comparison notices mistakes, 13 queries were spoiled on purpose. All 13 were noticed. Half of the queries take under 1.5 ms, and 95% take under 4 ms.
- **Unseen questions.** 64 questions were invented by the language model for eight kinds of people, kept apart, and asked once. I read every answer next to the data. I also built the service, so this is not a blind test.
- **What goes wrong.** Typical wrong answers tell something true about a neighbouring question: all sessions where the question says 8 to 10 in the morning, the latest start of a motor where it asks for the first one after a repair, or an average where one single cycle is meant. All 33 are listed with their reasons in [m08_unseen_questions.json](data/m08_unseen_questions.json).

Afterwards I closed general gaps, such as clock times, rankings and lists that were cut short. The 64 questions cannot measure that any more. The next fresh measurement is part of the [report on milestone 9](M09_ASSISTANT_ANSWERS.md): 14 other questions about the history gave 7 right, 4 partly and 3 wrong, and 4 comparisons of lanes were all partly right.

## Completion report

1. **Implemented.** The 13 queries with checked parameters, reading of lanes, codes, parts and periods, follow-up questions such as "and lane 4?", rows turned into sentences with totals and rankings worked out by the program, and a test bench with a made-up month.
2. **Files.** New: `backend/intelligence/queries.py`; `question.py`, `subject.py`, `period.py`, `choose.py`, `gather.py` and `wordings.py` in `backend/orchestrator/`; `world.py`, `centre.py`, `history.py` and five question sets in `backend/evaluation/`; `test_intelligence.py`, `test_questions.py` and `test_wordings.py` in `backend/tests/`. The history routes of milestone 6 use the same queries.
3. **Why this way.** Fixed queries can be checked one by one, and a language model that cannot write SQL cannot damage or leak anything. Word rules alone miss questions that nobody thought of, so the model may name a query as well. The reasons are in [ADR 0010](../adr/0010-how-the-assistant-answers.md).
4. **Performance.** The tables above. The first sentence of an answer came after 1.9 s in the middle and 3.7 s at the slow end (95%) on the 64 questions. The game is not touched by this milestone.
5. **Tests.** 54 tests for queries, reading and wording. All 466 backend and contract tests pass, and so do the 8 that start the real game, service and database together.
6. **Physics preserved.** No existing file of the game was changed. One of the 8 joint tests records the simulation with the service running, stopped and failing, and finds it identical.
7. **Limits.** Gemini is untested without a key, so all answers are those of a smaller local model. A question about one certain cycle, or about the time between two events, has no query of its own. The recording knows drives and switches, not worn parts, so "last serviced" means a repair step in the game.
8. **Unrelated issues.** None new.
9. **Next.** Milestone 9 joins this history with the manuals and the live machine in one conversation.

To repeat the measurement of the queries, and the proof that it notices mistakes:

```bash
.venv/bin/python -m backend.evaluation.history --each 40
```

```bash
.venv/bin/python -m backend.evaluation.history --prove
```
