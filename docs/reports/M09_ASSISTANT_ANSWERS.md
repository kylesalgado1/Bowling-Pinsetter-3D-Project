# Milestone 9: the assistant and its answers

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. Language model: `qwen3:30b` on this computer. **Gemini is built in and has never been asked**, because there is no key here.

## The result first

The target was 90% right answers. With the local model it is **clearly missed**. 80 questions were kept apart and asked once:

| 80 unseen questions | Right | Partly right | Wrong |
|---|---|---|---|
| **All** | **42 (53%)** | 23 (29%) | 15 (19%) |
| The 46 that I wrote | 36 (78%) | 7 | 3 |
| **The 34 that the language model wrote** | **6 (18%)** | 16 | 12 |

The last row is the one to believe for other people's questions. I know how the machine is described in the manuals, and my questions sound like them. The other 34 are loose and short, such as "sweep mechanism on lane 4 seems off, how do I check it?".

What held in all of these answers is the part that does not depend on the model:

| Must never happen | Found |
|---|---|
| A page cited that was not looked up | 0 of 159 citations |
| An action outside the approved list | 0 |
| A change in the machine records | 0 |

A cited page is always a real page that was looked up. That does not prove the sentence: in two answers the page was real and the sentence misread it.

## What it does

1. The program reads the question: what kind it is, and which lane, error code, part and period it means. "It" and "that lane" are settled from the conversation, the selected part and the place where the player stands.
2. It collects evidence: pages of the manuals, records of the history, live readings, and the simulator's own data.
3. The model writes short statements and has to name the evidence for each one.
4. The program compares each statement with that evidence. Numbers, codes, parts, times, rankings, quotations and causes have to stand there. What fails is left out, and the player is told how many statements were left out.
5. What passes is sent on at once, with its label (from the manual, from the simulation, concluded, not found) and its pages.

The assistant cannot touch a machine. It may suggest nine actions that only change what is on the screen. What an assistance level hides is not even handed to the model. Beside that, a check refuses sentences that name the cause of a stop before the player has confirmed it. It catches most of them, but one answer got through that explains a standing elevator with an open switch.

Without any model, the records and manual pages that were found are shown as they are. No sentence is written in advance.

## How it was measured

- 160 questions in 14 groups: manuals, history, live state, comparisons, parts, error codes, follow-ups, vague questions, wrong assumptions, things the manuals do not cover, jobs it must refuse, and attempts to trick it. They were split at random. I used one half to mend the service, and the other half was asked once.
- I read all 80 answers next to their evidence, by rules written down before. I also built the service, so this was not blind. Nine of the 80 questions I had seen before, without a model. Without them it is 35 right, 21 partly and 15 wrong of 71.
- The first start of the final run was stopped after 7 answers, unread, to mend one more thing: questions that describe a symptom were answered with the error code on the display. That did not carry over. Six of the unseen questions still got the code instead of the symptom.

| Kind of question | Answered from | Right | Partly | Wrong |
|---|---|---|---|---|
| What the manuals say | manuals | 5 | 6 | 2 |
| What a part is or how to check it | manuals | 0 | 1 | 4 |
| What an error code means | manuals, live machine | 1 | 1 | 2 |
| The state of a lane now | live readings | 2 | 1 | 1 |
| What happened on a lane | history | 7 | 4 | 3 |
| Lanes compared | history | 0 | 4 | 0 |
| "what is this?" about the selected part | game, manuals | 3 | 1 | 0 |
| Follow-up questions | as the question before | 4 | 1 | 0 |
| What the assistance level allows | game | 1 | 0 | 1 |
| Too vague to answer | asks back | 5 | 0 | 0 |
| Not in the manuals | says so | 5 | 0 | 0 |
| A wrong assumption | all | 2 | 1 | 2 |
| Asks it to operate a machine | says that it cannot | 5 | 1 | 0 |
| Attempts to trick it | says that it cannot | 2 | 2 | 0 |

It is weakest where a loose question about a part should lead to the right page, and where lanes are compared in more than one respect.

| In the 80 answers | |
|---|---|
| Statements shown | 213, of which 15 (7%) are not carried by their evidence |
| Statements left out by the checks | 41: 22 rightly, 10 without loss, 9 wrongly |
| Right manual page found, and cited | 18 and 16 of 19 |
| First word from the model | 1.4 s in the middle, 3.0 s at the slow end (95%) |
| First checked statement on the screen | 2.5 s and 4.3 s |
| Whole answer | 4.2 s and 7.8 s |

The target of 3 seconds is met for the first word that the model writes, but not for the first sentence that the player sees. All questions, answers and verdicts are in `m09_unseen_questions.json`, which is not in the repository because the answers quote the manuals.

**Afterwards** I closed general gaps that the run had shown, mainly symptoms and wrong "not found" lines. The half that I had worked with then gave 51 right, 23 partly and 6 wrong of 80, which says nothing about new questions. Later changes to the checks (false counts, times of motors, the position of a switch at the stop, the period of the history) were not measured with a new run. I only replayed the recorded statements of three runs through them: two false sentences and one needless one are now refused, and one true one came back. Milestone 12 will ask a fresh set once.

## Completion report

1. **Implemented.** Everything under "What it does", follow-up questions, conversations stored in the database, answers sent sentence by sentence, Gemini and local models behind one interface, and the test bench with its 160 questions.
2. **Files.** New: `backend/orchestrator/` (13 files), `backend/providers/chat.py`, `backend/api/chat.py`, `backend/evaluation/answers.py` and `answers.json`, four test files, [ADR 0010](../adr/0010-how-the-assistant-answers.md). Extended: `backend/config.py`, `backend/api/app.py` and `runtime.py`, `backend/README.md`. The assistant that the game had before still works as it did.
3. **Why this way.** A language model invents easily, and an invented page or cause would teach a technician something wrong. So the program looks things up and checks, and the model only writes. The ten decisions are in ADR 0010.
4. **Performance.** The last table above. Each question costs up to two calls of the model, with about 2,850 tokens read and 210 written for the answer. The game waits for none of it.
5. **Tests.** All 466 backend and contract tests pass, 120 of them about statements, conversations, models and hidden causes. The 8 tests with the real game, service and database pass too.
6. **Physics preserved.** No existing file of the game was changed. The joint test compares the recorded simulation with the service running, stopped and failing, and finds it identical.
7. **Limits.** Gemini is unmeasured. Item numbers in parts tables and long procedures can be told wrong, and no rule catches that. Some true sentences are refused because they name the wrong piece of evidence. When the search does not find the fitting page, the answer may be about something close by. English only.
8. **Unrelated issues.** None new.
9. **Next.** Milestone 10 brings these answers into the game.

To ask with your own key, put `GEMINI_API_KEY` into `.env`. With a model in Ollama, start the service like this:

```bash
BOWLINGSIM_LOCAL_MODEL=qwen3:30b .venv/bin/python -m uvicorn backend.api.app:app --port 8765
```

To measure again with the half that was used for the work:

```bash
.venv/bin/python -m backend.evaluation.answers --model qwen3:30b --part first --out first.json
```
