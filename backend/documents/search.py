"""Finds the passages of the manuals that answer a question.

Two searches rank all passages, and their rankings are merged:

* ``words``    PostgreSQL full text, where a rare word counts more than a common one, and an everyday
               expression counts like the manual's word for it (wording.py),
* ``meaning``  the nearest vectors (embeddings.py), which also find a passage that shares few words.

What the question names exactly then moves passages up:

* ``exact``    a part number, a plug or another word that hardly any passage contains,
* ``code``     the entry about an error code first, a table that lists the code after it,
* ``part``     pages about a machine part before pages that only mention it,

and so does the kind of page it asks for: a fault belongs to troubleshooting, "how do I adjust" to the
adjustments, a part number to the parts catalog. The manuals repeat whole tables, so the same text from
another manual is not listed twice: it is named beside the first one. Passages about other machine
series are left out unless the question asks about those.
"""

from __future__ import annotations

import logging
import re
import threading
import time
from collections.abc import Collection, Iterable, Mapping, Sequence
from dataclasses import dataclass, field
from typing import Any, Literal

from backend.db.database import Database, DatabaseUnavailable
from backend.diagnostics.registry import DataRegistry
from backend.documents.contents import contents
from backend.documents.embeddings import LOCAL_MODEL, Embedder, EmbeddingError, LocalEmbedder, as_vector
from backend.documents.library import SIMULATED_MODEL, leaves_out_gsx
from backend.documents.vocabulary import Mention, Vocabulary, words_of
from backend.documents.wording import (ALTERNATIVE, Concept, Spelling, Subject, asks_for_a_picture, asks_for_all_codes, concepts, is_a_name,
                                       stems, subject_of, subjects_asked)

logger = logging.getLogger("bowlingsim.backend.documents.search")

Way = Literal["exact", "code", "part", "words", "meaning"]
WAYS: tuple[Way, ...] = ("exact", "code", "part", "words", "meaning")


@dataclass(frozen=True)
class Weights:
    """How much each finding counts. Chosen with the questions of evaluation/retrieval_tuning.json only."""

    words: float = 1.0
    meaning: float = 1.0
    # The local model knows less than the full text search does. It is there for what that one misses.
    meaning_local: float = 0.5
    # How much of the question a passage contains, from nothing to all of it.
    covers: float = 0.04
    # A ranking gives 1 / (fade + place), so the first place of one is worth about 0.08.
    fade: float = 12.0
    # A passage with all of the question's rare words.
    exact: float = 0.05
    # An entry about one of the codes, a table that lists it, and running text that names it.
    code_entry: float = 0.2
    code_named: float = 0.07
    code_listed: float = 0.1
    # A page about all the parts that the question names, and one that only mentions them.
    about_part: float = 0.03
    names_part: float = 0.01
    # The kind of page that the question asks for.
    subject: float = 0.03
    # The parts catalog lists the numbers. A line that names everything the question says is the right one.
    parts_list: float = 0.03
    parts_line: float = 0.08
    # It answers questions about part numbers and little else, a caption those about places.
    parts_catalog: float = -0.05
    figure: float = -0.03


WEIGHTS = Weights()
POOL = 100
MAX_RESULTS = 20
MAX_TEXT = 1000
# Two passages that share this much of their words are the same text in two manuals.
SAME_TEXT = 0.8
# A word this rare stands in four passages at most.
RARE = 5.4
# Below this share of the question's words the manuals say nothing about it.
ENOUGH = 0.35

_COLUMNS = ("chunk_id", "document_id", "document_title", "part_number", "revision", "page", "pdf_page", "section", "heading", "machine_model",
            "kind", "source_kind", "component_ids", "error_codes", "tags", "body")
_WANTED = """(%(model)s::text IS NULL OR (%(model)s = ANY(c.applies_to) AND NOT 'not_for:' || %(model)s = ANY(c.tags)))
    AND (%(documents)s::text[] IS NULL OR c.document_id = ANY(%(documents)s))
    AND (%(kinds)s::text[] IS NULL OR c.kind = ANY(%(kinds)s))
    AND (%(components)s::text[] IS NULL OR c.component_ids && %(components)s)"""

# Every concept of the question is a set of phrases that mean the same. The rarest word of a phrase tells
# how rare the phrase is. The manual's words for a concept count alike, by the most common of them.
_ASKED = """phrases AS (
    SELECT g.concept, g.phrase, g.own, bool_and(t.lexeme IS NOT NULL) AS known,
           max(ln(1 + (n.total - coalesce(t.passages, 0) + 0.5) / (coalesce(t.passages, 0) + 0.5))) AS rarity
    FROM unnest(%(concepts)s::int[], %(phrases)s::text[], %(own)s::bool[]) AS g(concept, phrase, own)
         CROSS JOIN LATERAL unnest(tsvector_to_array(to_tsvector('english', g.phrase))) AS l(lexeme)
         LEFT JOIN assistant.search_terms t USING (lexeme), (SELECT count(*)::float8 AS total FROM assistant.chunks) n
    GROUP BY g.concept, g.phrase, g.own),
asked AS MATERIALIZED (
    SELECT concept, phraseto_tsquery('english', phrase) AS term, known, own, rarity,
           CASE WHEN own THEN rarity ELSE %(alternative)s * min(rarity) FILTER (WHERE known AND NOT own) OVER (PARTITION BY concept) END AS weight FROM phrases),
named AS MATERIALIZED (
    SELECT p.concept, p.part, ln(1 + (n.total - k.passages + 0.5) / (k.passages + 0.5)) AS rarity
    FROM unnest(%(part_concepts)s::int[], %(part_ids)s::text[]) AS p(concept, part), (SELECT count(*)::float8 AS total FROM assistant.chunks) n,
         LATERAL (SELECT count(*)::float8 AS passages FROM assistant.chunks c WHERE c.component_ids @> ARRAY[p.part]) k)"""
# Rank 1 divides by the logarithm of the length, so that a long passage does not win by its size. Switch A
# is found by its id, with the rank of one word in a heading or in the text: to PostgreSQL "A" is an
# article, which it does not keep.
_BY_WORDS = f"""WITH {_ASKED},
    hits AS (SELECT c.chunk_id, a.concept, a.weight * ts_rank('{{0.1,0.2,0.4,1.0}}', c.search, a.term, 1) AS worth
             FROM asked a JOIN assistant.chunks c ON c.search @@ a.term WHERE a.known AND {_WANTED}
             UNION ALL
             SELECT c.chunk_id, p.concept, p.rarity * CASE WHEN 'about:' || p.part = ANY(c.tags) THEN 0.6 ELSE 0.25 END / (1 + ln(length(c.search)))
             FROM named p JOIN assistant.chunks c ON c.component_ids @> ARRAY[p.part] WHERE length(c.search) > 0 AND {_WANTED}),
    best AS (SELECT chunk_id, concept, max(worth) AS worth FROM hits GROUP BY chunk_id, concept)
    SELECT chunk_id FROM best GROUP BY chunk_id ORDER BY sum(worth) DESC, chunk_id LIMIT {POOL}"""
_BY_EXACT = f"""WITH {_ASKED}
    SELECT c.chunk_id, count(DISTINCT a.concept)::float8 / (SELECT count(DISTINCT concept) FROM asked WHERE own AND known AND rarity >= %(rare)s)
    FROM asked a JOIN assistant.chunks c ON c.search @@ a.term WHERE a.own AND a.known AND a.rarity >= %(rare)s AND {_WANTED} GROUP BY c.chunk_id LIMIT {POOL}"""
_BY_MEANING = f"""SELECT c.chunk_id FROM assistant.embeddings e JOIN assistant.chunks c USING (chunk_id)
    WHERE e.model = %(space)s AND {_WANTED} ORDER BY e.embedding <=> %(vector)s::vector, c.chunk_id LIMIT {POOL}"""
_ALL_CODES = f"SELECT c.chunk_id FROM assistant.chunks c WHERE c.kind = 'table' AND cardinality(c.error_codes) > 3 AND {_WANTED} ORDER BY c.chunk_id LIMIT {POOL}"
_BY_CODE = f"""SELECT c.chunk_id FROM assistant.chunks c WHERE c.error_codes && %(codes)s::text[] AND {_WANTED} ORDER BY cardinality(c.error_codes), c.chunk_id LIMIT {POOL}"""
# Which concepts of the question a passage contains, and how rare each of them is. A word that no manual
# contains is the rarest of all: it tells what was not found.
_COVERED = f"""WITH {_ASKED}
    SELECT a.concept, coalesce(min(a.rarity) FILTER (WHERE a.known), max(a.rarity)),
           array(SELECT c.chunk_id FROM asked b JOIN assistant.chunks c ON c.search @@ b.term
                 WHERE b.concept = a.concept AND b.known AND c.chunk_id = ANY(%(ids)s)
                 UNION SELECT c.chunk_id FROM named p JOIN assistant.chunks c ON c.component_ids @> ARRAY[p.part]
                 WHERE p.concept = a.concept AND c.chunk_id = ANY(%(ids)s)) FROM asked a GROUP BY a.concept"""

_FETCH = f"SELECT {', '.join('c.' + name for name in _COLUMNS)} FROM assistant.chunks c WHERE c.chunk_id = ANY(%(ids)s)"
_PAGE = f"SELECT {', '.join('c.' + name for name in _COLUMNS)} FROM assistant.chunks c WHERE c.document_id = %(document)s AND c.page = %(page)s"
# Everything of the simulated machine's manuals, in reading order. Without pages about other series.
_CONTENTS = """SELECT c.document_id, c.page, c.section, c.heading, c.kind, c.error_codes, c.body FROM assistant.chunks c
    WHERE %(model)s = ANY(c.applies_to) AND NOT 'not_for:' || %(model)s = ANY(c.tags) ORDER BY c.document_id, c.pdf_page, c.chunk_id"""
# On how many pages of each manual a phrase stands as it is.
_SPOKEN = """SELECT c.document_id, count(DISTINCT c.page), (array_agg(DISTINCT c.page))[1:12] FROM assistant.chunks c
    WHERE c.search @@ phraseto_tsquery('english', %(phrase)s) AND numnode(phraseto_tsquery('english', %(phrase)s)) > 0
      AND %(model)s = ANY(c.applies_to) AND NOT 'not_for:' || %(model)s = ANY(c.tags) GROUP BY c.document_id ORDER BY c.document_id"""
# The nearest pages before and after it from which something is stored.
_BESIDE = """SELECT (SELECT c.page FROM assistant.chunks c WHERE c.document_id = %(document)s AND c.pdf_page < %(at)s ORDER BY c.pdf_page DESC LIMIT 1),
    (SELECT c.page FROM assistant.chunks c WHERE c.document_id = %(document)s AND c.pdf_page > %(at)s ORDER BY c.pdf_page LIMIT 1)"""
_DOCUMENTS = """SELECT d.document_id, d.title, d.part_number, d.revision, d.machine_model, d.applies_to, d.page_count AS pages, d.url, d.ingested_at AS read_at,
    (SELECT count(*) FROM assistant.chunks c WHERE c.document_id = d.document_id) AS passages FROM assistant.documents d ORDER BY d.document_id"""
# Which of several manuals with the same text is shown: the simulated machine's own, then printed text
# before a checked copy of a page that a program cannot read.
_ORDER = """SELECT d.document_id FROM assistant.documents d ORDER BY (d.machine_model = %(model)s) DESC, d.page_count DESC, d.document_id"""


@dataclass(frozen=True)
class Place:
    document_id: str
    page: str
    pdf_page: int | None


@dataclass(frozen=True)
class Found:
    """One passage with its place in a manual."""

    chunk_id: str
    document_id: str
    document_title: str
    part_number: str
    revision: str
    page: str
    pdf_page: int | None
    section: str
    heading: str
    machine_model: str
    kind: str
    source_kind: str
    component_ids: tuple[str, ...]
    error_codes: tuple[str, ...]
    tags: tuple[str, ...]
    body: str
    score: float = 0.0
    # Which searches found it, and its place in each of them.
    ranks: Mapping[str, int] = field(default_factory=dict)
    also_in: tuple[Place, ...] = ()

    @property
    def title(self) -> str:
        return " › ".join(part for part in (self.section, self.heading) if part)

    @property
    def subject(self) -> Subject:
        return subject_of(self.kind, self.section, self.heading)

    @property
    def entry(self) -> tuple[str, ...]:
        """The numbered problem or the codes that a troubleshooting entry is about. All manuals number them alike."""
        if self.kind == "error_code_table":
            return self.error_codes
        named = re.search(r"\bProblem (\d+[ab]?)\b", self.heading) if self.kind == "problem" else None
        return (named.group(1),) if named else ()


@dataclass(frozen=True)
class Request:
    text: str
    codes: tuple[str, ...] = ()
    parts: tuple[str, ...] = ()
    # None searches the manuals of every machine.
    machine_model: str | None = SIMULATED_MODEL
    document_ids: tuple[str, ...] = ()
    kinds: tuple[str, ...] = ()
    # Only passages about or naming one of these parts.
    components: tuple[str, ...] = ()
    limit: int = 5
    # What the question speaks of, and the kinds of pages that would answer it.
    concepts: tuple[Concept, ...] = ()
    subjects: tuple[Subject, ...] = ()
    name_only: bool = False
    picture: bool = False
    all_codes: bool = False


@dataclass(frozen=True)
class Answer:
    request: Request
    passages: tuple[Found, ...]
    # The vector space that was used, or "" when the search by meaning was not possible.
    space: str
    # The share of the question, rare words first, that the best passage contains.
    strength: float
    elapsed_ms: float

    @property
    def supported(self) -> bool:
        """Whether the manuals speak of this at all. An error code of the machine is always in them."""
        return bool(self.passages) and (self.strength >= ENOUGH or bool(self.request.codes))


def _found(row: Sequence[Any]) -> Found:
    values = dict(zip(_COLUMNS, row, strict=True))
    for name in ("component_ids", "error_codes", "tags"):
        values[name] = tuple(values[name])
    return Found(**values)


class Search:
    def __init__(self, database: Database, registry: DataRegistry, vocabulary: Vocabulary | None = None, embedder: Embedder | None = None) -> None:
        self._database = database
        self._registry = registry
        self.vocabulary = vocabulary or Vocabulary(registry)
        # The provider's model, if there is one. The local one is read from the database.
        self._remote = embedder
        self._local: LocalEmbedder | None = None
        self._local_version: Any = None
        self._spelling: Spelling | None = None
        # What the manuals hold, with the number of passages and the time of reading that it was made from.
        self._contents: tuple[Any, str] = (None, "")
        self._lock = threading.Lock()

    def understand(self, text: str, codes: Iterable[str] = (), parts: Iterable[str] = (), **fields: Any) -> Request:
        """Reads codes, parts, other machines and the kind of question from the text, besides those that are given."""
        text = self.corrected(" ".join(text.split())[:MAX_TEXT])
        mentions = self.vocabulary.mentions(text, asked=True)
        given = [Mention((cid,), "") for cid in dict.fromkeys(parts) if not any(cid in m.component_ids for m in mentions)]
        if leaves_out_gsx(text):
            fields.setdefault("machine_model", None)
        fields["limit"] = max(1, min(int(fields.get("limit", 5)), MAX_RESULTS))
        spoken = [*mentions, *given]
        return Request(
            text, tuple(dict.fromkeys([*codes, *self.vocabulary.codes(text)])), tuple(dict.fromkeys(cid for m in spoken for cid in m.component_ids)),
            concepts=tuple(concepts(text, spoken, [self.vocabulary.names(m.component_ids) for m in spoken])), subjects=subjects_asked(text),
            name_only=is_a_name(text), picture=asks_for_a_picture(text), all_codes=asks_for_all_codes(text), **fields)

    def search(self, request: Request, ways: Collection[Way] = WAYS, weights: Weights = WEIGHTS) -> Answer:
        began = time.perf_counter()
        phrases = [(n, phrase, own) for n, concept in enumerate(request.concepts) for own, group in ((True, concept.own), (False, concept.manual)) for phrase in group]
        named = [(n, concept.part) for n, concept in enumerate(request.concepts) if concept.part and "part" in ways]
        values: dict[str, Any] = {
            "model": request.machine_model, "documents": list(request.document_ids) or None, "kinds": list(request.kinds) or None,
            "components": list(request.components) or None, "codes": list(request.codes),
            "concepts": [n for n, _, _ in phrases], "phrases": [p for _, p, _ in phrases], "own": [own for _, _, own in phrases], "alternative": ALTERNATIVE, "rare": RARE,
            "part_concepts": [n for n, _ in named], "part_ids": [part for _, part in named],
        }
        space, vector = self._vector(request) if "meaning" in ways else ("", "")
        rankings: dict[Way, list[str]] = {}
        exact: dict[str, float] = {}
        with self._database.read() as connection:
            if "words" in ways:
                rankings["words"] = [row[0] for row in connection.execute(_BY_WORDS, values)]
            if "exact" in ways and phrases:
                exact = dict(connection.execute(_BY_EXACT, values).fetchall())
            if space:
                rankings["meaning"] = [row[0] for row in connection.execute(_BY_MEANING, values | {"space": space, "vector": vector})]
            if "code" in ways and (request.codes or request.all_codes):
                rankings["code"] = [row[0] for row in connection.execute(_BY_CODE if request.codes else _ALL_CODES, values)]
            pool = list(dict.fromkeys([*exact, *(chunk_id for ids in rankings.values() for chunk_id in ids)]))
            fetched = [_found(row) for row in connection.execute(_FETCH, {"ids": pool})]
            order = [row[0] for row in connection.execute(_ORDER, {"model": request.machine_model})]
            covered = connection.execute(_COVERED, values | {"ids": pool}).fetchall() if phrases else []
        whole = sum(rarity for _, rarity, _ in covered)
        share = {chunk_id: sum(rarity for _, rarity, ids in covered if chunk_id in ids) / whole for chunk_id in pool} if whole else dict.fromkeys(pool, 0.0)
        rare = {n: rarity for n, rarity, _ in covered}
        worth = {"words": weights.words, "meaning": weights.meaning_local if space == LOCAL_MODEL else weights.meaning}
        ranked: list[Found] = []
        for found in fetched:
            ranks = {way: ids.index(found.chunk_id) + 1 for way, ids in rankings.items() if found.chunk_id in ids}
            score = sum(value / (weights.fade + ranks[way]) for way, value in worth.items() if way in ranks)
            score += self._bonus(request, found, ways, weights) + weights.exact * exact.get(found.chunk_id, 0.0)
            score += weights.covers * share[found.chunk_id] if "words" in ways else 0.0
            if found.kind == "parts" and "parts" in request.subjects:
                score += weights.parts_list + weights.parts_line * self._line(request, found, rare)
            ranked.append(_with(found, score=round(score, 5), ranks=ranks))
        ranked.sort(key=lambda f: (-f.score, order.index(f.document_id), f.chunk_id))
        passages = _once(ranked, order)[: request.limit]
        strength = max((share.get(found.chunk_id, 0.0) for found in passages), default=0.0)
        return Answer(request, tuple(passages), space, strength, (time.perf_counter() - began) * 1000.0)

    def _bonus(self, request: Request, found: Found, ways: Collection[Way], weights: Weights) -> float:
        bonus = 0.0
        if "code" in ways and (named := set(request.codes) & set(found.error_codes)):
            share = len(named) / len(request.codes)
            bonus += share * (weights.code_entry if found.kind == "error_code_table" else weights.code_listed if len(found.error_codes) > 3 else weights.code_named)
        if "part" in ways and request.parts:
            asked = {re.sub(r"\.\d\d$", "", cid) for cid in request.parts}
            about = {re.sub(r"\.\d\d$", "", tag.removeprefix("about:")) for tag in found.tags if tag.startswith("about:")}
            names = {re.sub(r"\.\d\d$", "", cid) for cid in found.component_ids}
            bonus += (weights.about_part * len(asked & about) + weights.names_part * len(asked & names)) / len(asked)
        if "code" in ways and request.all_codes and found.kind == "table":
            bonus += weights.code_entry * min(1.0, len(found.error_codes) / 12)
        if found.subject in request.subjects:
            bonus += weights.subject
        elif found.kind == "parts" and not request.name_only and "parts" not in request.subjects:
            bonus += weights.parts_catalog
        if found.kind == "figure" and not request.picture and not request.name_only:
            bonus += weights.figure
        return bonus

    @staticmethod
    def _line(request: Request, found: Found, rare: Mapping[int, float]) -> float:
        """How much of the question the best line of a parts list contains, together with the list's title."""
        title = stems(found.heading)
        lines = [stems(line) | title for line in found.body.splitlines()]
        asked = [(rare.get(n, 0.0), [stems(phrase) for phrase in (*concept.own, *concept.manual)]) for n, concept in enumerate(request.concepts)]
        whole = sum(rarity for rarity, _ in asked)
        return max((sum(rarity for rarity, phrases in asked if any(phrase <= line for phrase in phrases)) for line in lines), default=0.0) / whole if whole else 0.0

    def page(self, document_id: str, page: str) -> list[Found]:
        """Everything stored from one printed page, in reading order."""
        with self._database.read() as connection:
            found = [_found(row) for row in connection.execute(_PAGE, {"document": document_id, "page": page})]
        return sorted(found, key=lambda f: int(f.chunk_id.rsplit("/", 1)[1]))

    def contents(self) -> str:
        """What stands on which page of the manuals (contents.py), "" when none is loaded. Made anew only when the library has changed."""
        version = [(row["document_id"], row["passages"], row["read_at"]) for row in self.documents()]
        with self._lock:
            if self._contents[0] != version:
                with self._database.read() as connection:
                    rows = connection.execute(_CONTENTS, {"model": SIMULATED_MODEL})
                    names = [column.name for column in rows.description or ()]
                    self._contents = version, contents([dict(zip(names, row, strict=True)) for row in rows])
            return self._contents[1]

    def spoken(self, phrase: str) -> dict[str, tuple[int, list[str]]]:
        """On how many pages of each manual the words of a phrase stand next to each other, with the first of these pages."""
        with self._database.read() as connection:
            return {document: (count, pages) for document, count, pages in connection.execute(_SPOKEN, {"phrase": phrase, "model": SIMULATED_MODEL})}

    def beside(self, document_id: str, pdf_page: int | None) -> tuple[str | None, str | None]:
        """The printed pages to turn to, back and forward."""
        with self._database.read() as connection:
            row = connection.execute(_BESIDE, {"document": document_id, "at": pdf_page}).fetchone()
        return (row[0], row[1]) if row is not None else (None, None)

    def documents(self) -> list[dict[str, Any]]:
        """The registered manuals and how much is stored from each."""
        with self._database.read() as connection:
            rows = connection.execute(_DOCUMENTS)
            names = [column.name for column in rows.description or ()]
            return [dict(zip(names, row, strict=True)) for row in rows]

    def space(self) -> str:
        """The vector space that a search would use now."""
        stored = self._spaces()
        return self._remote.model if self._remote is not None and self._remote.model in stored else LOCAL_MODEL if LOCAL_MODEL in stored else ""

    def _spaces(self) -> dict[str, Any]:
        with self._database.read() as connection:
            return {row[0]: row[1] for row in connection.execute("SELECT model, fitted_at FROM assistant.embedding_models WHERE passages > 0")}

    def _vector(self, request: Request) -> tuple[str, str]:
        """The question as a vector: from the provider if it answers, otherwise made here."""
        stored = self._spaces()
        if self._remote is not None and self._remote.model in stored:
            try:
                return self._remote.model, as_vector(self._remote.question(request.text))
            except EmbeddingError as error:
                logger.warning("The question gets a local vector: %s", error)
        local = self._local_model(stored)
        if local is None:
            return "", ""
        # The local model knows only the manuals' words, so it gets those of the question's concepts too.
        vector = local.question(" ".join([request.text, *(phrase for concept in request.concepts for phrase in concept.manual)]))
        # A question of unknown words is a zero vector, which is near nothing.
        return (LOCAL_MODEL, as_vector(vector)) if vector.any() else ("", "")

    def _local_model(self, stored: Mapping[str, Any]) -> LocalEmbedder | None:
        if LOCAL_MODEL not in stored:
            return None
        with self._lock:
            if self._local is None or self._local_version != stored[LOCAL_MODEL]:
                with self._database.read() as connection:
                    row = connection.execute("SELECT fitted FROM assistant.embedding_models WHERE model = %s", (LOCAL_MODEL,)).fetchone()
                self._local, self._local_version = LocalEmbedder.from_bytes(row[0]), stored[LOCAL_MODEL]
                self._spelling = Spelling(self._local.words(), self.vocabulary.words())
            return self._local

    def corrected(self, text: str) -> str:
        """The question without slips of the keyboard. Without the database it stays as it is."""
        try:
            self._local_model(self._spaces())
        except DatabaseUnavailable:
            pass
        return self._spelling.corrected(text) if self._spelling is not None else text

    def knows(self, text: str) -> bool:
        """Whether the manuals and the names of parts have all words of it. Without the database nobody can tell, and it counts as known."""
        return self._spelling is None or self._spelling.knows(text)


def _with(found: Found, **changes: Any) -> Found:
    return Found(**{**found.__dict__, **changes})


def _once(ranked: Sequence[Found], order: Sequence[str]) -> list[Found]:
    """One passage for each heading of a page, and one for the same text in several manuals."""
    kept: list[list[Found]] = []
    words: list[set[str]] = []
    headings: set[tuple[str, str, str]] = set()
    for found in ranked:
        place = (found.document_id, found.page, found.heading)
        own = set(words_of(found.body))
        twin = next((i for i, group in enumerate(kept) if _same(group[0], words[i], found, own)), -1)
        if twin >= 0:
            kept[twin].append(found)
        elif place not in headings:
            kept.append([found])
            words.append(own)
            headings.add(place)
    result: list[Found] = []
    for group in kept:
        shown = min(group, key=lambda f: (f.source_kind != "pdf_text", order.index(f.document_id)))
        others = dict.fromkeys(Place(f.document_id, f.page, f.pdf_page) for f in group if (f.document_id, f.page) != (shown.document_id, shown.page))
        result.append(_with(shown, score=group[0].score, also_in=tuple(sorted(others, key=lambda p: order.index(p.document_id)))))
    return result


def _same(a: Found, a_words: set[str], b: Found, b_words: set[str]) -> bool:
    if a.document_id == b.document_id:
        return False
    if a.entry and a.kind == b.kind:
        return a.entry == b.entry
    shared = len(a_words & b_words)
    return bool(shared) and shared >= SAME_TEXT * (len(a_words) + len(b_words) - shared)
