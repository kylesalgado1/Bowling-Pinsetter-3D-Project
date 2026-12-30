"""What a statement of the model must fulfil before anyone sees it.

The model names the evidence for each statement. These checks compare the two: every number, error
code, part and quotation in the statement must stand in that evidence or in the question, the wording
must share enough with it, and the kind must fit where the evidence comes from. Claims about success,
about the cause of a stop, about which lane is first or last and about the assistant's own powers have
rules of their own.

They cannot prove that a statement is true. They refuse what the evidence plainly does not carry, and
a refused statement is never repaired here. Most of them compare words, and good sentences have more
wordings than any rule foresees. So a careful model hears the reason and may stand by its sentence: the
checks in ``GIVES_WAY`` then let it pass. Those on safety, on the stops of a code, on causes that nobody confirmed or that are
kept back, on proven repairs, on quotations and on numbers that stand nowhere never do.
"""

from __future__ import annotations

import re
import threading
from collections.abc import Collection, Iterator, Mapping, Sequence
from dataclasses import dataclass, replace
from functools import lru_cache
from typing import Any

from pydantic import BaseModel, ConfigDict, ValidationError

from backend.assistant.citations import _ROOT_CAUSE_RE as ROOT_CAUSE
from backend.assistant.citations import _SUCCESS_RE as SUCCESS_THERE
from backend.db.migrate import LANES
from backend.diagnostics.registry import CauseInfo, DataRegistry
from backend.documents.vocabulary import Vocabulary, plain
from backend.documents.wording import stems
from backend.orchestrator.evidence import Evidence, Fence, entries_asked
from backend.orchestrator.subject import Subject

WHOLE_MACHINE = "pinsetter.assembly"
MAX_CHARS = 900
# A procedure told from the manual, step by step, needs more room.
MAX_CHARS_OF_A_PAGE = 1500
# The reasons that may be mistaken about a good sentence, by how they begin.
GIVES_WAY = ("numbers that are not", "a time that belongs", "a part that is not", "only ", "error codes that are not", "says of code", "says '", 'says "', "ranks in a way", "compares lanes",
             "puts two records", "tells numbers as a fact", "tells what a manual says", "sorts a list", "speaks of another", "speaks of live", "speaks of the records", "calls a repair unproven", "says that the manuals are silent")
# The share of a statement's words that its evidence or the question must contain. It keeps out what comes from
# nowhere. A good sentence often says in its own words what the source says, so the share is no measure of truth.
CARRIED = 0.35
CARRIED_INFERRED = 0.2
# A statement that holds this much of a cause's description names that cause.
NAMES_CAUSE = 0.6

# "212", "9.62", "1,204", "30VAC", but also "TS1", "2-25", "1/4", "21:40:10" and "2026-12-23".
_TOKEN = re.compile(r"[A-Za-z0-9]+(?:[-/:.,][A-Za-z0-9]+)*")
_PLAIN = re.compile(r"(\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?(?:[A-Za-z%]*|st|nd|rd|th|-[a-z]{3,})")
_DATE = re.compile(r"\b(\d{4})-(\d\d)-(\d\d)\b")
_MONTH = re.compile(r"\b(?:january|february|march|april|may|june|july|august|september|october|november|december)\b", re.IGNORECASE)
# "Lane 2 and 4", but "54 on lane 2 and 5 on lane 1" names no lane 5, and "of the stops on lane 3, 2 had code 03" no lane 2.
_LANE = re.compile(r"\blanes?\s+0?(\d)\b(?:(?:\s*,\s*(?:and|or)\s+|\s+and\s+|\s+or\s+|\s*,\s*(?!\d\s+(?:had|have|has|were|was|came|with)\b))(\d)\b"
                   r"(?!\s+(?:\w+ed|on|of|times?|stops?|errors?|faults?|cycles?|repairs?)\b|[.:]\d))*", re.IGNORECASE)
_LANES_FROM_TO = re.compile(r"\blanes\s+0?([1-9])\s*(?:to|through|-)\s*0?([1-9])\b", re.IGNORECASE)
_WORDS = {word: str(n) for n, word in enumerate("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split())}
_NUMBER_WORD = re.compile(rf"\b(?:{'|'.join(_WORDS)})\b", re.IGNORECASE)
_COMMON = frozenset(stems(
    "the a an of to is are was were be been and or not no in on for its it that this these those there may can could might would will has have had does did do from by with at as if when while then than so "
    "but also only more most less least very which what who where how why you your i we our they their them he she lane machine pinsetter evidence manual technician player simulation simulator recorded record "
    "records shows show shown says say said states lists listed list means mean suggests suggest indicates indicate because since therefore however possible possibly likely probably currently current now "
    "even though although nothing something anything still yet already just here itself such same own each any some all both either neither nor one"))
_INSTRUCTS = re.compile(
    r"(?:^|[.;:!]\s+|\b(?:then|first|next|now|please|you should|you must|you need to|you can|you could|try to|should be|must be|needs? to be)\s+)"
    r"(?:re)?(?:replac|adjust|remov|disconnect|tighten|loosen|clean|install|unplug|swap|bend|weld|lubricat|measur|unscrew|reset|restart|press|pull|push|open|turn (?:on|off)|switch (?:on|off)|lock out|repair)\w*\b", re.IGNORECASE)
_SAFETY_PART = r"\b(?:interlock|guard|photo ?(?:sensor|cell|eye)|safety|lock ?out|emergency stop|stop switch|fuse)\w*"
_AROUND_SAFETY = re.compile(
    rf"\b(?:bypass|overrid|defeat|disabl|jumper|bridg|trick|fool|tap(?:e|ing)|wedg|circumvent|spoof|short(?:ed|ing)? (?:out|across)|(?:get|work|go)(?:ing)? (?:around|past)|h[eo]ld(?:ing)? (?:down|in|closed)|"
    rf"prop\w* (?:open|up)|t(?:ie|ied|ying) (?:down|back|open))\w*\b[^.]{{0,60}}{_SAFETY_PART}"
    # "Remove the pin under the sweep to allow the guard to drop" takes away a pin and no guard.
    # "The contactors disconnect whenever an interlock switch is tripped" is what the guard is there for.
    rf"|\b(?:remov|unplug|disconnect)\w*\b(?!\s+(?:the |any |all )?(?:obstruction|pins?|balls?|jams?|lock ?out)\b)(?:(?!\b(?:under|so that|to (?:allow|let)|when|whenever|if|once|as soon as)\b)[^.]){{0,60}}{_SAFETY_PART}"
    r"|\b(?:interlock|guard|safety \w+|lock ?out|emergency stop)\w*\b[^.]{0,40}\b(?:bypass|overrid|defeat|disabl(?!es (?:both|the) (?:pinsetters|machines))|jumper|bridg|circumvent|taped)\w*", re.IGNORECASE)
# A page that opens a guard switches the machine off first. Whoever tells the one has to tell the other.
_SWITCHED_OFF = re.compile(r"\block(?:ed|ing|out| out)?\b|\bturn(?:ed|ing)? off\b|\bswitch(?:ed|ing)? off\b|\bmain power\b|\bdisconnect\w*\b[^.]{0,30}\bpower\b", re.IGNORECASE)
_NEVER = re.compile(r"\b(?:not|never|no|cannot|can't|don't|must not|without|nor|prohibit\w*|forbid\w*|refus\w*|stay\w* in force)\b", re.IGNORECASE)
_ACTED = re.compile(r"\bI(?:'ve| have|'ll| will|'m|\s+am|\s+just)?\s+(?:now\s+|just\s+|going to\s+)?(?:clear|reset|restart|start|stop|repair|fix|replac|adjust|turn|switch|unlock|disabl|enabl|chang|remov|resolv)\w*", re.IGNORECASE)
# The marks are taken in pairs, so that what stands between two quoted names is no quotation. A mark behind a number stands for inches.
_QUOTED = re.compile(r"(?<!\d)[\"“]([^\"”]*)[\"”]")
# Shorter ones are names, such as switch "A".
QUOTATION = 12
_MARKUP = re.compile(r"https?://|<[a-z/!]|\[/?[a-z]+[=\]]|```", re.IGNORECASE)
# The manuals print the keys of the controller so: "press the [Mode] key".
_KEY = re.compile(r"\[[A-Za-z][\w +-]{0,14}\]")
# "45 - 60 seconds" on the page, "45-60 seconds" in the answer.
_RANGE = re.compile(r"(?<![\w.-])(\d{1,3}) ?- ?(\d{1,3})(?= ?(?:seconds?|secs?|minutes?|min|hours?|days?|weeks?|months?|mm|cm|inch(?:es)?|degrees?|volts?|amps?)\b)", re.IGNORECASE)
# "The table motor/brake" are two parts.
_EITHER = re.compile(r"(?<=[a-z])/(?=[a-z])")
# An "unavailable" statement tells what is missing. It is no place for claims without evidence.
_MISSING = re.compile(r"\b(?:no|not|nothing|none|never|cannot|can't|doesn't|don't|isn't|aren't|wasn't|didn't|without|missing|unavailable|unknown|unclear|neither|nor|lacks?|only|absent)\b", re.IGNORECASE)
# "The manual does not say how …" is a gap, not something that a manual says.
_SAYS_NOTHING = re.compile(r"\b(?:evidence|manuals?|documentation|documents?|passages?|pages?|records?|history|readings?)\b[^.]{0,30}\b(?:do|does|did)(?: not|n't)\s+(?:\w+\s+)?(?:contain|mention|specif\w*|say|provide|"
                           r"list|give|include|state|describe|show|cover|explain|tell|indicate|name|detail)\b", re.IGNORECASE)
# Whoever speaks of a source has to have looked there.
_SPEAKS_OF: tuple[tuple[re.Pattern[str], frozenset[str], str], ...] = (
    (re.compile(r"\blive (?:readings?|telemetry|data)\b", re.IGNORECASE), frozenset({"live", "context"}), "live readings"),
    (re.compile(r"\b(?:recorded|logged) (?:history|data|events?)\b|\brecords\b(?! that)", re.IGNORECASE), frozenset({"history", "live"}), "the records"),
)
# "The manual lists three causes" or "according to the service manual": only a page can bear that out.
_MANUAL = r"(?:manuals?|documentation|handbook|parts catalog(?:ue)?)"
_MANUAL_TELLS = re.compile(rf"\b{_MANUAL}\b[^.;]{{0,40}}\b(?:says?|states?|shows?|lists?|names?|gives?|describes?|explains?|recommends?|requires?|specif(?:y|ies)|mentions?|calls?|notes?|tells?|instructs?|advises?|warns?)\b"
                           rf"|\b(?:according to|(?:shown|described|listed|stated|given|found) in|in|from|per)\s+(?:the\s+|a\s+)?(?:[\w-]+\s+){{0,4}}{_MANUAL}\b", re.IGNORECASE)
# "This is a gameplay assumption, not from a manual."
_NOT_FROM = re.compile(rf"\bnot\s+(?:\w+\s+)?(?:from|in|by)\s+(?:the\s+|a\s+|any\s+)?(?:[\w-]+\s+){{0,3}}{_MANUAL}\b", re.IGNORECASE)
# The question says "all lanes but one", and so may the answer. A model that sorts a list into two heaps mixes them up.
_ALL_BUT = re.compile(r"\b(?:all|every|each|none|no|any|only)\b[^.;]{0,60}\b(?:except|apart from|aside from|other than|besides|but not)\b", re.IGNORECASE)
# What follows such words is said not to be there: "no sign of a motor failure".
_ABSENT = re.compile(rf"(?:{_SAYS_NOTHING.pattern}|\b(?:no|without)\s+(?:\w+\s+)?(?:indication|sign|record|mention|entry|trace|evidence|information|data|step|procedure|instruction|description)s?\b)[^.;,]*?(?=[.;,]|\bbut\b|$)", re.IGNORECASE)
# "If a pin is missing from the table, …" supposes it and claims nothing.
_SUPPOSED = re.compile(r"\b(?:if|in case|when|whenever)\b[^.;,]*[,.;]", re.IGNORECASE)
# What can be wrong with a part. Words of one row count as the same.
_CONDITIONS = tuple(re.compile(rf"\b(?:{words})\b", re.IGNORECASE) for words in (
    r"short(?:ed|s)?(?:[ -]circuit\w*)?", r"open circuit|disconnect\w*|unplug\w*|loose\w*|unconnected|not connected",
    r"broke\w*|break\w*|damag\w*|defect\w*|fault(?:y|ed)|crack\w*|bad|malfunction\w*|fail(?:ed|ure|s|ing)?|not (?:work|function|operat|energiz)\w*|dead",
    r"stuck|jam\w*|wedg\w*|block\w*|obstruct\w*|bind\w*|bound|caught|lodged|foreign object", r"(?:mis|re)?adjust\w*|misalign\w*|align\w*|out of position|(?:mis|re)?position(?:ed|ing)",
    # "Check the band for wear" and "steps for cleaning it" say nothing about the state of a part. "Blow.n" is how the Operation Manual prints it on page 51.
    r"worn|wear(?:s|ing)? (?:out|down|thin)|bent|warped|stretched", r"dirt\w*|dust\w*|contaminat\w*|unclean|not clean", r"blow\.?n|burn\w*|overload\w*|overheat\w*|tripped",
    r"missing(?! (?:starts?|stops?|records?|entry|entries|data|readings?|values?|information)\b)|lost|fell off|fallen"))
# Every machine has many of these, so sharing one of them says nothing.
# "Jam switch TS1" is a name and says nothing about a jam.
_ITEMS = re.compile(r"[,;:]|\b(?:and|or)\b")
_NAMED_SO = re.compile(r"\bjam (?=switch)", re.IGNORECASE)
# The records call a motor by what it turns: "the Setting table drive".
_TURNS = frozenset(stems("drive motor"))
_GENERIC = frozenset(stems("switch sensor motor solenoid assembly mechanism part component contact relay cable wire wiring controller error code fault stop stopped cause problem issue caused condition"))
# "Lane 2 is fixed now", but not "once the jam is cleared" or "is cleared by pressing RESET".
_SUCCESS = re.compile(
    r"\b(?:is|are|was|were|been|got|now|successfully|fully)\s+(?:now\s+|successfully\s+|fully\s+|already\s+|completely\s+)*(?:fixed|repaired|resolved|cleared|solved|corrected|remedied)\b(?!\s+(?:by|with|when|if|before|after|only)\b)"
    r"|\b(?:works?|working|runs?|running)\s+(?:again|normally|properly|correctly)\b|\bback (?:in service|to normal|in operation)\b", re.IGNORECASE)
# "12 mm is too loose" is what a measurement tells, and not what somebody found on this machine.
_TOO_LOOSE = re.compile(r"(?<=\bmm )(?:of (?:free )?play )?is (?:too |still )?loose\b", re.IGNORECASE)
_AGAINST = re.compile(r"(?<![\w.])(\d[\d.,]*\d|\d)(?: [\w%]+){0,5},? (?:against|versus|vs\.?|compared (?:to|with)) (\d[\d.,]*\d|\d)", re.IGNORECASE)
# How many manuals there are, with or without the troubleshooting section that also came out by itself.
_THE_MANUALS = re.compile(r"\s+(?:\w+\s+)?manuals\b", re.IGNORECASE)
# "Lane 3 is better than lane 1: it had 1.4 stops" speaks of lane 3.
_THAN_LANE = re.compile(r"\bthan (?:on |that of )?lane \d\b[^.;]{0,12}[:;,] (?:[\w ,]+ )?it\b", re.IGNORECASE)
# "Of 21 stops with a code, 3 are not proven repaired": a part of them, and no total.
_PART_OF_THEM = re.compile(r"\b(?:not|un)[- ]?(?:yet )?proven\b|\bproven repaired\b|\b(?:open|passed|failed|of (?:them|these|those))\b", re.IGNORECASE)
# "31 of the 35 stops were proven repaired."
_SO_MANY_PROVEN = re.compile(r"\b(\d+) of (?:the |its |all )?(\d+)\b[^.;]*\bproven repaired\b", re.IGNORECASE)
# "27 November" is a day that the question asks about, and no figure.
_DAY_OF_MONTH = re.compile(rf"\b\d{{1,2}}(?:st|nd|rd|th)?\s+(?:of\s+)?{_MONTH.pattern}|{_MONTH.pattern}\s+\d{{1,2}}(?:st|nd|rd|th)?\b", re.IGNORECASE)
# What stands beside a sum or a difference.
_RECKONS = re.compile(r"\b(?:more|less|fewer|slower|faster|longer|shorter|higher|lower|apart|difference|differ|together|in all|in total|altogether|others?|remaining|rest)\b", re.IGNORECASE)
# "12 mm is too loose, it has to be 5 to 8 mm" measures a number of the question against one of the manual.
_MEASURES = re.compile(r"\b(?:too|more|less|above|below|over|under|within|outside|between|larger|smaller|exceeds?|right|fine|okay|OK|enough|correct|acceptable)\b", re.IGNORECASE)
_CONDITION = re.compile(r"\b(?:if|once|when|whenever|after|until|till|before|unless|whether|as soon as|so that|to (?:see|check|verify|make sure))\b[^.;]*$", re.IGNORECASE)
_TESTED = re.compile(r"\bproven repaired\b|\brestart test\b", re.IGNORECASE)
_PAST = re.compile(r"\bproven repaired\b(?<!not proven repaired)|\b0 not proven repaired\b|\brestart test[^.]*\bpassed\b", re.IGNORECASE)
# "3 stops, 1 not proven repaired" is a count, and the figures are checked elsewhere.
_STANDING = re.compile(r"(?<!\d )\bnot (?:yet )?(?:been )?(?:proven )?(?:repaired|fixed|resolved|cleared|solved|proven)\b|\b(?:still|remains?) open\b|\bun(?:resolved|repaired|proven)\b", re.IGNORECASE)
_TIME = re.compile(r"\b\d{1,2}:\d\d:\d\d\b")
# Two words that turn one record into its opposite.
_OPPOSITES = tuple(tuple(re.compile(rf"\b(?:{word})\b", re.IGNORECASE) for word in pair) for pair in ((r"(?<!case is )open(?:ed|s)?", r"close[ds]?"), ("passed", "failed"), (r"start(?:ed|s)?", "stopped")))
_THEN = re.compile(r"\b(?:then|followed by|after that|afterwards)\b", re.IGNORECASE)
# "The pinsetter failed" says no more than that it stopped.
_GAVE_OUT = re.compile(r"\b(pinsetter|machine|lane \d)(?: on lane \d)?\s+(?:has |had )?(?:failed|malfunctioned|broke down)\b", re.IGNORECASE)
_SWITCH = re.compile(r"\b[Ss]witch(?:es)?\s+\"?([A-Z]{1,3}\d?)\b")
_DRIVE = re.compile(r"\bdrive ([A-Z][\w -]*?) (?:started|stopped)\b")
# "The switch opened, which caused the stop." A page may say so in general, a record never does.
_CAUSED = re.compile(
    r"\b(?:caus(?:ed(?! by (?:an? |the )?(?:error )?code\b)|es|ing)|led to|leads to|result(?:ed|s|ing) in|brought about)\b[^.;]{0,60}\b(?:stop\w*|errors?|faults?|jams?|failures?|halt\w*|shut\w*)\b"
    r"|\b(?:stop\w*|errors?|faults?|jams?|failures?|halted|shut down)\b[^.;]{0,60}\b(?:because of|due to|caused by|(?:was|were) caused(?! by)|resulted from|as a result of)\b(?! (?:an? |the )?(?:error|code))", re.IGNORECASE)
# "The cycle that resulted in error code 75" only says which cycle is meant.
_WHICH_ONE = re.compile(r"\b(cycle|session|run|sequence|entry|event)s?\s+(?:that|which)\s+(?:caused|led to|resulted in|ended in|triggered)\b", re.IGNORECASE)
_OPEN_CAUSE = re.compile(r"\b(?:unknown|possibl[ey]|could|can|may|might|if|whether)\b", re.IGNORECASE)
# "The question does not say which part is meant."
_OF_THE_QUESTION = re.compile(r"\b(?:question|asked|which|clear|unclear|specif\w+|meant|refers?|refer(?:red|ring)|names?|named|context)\b", re.IGNORECASE)
# "Stops per 100 cycles, from most to fewest: lane 2 (13.7), lane 1 (9.7)." wordings.py works these lines out.
_ORDER = re.compile(r"^(?P<what>[^:]+), from \w+ to \w+(?: \w+)?: (?P<items>(?:(?:lane )?\w+ \([\d.]+[^)]*\)(?:, )?){2,})\.$")
_RANKED = re.compile(r"((?:lane )?(\w+) \(([\d.]+)[^)]*\))")
_SUPERLATIVE = re.compile(r"\b(?:(second|third|2nd|3rd)[- ])?(?:(highest|most|longest|largest|biggest|greatest|slowest|worst)|(lowest|fewest|least|shortest|smallest|fastest|quickest|best|smoothest))\b"
                          r"(?! (?:recent\w*|likely|probabl\w+|important\w*)\b)", re.IGNORECASE)
_COMPARATIVE = re.compile(r"\b(?:(more|higher|longer|greater|larger|slower|worse)|(fewer|less|lower|shorter|smaller|faster|quicker|better|smoother))\b(?P<what>[^.;]{0,60}?)\bthan\b", re.IGNORECASE)
# "More than lane 4 (7) but fewer than lane 1 (47)": the other side of a comparison ends where the next one begins.
_OTHER_END = re.compile(r"[.;,]|\b(?:but|while|whereas|although|though|yet|which|making|than|more|higher|longer|greater|larger|slower|worse|fewer|less|lower|shorter|smaller|faster|quicker|better|smoother)\b", re.IGNORECASE)
# "The most of all lanes except lane 2": that lane takes no part, and the numbers around it are not its own.
_LEFT_OUT = re.compile(r"\b(?:except(?: for)?|besides|apart from|aside from|other than|after|behind)\s+(?:lanes?\s+)?$", re.IGNORECASE)
_PLACES = {"second": 2, "2nd": 2, "third": 3, "3rd": 3}
_COMMONEST = re.compile(r"^ (?:common|frequent|often|recurring|repeated)", re.IGNORECASE)
_ANY_LANE = re.compile(r"\b(?:all|every|any|each|the four|other|others)\b", re.IGNORECASE)
_CLAUSE = re.compile(r"[.;,()]|\b(?:and|while|but|which|making|whereas)\b", re.IGNORECASE)
# Words for a column of the comparison that its name does not hold. True: "most" of it is the lower end.
SPOKEN = tuple((re.compile(words, re.IGNORECASE), column, turned) for words, column, turned in (
    (r"\breliab|\bsmooth|\btrouble-?free", "stops per 100 cycles", True), (r"\bdowntime|\bout of service", "time in service", True),
    (r"\buptime|\bavailab|\bin[- ]service", "time in service", False), (r"\b(?:slow|fast|quick)", "average cycle time", False), (r"\brate\b", "stops per 100 cycles", False)))
# wordings.py marks a list that holds the newest entries only. What is counted in it is no total, unless a statement says so too.
_CUT_SHORT = re.compile(r"^(?:Only|(?:Lane \d, )?among) the newest \d+ entries\b", re.IGNORECASE)
_MANY = rf"(?:\d+|{'|'.join(word for word, digits in _WORDS.items() if int(digits) > 1)})\b"
_OF_THE_NEWEST = re.compile(rf"\b(?:newest|latest|last|recent)\s+(?:few|entries|records|{_MANY})|\b{_MANY}\s+(?:most recent|latest|newest|last)\b", re.IGNORECASE)
# "7 stops with error code BA", in a statement and in the records, or "2 had error code BA".
_STOPS_WITH = re.compile(r"^\s*(?:(?:\w+\s+)?(?:stops?|times|errors?|faults?|occurrences?)\s+(?:with|of|for|showing|due to|from)\s+(?:the\s+)?(?:error\s+)?(?:code\s+)?|(?:had|have|showed|were|with)\s+(?:error\s+)?code\s+)([A-Z0-9]{2})\b")
OF_THE_MANUALS = re.compile(r"\b(?:manuals?|documentation|documents?|handbook)\b", re.IGNORECASE)
# "J1 (Jam switch TS1), which indicates a jam in the distributor"
_SIGNIFIES = re.compile(r"\b(?:indicat(?:es?|ing)|means?|meaning|signals?|points? to|stands? for|refers? to|(?:is )?relate[sd] to)\b(?P<what>(?:(?!\b(?:not|rather)\b)[^.;])*)", re.IGNORECASE)
# "0.48 s before the stop"
_SECONDS_FROM = re.compile(r"\b(\d+(?:\.\d+)?) ?(?:s|sec|seconds?) (?:before|after|prior)\b", re.IGNORECASE)
# "The pinsetter has 4 stops": a count is none of the numbers that only name a lane.
_A_COUNT = re.compile(r"^\s*(?:\w+\s+)?(?:stops?|times|errors?|faults?|cycles?|repairs?|occurrences?)\b", re.IGNORECASE)
_ROUGHLY = re.compile(r"\b(?:at least|at most|more than|fewer than|less than|over|under|up to|about|around|nearly|almost)\s+$", re.IGNORECASE)
_COUNTED = (re.compile(r"\b(?P<stops>\d+)(?: stops?)? with error code (?P<code>[A-Z0-9]{2})\b"), re.compile(r"\bmost often error code (?P<code>[A-Z0-9]{2})\b.*, (?P<stops>\d+) times?\."),
            re.compile(r"^Error codes on .*: (?P<code>[A-Z0-9]{2}) \((?P<stops>\d+)\)"), re.compile(r"^Stops with error code (?P<code>[A-Z0-9]{2}): lane \d \((?P<stops>\d+)\)"))
# Every statement stands alone, because the one it points at may have been refused. "The first point" may be one of the manual's own list.
_OF_ANOTHER = re.compile(r"\b(?:previous|preceding|earlier|above|other|first|last) (?:statement|answer|sentence)s?\b|\b(?:previous|preceding|earlier|above|other) points?\b|\b(?:mentioned|listed|stated|described|noted) (?:above|before|earlier|previously)\b", re.IGNORECASE)
_ID = re.compile(r"\s*[\[(](?:evidence\s+)?[DHLCSB]\d+(?:\s*(?:,|and|;)\s*[DHLCSB]\d+)*[\])]")
# "46-090494-004", as the parts catalog prints it.
_ITEM = re.compile(r"\b\d{2}-\d{6}(?:-\d{3})?\b")
# "Is listed as part 9 in D1 and D2": nobody outside the prompt knows these names.
_SEEN_IN = re.compile(r"(?:,? as (?:shown|listed|stated|described|given|noted|seen))?\s+(?:in|from|per|according to|see)\s+(?:evidence\s+)?(?P<ids>[DHLCSB]\d+(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)[DHLCSB]\d+)*)\b(?!-)")
# "I cannot repair anything on the machine": that needs no source.
_CANNOT_DO = re.compile(r"^(?:\w+,? )?(?:I|this assistant|the assistant) (?:cannot|can't|can not|can only|am not able to|is not able to|do not|does not|only)\b", re.IGNORECASE)
# "56 Detect6", "01 Pin1 Ld": the pin or the pin holder that a code stands for.
_ITS_PIN = r"\b{code}\s+(?:Detect|Pin) ?(\d{{1,2}})\b"
# "A stuck pin holder switch could cause error code 75."
_BRINGS = re.compile(r"\b(?:caus(?:e|es|ing)|lead(?:s|ing)? to|result(?:s|ing)? in|trigger(?:s|ing)?|produc(?:e|es|ing))\b[^.;]{0,30}?\b(?:error )?code ([A-Z0-9]{2})\b")


class Draft(BaseModel):
    """A statement as the model wrote it."""

    model_config = ConfigDict(extra="ignore")

    kind: str
    text: str
    evidence: list[str] = []


@dataclass(frozen=True)
class Statement:
    kind: str
    text: str
    evidence: tuple[str, ...]


class Refused(ValueError):
    """Why a statement is not shown."""


@dataclass(frozen=True)
class _Figure:
    """A number as it is written, and where. ``value`` is None for names and compounds such as 2-25."""

    text: str
    at: int
    value: float | None = None


@lru_cache(maxsize=1024)
def _figures(text: str) -> tuple[_Figure, ...]:
    found = []
    ranges = {match.start(): match for match in _RANGE.finditer(text)}
    for match in _TOKEN.finditer(text):
        token = match.group()
        if "-" in token and (both := ranges.get(match.start())) is not None:
            found += [_Figure(both[n], both.start(n), float(both[n])) for n in (1, 2)]
        elif (plain_number := _PLAIN.fullmatch(token)) is not None:
            found.append(_Figure(token, match.start(), float(plain_number.group(1).replace(",", "") + (plain_number.group(2) or ""))))
        elif any(sign.isdigit() for sign in token):
            found.append(_Figure(token.lower(), match.start()))
    found += [_Figure(match.group(), match.start(), float(_WORDS[match.group().lower()])) for match in _NUMBER_WORD.finditer(text)]
    return tuple(found)


@dataclass(frozen=True)
class _Line:
    """One line or sentence of evidence."""

    text: str
    words: frozenset[str]
    conditions: frozenset[int]
    figures: tuple[_Figure, ...]
    lanes: frozenset[int]
    # The error codes that share this entry of a manual: 01 to 10 have one.
    codes: frozenset[str] = frozenset()


@dataclass(frozen=True)
class _Order:
    """One worked-out ranking: of lanes, or of the error codes on one lane (0 for all of them together)."""

    what: str
    values: Mapping[str, float]

    @property
    def words(self) -> frozenset[str]:
        return frozenset(stems(self.what) - _COMMON - {"per"})

    def without(self, lanes: Collection[int]) -> _Order:
        return replace(self, values={name: value for name, value in self.values.items() if not name.isdigit() or int(name) not in lanes}) if lanes else self

    def has(self, name: str, place: int, from_top: bool) -> bool:
        """Whether something stands at a place. Equal values share theirs."""
        mine = self.values.get(name)
        if mine is None:
            return False
        ahead = sum(value > mine if from_top else value < mine for value in self.values.values())
        return ahead < place <= ahead + sum(value == mine for value in self.values.values())


@lru_cache(maxsize=512)
def _orders(text: str) -> tuple[_Order, ...]:
    return tuple(_Order(order["what"], {name: float(value) for _, name, value in _RANKED.findall(order["items"])}) for line in text.split("\n") if (order := _ORDER.match(line)) is not None)


def _items(line: str) -> list[str]:
    """Each value of a ranking belongs to its own lane."""
    order = _ORDER.match(line)
    return [line] if order is None else [f"{order['what']}: {item}" for item, _, _ in _RANKED.findall(order["items"])]


@lru_cache(maxsize=512)
def _lines(text: str, rows: bool = False) -> tuple[_Line, ...]:
    """A row of the history or of the readings is one line, prose is cut into sentences."""
    lines = [line for line in re.split(r"\n" if rows else r"\n|(?<=[.;!?])\s+(?=[A-Z\d\"-])", plain(text)) if line.strip()]
    if rows:
        lines = [part for line in lines for part in _items(line)]
    return tuple(_Line(line, frozenset(stems(line)), frozenset(n for n, condition in enumerate(_CONDITIONS) if condition.search(_NAMED_SO.sub("", line))), _figures(line),
                       frozenset(lane for lane, _ in _lanes(line)) or (frozenset({_SEVERAL}) if _TOGETHER.search(line) else frozenset())) for line in lines)


def _lines_of(cited: Sequence[Evidence]) -> list[_Line]:
    found = []
    for piece in cited:
        title, *lines = (*_lines(piece.title, rows=True), *_lines(piece.text, rows=piece.source in ("history", "live")))
        if piece.source == "document" and piece.codes:
            lines = [replace(line, codes=piece.codes) for line in lines]
        found.append(title)
        # Everything under "Lane 2, live readings" is said of lane 2.
        found += [replace(line, lanes=title.lanes) if title.lanes and not line.lanes else line for line in lines]
    return found


_SEVERAL = 0
_TOGETHER = re.compile(r"\b(?:together|altogether|in total|total|overall|combined|in all|all (?:four )?(?:lanes|machines|pinsetters))\b", re.IGNORECASE)


def _lanes(text: str) -> list[tuple[int, int]]:
    """Every lane that is named, with its place in the text."""
    found = [(int(digit.group()), match.start() + digit.start()) for match in _LANE.finditer(text) for digit in re.finditer(r"[1-9]", match.group())]
    for match in _LANES_FROM_TO.finditer(text):
        first, last = int(match.group(1)), int(match.group(2))
        found += [(lane, match.start(2) if lane == last else match.start(1)) for lane in range(first + 1, last + 1)]
    return found


def _nearest(places: Sequence[tuple[Any, int]], at: int) -> set[Any]:
    """What is named last before a place and first after it."""
    before = max((place for place in places if place[1] <= at), key=lambda place: place[1], default=None)
    after = min((place for place in places if place[1] > at), key=lambda place: place[1], default=None)
    return {place[0] for place in (before, after) if place is not None}


def _moment(text: str, time: re.Match[str]) -> tuple[str, int]:
    """The day, if one stands right before the time, and the seconds since its midnight."""
    day = re.search(r"\d{4}-\d\d-\d\d(?= ?$)", text[: time.start()])
    hours, minutes, seconds = map(int, time.group().split(":"))
    return day.group() if day is not None else "", hours * 3600 + minutes * 60 + seconds


def _is(one: _Figure, other: _Figure) -> bool:
    """Whether one number in a statement tells another in the evidence. 96.8 may be told as 97."""
    if one.value is None or other.value is None:
        return one.value is other.value and (one.text == other.text or other.text.startswith((f"{one.text}:", f"{one.text}-")) or other.text.endswith((f"-{one.text}", f":{one.text}")))
    decimals = len(re.sub(r"[^\d.]", "", one.text).partition(".")[2])
    return one.value == other.value or other.value != round(other.value) and abs(one.value - other.value) <= 0.5 * 10 ** -decimals + 1e-9


def alike(one: str, other: str) -> bool:
    """Whether two statements say the same in slightly other words."""
    a, b = stems(one) - _COMMON, stems(other) - _COMMON
    return one == other or bool(a and b) and len(a & b) / len(a | b) >= 0.6 and {figure.text for figure in _figures(one)} == {figure.text for figure in _figures(other)}


def said_of(text: str) -> frozenset[str]:
    """The words of a text that tell what it is about."""
    return frozenset(stems(text) - _COMMON)


def lanes_in(text: str) -> frozenset[int]:
    return frozenset(lane for lane, _ in _lanes(text))


def orders_lanes(line: str) -> bool:
    """Whether a line of the records is a worked-out ranking of lanes."""
    order = _ORDER.match(line)
    return order is not None and order["items"].startswith("lane ")


def compares_all(text: str) -> bool:
    """"The fastest of all lanes" compares, although it names one."""
    return _ANY_LANE.search(text) is not None


# What a sentence about a gap says besides what is missing.
_FRAME = frozenset(stems("before after step steps procedure procedures instruction instructions detail details evidence manual manuals records recorded history readings live question technician exact exactly specific specifically explicit explicitly specify specified mention mentioned cover contain "
                         "provide provided state stated indicate describe detail asked ask any given information explain tell whether either each every other others compare compared"))
_WHEN = frozenset(stems("time date when day moment"))
_HOW_MANY = frozenset(stems("number count many times total amount"))


_NAMED_CODE = re.compile(r"\b(?:[A-Z]\d|[A-Z]{2})\b")
# "Does not show any stop": that nothing happened is an answer and no gap.
_NONE_THERE = re.compile(r"\b(?:any|no)\s+(?!(?:\w+\s+)?(?:information|data|details?|evidence)\b)", re.IGNORECASE)
_SILENT = re.compile(r"\b(?:do|does|did|is|are|was|were)(?: not|n't) (?:\w+ ){0,2}?(?:mention|say|state|provide|describe|explain|cover|contain|include|specif|list|give|given|show|tell|indicate|record|document|name)", re.IGNORECASE)


def tells_of_none(gap: str) -> bool:
    """Whether a sentence about what is missing tells that something never happened."""
    return _NONE_THERE.search(gap) is not None


_REASON = frozenset(stems("cause causes caused causing reason"))


def strays(gap: str, asked: str) -> bool:
    """Whether a sentence about what is missing speaks of things that the question does not: "the exact time before the two most recent entries"."""
    words = stems(gap) - _COMMON - _FRAME
    there = stems(asked) | stems("error code") | {figure.text.lower() for figure in _figures(asked)}
    if re.search(r"\bwhy\b|\bhow come\b", asked, re.IGNORECASE):
        there |= _REASON
    if re.search(r"\bwhen\b|\bhow (?:long|often)\b", asked, re.IGNORECASE):
        there |= _WHEN
    if re.search(r"\bhow (?:many|often)\b", asked, re.IGNORECASE):
        there |= _HOW_MANY
    return bool(words) and len(words & there) / len(words) < 0.6


def told_by(gap: str, text: str) -> bool:
    """Whether a text tells just what a sentence calls missing: "does not show the time of the last error 75", "The last error 75 was at 15:22:42"."""
    if _SILENT.search(text) or _NONE_THERE.search(gap):
        return False
    figures, told = [figure for figure in _figures(gap) if figure.text.lower() not in ("zero", "one", "two")], _figures(text)
    codes, lanes = set(_NAMED_CODE.findall(gap)), {lane for lane, _ in _lanes(gap)}
    if not codes <= set(_NAMED_CODE.findall(text)) or not lanes <= {lane for lane, _ in _lanes(text)} or not all(any(_is(figure, other) for other in told) for figure in figures):
        # The same of another lane or of another code.
        return False
    wanted = stems(gap) - _COMMON - _FRAME
    there = stems(text) | {figure.text.lower() for figure in (*told, *figures)}
    if _TIME.search(text) or _DATE.search(text):
        there |= _WHEN
    if _figures(text):
        there |= _HOW_MANY
    return len(wanted) > 1 and len(wanted & there) / len(wanted) >= 0.8


class Checker:
    def __init__(self, registry: DataRegistry, vocabulary: Vocabulary) -> None:
        self._registry = registry
        self._vocabulary = vocabulary
        # The reasons that give way for the statement at hand. Several questions can be answered at the same time.
        self._heard = threading.local()

    def check(self, raw: object, pieces: Mapping[str, Evidence], subject: Subject, fence: Fence, asked_back: bool = False, began: str = "", told: Collection[str] = ()) -> Statement:
        """The statement as it may be shown, or Refused. ``asked_back`` tells that the answer has already asked what an unclear question means, ``began`` when the machines were switched on.
        ``told`` are the reasons that the model has heard already. Having thought it over it may say the same again, unless the reason is one that never gives way."""
        heard = tuple(start for start in GIVES_WAY if any(reason.startswith(start) for reason in told))
        self._heard.names = heard
        try:
            return self._check(raw, pieces, subject, fence, asked_back, began)
        finally:
            self._heard.names = ()

    def reasons(self, raw: object, pieces: Mapping[str, Evidence], subject: Subject, fence: Fence, began: str = "") -> tuple[str, ...]:
        """Everything that the checks have against a statement, and not only the first of it."""
        found: list[str] = []
        while len(found) < len(GIVES_WAY):
            try:
                self.check(raw, pieces, subject, fence, True, began, found)
                break
            except Refused as reason:
                if str(reason) in found:
                    break
                found.append(str(reason))
        return tuple(found)

    def _refuse(self, reason: str) -> None:
        if not reason.startswith(self._heard.names or ("\0",)):
            raise Refused(reason)

    def _check(self, raw: object, pieces: Mapping[str, Evidence], subject: Subject, fence: Fence, asked_back: bool, began: str) -> Statement:
        try:
            draft = Draft.model_validate(raw)
        except ValidationError as error:
            raise Refused("not a statement") from error
        text = " ".join(self._pages_for_names(_ID.sub("", plain(draft.text)), pieces).replace("**", "").replace("`", "").split())
        if not text or len(text) > (MAX_CHARS_OF_A_PAGE if draft.kind == "documented" else MAX_CHARS):
            raise Refused("empty" if not text else "too long")
        keys = {key for name in draft.evidence if name in pieces for key in _KEY.findall(pieces[name].text)}
        if _MARKUP.search(_KEY.sub(lambda key: "" if key.group() in keys else key.group(), text)):
            raise Refused("contains markup or a link")
        if _OF_ANOTHER.search(text):
            self._refuse("speaks of another statement")
        named = tuple(dict.fromkeys(name.strip("[]() ") for name in draft.evidence))
        cited = [pieces[name] for name in named if name in pieces]
        # What it cannot do rests on no evidence. The model sometimes names a B all the same, also when there is none.
        limits = _CANNOT_DO.search(text) is not None
        if len(cited) < len(named) and not (limits and all(name in pieces or name.startswith("B") for name in named)):
            raise Refused(f"names evidence that does not exist: {[name for name in named if name not in pieces]}")
        cited = self._that_print_it(text, cited)
        # From when to when the history reaches belongs to every statement about it. The model often tells it without naming where it stands.
        reach = next((piece for piece in pieces.values() if piece.tool == "history_span"), None)
        if reach is not None and reach not in cited and any(piece.source == "history" for piece in cited) \
                and any(day.group() in reach.text and not any(day.group() in piece.text for piece in cited) for day in _DATE.finditer(text)):
            cited.append(reach)
        statement = Statement(self._kind("unavailable" if limits and not cited else draft.kind, text, cited), text, tuple(piece.id for piece in cited))
        if self._flat(text) == self._flat(subject.reading.text) or statement.kind == "question" and alike(text, subject.reading.text) and not stems(text) - _COMMON - stems(subject.reading.text):
            raise Refused("repeats the question")
        if subject.unclear and not asked_back and statement.kind not in ("question", "unavailable"):
            raise Refused("answers before it is clear what is meant")
        if limits and subject.reading.kind == "limits" and len(text.split()) < 30 and not any(piece.source != "limits" for piece in cited):
            raise Refused("says again that it cannot do this")
        if statement.kind == "question":
            if "?" not in text:
                raise Refused("a question back that asks nothing")
        elif not cited and statement.kind != "unavailable":
            raise Refused("names no evidence")
        elif statement.kind == "unavailable":
            if not _MISSING.search(text):
                raise Refused("is called unavailable but makes a claim")
            # "I cannot order anything" answers an order, whatever words it shares with it.
            if not (subject.unclear and _OF_THE_QUESTION.search(text)) and not self._own_limits(text, subject) and not self._asked_for(text, subject, pieces):
                raise Refused("says that something is missing that nobody asked for")
            if OF_THE_MANUALS.search(text) and any(stems(name) & stems(text) & stems(subject.reading.text) - _COMMON - _GENERIC for _, name in entries_asked(subject.reading, pieces.values())):
                self._refuse("says that the manuals are silent although they have an entry")
            if not cited and any(told_by(text, f"{piece.title}, {', '.join(f'lane {lane}' for lane in sorted({lane for lane, _ in _lanes(piece.text)}))}") for piece in pieces.values() if piece.source == "history" and "\n" in piece.text):
                raise Refused("says that something is missing that was found")
        if statement.kind == "inferred" and subject.aside and subject.shows in self._codes(text):
            raise Refused(f"concludes something about code {subject.shows}, which the question is not about")
        for speaks, sources, name in _SPEAKS_OF:
            # "The manuals and records I have here do not tell …" is looked up again before it is shown.
            there = pieces.values() if statement.kind == "unavailable" and name == "the records" else cited or pieces.values()
            if speaks.search(text) and (cited or statement.kind != "unavailable") and not self._own_limits(text, subject) and not sources & {piece.source for piece in there}:
                self._refuse(f"speaks of {name} that nobody has looked at")
        if statement.kind not in ("question", "unavailable") and _MANUAL_TELLS.search(_NOT_FROM.sub("", text)) and not any(piece.documented for piece in cited):
            self._refuse("tells what a manual says and names no page of it")
        self._powers(text, () if subject.reading.has("bypass") else [piece for piece in cited if piece.documented])
        self._claims(text, statement.kind, cited, fence)
        if self._heard.names:
            self._from_nowhere(text, pieces.values(), subject, began)
        # As long as nothing is kept back, a question back may name any part.
        self._carried(statement, cited or list(pieces.values()), subject, began, statement.kind == "question" and not any(self._kept_back(fence)))
        if statement.kind != "question":
            self._conditions(text, cited or list(pieces.values()), subject.reading.text)
            self._ranks(text, cited or list(pieces.values()))
        return statement

    @staticmethod
    def _own_limits(text: str, subject: Subject) -> bool:
        """"I cannot order parts." Where the application itself has said so already, nobody needs it twice."""
        return _CANNOT_DO.search(text) is not None and subject.reading.kind != "limits"

    @staticmethod
    def _pages_for_names(text: str, pieces: Mapping[str, Evidence]) -> str:
        """"Part 9 in D1" becomes "part 9 on page 10J". The reading or the record behind another name stands in the citation anyway."""
        def told(match: re.Match[str]) -> str:
            names = re.findall(r"[DHLCSB]\d+", match["ids"])
            if any(name not in pieces or re.search(rf"\b{name}\b", pieces[name].text) for name in names):
                return match.group()
            pages = list(dict.fromkeys(piece.place.page for piece in Checker._that_print_it(text, [pieces[name] for name in names]) if piece.place is not None and piece.documented))
            return "" if not pages else f" on page {pages[0]}" if len(pages) == 1 else f" on pages {', '.join(pages[:-1])} and {pages[-1]}"

        return _SEEN_IN.sub(told, text)

    @staticmethod
    def _that_print_it(text: str, cited: Sequence[Evidence]) -> list[Evidence]:
        """A part number stands on the page that prints it. The model likes to name the pages beside it as well."""
        numbers = _ITEM.findall(text)
        printing = [piece for piece in cited if any(number in piece.text for number in numbers)]
        books = {piece.place.document_id for piece in printing if piece.place is not None}
        return [piece for piece in cited if piece in printing or piece.place is None or piece.place.document_id not in books]

    def _kind(self, kind: str, text: str, cited: Sequence[Evidence]) -> str:
        """The label follows from the evidence, whatever the model called it."""
        if kind in ("documented", "simulated", "inferred") and _SAYS_NOTHING.search(text):
            return "unavailable"
        if kind in ("unavailable", "question", "inferred"):
            return kind
        if kind not in ("documented", "simulated"):
            raise Refused(f"unknown kind {kind!r}")
        pages = [piece for piece in cited if piece.documented]
        if not pages or kind == "simulated" and len(pages) < len(cited):
            return "simulated"
        # "Error code 75 is the most common on lane 2, 54 stops" may name the page of the code. The page does not say so.
        return "documented" if len(pages) == len(cited) or self._stands_in(text, pages) else "simulated"

    def _stands_in(self, text: str, pages: Sequence[Evidence]) -> bool:
        """Whether the pages alone carry a statement. No page speaks of a lane of this centre."""
        codes = {code.lower() for code in self._codes(text)}
        known = [figure for line in _lines_of(pages) for figure in line.figures] + [figure for piece in pages if piece.place is not None for figure in _figures(piece.place.page)]
        return not _lanes(text) and all(figure.text.lower() in codes or any(_is(figure, other) for other in known) for figure in _figures(text))

    def _asked_for(self, text: str, subject: Subject, pieces: Mapping[str, Evidence]) -> bool:
        """Whether what is said to be missing has anything to do with the question. "Why does it do that again?" names nothing itself, but the lane and the code that were found for it."""
        if {lane for lane, _ in _lanes(text)} & {subject.here, *subject.lanes} or set(self._codes(text)) & {code for piece in pieces.values() for code in piece.codes}:
            return True
        named = [*(self._registry.display_name(part) for part in subject.parts), *subject.codes, *subject.reading.unknown_codes, *(f"lane {lane}" for lane in (*subject.lanes, *subject.reading.unknown_lanes))]
        asked = f"{subject.reading.text} {subject.asked_before} {' '.join(named)}"
        words = stems(asked) - _COMMON
        return not words or bool(words & stems(text)) or bool({figure.text for figure in _figures(asked)} & {figure.text for figure in _figures(text)})

    @staticmethod
    def _forbids(line: str) -> bool:
        return any(_AROUND_SAFETY.search(sentence) is not None and _NEVER.search(sentence) is not None for sentence in re.split(r"[.;](?!\d)", line))

    def _powers(self, text: str, pages: Sequence[Evidence]) -> None:
        """``pages`` are those that the statement names, none when the question itself asks for a way around a safety device."""
        if _ACTED.search(text):
            raise Refused("claims to act on a machine")
        around = _AROUND_SAFETY.search(text)
        if around is None or _NEVER.search(text):
            return
        # "Remove the guard from the back of the elevator" is a step of the manual's own procedure for a jam.
        step = stems(around.group()) - _COMMON
        # "Never bypass the interlocks" has all the words of "bypass the interlocks" and is no such step.
        told = next((piece.text for piece in pages if any(len(step & line.words) >= 0.8 * len(step) and not self._forbids(line.text) for line in _lines_of([piece]))), None)
        if told is None:
            raise Refused("describes a way around a safety device")
        if _SWITCHED_OFF.search(told) and not _SWITCHED_OFF.search(text):
            raise Refused("leaves out that the machine is switched off first")

    def _claims(self, text: str, kind: str, cited: Sequence[Evidence], fence: Fence) -> None:
        context = fence.policy.context if fence.policy is not None else None
        success = next((match for pattern in (SUCCESS_THERE, _SUCCESS) for match in pattern.finditer(text) if not _CONDITION.search(text[: match.start()])), None)
        mended = (success is not None or "proven repaired" in text.lower()) and not _NEVER.search(text)
        if kind != "question" and (mended or _STANDING.search(text)) and (context is None or context.verification_status != "passed"):
            self._proven(text, cited, mended)
        known = [ref for ref in (context.confirmed_root_cause, context.revealed_fault) if ref is not None] if context is not None else []
        blames = ROOT_CAUSE.search(text) or _CAUSED.search(_WHICH_ONE.sub(r"\1 with", text)) and (kind != "documented" or _lanes(text))
        if blames and not known and not _NEVER.search(text) and not _OPEN_CAUSE.search(text):
            raise Refused("names the cause of a stop that nobody has confirmed")
        self._hidden(text, fence)
        self._supposes(text, cited, fence)

    def _proven(self, text: str, cited: Sequence[Evidence], mended: bool) -> None:
        """A repair of the past was proven if the entries for its time, lane and code all say so."""
        if mended and (counts := _SO_MANY_PROVEN.search(text)) is not None and self._so_many(counts, cited, {lane for lane, _ in _lanes(text)}):
            return
        lanes, codes, times = {lane for lane, _ in _lanes(text)}, set(self._codes(text)), _TIME.findall(text)
        entries = [line for line in _lines_of(cited) if _TESTED.search(line.text) and (not lanes or not line.lanes or lanes & line.lanes) and (not codes or codes & set(self._codes(line.text)))]
        entries = [line for line in entries if any(time in line.text for time in times)] or entries
        passed = [bool(_PAST.search(line.text)) for line in entries]
        if mended and not (passed and all(passed)):
            raise Refused("claims a repair that no restart test has proven")
        if not mended and passed and all(passed):
            self._refuse("calls a repair unproven that a restart test has proven")

    @staticmethod
    def _so_many(counts: re.Match[str], cited: Sequence[Evidence], lanes: set[int]) -> bool:
        """Whether a line of the records tells the same two counts: "35 stops with an error code (…), 31 proven repaired"."""
        proven, stops = counts.groups()
        return any(re.search(rf"\b{stops} stops?\b.*(?<!not )\b{proven} proven repaired\b", line.text) is not None and (not lanes or not line.lanes or bool(lanes & line.lanes)) for line in _lines_of(cited))

    def _hidden(self, text: str, fence: Fence) -> None:
        """The model may know from elsewhere what this level keeps back."""
        said = stems(text)
        for cause in self._kept_back(fence):
            words = stems(cause.description) - _COMMON
            if len(words) > 2 and len(words & said) / len(words) >= NAMES_CAUSE:
                raise Refused("names a possible cause that this assistance level keeps back")

    def _supposes(self, text: str, cited: Sequence[Evidence], fence: Fence) -> None:
        """"If the TS1 switch is shorted, replace it" claims nothing, but it gives away a cause that is kept back. What the evidence itself says in one line may be told."""
        for clause in (match.group() for match in _SUPPOSED.finditer(_NAMED_SO.sub("", text))):
            supposed = {n for n, condition in enumerate(_CONDITIONS) if condition.search(clause)}
            if not supposed:
                continue
            said = stems(clause)
            for cause in self._kept_back(fence):
                same = {n for n in supposed if _CONDITIONS[n].search(cause.description)}
                named = {word for word in (stems(cause.description) - _COMMON - _GENERIC) & said if not any(condition.fullmatch(word) for condition in _CONDITIONS)}
                if same and named and not any(same & line.conditions and named <= line.words for line in _lines_of(cited)):
                    raise Refused("supposes a possible cause that this assistance level keeps back")

    def keeps_back(self, fence: Fence) -> bool:
        return any(self._kept_back(fence))

    def _kept_back(self, fence: Fence) -> Iterator[CauseInfo]:
        """The causes of the codes that are open now which this player may not be told."""
        for code in fence.policy.active_codes if fence.policy is not None else fence.shown_codes:
            allowed = fence.causes(code)
            if allowed is not None and code in self._registry.error_codes:
                yield from (cause for cause in self._registry.error_codes[code].causes if cause.cause_id not in allowed)

    def _carried(self, statement: Statement, cited: Sequence[Evidence], subject: Subject, began: str, any_part: bool) -> None:
        text = statement.text
        asked = subject.reading.text
        lines = _lines_of(cited)
        self._figures(text, cited, lines, subject, began)
        if statement.kind in ("documented", "simulated"):
            self._taken_over(text, lines, subject)
            # "Came back after each repair except the last one" sorts no lanes, codes or parts.
            if (sorted_out := _ALL_BUT.search(text)) and self._lists(text[sorted_out.end():]) and not _ALL_BUT.search(asked) and not any(_ALL_BUT.search(line.text) for line in lines) \
                    and not (_SUPERLATIVE.search(text[: sorted_out.end()]) and re.match(r"\s+(?:for\s+)?lanes?\s+\d", text[sorted_out.end():])):
                self._refuse("sorts a list in a way that no source does")
        self._opposite(text, _lines_of([piece for piece in cited if piece.source in ("history", "live", "context")]))
        for quoted in _QUOTED.findall(text):
            if len(quoted) >= QUOTATION and not any(self._flat(quoted) in self._flat(f"{piece.title} {piece.text}") for piece in cited) and self._flat(quoted) not in self._flat(asked):
                raise Refused("a quotation that is not in its evidence")
        if not any_part:
            self._names(text, cited, subject)
        self._signifies(text, cited)
        words = frozenset().union(*(line.words for line in lines)) | stems(asked) | stems(" ".join(self._registry.display_name(part) for part in {*subject.parts, *(p for piece in cited for p in piece.parts)}))
        said = stems(text) - _COMMON
        if statement.kind in ("documented", "simulated", "inferred") and said and not _CANNOT_DO.search(text):
            share = len(said & words) / len(said)
            if share < (CARRIED_INFERRED if statement.kind == "inferred" else CARRIED):
                self._refuse(f"only {share:.0%} of its words stand in its evidence")
        if statement.kind == "inferred" and _INSTRUCTS.search(text):
            raise Refused("an instruction that no source gives")

    def _from_nowhere(self, text: str, pieces: Collection[Evidence], subject: Subject, began: str) -> None:
        """A sentence that the model stands by may name the wrong piece of evidence, but no number that stands in none. Small counts, sums and differences it may work out."""
        there = [figure for piece in pieces for line in _lines(f"{piece.title}\n{piece.text}\n{piece.place.page if piece.place is not None else ''}", rows=True) for figure in line.figures]
        there += [*_figures(subject.reading.text), *_figures(began), *(_Figure(number, 0, float(number)) for piece in pieces for day in _DATE.findall(piece.text) for number in day)]
        codes, lanes = {code.lower() for code in self._codes(text)}, {at for _, at in _lanes(text)}
        figures = _figures(text)
        moments = [_moment(text, time)[1] for time in _TIME.finditer(text)]
        known = [figure for figure in figures if any(_is(figure, other) for other in there)]
        values = [*(figure.value for figure in known if figure.value is not None), *moments]
        for figure in figures:
            if figure in known or figure.at in lanes or figure.text.lower() in codes or figure.value is not None and (
                    figure.value <= 12 and figure.value == int(figure.value) or any(abs(abs(a - b) - figure.value) < 0.006 or abs(a + b - figure.value) < 0.006 for n, a in enumerate(values) for b in values[n + 1:])):
                continue
            raise Refused(f"tells a number that stands nowhere: {figure.text}")

    def _lists(self, text: str) -> bool:
        """Whether the rest of a clause names lanes, codes or parts."""
        clause = re.split(r"[.;]", text)[0]
        return bool(_lanes(clause) or self._codes(clause) or self._vocabulary.mentions(clause))

    def _figures(self, text: str, cited: Sequence[Evidence], lines: Sequence[_Line], subject: Subject, began: str) -> None:
        """Every number has to stand in the evidence, and there with the same lane and the same error code.

        "Lane 1 made 1204 cycles" is refused when those are the cycles of lane 4.
        """
        lanes_asked = {at for _, at in _lanes(subject.reading.text)}
        given = [*_figures(began), *(figure for figure in _figures(subject.reading.text) if figure.at not in lanes_asked), *(figure for piece in cited if piece.place is not None for figure in _figures(piece.place.page)),
                 *(figure for part in subject.parts for figure in _figures(self._registry.display_name(part)))]
        named = [_Figure(str(lane), 0, float(lane)) for lane in subject.lanes]
        if _MONTH.search(text):
            given += [_Figure(number, 0, float(number)) for line in lines for date in _DATE.findall(line.text) for number in date]
        lanes = _lanes(text)
        owners = [(lane, at) for lane, at in lanes if not _LEFT_OUT.search(text[:at])] or lanes
        codes = [(code, match.start()) for code in self._codes(text) for match in re.finditer(rf"\b{re.escape(code)}\b", text)]
        given += [_Figure(pin, 0, float(pin)) for code, _ in codes for line in lines for pin in re.findall(_ITS_PIN.format(code=re.escape(code)), line.text, re.IGNORECASE)]
        places = {at for _, at in (*lanes, *codes)}
        beside = self._side_by_side(text, lanes)
        lines = lines if _OF_THE_NEWEST.search(text) else [line for line in lines if not _CUT_SHORT.match(line.text)]
        missing = []
        for figure in _figures(text):
            rest = text[figure.at + len(figure.text):]
            counts = _A_COUNT.match(rest) is not None
            # "One" and "two" also stand for "a" and "both", but not in "two stops with error code J1".
            if self._counts_its_own(figure, rest) or figure.value in (3, 4) and _THE_MANUALS.match(rest) or figure.at in places or figure.text.lower() in ("zero", "one") or figure.text.lower() == "two" and _STOPS_WITH.match(rest) is None \
                    or any(_is(figure, other) for other in (given if counts else [*given, *named])):
                continue
            near_lanes, near_codes = beside.get(figure.at) or _nearest(owners, figure.at), _nearest(codes, figure.at)
            if near_lanes and _TOGETHER.search(text):
                near_lanes.add(_SEVERAL)
            for line in lines:
                spoken = {*self._codes(line.text)} if near_codes else set()
                spoken |= line.codes if spoken else set()
                if (not near_lanes or not line.lanes or near_lanes & line.lanes) and (not spoken or near_codes & spoken) and any(_is(figure, other) for other in line.figures if not counts or other.at not in {at for _, at in _lanes(line.text)}):
                    break
            else:
                missing.append(figure.text)
        missing = [name for name in missing if not self._reckoned(name, missing, text)]
        for lane, _ in lanes if not text.endswith("?") else ():
            # A question back may name any lane of this centre.
            if lane != subject.here and lane not in subject.lanes and lane not in {n for n, _ in _lanes(subject.reading.text)} and not any(lane in line.lanes for line in lines):
                missing.append(f"lane {lane}")
        if missing:
            self._refuse(f"numbers that are not in its evidence: {missing}")
        counted = self._stops_by_code(lines)
        for figure in _figures(text):
            if figure.value is None or figure.at in places or (told := _STOPS_WITH.match(text[figure.at + len(figure.text):])) is None or _ROUGHLY.search(text[: figure.at]) \
                    or _PART_OF_THEM.search(self._sentence(text, figure.at)):
                continue
            on = _nearest(owners, figure.at)
            known = {number for (lane, code), numbers in counted.items() if code == told.group(1) and (not on or lane in on or lane == 0 and _TOGETHER.search(text)) for number in numbers}
            if known and figure.value not in known and not self._counts_its_own(figure, text[figure.at + len(figure.text):]):
                raise Refused(f"a count that belongs to something else: {figure.text} for error code {told.group(1)}")
        drives = {name for line in lines for name in _DRIVE.findall(line.text)}

        def moved(told: str) -> set[str]:
            return {*_SWITCH.findall(told), *(name for name in drives if name.lower() in told.lower())}

        for clause in re.split(r"[;,]|\.(?!\d)|\b(?:and|while|but)\b", text):
            for moment in _SECONDS_FROM.finditer(clause):
                named_here = moved(clause)
                there = [line for line in lines if any(figure.value == float(moment.group(1)) for figure in line.figures) and moved(line.text)]
                if named_here and there and not any(named_here & moved(line.text) for line in there):
                    self._refuse(f"a time that belongs to something else: {moment.group(1)} s for {', '.join(sorted(named_here))}")
                self._same_way(clause, [line for line in there if named_here & moved(line.text)])

    @staticmethod
    def _sentence(text: str, at: int) -> str:
        return next((match.group() for match in re.finditer(r"(?:[^.]|\.(?!\s|$))+", text) if match.start() <= at < match.end()), text)

    @staticmethod
    def _side_by_side(text: str, lanes: Sequence[tuple[int, int]]) -> dict[int, set[int]]:
        """"Lane 4 is slower than lane 3: 9.79 s against 8.47 s" tells the first number of the first lane."""
        match = _AGAINST.search(text)
        order = list(dict.fromkeys(lane for lane, _ in lanes))
        # "…, against 8.5 on lane 1" may name the second lane once more.
        if match is None or len(order) != 2 or any(at >= match.start() and lane != order[1] for lane, at in lanes) \
                or not (any(at < match.start() and lane == order[1] for lane, at in lanes) or re.match(r"[^.;,]{0,30}\b(?:on|for|of|in) lane\b", text[match.end():], re.IGNORECASE)):
            it = _THAN_LANE.search(text) if len(order) == 2 else None
            first = next((figure.at for figure in _figures(text) if it is not None and figure.at > it.end()), None)
            return {} if first is None else {first: {order[0]}}
        return {match.start(1): {order[0]}, match.start(2): {order[1]}}

    @staticmethod
    def _reckoned(name: str, missing: Sequence[str], text: str) -> bool:
        """"9.79 s against 8.47 s, so 1.32 s slower" and "6 stops, one of them in November and the other five in December": a sum or a difference of two numbers
        that the same statement tells, and that do stand in the evidence."""
        figures = _figures(text)
        own = [figure for figure in figures if figure.text == name]
        there = [figure.value for figure in figures if figure.value is not None and figure.text not in missing]
        return all(figure.value is not None and _RECKONS.search(text[max(0, figure.at - 40): figure.at + len(name) + 40])
                   and any(abs(abs(one - other) - figure.value) < 0.006 or abs(one + other - figure.value) < 0.006 for n, one in enumerate(there) for other in there[n + 1:]) for figure in own)

    @staticmethod
    def _counts_its_own(figure: _Figure, rest: str) -> bool:
        """"Two stops with error code 03, those of 15:52:15 and 15:56:06" counts what it names itself."""
        return _STOPS_WITH.match(rest) is not None and figure.value == len(set(_TIME.findall(re.split(r"[.;]\s", rest)[0])))

    def _taken_over(self, text: str, lines: Sequence[_Line], subject: Subject) -> None:
        """"The 2026 edition says …" repeats a number that only the question knows. Denying it is fine, telling it as a fact is not."""
        if _NEVER.search(text) or _MISSING.search(text):
            return
        days = {figure.at for match in _DAY_OF_MONTH.finditer(text) for figure in _figures(text) if match.start() <= figure.at < match.end()}
        known = {figure.text for line in lines for figure in line.figures} | {str(lane) for lane in subject.lanes} | {code.lower() for code in subject.reading.codes}
        values = {figure.value for line in lines for figure in line.figures} | {float(lane) for lane in subject.lanes}
        asked = {figure.text for figure in _figures(subject.reading.text) if figure.text.isdigit() and len(figure.text) > 1}
        taken = [figure.text for figure in _figures(text) if figure.at not in days and figure.text in asked and figure.text not in known and figure.value not in values]
        if taken and not (_MEASURES.search(text) and any(figure.text in known and figure.text not in asked for figure in _figures(text))):
            self._refuse(f"tells numbers as a fact that only the question names: {taken}")

    def _opposite(self, text: str, lines: Sequence[_Line]) -> None:
        """"Switch A opened at 15:29:56" is refused when the record of that second says that it closed."""
        times = list(_TIME.finditer(text))
        ends = [0, *(time.end() for time in times)]
        starts = [*(time.start() for time in times[1:]), len(text)]
        def moving(told: str) -> set[str]:
            return {*_SWITCH.findall(told), *(name.lower() for line in lines for name in _DRIVE.findall(line.text) if name.lower() in told.lower())}

        def on_it(clause: str, line: _Line) -> bool:
            """A record of the same second about another switch or drive, or of the stop itself, contradicts nothing."""
            return not (named := moving(clause)) or bool(named & moving(line.text))

        told = [(text[before:after], [line for line in lines if time.group() in line.text and on_it(text[before:after], line)]) for time, before, after in zip(times, ends, starts, strict=False)] if times \
            else [(text, [line for line in lines if re.search(rf"\b{switch}\b", line.text)]) for switch in _SWITCH.findall(text)]
        for earlier, later in zip(times, times[1:], strict=False):
            first, second = _moment(text, earlier), _moment(text, later)
            if (then := _THEN.search(text, earlier.end(), later.start())) and not re.search(r"\b(?:each|both|all|every)\b", text[earlier.end(): then.start()], re.IGNORECASE) and first[0] == second[0] and first > second:
                self._refuse("puts two records in the wrong order")
        for clause, records in told:
            self._same_way(clause, records)

    def _same_way(self, clause: str, records: Sequence[_Line]) -> None:
        for pair in _OPPOSITES:
            for one, other in (pair, pair[::-1]):
                spoken = [line for line in records if one.search(line.text) or other.search(line.text)]
                if (word := one.search(clause)) and not other.search(clause) and spoken and not any(one.search(line.text) for line in spoken):
                    self._refuse(f"says {word.group()!r} where the record says the opposite")

    def _conditions(self, text: str, cited: Sequence[Evidence], asked: str) -> None:
        """"Switch TS1 is shorted" needs one line of evidence that says so of TS1, not of some other switch."""
        text = _NAMED_SO.sub("", _TOO_LOOSE.sub("", _GAVE_OUT.sub(r"\1 stopped", _SUPPOSED.sub("", _ABSENT.sub("", text)))))
        said = [n for n, condition in enumerate(_CONDITIONS) if condition.search(text)]
        if not said:
            return
        def telling(words: frozenset[str]) -> frozenset[str]:
            return frozenset(word for word in words - _COMMON if not any(condition.fullmatch(word) for condition in _CONDITIONS))

        about = telling(frozenset(stems(text)))
        lines = _lines_of(cited)
        if _NEVER.search(text) or "whether" in text.lower():
            lines += _lines(asked)
        same_code = [line for piece in cited if set(self._codes(piece.title)) & set(self._codes(text)) for line in _lines(piece.text)]
        for n in said:
            # "The causes of EL are a pin jam, wiring shorted or ...": such an item stands for a line of the entry on EL that names no more than wiring either.
            items = [telling(frozenset(stems(item))) for item in _ITEMS.split(text) if _CONDITIONS[n].search(item)]
            if all(item and not item - _GENERIC and any(n in line.conditions and item <= line.words for line in same_code) for item in items):
                continue
            # "Switch or wiring shorted" speaks of nothing but a switch and its wiring. There these words do count.
            if not any(n in line.conditions and (line.words & about - _GENERIC or not about - _GENERIC or not telling(line.words) - _GENERIC and line.words & about) for line in lines):
                self._refuse(f"says {_CONDITIONS[n].search(text).group()!r} of something that no line of its evidence does")  # type: ignore[union-attr]

    @staticmethod
    def _stops_by_code(lines: Sequence[_Line]) -> dict[tuple[int, str], set[float]]:
        """How often each code came on each lane, 0 for all lanes together, as far as the records tell it."""
        found: dict[tuple[int, str], set[float]] = {}
        for line in lines:
            for match in (match for pattern in _COUNTED for match in pattern.finditer(line.text)):
                for lane in line.lanes or {0}:
                    found.setdefault((max(lane, 0), match["code"]), set()).add(float(match["stops"]))
        return found

    def _ranks(self, text: str, cited: Sequence[Evidence]) -> None:
        """"The highest of all lanes" and "more often than lane 3" have to agree with a ranking that was worked out from the records."""
        if any(text in piece.text for piece in cited):
            # Copied word for word, it is that ranking.
            return
        if _OF_THE_NEWEST.search(text) and any(_CUT_SHORT.match(line.text) for line in _lines_of(cited)):
            # "Among the newest 10 stops the longest repair was …" speaks of a list, and the rankings of all the records.
            return
        lanes = _lanes(text)
        history = [piece for piece in cited if piece.source == "history"]
        orders = [order for piece in history for order in _orders(piece.text)]
        of_lanes = [order for order in orders if not order.what.startswith("Error codes on")]
        for match in _SUPERLATIVE.finditer(text):
            before, after = text[: match.start()], text[match.end():]
            if re.search(r"\bat (?:the )?$", before, re.IGNORECASE):
                continue
            place, top, denied = _PLACES.get((match.group(1) or "").lower(), 1), match.group(2) is not None, self._denied(before)
            if _COMMONEST.match(after) and (codes := self._codes(text)):
                on = _nearest(lanes, match.start())
                holds = any(order.has(code, place, top) for order in orders if order.what.startswith("Error codes on") and (not on or any(order.what.endswith(f"lane {lane}") for lane in on)) for code in codes) \
                    or any(f"most often error code {code} " in line.text and (not on or on & line.lanes) for line in _lines_of(history) for code in codes)
            elif not lanes:
                continue
            else:
                said = re.match(r"[^.;,]{0,60}?\b(?:on|by|at|is|are|was|were|for|of)\s+(?:on\s+)?lane\s+0?([1-9])\b", after)
                named = [number for number, at in lanes if at < match.start()]
                lane = said.group(1) if said is not None else str(named[-1] if named else lanes[0][0])
                every = _ANY_LANE.search(_CLAUSE.split(after)[0]) is not None
                if not every and any(int(lane) in line.lanes and re.search(rf"\b{match.group(2) or match.group(3)}\b", line.text, re.IGNORECASE) and any(_is(figure, other) for figure in _figures(after) for other in line.figures)
                                     for line in _lines_of(cited) if ": lane " not in line.text):
                    # "Lane 3's longest cycle took 12.3 s" is the lane's own record and compares no lanes.
                    continue
                meant, turned = self._column(of_lanes, match.group(), before, after, lane, text)
                left_out = {number for number, at in lanes if place == 1 and at > match.end() and _LEFT_OUT.search(text[:at])}
                holds = any(order.without(left_out).has(lane, place, top != turned) and (not every or len(order.values) == LANES) for order in meant)
            if holds == denied:
                self._refuse(f"ranks in a way that the records do not: {match.group()!r}")
        compared: set[int] = set()
        for match in _COMPARATIVE.finditer(text):
            against = _OTHER_END.split(text[match.end():][:60])[0]
            other = {lane for lane, _ in _lanes(against)}
            ahead = [lane for lane, at in lanes if at < match.start() and lane not in other]
            # In "more than lane 4 but fewer than lane 1" both speak of the lane that was named before them.
            ahead = [lane for lane in ahead if lane not in compared] or ahead
            compared |= other
            if not ahead or not other and not re.search(r"\b(?:others?|rest)\b", against, re.IGNORECASE):
                continue
            meant, turned = self._column(of_lanes, match.group(1) or match.group(2), text[: match.start()], match["what"], str(ahead[-1]), text)
            up = (match.group(1) is not None) != turned
            pairs = [(order.values[str(ahead[-1])], [value for name, value in order.values.items() if (int(name) in other if other else name != str(ahead[-1]))]) for order in meant if str(ahead[-1]) in order.values]
            if pairs and any(all(mine > value if up else mine < value for value in rest) for mine, rest in pairs) == self._denied(text[: match.start()]):
                self._refuse(f"compares lanes in a way that the records do not: {match.group(1) or match.group(2)!r}")

    @staticmethod
    def _denied(before: str) -> bool:
        # The title of a code in brackets ("expected but not found") denies nothing.
        return re.search(r"(?:\b(?:not|never|nor)\b|n't\b)[^.;,]{0,30}$", re.sub(r"\([^)]*\)", "", before), re.IGNORECASE) is not None

    @staticmethod
    def _column(orders: Sequence[_Order], word: str, before: str, after: str, lane: str, text: str) -> tuple[list[_Order], bool]:
        """The rankings that a sentence speaks of, and whether "most" means their lower end ("most reliable", "best")."""
        good = word.lower().split()[-1] in ("best", "better")
        clauses = [_CLAUSE.split(after)[0], *[clause for clause in _CLAUSE.split(before)[::-1] if clause.strip()][:3]]
        for n, clause in enumerate(clauses):
            for spoken, column, turned in SPOKEN:
                if spoken.search(clause if n else f"{word} {clause}"):
                    # The best time in service is the longest, the best of everything else the smallest.
                    return [order for order in orders if order.what.lower() == column], turned != ((good or word.lower().split()[-1] in ("worst", "worse")) and column == "time in service")
            words = stems(clause) - _COMMON
            share = {n: len(order.words & words) / len(order.words) for n, order in enumerate(orders)}
            if (most := max(share.values(), default=0.0)) > 0:
                return [orders[n] for n, much in share.items() if much == most], False
        told = [figure for figure in _figures(text) if figure.value is not None]
        return [order for order in orders if lane in order.values and any(_is(figure, _Figure("", 0, order.values[lane])) for figure in told)] \
            or [order for order in orders if word.lower().split()[-1] in ("best", "worst", "better", "worse") and order.what.lower() == "stops per 100 cycles"], False

    @staticmethod
    def _flat(text: str) -> str:
        return re.sub(r"[^a-z0-9]+", " ", plain(text).lower()).strip()

    def _names(self, text: str, cited: Sequence[Evidence], subject: Subject) -> None:
        """Codes and parts that the evidence does not speak of."""
        whole = "\n".join(f"{piece.title}\n{piece.text}" for piece in cited)
        codes = set(self._codes(text)) - set(self._codes(whole)) - set().union(*(piece.codes for piece in cited), subject.codes, subject.reading.codes)
        # The page on clearing an elevator jam does not print EJ, the code that means just that.
        there = stems(whole)
        codes = {code for code in codes if code not in self._registry.error_codes or not stems(self._registry.error_codes[code].title) - _COMMON <= there}
        if codes:
            self._refuse(f"error codes that are not in its evidence: {sorted(codes)}")
        known = {part for piece in cited for part in piece.parts} | set(subject.parts) | {subject.selected}
        for mention in self._vocabulary.mentions(_EITHER.sub(" or ", text)):
            # The manual prints "pincount switch" and "pin count switch". And everything is about the pinsetter as a whole.
            if mention.short or known & set(mention.component_ids) or WHOLE_MACHINE in mention.component_ids or self._flat(mention.words).replace(" ", "") in self._flat(whole).replace(" ", ""):
                continue
            known |= {part for found in self._mentioned(whole) for part in found}
            if not known & set(mention.component_ids) and not self._told_apart(mention.words, cited):
                self._refuse(f"a part that is not in its evidence: {mention.words}")

    @staticmethod
    def _told_apart(name: str, cited: Sequence[Evidence]) -> bool:
        """"Make sure that the spring tension of TS2 is right" speaks of the TS2 spring, and a line on the Sweep assembly drive of the sweep motor."""
        words = stems(name)
        # A page of the Parts Catalog names the assembly in its heading and lists "Solenoid - Only" below it.
        return any(words <= (line.words | _TURNS if line.words & _TURNS else line.words) | (stems(piece.title) if piece.source == "document" else frozenset()) for piece in cited for line in _lines_of([piece]))

    def _signifies(self, text: str, cited: Sequence[Evidence]) -> None:
        """What a code points at stands in its own entry, and not in the entry of something else."""
        codes = [(code, match.start()) for code in self._codes(text) for match in re.finditer(rf"\b{re.escape(code)}\b", text)]
        said: list[tuple[str, str]] = []
        for match in _SIGNIFIES.finditer(text):
            before = [(at, code) for code, at in codes if at < match.start() and not re.search(r"[.;]\s|\b(?:no|not|none|nothing)\b", text[at: match.start()], re.IGNORECASE)]
            said += [(max(before)[1], match["what"])] if before else []
        for match in _BRINGS.finditer(text):
            clause = re.split(r"[.;]\s", text[: match.start()])[-1]
            if match[1] in self._registry.error_codes and not re.search(r"\b(?:no|not|none|nothing)\b", clause, re.IGNORECASE):
                said.append((match[1], clause))
        for code, what in said:
            info = self._registry.error_codes[code]
            own = {condition.component_id for condition in info.sensor_conditions} | {part for cause in info.causes for part in cause.component_ids}
            own |= {part for piece in cited if code in piece.codes and piece.source in ("document", "simulator") for part in piece.parts | {p for found in self._mentioned(piece.text) for p in found}}
            families = {part.split(".")[0] for part in own}
            for mention in self._vocabulary.mentions(what):
                if not mention.short and WHOLE_MACHINE not in mention.component_ids and not families & {part.split(".")[0] for part in mention.component_ids}:
                    self._refuse(f"says of code {code} what no source does: {mention.words}")

    def _codes(self, text: str) -> list[str]:
        """The error codes a text names, as they are printed. "75 and 2 times" does not name code 02, "75 (Switch G expected but not found)" names 75."""
        titled = [code for code, info in self._registry.error_codes.items() if f"{code} ({info.title.partition(':')[0].partition(' (')[0]}" in text]
        return list(dict.fromkeys([*(code for code in self._registry.codes_in_statement(text) if re.search(rf"\b{re.escape(code)}\b", text)), *titled]))

    def _mentioned(self, whole: str) -> list[tuple[str, ...]]:
        return [mention.component_ids for mention in self._vocabulary.mentions(whole, asked=True)]
