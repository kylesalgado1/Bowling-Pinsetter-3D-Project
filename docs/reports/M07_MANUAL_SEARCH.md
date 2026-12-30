# Milestone 7: search in the Brunswick manuals

Date: 2026-12-23. Machine: Apple M5 Pro, 48 GB, macOS. PostgreSQL 18 with pgvector in the container of milestone 5.

## What it does

A question in everyday words finds the page of the official manual that answers it, with the manual, its edition, the printed page and the section.

| Manual | Edition | Passages |
|---|---|---|
| GS-Series Service Manual, Section 6: Troubleshooting (47-902739-000) | no date printed | 62 |
| Operations & Service Manual, GS-Series with Base/Fixed Guarding (47-902735-000) | January 2018 | 621 |
| GS-Series Pinsetter Service Parts Catalog (47-902712-000) | April 2021 | 250 |
| GS-X Operation Manual, Advanced (CE) Guarding (47-902005-GBR) | August 2019 | 155 |

Each of the 1,088 passages keeps its manual, edition, printed page, PDF page, section, headings, machines, parts and error codes. Tables keep their rows. Each of the 47 error codes and 29 problems is one passage with its causes and actions.

Three things are worth knowing:

- **The simulated machine decides.** 77 passages are about other series or older electronics. They stay out unless the question asks about those machines.
- **Fourteen pages of the troubleshooting manual cannot be read by a program**, because the PDF stores their words back to front. The copies that were checked against the print stand in for them, and are marked.
- **"Not in the manuals" is an answer.** Asked about bread, football or the price of a GS-X, the search says that the manuals do not speak of it.

## How good it is

Recall@5 is the share of questions whose right page is among the first five results. The target was 90%.

| Questions | Written by | Recall@5 | Right page first |
|---|---|---|---|
| 40 for tuning | me | 100% | 93% |
| **52 kept apart, frozen before tuning** | me | **96%** | 81% |
| **80 from pages chosen at random** | a language model on this computer | **90%** | 70% |

The two rows in bold count. They are the first measurement of each set, on questions that the search had not been tuned with. The last row is strict: only the page that the question was written from counts, even when another page answers as well.

An earlier set of 60 questions by the language model gave 77% at first. It showed real gaps, such as "part number" questions and the letter O in the printed "PO". I fixed those, which brought that set to 93% and the 52 to 98%. Then I had the 80 new questions written.

After that I changed only how error codes and counts are read in a question, so that "the last 60 days" is not taken for code 60. I measured the 52 and the 80 again on the final files: 98% and 90%, the same as before it.

The search that the assistant had before knows one manual and the project's own data. It finds 39% of the 52. That is mostly missing manuals and not bad ranking, so it is no fair rival.

| Which part finds the page (Recall@5, final version) | 52 kept apart | 80 at random |
|---|---|---|
| Everything together | 98% | 90% |
| Words only | 94% | 89% |
| Meaning only | 92% | 76% |
| Without meaning | 96% | 90% |

So the meaning search adds little here. It runs on a small model made from the manuals themselves, because there is no Gemini key on this computer. Google's embedding model is built in, but unmeasured.

**When there is no answer.** Of the 8 questions without an answer in the set kept apart, 7 were recognised at first, and all 8 after the changes above. The miss that is left is in the tuning set: it asks for a bolt torque, whose words are all there while the number is not. The other way round, 2 of the 80 questions that do have an answer are called unsupported, although their page is among the five.

| Speed | Measured |
|---|---|
| One search, all steps | 25 to 29 ms in the middle, 30 to 35 ms at the slow end (95%) |
| Comparing the question with every vector | 1.6 ms |
| Reading all four manuals | 10 s, and 0.2 s when nothing has changed |

## Completion report

1. **Implemented.** Reader for text, ruled tables, figures and parts lists; the library in PostgreSQL; vectors with and without a provider; the combined search; five routes under `/api/v1/documents`; question sets and the program that measures them.
2. **Files.** New: `backend/documents/` (10 files), `backend/evaluation/`, `backend/api/library.py`, `backend/db/migrations/0003_library.sql`, `backend/tests/test_documents.py`, [ADR 0009](../adr/0009-how-the-manuals-are-searched.md). Extended: `backend/api/v1.py`, `runtime.py`, `app.py`, `backend/config.py`, `backend/providers/gemini.py`, `backend/README.md`, ADR 0008.
3. **Why this way.** A citation is only worth something if the page is right, so a passage never crosses a page and nothing unreadable is guessed. Words come first because manuals and mechanics share most nouns. The reasons are in ADR 0009.
4. **Performance.** The tables above. The game is not touched by this milestone.
5. **Tests.** 38 new ones. They compare what is stored with facts read from the printed pages: all 47 codes and 29 problems in three manuals, cause for cause, the transformer table, page numbers, and Table 6-1. They also check that a changed PDF is refused and that no question can act as a database command. All 297 backend and contract tests pass, and so do the 8 that start the real game, service and database together.
6. **Physics preserved.** No file of the game was changed.
7. **Limits.** Google's embeddings are unverified without a key. I wrote the tuning questions, the 52 and the list of everyday words, so the 80 are the fairer number. A page that is only a drawing is found by its caption and labels, not by what it shows. English only.
8. **Unrelated issues.** The model that the backend used by default, `gemini-2.5-flash`, was [retired by Google on 1 December 2026](https://ai.google.dev/gemini-api/docs/deprecations). With a key, every question would have failed over to the offline answers. The default is now `gemini-3.8-flash`.
9. **Next.** The assistant itself: milestones 8 and 9 put this search and the machine history behind one conversation, and complete the service of milestone 6.

To read the manuals in and to measure again:

```bash
.venv/bin/python -m backend.documents.ingest
```

```bash
.venv/bin/python -m backend.evaluation.retrieval --set model2 --compare
```
