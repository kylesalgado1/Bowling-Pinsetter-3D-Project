# ADR 0014: Claude answers, or looks things up first

- Status: accepted (2026-12-24)
- Approval: Kyle decided on 2026-12-24 that Claude writes the answers instead of the model on this computer, and asked to have the wrong and partly right answers mended with a target of 95%.
- Changes [ADR 0010](0010-how-the-assistant-answers.md): part 2 (naming queries) and part 3 (what is missing) are replaced by this one. Everything else there stands.
- Code: `backend/providers/chat.py`, `backend/documents/contents.py`, `backend/orchestrator/service.py`, `look_up.py`, `checks.py`, `prompt.py`
- Tests: `test_chat.py` (`LookUpTest`), `test_chat_hidden.py`, `test_chat_models.py`, `test_statements.py`, `test_documents.py`

## Context
With the same evidence and the same checks, Claude gave far better answers than the model on this computer. What remained wrong had few causes: the search had not brought the right page, the answer called something missing that nobody had looked for, or a check had refused a true sentence.

## Decision
1. **The model gets a list of what stands where.** One line for each page of the manuals: its number, its headings, its error codes, and the words that set it apart. The list names no cause, because it is the same for every assistance level. It is only given to models that can read much at once, and the service of the model keeps it between questions, so it costs little.
2. **It answers, or it names what it wants to see.** Pages, searches, the 13 fixed queries and the live readings of a lane can be named, up to six at once and up to twice for a question. The names are read as text and looked up in closed lists. The model still writes no SQL, and what it asks for passes the same fence for hidden causes as everything else.
3. **"The manuals do not say" has to be earned.** Such a sentence is held back until a search for its subject has been made. If the search finds something, the model reads it and answers again.
4. **A refused sentence gets one more try.** When a check refuses one of the first sentences because of a detail, the model is told the detail and may write it once more. The new sentence passes the same checks. The application still never changes a word itself. This is left out while a cause is hidden, so that no reason can point at it, and for a model on this computer, which is too slow for it.
5. **The checks know more true sentences.** A sum or a difference of two numbers of the same sentence, a measurement of the player held against a number of the manual, two numbers side by side for two lanes, and the name of a part in the heading of its parts page are accepted.

6. **Some checks give way when the model stands by its sentence.** The second try gets every reason why a sentence was refused. If the model writes it again, reasons that rest on comparing words give way (`GIVES_WAY` in `checks.py`). These never do: safety, hidden or unconfirmed causes, repairs called proven, counts of stops for a code, quotations, and numbers that stand in no evidence.
7. **A sentence of the second try takes the place of the refused one.** The event `statement` tells its place as `n`, and the panel puts it there.

## What was not done
- No answer to a test question was written into the program, its instructions or its checks.
- No source beside the manuals and the machines' own data is used. Kyle allowed one. In practice no mistake came from a missing source, and a second kind of source would have to be kept apart from Brunswick's words in every answer.

## Consequences
- An answer that looks something up first needs a second call, so its first sentence comes later.
- Every question is billed to the key of the backend. What was measured is in the [evaluation](../reports/AI_EVALUATION.md): 97% right in the last test.
