# ADR 0009: How the manuals are read and searched

- Status: accepted (2026-12-23)
- Approval: Kyle's brief of 2026-12-23 asks for retrieval from the official Brunswick documents with section, page, machine model, part and error codes on every passage, and for a search that combines vectors, full text, exact codes and filters.
- Code: `backend/documents/`, `backend/evaluation/`, `backend/api/library.py`
- Tests: `backend/tests/test_documents.py`

## Context
An answer about a real machine is only worth something with the page it comes from. The four manuals are PDFs with two-column text, drawings with callouts, ruled tables and, in one of them, fourteen pages whose words are stored back to front. They cover several machine generations, and the simulator shows one of them, the GS-X with the Nexgen Controller. There is no Gemini key on this computer, so the search has to work without a provider.

## Decision

### 1. Only registered editions
A manual is read when its sha256 is the one in `error_codes.json`. The machine and the edition of each registered file were checked before (`docs/VERIFICATION_LOG.md`). There is no upload.

### 2. A passage is what one can cite
A passage never crosses a page. Its heading path, its printed page number and its PDF page are stored with it. Cells of a table row stay together, because the reader finds the ruled lines of the table. An error code with its causes, and a problem with its causes and actions, are one passage each.

### 3. What cannot be read is not guessed
The pages with reversed words are left out, and copies that two readers checked against the print stand in for them. They are marked, so an answer can say so.

### 4. The machine decides what is shown
The innermost heading that names a machine decides for whom a passage is. 77 passages about other electronics or series carry `not_for:GS-X` and are left out, unless the question asks about those machines.

### 5. Words first, then meaning, then what the question names
Two rankings are merged by rank: PostgreSQL full text, in which rare words count more, and vectors. Codes, parts, part numbers and the kind of question then move passages up. A mechanic says "the elevator never stops" and the manual says "turns continuously", so `wording.py` holds 84 groups of everyday expressions with the manual's words for them. They help to find a page. They are never quoted.

### 6. A local model for vectors
`local-lsa-1` is latent semantic analysis over the passages themselves: numpy, a third of a second to fit, the same result every time. With a key, `gemini-embedding-2` makes a second set in the same table under its own name. Vectors of two models are never compared.

### 7. The same text once
The manuals repeat the troubleshooting section. One result stands for all copies and names the others in `also_in`. The simulated machine's own manual comes first. The editions differ in details, so a quotation always cites the passage it was taken from.

### 8. Measured with questions that nobody tuned for
`evaluation/` has a set for tuning, a set that was frozen before any tuning, and sets that a language model on this computer wrote from passages chosen at random. The author of the search saw the last one only after the search was finished.

## Consequences
- Everyday words that nobody thought of still find less than the manual's own words.
- The local vectors add little to the full text (see the report). They matter when a question shares few words with the page. Google's vectors should do more, which is not measured yet.
- A change in the reader or in the data files makes the next run read the manuals again, because the build number is a hash of both.
