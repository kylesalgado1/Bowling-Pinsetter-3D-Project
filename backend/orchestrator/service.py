"""One question, from its words to checked statements, as a stream of events.

    plan        how the question was read and where the answer comes from
    notice      something the player should know: the history is unreachable, no model is connected, …
    evidence    the numbered pieces that were found, each with its place; once more for what the model looked up itself
    statement   one checked statement with its kind and its evidence
    action      something the game may show
    follow_up   a question that could come next
    done        who answered, how long it took and how many statements were refused

Without a language model, or when it fails, the evidence itself is shown, labelled as what it is.
Nothing here writes an answer of its own.
"""

from __future__ import annotations

import json
import logging
import re
import time
from collections.abc import Callable, Iterable, Iterator, Sequence
from contextlib import closing
from dataclasses import dataclass, field, replace
from datetime import datetime
from typing import Any
from uuid import UUID

import psycopg

from backend.assistant.policy import AssistancePolicy, build_policy
from backend.db.database import DatabaseUnavailable
from backend.diagnostics.registry import DataRegistry
from backend.documents.search import Search
from backend.intelligence.queries import Intelligence
from backend.orchestrator.actions import MAX_ACTIONS, Action, Actions, Ordered, RefusedAction, read_call
from backend.orchestrator.checks import GIVES_WAY, OF_THE_MANUALS, Checker, Refused, Statement, alike, strays, tells_of_none, told_by
from backend.orchestrator.evidence import Evidence, Fence, entries_asked, number
from backend.orchestrator.gather import ALL_LANES, CANNOT, WORDS, ROUTES, SAFETY, Gatherer, NoManuals
from backend.orchestrator.left_out import LOOKS_BACK, beginning, fitting, left_out
from backend.orchestrator.look_up import MAX_LOOKS, LookUp, described, numbered_on
from backend.orchestrator.memory import Chat, Exchange, Memory
from backend.orchestrator.pieces import MalformedAnswer, Pieces
from backend.orchestrator.prompt import MAX_STATEMENTS, Looked, build, instructions, schema
from backend.orchestrator.question import Reader, Reading
from backend.orchestrator.subject import Subject, settle
from backend.orchestrator.wanted import may_order, wanted
from backend.orchestrator.wish import Wish, asked_about
from backend.providers.base import ProviderError
from backend.providers.chat import ChatModel, Usage
from backend.schemas.models import AssistantContext
from backend.telemetry.catalog import DRIVES
from backend.telemetry.live import LiveState, Moment

logger = logging.getLogger("bowlingsim.backend.orchestrator")

ANSWER_WITHIN_S = 90.0
MAX_FOLLOW_UPS = 3
# What the first sentences tell is worth a second try when a check refuses it for a detail.
NEAR_THE_BEGINNING = 5
_MENDABLE = re.compile(rf"{'|'.join(map(re.escape, GIVES_WAY))}|a count that|a quotation|claims a repair|names (?:no evidence|evidence that)|leaves out|describes a way|names the cause|says that the manuals")
# With less time left the model answers with what there is.
ENOUGH_S = 15.0
# How much of the evidence is shown itself when nothing that the model wrote held up.
MAX_RECORDS = 3

NOTICES = {
    "cannot": CANNOT,
    "safety": f"{CANNOT} {SAFETY}",
    "history": "The recorded history cannot be reached, so nothing about the past can be looked up.",
    "manuals": "The library of manuals cannot be reached, so no page can be quoted.",
    "no_manuals": "No manual is loaded, so no page can be searched or opened.",
    "live": "No live readings are arriving from the game.",
    "stale": "The live readings are old. The game may be closed or paused.",
    "no_model": "No language model is connected. These are the matching records and pages themselves.",
    "model_failed": "The language model did not answer. These are the matching records and pages themselves.",
    "model_stopped": "The language model stopped in the middle of its answer.",
    "unclear": "It is not clear what is meant. Name a lane, a part or an error code, or select a part in the game.",
    "not_supported": "What the language model wrote did not hold up against the sources. These are the sources themselves.",
}


@dataclass(frozen=True)
class Event:
    name: str
    data: dict[str, Any]


@dataclass
class _Answer:
    """What one answer has become so far."""

    subject: Subject
    fence: Fence
    pieces: list[Evidence]
    statements: list[Statement] = field(default_factory=list)
    # What is said to be missing before anybody has looked for it waits.
    gaps: list[Statement] = field(default_factory=list)
    # Sentences near the beginning of the answer that a check refused, for one more try.
    to_mend: list[str] = field(default_factory=list)
    # Behind how many statements each of them would have stood, and how many have been put there by now.
    gaps_at: list[int] = field(default_factory=list)
    mended: int = 0
    # Why they were refused. Set once the model has heard it.
    reasons: list[str] = field(default_factory=list)
    heard: tuple[str, ...] = ()
    # When the machines were switched on. The model is told, and may tell it.
    session_began: str = ""
    # When the machines were switched on, and the moment of the question.
    times: str = ""
    # What the model wants to see before it answers, and how often it has seen more.
    wanted: list[str] = field(default_factory=list)
    looks: int = 0
    actions: list[Action] = field(default_factory=list)
    ordered: Ordered = field(default_factory=Ordered)
    follow_ups: list[str] = field(default_factory=list)
    refused: list[str] = field(default_factory=list)
    # The evidence of the refused statements, in the order in which the model named it.
    pointed_at: list[str] = field(default_factory=list)
    usage: Usage = field(default_factory=Usage)
    began: float = 0.0
    # The model gave no whole answer, so it is not asked anything more.
    failed: bool = False
    # Until the model's first word, and until the first statement that passed the checks.
    token_ms: float | None = None
    first_ms: float | None = None

    @property
    def by_id(self) -> dict[str, Evidence]:
        return {piece.id: piece for piece in self.pieces}


class Assistant:
    def __init__(self, registry: DataRegistry, live: LiveState, intelligence: Intelligence, search: Search, memory: Memory, model: ChatModel | None,
                 clock: Callable[[], datetime] = lambda: datetime.now().astimezone()) -> None:
        self._registry = registry
        self._live = live
        self._search = search
        self._clock = clock
        self.memory = memory
        self.model = model
        # The evaluation listens here to what the game never sees: "evidence" with its whole text, and "refused" statements.
        self.watch: Callable[[str, Any], None] | None = None
        self.reader = Reader(registry, search.vocabulary)
        self.gatherer = Gatherer(registry, intelligence, search)
        self.look_up = LookUp(registry, intelligence, self.gatherer)
        self.checker = Checker(registry, search.vocabulary)
        self.actions = Actions(registry, self.gatherer.sensors)

    # ------------------------------------------------------------------ one question

    def answer(self, question: str, chat_id: UUID | None = None, context: AssistantContext | None = None, within_s: float | None = None,
               session_id: UUID | None = None) -> Iterator[Event]:
        began = time.perf_counter()
        ends = began + (within_s or ANSWER_WITHIN_S)
        now = self._clock()
        moment = self._live.now(session_id)
        chat = self.memory.open(chat_id)
        policy = build_policy(context, self._registry, question) if context is not None else None
        fence = Fence(self._registry, policy, frozenset(code for lane in moment.lanes.values() for code in (lane.display, lane.case_code) if code))
        corrected, before = self._corrected(question), self._before(chat, context, moment, now)

        def about(wish: Wish | None) -> Subject:
            reading = self.reader.read(corrected, now, wish)
            last = replace(before, parts=()) if before is not None and self._is_something_else(reading) else before
            return settle(reading, context, moment, last, self._registry, self.gatherer.watched)

        subject, read = about(None), Usage()
        if self.model is not None and subject.reading.order_unread and subject.reading.kind != "limits":
            wish, read = wanted(self.model, corrected, [turn.question for turn in chat.turns], ends - time.perf_counter())
            # The rules know every word for a manual, so a page that only the model sees is a guess.
            subject = about(wish) if wish is not None and wish.thing != "page" else subject
        yield Event("plan", {"chat_id": str(chat.chat_id), "kind": subject.reading.kind, "sources": list(ROUTES[subject.reading.kind]), "lanes": list(subject.lanes),
                             "codes": list(subject.codes), "parts": list(subject.parts)})
        if subject.reading.kind == "limits" or subject.reading.operates:
            # Told by the application itself, so it does not hang on what a model writes.
            yield self._notice("safety" if subject.reading.has("bypass") else "cannot")
        got = self.gatherer.gather(subject, fence, moment, now)
        subject = got.subject
        out = _Answer(subject, fence, number(got.pieces), usage=read, began=began)
        for missing in dict.fromkeys(got.missing):
            yield self._notice(missing)
        if moment.known and moment.stale and any(piece.source == "live" for piece in out.pieces):
            yield self._notice("stale")
        if self.watch is not None:
            self.watch("evidence", out.pieces)
        yield Event("evidence", {"items": [piece.plain() for piece in out.pieces]})
        out.ordered = self.actions.asked_for(subject, fence, out.pieces, manuals=not {"manuals", "no_manuals"} & set(got.missing))
        for action in out.ordered.actions:
            out.actions.append(action)
            yield Event("action", action.plain())
        for why in out.ordered.refused if not subject.unclear else ():
            yield Event("notice", {"code": "not_shown", "text": why})
        try:
            for event in self._written(question, chat, out, policy, moment, now, ends):
                yield event
                if event.name == "statement" and out.first_ms is None:
                    out.first_ms = round((time.perf_counter() - began) * 1000.0, 1)
            beside = [] if subject.reading.to_the_program else [*self._also_meant(subject, about, out, chat, ends), *self.actions.at_hand(subject, fence, out.pieces, self.gatherer.watched)]
            for action in beside:
                yield from self._offer(action, out)
        finally:
            # Also when the player stops the answer half-way: what was shown was said.
            if out.statements:
                self._remember(question, chat, out, moment, began)
        yield Event("done", {
            "chat_id": str(chat.chat_id), "provider": self._name(), "model": self.model.model if self.model is not None else None, "ms": round((time.perf_counter() - began) * 1000.0, 1),
            "first_token_ms": out.token_ms, "first_ms": out.first_ms, "statements": len(out.statements), "refused": len(out.refused), "tokens": {"read": out.usage.read, "written": out.usage.written, "cached": out.usage.cached}})

    def _corrected(self, question: str) -> str:
        try:
            return self._search.corrected(question)
        except (DatabaseUnavailable, psycopg.Error):
            return question

    def _is_something_else(self, reading: Reading) -> bool:
        """"What does the frobnicator do?" after a question about the sweep motor: no part and no manual has that name, so it is not the motor."""
        name = asked_about(reading.text) if reading.names_nothing and not (reading.refers or reading.continues) else ""
        return bool(name) and not self._search.knows(name)

    def _before(self, chat: Chat, context: AssistantContext | None, moment: Moment, now: datetime) -> Subject | None:
        """What the last question was about. A conversation from before a restart is read again."""
        if chat.subject is None and chat.turns:
            chat.subject = settle(self.reader.read(chat.turns[-1].question, now), context, moment, None, self._registry, self.gatherer.watched)
        return chat.subject

    def _name(self) -> str:
        return self.model.name if self.model is not None else "records"

    @staticmethod
    def _notice(code: str) -> Event:
        return Event("notice", {"code": code, "text": NOTICES[code]})

    # ------------------------------------------------------------------ the model's part

    def _instructions(self, model: ChatModel) -> str:
        """The same text for every question. A model that keeps long texts also gets the list of what stands on which page."""
        contents = ""
        if getattr(model, "long_prompts", False):
            try:
                contents = self._search.contents()
            except (DatabaseUnavailable, psycopg.Error):
                logger.warning("The contents of the manuals could not be read")
        def named(parts: Iterable[str]) -> str:
            return ", ".join(f"{part} ({self._registry.display_name(part)})" for part in parts)

        repaired = sorted({step.target_component_id for procedure in self._registry.procedures.values() for step in procedure.steps} - set(self.gatherer.sensors) - set(DRIVES.values()))
        names = f"sensor_id, the switches: {named(self.gatherer.sensors)}\ncomponent_id of component_usage, the drives: {named(DRIVES.values())}\ncomponent_id of maintenance, also: {named(repaired)}"
        return instructions(described(self._registry), names, contents)

    def _asked(self, model: ChatModel, question: str, chat: Chat, out: _Answer, policy: AssistancePolicy | None, moment: Moment, now: datetime, ends: float) -> Iterator[Event]:
        """Asks the model, fetches what it wants to see, and asks again with that. What it calls missing before anybody has looked for it is looked for as well."""
        system = self._instructions(model)
        began = datetime.fromtimestamp(moment.session.at, now.tzinfo) if moment.session is not None else None
        out.session_began = f"{began:%Y-%m-%d %H:%M:%S}" if began is not None else ""
        out.times = f"{out.session_began} {now:%Y-%m-%d %H:%M:%S}"
        looked = Looked()
        while True:
            out.wanted.clear()
            yield from self._read(model, system, build(question, out.subject, out.pieces, list(chat.turns), policy, now, out.ordered.words(), began, looked), out, chat, ends)
            unproven = [gap.text for gap in out.gaps]
            if ends - time.perf_counter() < ENOUGH_S:
                return
            if out.looks >= MAX_LOOKS or not (out.wanted or unproven):
                break
            found = self.look_up.fetch(out.wanted, out.pieces, out.fence, moment, now) if out.wanted else None
            new = found.pieces if found is not None else []
            if unproven:
                in_the_manuals = [text for text in unproven if OF_THE_MANUALS.search(text)]
                new += numbered_on(self._looked_for(in_the_manuals, question, out), [*out.pieces, *new])
                if not new and in_the_manuals:
                    # A search for its very subject has brought nothing either.
                    break
                out.gaps.clear()
            out.looks += 1
            out.pieces += new
            if new:
                if self.watch is not None:
                    self.watch("evidence", out.pieces)
                yield Event("evidence", {"items": [piece.plain() for piece in new]})
            looked = Looked(tuple(found.nothing) if found is not None else (), tuple(statement.text for statement in out.statements), tuple(unproven), last=out.looks >= MAX_LOOKS)
        # A model on this computer takes too long for a second try, and while a cause is kept back no reason may point at it.
        if not out.to_mend or not getattr(model, "long_prompts", False) or self.checker.keeps_back(out.fence):
            return
        out.looks, out.heard = MAX_LOOKS, tuple(out.reasons)
        looked = Looked(told=tuple(statement.text for statement in (*out.statements, *out.gaps)), refused=tuple(out.to_mend), last=True)
        try:
            yield from self._read(model, system, build(question, out.subject, out.pieces, list(chat.turns), policy, now, out.ordered.words(), began, looked), out, chat, ends)
        except (ProviderError, MalformedAnswer) as error:
            # The answer stands without it.
            logger.info("No second try for %d sentence(s): %s", len(out.to_mend), error)
        finally:
            # What comes now stands at the end again.
            out.heard = ()

    def _looked_for(self, texts: Sequence[str], question: str, out: _Answer) -> list[Evidence]:
        try:
            known = {piece.text for piece in out.pieces}
            return [piece for piece in self.look_up.for_the_missing(texts, question, out.fence) if piece.text not in known]
        except (NoManuals, DatabaseUnavailable, psycopg.Error):
            return []

    def _written(self, question: str, chat: Chat, out: _Answer, policy: AssistancePolicy | None, moment: Moment, now: datetime, ends: float) -> Iterator[Event]:
        if out.subject.reading.to_the_program:
            # Told already, and there is nothing that a model could add.
            return
        if self.model is None:
            yield self._notice("no_model")
            yield from self._records(out)
            return
        failed = ""
        try:
            yield from self._asked(self.model, question, chat, out, policy, moment, now, ends)
        except (ProviderError, MalformedAnswer) as error:
            logger.warning("The language model failed: %s", error)
            failed, out.failed = "model_stopped" if out.statements or out.gaps else "model_failed", True
        yield from self._entry(out)
        for raw in left_out(out.subject, out.pieces, out.statements, out.pointed_at, out.fence.policy is None or out.fence.guides):
            statement = self._checked(raw, out)
            if statement is not None:
                yield self._shown(statement, out)
        if not any(statement.kind == "question" for statement in out.statements):
            yield from self._missing(out.gaps, out, chat)
        if out.refused:
            logger.info("%d statement(s) refused: %s", len(out.refused), "; ".join(out.refused))
        if failed:
            yield self._notice(failed)
        if not out.statements and out.subject.unclear:
            yield self._notice("unclear")
        elif not out.statements:
            if not failed and out.pieces:
                yield self._notice("not_supported")
            yield from self._records(out)

    def _read(self, model: ChatModel, system: str, prompt: str, out: _Answer, chat: Chat, ends: float) -> Iterator[Event]:
        """Reads one answer while it arrives and hands on what passes the checks."""
        pieces = Pieces()
        with closing(model.stream(system, prompt, schema(() if model.fixed_schema else out.pieces), max(0.1, ends - time.perf_counter()))) as stream:  # type: ignore[type-var]
            for part in stream:
                if isinstance(part, Usage):
                    out.usage = out.usage + part
                    continue
                if out.token_ms is None:
                    out.token_ms = round((time.perf_counter() - out.began) * 1000.0, 1)
                if time.perf_counter() > ends:
                    raise ProviderError("no complete answer in time")
                for name, value in pieces.feed(part):
                    if name == "look_up":
                        if isinstance(value, str) and out.looks < MAX_LOOKS:
                            out.wanted.append(value)
                    elif out.wanted:
                        # It comes again with what was looked up. It is read to its end all the same, because only there it tells what it cost.
                        continue
                    elif name == "statements":
                        yield from self._statement(value, out, chat)
                    elif name == "actions" and isinstance(value, str):
                        yield from self._action(value, out)
                    elif name == "follow_ups" and isinstance(value, str):
                        yield from self._follow_up(value, out)
        if not pieces.done:
            raise ProviderError("the answer ended early")

    def _checked(self, raw: object, out: _Answer) -> Statement | None:
        try:
            return self.checker.check(raw, out.by_id, out.subject, out.fence, any(statement.kind == "question" for statement in out.statements), out.times, out.heard)
        except Refused as reason:
            self._refuse(str(reason), raw, out)
            return None

    def _refuse(self, why: str, raw: object, out: _Answer) -> None:
        out.refused.append(why)
        named = raw.get("evidence") if isinstance(raw, dict) else None
        out.pointed_at += [name for name in named if name in out.by_id and name not in out.pointed_at] if isinstance(named, list) else []
        if self.watch is not None:
            self.watch("refused", {"why": why, "statement": json.dumps(raw, ensure_ascii=False)})

    def _gap(self, gap: Statement, out: _Answer, chat: Chat) -> Iterator[Event]:
        """What is said to be missing. "No stop with EL is recorded on lane 4 today" is an answer, and anything else is only shown once somebody has looked for it."""
        if tells_of_none(gap.text):
            yield self._shown(gap, out)
        elif not out.looks:
            out.gaps.append(gap)
        else:
            yield from self._missing([gap], out, chat)

    def _missing(self, gaps: Sequence[Statement], out: _Answer, chat: Chat) -> Iterator[Event]:
        """Shown unless the answer or a page that it cites tells just that."""
        reading = out.subject.reading
        earlier = chat.turns[-1].question if chat.turns and (reading.refers or reading.continues or reading.fragment) else ""
        asked = " ".join([reading.text, earlier, *out.subject.codes, *(f"lane {lane}" for lane in out.subject.lanes), *(self._registry.display_name(part) for part in out.subject.parts)])
        # Once the records have told something, only what the question itself asks for can still be missing.
        from_records = reading.kind in LOOKS_BACK and any(statement.kind == "simulated" for statement in out.statements)
        cited = {name for statement in out.statements for name in statement.evidence}
        told = [statement.text for statement in out.statements] + [line for piece in out.pieces if piece.id in cited and piece.source == "document" for line in piece.text.split("\n")]
        for gap in gaps:
            if any(told_by(gap.text, text) for text in told):
                self._refuse("says that something is missing that the answer tells", {"kind": gap.kind, "text": gap.text}, out)
            elif from_records and strays(gap.text, asked):
                self._refuse("says that something is missing that the question does not ask for", {"kind": gap.kind, "text": gap.text}, out)
            else:
                yield self._shown(gap, out)

    def _statement(self, raw: object, out: _Answer, chat: Chat) -> Iterator[Event]:
        if len(out.statements) + len(out.gaps) >= MAX_STATEMENTS:
            return
        refused = len(out.refused)
        statement = self._checked(raw, out)
        if len(out.refused) > refused and len(out.statements) < NEAR_THE_BEGINNING and _MENDABLE.match(out.refused[-1]) and isinstance(raw, dict):
            reasons = self.checker.reasons(raw, out.by_id, out.subject, out.fence, out.times) or (out.refused[-1],)
            out.to_mend.append(f"{raw.get('text')} (The check: {'; '.join(reasons)})")
            out.gaps_at.append(len(out.statements))
            out.reasons += reasons
        # A question back opens an answer and never ends it.
        if statement is None or statement.kind == "question" and (self._place(out) or out.gaps and not out.subject.unclear):
            return
        if any(alike(statement.text, earlier.text) for earlier in (*out.gaps, *out.statements)):
            return
        if statement.kind == "unavailable":
            yield from self._gap(statement, out, chat)
        else:
            yield self._shown(statement, out)

    def _entry(self, out: _Answer) -> Iterator[Event]:
        """What the manuals say about the symptom in the question, when the model has passed it over."""
        cited = {name for statement in out.statements for name in statement.evidence}
        if any(piece.id in cited and piece.source == "document" for piece in out.pieces) or any(statement.kind == "question" for statement in out.statements):
            # The answer already rests on a page of a manual.
            return
        entries = [piece for piece, _ in entries_asked(out.subject.reading, out.pieces)] if out.fence.policy is None or out.fence.guides else []
        if entries:
            statement = self._checked({"kind": "documented", "text": f"The troubleshooting entry that comes closest: {beginning(entries[0].text)}", "evidence": [entries[0].id]}, out)
            if statement is not None:
                yield self._shown(statement, out)

    @staticmethod
    def _place(out: _Answer) -> int:
        return min(out.gaps_at[min(out.mended, len(out.gaps_at) - 1)] + out.mended, len(out.statements)) if out.heard else len(out.statements)

    def _shown(self, statement: Statement, out: _Answer) -> Event:
        """``n`` is the place in the answer. A sentence of the second try goes where the refused one would have stood, and those behind it move on."""
        at = self._place(out)
        out.statements.insert(at, statement)
        out.mended += bool(out.heard)
        return Event("statement", {"n": at + 1, "kind": statement.kind, "text": statement.text, "evidence": list(statement.evidence), "citations": self._citations([statement], out)})

    def _action(self, text: str, out: _Answer) -> Iterator[Event]:
        call = read_call(text)
        if call is None or sum(not action.asked for action in out.actions) >= MAX_ACTIONS:
            return
        cited = {name for statement in out.statements for name in statement.evidence}
        try:
            action = self.actions.build(*call, out.subject, out.fence, [piece for piece in out.pieces if piece.id in cited])
        except RefusedAction as reason:
            logger.info("Action refused: %s", reason)
            return
        yield from self._offer(action, out)

    def _also_meant(self, subject: Subject, about: Callable[[Wish | None], Subject], out: _Answer, chat: Chat, ends: float) -> list[Action]:
        """What the language model takes a message to ask for in which the rules see no order: "error history
        lane 3". It may be wrong about that, so it becomes a button and nothing is shown unasked."""
        reading = subject.reading
        if self.model is None or out.failed or reading.wishes or reading.order_unread or reading.operates or reading.kind in ("limits", "about") or not may_order(reading.text):
            return []
        wish, read = wanted(self.model, reading.text, [turn.question for turn in chat.turns], ends - time.perf_counter())
        out.usage = out.usage + read
        if wish is None or (wish.affected or wish.thing == "suspects") and out.fence.policy is not None and not out.fence.guides:
            return []
        return [replace(action, asked=False) for action in self.actions.asked_for(about(wish), out.fence, out.pieces).actions[:MAX_ACTIONS]]

    def _offer(self, action: Action, out: _Answer) -> Iterator[Event]:
        """One button more, unless there is the same one or there are enough."""
        if sum(not other.asked for other in out.actions) < MAX_ACTIONS and all((action.name, action.arguments) != (other.name, other.arguments) for other in out.actions):
            out.actions.append(action)
            yield Event("action", action.plain())

    def _follow_up(self, text: str, out: _Answer) -> Iterator[Event]:
        text = " ".join(text.split())
        if len(out.follow_ups) < MAX_FOLLOW_UPS and 8 <= len(text) <= 120 and text.endswith("?") and not re.search(r"[<\[{`]|https?:", text) \
                and self.reader.read(text, self._clock()).kind != "limits" and text.lower() not in {other.lower() for other in out.follow_ups}:
            out.follow_ups.append(text)
            yield Event("follow_up", {"text": text})

    # ------------------------------------------------------------------ without a model

    def _records(self, out: _Answer) -> Iterator[Event]:
        """The evidence as it is, the kind of source that the question asks for first."""
        if out.subject.unclear:
            yield self._notice("unclear")
            return
        order = {"status": "BCLHSD", "history": "BHLSDC", "maintenance": "BHLSDC", "recurring": "BHDSLC", "troubleshoot": "BCDHLS", "limits": "BDSCLH"}.get(out.subject.reading.kind, "BSDHLC")
        asked = [piece for piece in out.pieces if piece.title not in (ALL_LANES, WORDS) and not (piece.source == "context" and out.subject.reading.kind in ("code", "explain", "limits", "recurring", "lookup"))]
        asked.sort(key=lambda piece: order.index(piece.id[0]))
        if out.refused:
            # What the model wrote did not hold up, but it often looked at the right place.
            asked = [out.by_id[name] for name in out.pointed_at][:MAX_RECORDS] or asked[:MAX_RECORDS]
        for piece in asked[:MAX_STATEMENTS - 1]:
            lines = fitting(piece.text, out.subject.reading.text) if piece.source == "document" else ""
            text = f"{piece.title}. {lines or beginning(piece.text)}" if piece.source != "limits" else piece.text
            kind = "documented" if piece.documented else "unavailable" if piece.source == "limits" and piece.title.startswith(("Nothing", "No ")) else "simulated"
            yield self._shown(Statement(kind, text, (piece.id,)), out)

    # ------------------------------------------------------------------ afterwards

    def _citations(self, statements: Sequence[Statement], out: _Answer) -> list[dict[str, Any]]:
        by_id = out.by_id
        places = [by_id[name].place for statement in statements for name in statement.evidence]
        return [place.plain() for place in dict.fromkeys(places) if place is not None]

    def _remember(self, question: str, chat: Chat, out: _Answer, moment: Moment, began: float) -> None:
        cited = {name for statement in out.statements for name in statement.evidence}
        self.memory.add(chat, out.subject, Exchange(
            chat.chat_id, moment.session.id if moment.session is not None else None, out.subject.lane or out.subject.here, question, " ".join(statement.text for statement in out.statements),
            self._citations(out.statements, out), [action.plain() for action in out.actions],
            [{**piece.plain(), "cited": piece.id in cited} for piece in out.pieces] + [{"id": f"#{n}", "source": "statement", "kind": s.kind, "text": s.text, "evidence": list(s.evidence)} for n, s in enumerate(out.statements, 1)],
            self._name(), round((time.perf_counter() - began) * 1000.0)))

