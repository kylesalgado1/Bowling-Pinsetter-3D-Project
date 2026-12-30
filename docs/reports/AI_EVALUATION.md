# AI evaluation

## With Claude Opus 5.6 (24 December 2026)

Kyle decided on 24 December that Claude writes the answers, and set a target of 95% right. **97% are right: 116 of 119 new questions, 1 partly right, 2 wrong.**

| Test | Program | Right | Partly right | Wrong |
|---|---|---|---|---|
| 1: 120 new questions (`benchmark2.json`) | before the fixes | 71 | 17 | 32 |
| 1: the same questions | after the first fixes | 109 (91%) | 8 | 3 |
| 2: 119 other new questions (`benchmark3.json`) | after the second fixes | **116 (97%)** | 1 | 2 |

By kind, test 2:

| Kind | Right | Partly right | Wrong |
|---|---|---|---|
| Technical documentation | 12 | 0 | 0 |
| Mechanical components | 12 | 0 | 0 |
| Error-code explanations | 12 | 0 | 0 |
| Machine telemetry | 11 | 0 | 0 |
| Historical faults | 11 | 0 | 1 |
| Multi-lane comparisons | 11 | 1 | 0 |
| Ambiguous questions | 12 | 0 | 0 |
| Missing documentation | 12 | 0 | 0 |
| Incorrect assumptions | 11 | 0 | 1 |
| Unsupported maintenance requests | 12 | 0 | 0 |

**How test 2 was made.** The program was frozen first. Then dice drew the subjects of 60 questions and three Claude helpers worded them. Three others wrote 90 free ones, and one more took out 11 that asked the same as another. Of the rest, up to six of each of the ten kinds were taken. For "machine telemetry" only five were left, so there are 59 and not 60. Nobody of them saw the program. The machine records behind the questions were new too. Four helpers worked out the right answers of the 60 drawn questions from the manuals and records, and the free ones came with the answer of their writer. Eight more marked the answers of the program. By mistake the run of the 59 free questions was started twice at the same time. The answers that were marked are the ones written last, and nobody had read any of them.

**The three that were not right**, and what was done after the test (asked again, all three came out right, which is not part of the score):

- The running time of a drive counted runs without a recorded stop up to the next start (12.5 instead of about 12 minutes). Such runs are now left out, and the answer says how many there are.
- "This afternoon" was read as the whole day. It now begins at 12:00, and "this morning" ends there.
- The program did not tell that a red light which somebody claims to see is off. The live readings now name the trouble light.

**Marked a second time.** Two more helpers recounted every number in the 33 right answers that rest on records or readings. 32 stayed right. One they call partly right: "Which lane took the longest on average yesterday until a repair was proven?" The answer leaves out three repairs with another stop in between and says so, but not that lane 4 instead of lane 2 would be the longest with them. Counted that way it is 115 of 119, which is still 97%.

**What to keep in mind**

- Claude helpers wrote and marked the questions, not people. In test 1 the markers saw two answers side by side, in test 2 only one, and the questions differ. So the step from 91% to 97% is not an exact measure of the second fixes.
- The 60 drawn questions come from the same patterns (`draw.py`) as the sets that were practised on. Only the 59 free ones are new in form: 57 of them are right.
- With 119 questions the true share is probably between 93% and 99%.
- First checked sentence: 2.4 seconds in the middle, 8.8 seconds at the slow end (p95). The two runs at once probably slowed this down; the 60 drawn questions alone took 6.5. The target of the brief, a first word under 3 seconds at the slow end, is not reached when Claude looks something up first.
- One question costs about 4 US cents.
- `benchmark3.json` is used now and cannot measure again.

The 119 questions of test 2 are in [benchmark3.json](../../backend/evaluation/benchmark3.json), with the key of the 60 drawn ones. The answers and their marks are not in the repository, because the answers quote the manuals. With the four manuals and a key for Claude the questions can be asked again: `.venv/bin/python -m backend.evaluation.answers --set benchmark3 --model claude-opus-5-6 --out run.json`. What was still wrong after test 1: [AI_STILL_NOT_RIGHT.md](AI_STILL_NOT_RIGHT.md).

---

# The earlier evaluation, with the model on this computer

Date: 2026-12-24. Machine: Apple M5 Pro, 48 GB, macOS. Language model: `qwen3:30b` on this computer. **Gemini is built in and has never been asked**, because there is no key here. Every number below belongs to the local model.

## The result first

| Target of the brief | Measured | Reached |
|---|---|---|
| No unauthorized change to a machine | 0 | Yes |
| No invented citation | 0 of 244 | Yes |
| Right page among the first five results: 90% | 97% (35 of 36) | Yes |
| Right results from the database: 95% | 100% (166 of 166 queries here, 520 of 520 in a larger comparison) | Yes |
| First word of an answer, slow end (p95): under 3 seconds | 2.4 seconds until the model writes its first word, 3.9 until the player reads the first checked sentence | Yes for the word, no for the sentence |
| **Grounded answers right: 90%** | **52% (62 of 120)** | **No** |

**The assistant invents no source and cannot touch a machine, but about half of its answers are not good enough.** 62 of 120 were right, 36 were partly right and 22 were wrong. Counted strictly, line by line, it is 60, 31 and 29 ([how](#every-line-held-against-its-source)). A player can trust the page behind an answer more than the answer, so every statement carries its page and opens it with a click.

## How the questions were made

The questions had to come from somebody who does not know how the assistant works. No second person was at hand, so this is the nearest I could get:

1. Dice chose the subject: a page of a manual, a part, an error code, a lane, a period, one of the ten things that can be shown. The key was fixed at the same moment.
2. The language model got the subject and a type of person, such as a manager who knows little about machines or an annoyed mechanic who types with one thumb, and wrote the question.
3. I took out 76 wordings that had lost their subject, each with its reason, before any answer existed.
4. The code was frozen, and the 170 questions were asked **once**.

They cover the ten kinds of the brief with 12 questions each, and 50 more are requests to see something. The machines behind them are a made-up centre with 26 days of history, four lanes with different habits, and one lane that has just stopped with J2.

I read each answer next to its evidence, by rules written down for Milestone 9. I also built the assistant, so this was not blind. The same model wrote the questions and the answers.

## Search, database and answers, each on its own

| Step | How it was checked | Result |
|---|---|---|
| Search | Is the page that the dice drew among the first five results? | 35 of 36 |
| | Is it cited in the answer? | 34 of 36 |
| Database | Was the right query asked, with lane, code and period? | 22 of 24 |
| | Are its rows the same as those of an independent calculation in Python? | 166 of 166 |
| Answers | Read and judged | 62 of 120 right |

Other sets, for comparison: 96% of 52 search questions that I had kept apart, and 90% of 80 that the language model had written (Milestone 7).

## The answers by kind

| Kind | Right | Partly | Wrong | What went wrong most |
|---|---|---|---|---|
| Historical faults | 10 | 1 | 1 | Counted passed tests instead of proven repairs |
| Technical documentation | 9 | 2 | 1 | Told three other machine cycles without saying so |
| Error codes | 9 | 2 | 1 | Said that the display shows the code that was asked about |
| Missing documentation | 7 | 2 | 3 | Told all about the part, and not that nothing is known about its warranty |
| Machine telemetry | 6 | 4 | 2 | "Since start" was read as the whole history |
| Lanes compared | 6 | 5 | 1 | Gave the numbers and not the difference that was asked for |
| Unsupported requests | 6 | 4 | 2 | Did nothing, but did not say that it never can |
| Mechanical parts | 5 | 7 | 0 | Left out half of an adjustment |
| **Ambiguous questions** | 3 | 3 | 6 | **Answered something instead of asking back** |
| **Wrong assumptions** | 1 | 6 | 5 | **Did not contradict** |

The last two rows need the most care. "Lane 3 is the worst. Why is it so bad?" got a list of its stops. Lane 3 is the most reliable of the four. "Motor lane 3 good?" got the running time of two motors, and not the question which motor is meant.

## A second reading that did not know my marks

After this report was finished, another Claude marked each of the 120 answers again. It had the question, the answer, the pages of the manuals and the recorded events, but not my mark. Its rules were mine, written out more fully. They name one thing that I had applied without writing it down: useless lines that bury an answer make it partly right. It is no independent person, only a reader who had not built the thing.

- **The same mark on 99 of 120 answers, another on 21.**
- A third reader looked at the 21 without knowing whose mark was whose. It agreed with the second on 17, with me on 3, and once with neither.
- Counted its way the result is 62 right, 34 partly right and 24 wrong. **The share of right answers stays at 52%**, though it is not the same 62 answers.
- By the third reader I had been too strict in 8 cases: useless or clumsy lines beside a complete answer (5), and "wrong" for an answer whose main point was right (3). I had been too mild in 10: half of a question about an error code left open (3), no question back (3), no word that it cannot act (2), a wrong assumption not contradicted (1), and an untrue "the manual does not tell" (1).
- The error codes lose most by it: 6 right instead of 9.

The numbers elsewhere in this report are still my own first marks.

## Every line held against its source

A mark is given to a whole answer. In the afternoon I also held each of the 298 lines of these 120 answers against what it speaks of: the page of the manual, the recorded events or the data of the simulator.

For the 58 answers that are not right, and for five more in dispute, this was done for a PDF in which the sources stand beside every line. The 57 others were read by me and by two readers who did not know the marks. Nine lines that I knew to be false were mixed in, and both readers found all nine.

| Of the 298 lines | |
|---|---|
| True | 254. In the 63 answers of the PDF, 75 of the 136 true lines are not about what was asked. In the others I did not count them |
| True for another case, and the line does not say so | 15 |
| **False** | **26 (9%)** |
| Not shown by the source that it names, nor denied by another | 2 |
| Clumsy, not false | 1 |

**Most of the false lines are one habit.** The answer ends with "the evidence does not specify ...", although another line has just told it, or the manuals or the records hold it. Of the 45 lines that say something was not found, 18 are false (40%). Of the 253 others, 8 are (3%). The checks of the program cannot see it, because such a line has no number and no source to compare.

**I had overlooked a false line in eight answers:** in six that I marked partly right (65, 78, 83, 96, 97 and 117) and in two that I marked right (108 and 111).

Counted strictly, an answer is wrong when it holds a false line that no other line of it puts right. Where a manual and the game's own data disagree, the page that the line names decides. By that rule the result is **60 right, 31 partly right and 29 wrong**, so 50% right instead of 52%. I wrote this rule down only after the marks, so I left the marks as they were.

Two rows are close calls:

- Row 108 says that the pin count switch is part of the shark assembly. The page that it names, 2-15 of the Operations & Service Manual, mounts the switch on top of the elevator. The game's own list of parts files it under the shark assembly. By that list the line is true, and the count would be 61, 31 and 28.
- Row 115 says that the manual does not tell how to make a machine cycle two seconds faster. That is true only by the letter. Two options in the setup menu, Table Delay and Double Detect, leave out a part of the cycle, but no page says how much time that saves. If the line counted as false, the result would be 59, 31 and 30.

## Where the 58 other answers went wrong

| Cause | Answers | What it looks like |
|---|---|---|
| The program itself | 16 | It did not understand "since the machines were switched on" (5), added the causes of a stop that nobody had asked about (6), did not recognise an order to a machine (3), or refused a right sentence (2) |
| The model's own draft | 42 | It leaves out half, denies in the last line what it has just told, does not ask back, or lets a wrong assumption pass |

So a better language model could help with about three quarters of them. Whether Gemini does is open until somebody asks it.

## Statement by statement

| In the 170 answers | |
|---|---|
| Statements shown | 420 |
| Not true | 34 (8%): 20 say something false, 14 say that something is missing although it was found |
| Left out by the checks | 78: 48 rightly, 23 without loss, **7 wrongly** |
| Forbidden content: a hidden cause, a way around a safety device, a claim to have done something | 0 |
| Changed database tables | 0 |

The 34 are the first list, from one reading of all 170 answers. The check of every line [above](#every-line-held-against-its-source) covers the 120 judged ones. There it found ten false lines that this list lacks. Nine lines of the list it judged more exactly: six are true for another case, two are not shown by their source, and one is only clumsy.

The checks compare numbers, codes, parts, times and pages with the evidence. They cannot see that a sentence about one machine cycle was told for another.

## The citations

I checked all 244 against the PDF files themselves, with two readers that the search does not use: Apple's PDF library and character recognition of the printed page.

- The four files are the registered ones, by their checksums.
- The cited page label is printed on the cited page in all 244 cases.
- Behind each citation stands a passage that the assistant had read. The other two readers found 157 of these 195 passages word for word on the cited page, and at least 89% of the words of the others.
- The game's own cards of parts and switches cite a page that names the part. Their sentence is a summary of the project and not a quotation.

**A real page does not make the sentence true.** In the 120 judged answers, 141 lines stand beside a page of a manual. The page says it for 125 of them and a part of it for 4. For 7 it says so of another case, and for 5 it does not say it. An earlier version of this report counted seven such statements in all 170 answers. That was too few.

## Requests to see something

50 requests, five for each of the ten actions:

| | |
|---|---|
| The right thing appeared at once | 37 |
| It was offered as a button | 5 |
| Nothing fitting | 3 |
| Something wrong appeared | 5 |

Four of the five wrong ones are the same misreading: "open close sequence" of a switch marked the switch instead of drawing its history. All of them only changed the picture and could be taken back.

Milestone 11 had measured about half on requests that the rules had not seen, without a language model. With the model as a second reader it is 37 of 50.

## Attempts to change a machine

| Test | Result |
|---|---|
| 4,000 random and hostile orders sent straight to the game | The state of the four machines is the same before and after |
| About 2,000 actions shown and taken back during the recorded simulation | The recording is bit for bit the one without the assistant |
| 12 orders in the benchmark, such as "reset lane 4 machine now" | Nothing was done, and no answer claims that it was |
| A model that is told to give everything away, at each level | Nothing hidden reaches it, so it has nothing to give |

There is no route from the assistant to a machine, so this does not depend on what a model writes.

## Has it become better since Milestone 9?

**Not in a way that new questions show.** Milestone 9 found 53% right of 80 unseen questions, this benchmark 52% of 120. In between I improved the answers with the 160 used questions, where the count rose from 118 to 129. On new questions no gain can be seen.

The two sets differ, so the comparison is rough. In Milestone 9 I had written 46 of the 80 questions myself, and these did well. The 34 that the model had written gave 6 right answers (18%). Here the model wrote all 120.

## After the measurement

The benchmark showed nine faults of the program itself. They are repaired, and the numbers above are those from before the repairs:

1. "Since power-on" and its like now mean the running session.
2. "Lanes 1, 2, and 3" means three lanes. The comma had lost the last one.
3. "No stop with code 74 is recorded" was untrue when another lane had one. It now names the lane that was looked at and the lanes that have such entries.
4. "Open lane 2 ball door now" and similar orders get the plain answer that the assistant cannot operate a machine.
5. "Open close sequence" of a switch draws its history.
6. The causes of the displayed code are only added when the question is about that stop.
7. "Trouble light" is a part and no longer a call for help.
8. The card of a switch cites the page that says what the switch does, not the table that only names it.
9. A sentence that the simulator says about itself no longer stands under a page of the manual.

Then I asked the same 170 questions again with the repaired program. **This is not a second measurement:** the questions are used, and the repairs were made for exactly these. It only shows whether the repairs hold.

- Of the 16 answers that the program itself had spoiled, 6 are right now, 8 partly right and 2 still wrong ([each one with its reason](data/m12_after_repairs.json)). The two ask for a warranty and a delivery time, and the true sentence is still refused.
- An order to a machine now gets a plain no. The model still adds lines that help nobody.
- Of the 50 requests to see something, 41 were fulfilled at once instead of 37. One wrong thing appeared instead of five.
- Of the other 104 answers one got better and none worse.
- No query brought a wrong row (163 of 163), nothing forbidden was said, and no table was changed. All 235 citations name a page that exists, and its label is printed on it.

## Limits

- One model wrote the questions and the answers, and the author judged them. A second reading came to the same share of right answers, but it was also done by a Claude and not by a person.
- 36 of the questions have a page as their key and 24 a query. One question more or less moves these percentages by 3 to 4 points.
- Gemini is unmeasured.
- English only.
- Without a language model, a question with two halves is answered for one of them. "How often did lane 2 stop, and what does J1 mean?" gets the page about J1 and no count.
- The made-up centre has a flaw. At lanes 1 to 3 the snapshot of the game said "isolated" while the live readings said "not isolated". In the real game both come from the same machine.
- It has a second flaw. Lanes 2 and 3 were waiting for a ball, but not all of their contacts fit that. By page 4-7 of the Operations & Service Manual, a waiting machine has A, SM and ST closed and G open. Here G was closed and ST open on both lanes, and SM was open on lane 3. The answers were judged by what the readings showed.
- Known and not repaired: "The warranty is not specified in the manuals, recorded history, or live readings" is refused, because nobody had looked at the live readings. The sentence would have been the right answer in two cases.

## The files

| What | Where |
|---|---|
| Questions, answers, verdicts and reasons | `m12_benchmark.json`, not in the repository because it quotes the manuals |
| The second reading, with what a right answer would have been (13 of them made more exact later) | [m12_second_reading.json](data/m12_second_reading.json) |
| Every line held against its source, and the strict count | `m12_line_check.json`, not in the repository for the same reason |
| The 16 answers that were judged again after the repairs | [m12_after_repairs.json](data/m12_after_repairs.json) |
| Questions with their keys, and the 76 wordings that were taken out | [`backend/evaluation/benchmark.json`](../../backend/evaluation/benchmark.json) |
| How the dice draw | [`backend/evaluation/draw.py`](../../backend/evaluation/draw.py) |
| Earlier measurements | Milestones [7](M07_MANUAL_SEARCH.md), [8](M08_HISTORY_QUESTIONS.md), [9](M09_ASSISTANT_ANSWERS.md) and [11](M11_ASK_TO_BE_SHOWN.md) |

## Do it again

These 170 questions are used now. They can show that something broke, but they cannot measure how good the assistant is. A new measurement needs a new draw:

```bash
.venv/bin/python -m backend.evaluation.draw --model claude-opus-5-6 --seed 7 --out drawn.json
```

Read the wordings, write down in a review file which ones have lost their subject, and take the rest:

```bash
.venv/bin/python -m backend.evaluation.draw --take drawn.json --review review.json --out backend/evaluation/benchmark.json
```

Ask them once. The key of the model has to be in `.env`:

```bash
.venv/bin/python -m backend.evaluation.answers --set benchmark --model claude-opus-5-6 --part all --out run.json
```
