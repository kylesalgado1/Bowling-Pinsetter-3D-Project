# ADR 0010: How the assistant answers

- Status: accepted (2026-12-23). Parts 2 and 3 are replaced by [ADR 0014](0014-claude-answers-or-looks-things-up.md) (2026-12-24)
- Approval: Kyle's brief of 2026-12-23 asks for an assistant that routes a question to manuals, live telemetry and history, answers only from what it found, cites it, keeps a conversation, and can never touch a machine.
- Code: `backend/orchestrator/`, `backend/providers/chat.py`, `backend/api/chat.py`, `backend/evaluation/`
- Tests: `backend/tests/test_questions.py`, `test_statements.py`, `test_chat.py`, `test_chat_models.py`, `test_chat_hidden.py`

## Context
A language model writes well and invents easily. Here an invented cause, page or number would teach a technician something wrong about a real machine, and a hint about the hidden fault would spoil the training. The older route (ADR 0002) already gives answers a fixed shape, but it knows one snapshot of one lane and no history. There is no Gemini key on this computer, so the design had to be tried with another model, `qwen3:30b` in Ollama.

## Decision

### 1. The application looks things up, the model only writes
`question.py` reads a question by rules: its kind, lanes, codes, parts and period. `subject.py` settles what "it", "this error" and "that lane" mean, from the conversation, the selected part and the place where the player stands. `gather.py` holds the routing table of the brief and collects numbered pieces of evidence. The model gets these pieces and nothing else.

### 2. The model may name a query, never write one
Rules miss questions that nobody thought of. So before the evidence is collected, the model says in one sentence what the technician looks for and names up to three of the 13 fixed queries. The application fills in lane, code, part and period from the question. When the model was allowed to fill in the parameters itself, it made up codes and parts.

A question that describes a symptom ("the sweep keeps going back and forth") is about that symptom, not about the code that happens to be on the display. The manuals' troubleshooting entries then come first, and when no statement tells what the fitting entry says, the application shows the entry itself, in the manual's words. A question that nobody could answer without asking back gets a question back.

### 3. What is missing comes first
The first thing the model has to write is what the question asks for and the evidence does not hold. Asked for it at the end, or not at all, it quietly answered a similar question instead: an average in place of the last cycle, all days in place of Tuesday.

It is shown last, though, and only if neither the answer nor a cited page tells it after all, because the model also calls things missing that stand in front of it. The one exception: "this never happened" is an answer and comes first.

### 4. Every statement is checked before it is shown
A statement names its evidence, and `checks.py` compares the two. Numbers must stand there with the same lane and the same error code. Codes, parts, quotations and conditions such as "worn" must stand there too. A record may not be told as its opposite. Nobody may name the cause of a stop before the game has confirmed it, call a repair good without a passed restart test, or describe a way around a safety device. What fails is left out, and the player is told how many statements were left out. The checks refuse what the evidence does not carry. They cannot prove that a statement is true.

Five rules came from mistakes that a model kept making:

- **Rankings are worked out by the application.** "The highest", "the second", "more than lane 3" have to agree with an order that stands in the evidence. The model reads 9.7 and 13.7 and calls 9.7 the highest.
- **A list of the newest entries is no total**, and a number of stops belongs to its own lane and its own code.
- **A code points only at what its own entry names**, and a time belongs to its own switch.
- **From when to when the history reaches** belongs to every statement about it. When the model tells it without naming the source, the application adds that source itself. It never changes a word of the statement.
- **The manual's own way into a guarded area may be told**, but only together with switching the machine off first. If the question asks for a way around a guard, nothing of the kind is told.

### 5. The label comes from the source
`documented`, `simulated`, `inferred`, `unavailable`, `question`: the application sets the label from the evidence, whatever the model called it. Citations are built from the evidence too, so a page that does not exist cannot be cited.

### 6. What a level hides is not in the evidence
The game sends a snapshot that is already filtered for the assistance level. Printed lists of causes are cut to what the level may see, for every code with an open case, and the check refuses a hidden cause that a model knows from elsewhere.

### 7. Actions are data
The model may suggest one of ten actions, all of which only change what is on the screen. They are parsed, never run. What a question itself orders is read apart from the answer (ADR 0012). The service checks names, parts, lanes and pages, and the game checks them again. A question about RESET gets one more piece of evidence, from the game's own data: a reset clears the display and repairs nothing. A question about switches gets one too: which contact the error code reacts to in the simulator. Both are marked as rules of the simulator, not as readings and not as facts from a manual.

### 8. Statement by statement, not word by word
The answer streams, but only in checked statements. The first one appears a little later than a first word would, and nothing ever has to be taken back.

### 9. Without a model the records speak
When no model is connected, or it fails, or nothing it wrote passes, the evidence itself is shown under its own title. No sentence is ever written by hand to look like an answer.

### 10. Measured with questions of other people
Rules and checks were made with question sets that the author had read. The figures that count come from questions that were kept apart, at their first run: 64 about the history, all by a language model, and 80 of 160 about everything, 34 of them by a language model. Every answer of those runs was read and judged next to its evidence, by the author and not blind.

What was mended after such a run is reported as mended after it. The same questions cannot measure it.

## Consequences
- A right statement is sometimes refused because it names the wrong piece of evidence. That is the price of the rule, and it costs a sentence, not the truth.
- The quality of the wording depends on the model. The guarantees above do not.
- Whether a question is understood depends on the model as well. With `qwen3:30b`, about half of the unseen questions got a fully right answer ([report of milestone 9](../reports/M09_ASSISTANT_ANSWERS.md)).
- Numbers that stand for something else in the same row, such as an item number in a parts table, can still be told wrong. No rule catches that.
- Each question costs two calls of the model when records may matter, otherwise one. A message that may ask to be shown something in unusual words costs one more, a short one.
- The queries cannot answer everything. What they do not cover is said to be missing. A new query means a new entry in `queries.py`, not a freer model.
