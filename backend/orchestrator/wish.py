"""What a question wants to see on the screen, read apart from what it wants to know.

"Show me where the affected sensor is" wants a mark in the hall, "Open page 6-8 of the troubleshooting
manual" a page. question.py decides what the answer is made of, and nothing here changes that.
A wish gives no right to anything: it becomes one of the approved actions and passes their checks.
"""

from __future__ import annotations

import re
from collections.abc import Callable, Collection, Sequence
from dataclasses import dataclass, field, replace
from typing import Literal

from backend.documents.vocabulary import words_of

Thing = Literal["away", "page", "suspects", "card", "contact", "stops", "cycles", "lane", "sensor", "part"]
Names = Callable[[str], Sequence[str]]
Lanes = Callable[[str], Sequence[int]]
MAX_WISHES = 3


@dataclass(frozen=True)
class Wish:
    thing: Thing
    # The parts that this half of the question names.
    parts: tuple[str, ...] = ()
    # The sensor behind the code on the display, which the question describes and does not name.
    affected: bool = False
    # The lanes that this half of the question names, when it orders several things.
    lanes: tuple[int, ...] = ()
    # What it calls the part when no part here has such a name: "switch Q", "flux capacitor".
    called: str = field(default="", compare=False)


def _any(pattern: str) -> re.Pattern[str]:
    return re.compile(pattern, re.IGNORECASE)


_MARKS = r"(?:highlight(?:s|ing|ed)?|marks?|markers?|markings?|labels?|tags?|outlines?|overlays?|colou?r(?:s|ing|ed)?|arrows?|brackets?|annotations?)"
_POLITE = r"(?:(?:please|pls|just|now|also|kindly|then|quickly|maybe) )*"
# With these a part is looked at. "Open the rear guard" and "Bring up the sweep" would move it.
_LOOK = r"(?:show|display|highlight|mark|outline|circle|locate|find|visuali[sz]e|view|zoom (?:in )?(?:on|to)|focus on|take me to|lead me to|point (?:me )?(?:out|to|at)|" \
        rf"(?:turn on|switch on|enable|activate|add|put|place|set|apply) (?:\w+ ){{0,4}}?{_MARKS})"
_OPEN = r"(?:open|plot|draw|graph|chart|(?:bring|pull|call|put) (?:me )?(?:\w+ ){0,6}?up)"


def _order(verb: str) -> str:
    """An order to the assistant. "The machine shows J1" and "switch C is open" are none."""
    return (rf"^\W*(?:(?:hey|hi|ok|okay|yes|yeah|no|so|well|and|but|now|please|pls|then|first|next|also|just|lets|let's|kindly|assistant)\b[ ,]*)*{verb}\b"
            rf"|\b(?:can|could|would|will|won't|can't|couldn't) (?:you|u|we) {_POLITE}{verb}\b|\b(?:you|u) (?:can|could|would|may|might) {_POLITE}{verb}\b"
            rf"|\b(?:you|like|want|need|love|able|try) to {_POLITE}{verb}\b|\b(?:please|pls) {verb}\b")


_LOOKS = _any(_order(_LOOK) + r"|\bmind (?:showing|highlighting|marking|displaying)\b|\blet(?: me|'s|s) (?:see|look at|have a look)\b"
              r"|\b(?:can|could|may) (?:i|we) (?:please |maybe )?(?:see|look at|have a look|get a look)\b|\b(?:want|need|like|love) (?:to|a) (?:see|look)\b(?! where (?:we|you|they|i|people|some(?:body|one))\b)")
_OPENS = _any(_order(_OPEN) + r"|\bmind opening\b")
_WHERE = _any(r"\bwhere(?:'s| is| are| exactly| (?:can|do|would|could|will|should) i (?:find|see|look for))\b|\bwhere\b[^.;?!]{1,50}\b(?:is|are|sits?|located|mounted|hiding|hides?)\b"
              r"|\w\W+where\W*$|^(?!\W*(?:do|does|did|is|are|was|should|why|how|when)\b).*\b(?:location|whereabouts)\b")
# "Switch C needs to be marked", "The history has to be opened".
_WANTED = r"\b(?:needs?|wants?|should|must|has|have|ought)(?: to)?(?: be)? "
_MARK_WANTED = _any(_WANTED + r"(?:highlight|mark|outlin|circl|label|colou?r)(?:l?ed|l?ing)\b|\b(?:needs?|has|should|must)(?: to)? be shown\b")
_OPEN_WANTED = _any(_WANTED + r"(?:open(?:ed|ing)|(?:brought|pulled|called) up)\b")
_QUESTION = _any(r"^\W*(?:do|does|did|is|are|was|were|should|must|has|have|can|why|how|when|what|which|who|if)\b")
# What stands behind "show me", "highlight" or "where is".
_BEFORE_IT = _any(rf"\b(?:{_LOOK}|{_OPEN}|see|look at|where(?:'s| is| are)?)\b")
# The same in a question that orders nothing.
_ASKED_ABOUT = _any(r"\b(?:what(?:'s| is| are| does| do)|how (?:does|do|is|are)|where(?:'s| is| are)|explain|describe|tell (?:me|us) (?:more )?about)\b")
# It may be meant without its name. The others say how or where it is to be shown.
_POINTING = frozenset("it this that these those them they one ones".split())
_NO_NAME = frozenset(
    "same other another both all each every any some the a an my our your its their part component piece thing item place spot location position side area whereabouts exact precise actual correct right "
    "big small large little whole entire "
    "picture image photo view drawing model screen hall scene map display mark marker highlight label arrow info information detail data sheet spec specification property fact card profile record history timeline line log activity activation reading status state value panel page "
    "me us you i again too also here there just where once more time red yellow green blue orange white".split())
_GOES_ON_BEHIND = frozenset("of for about on".split())
_ENDS = frozenset("in at from with to by and or but is are was were be does do did has have had can could will would should when while which who what how why if so because until then now please pls over across near next beside "
                  "under behind above below during after before as than located mounted hidden hiding lane machine pinsetter mean work look called".split())
# "Mark the repair as done" asks for no mark in the hall.
_MARKS_DONE = _any(r"\b(?:mark|label|tag)\b.{1,40}\b(?:as|done|off|finished|completed?|resolved|fixed|repaired|solved)\b")
# "I need the manual page", "Lane 1 needs the info card": somebody needs a thing to look at. A belt that is needed is a spare part.
_NEEDS = _any(r"^\W*(?:(?:hey|hi|ok|okay|and|but|so|please|pls)\b[ ,]*)*(?:(?:i|we|lane \w+|machine \w+|pinsetter \w+)(?:'ll|'d)? )?(?:really |just |also |will |would )?needs? (?!more\b|less\b|no\b)")
# A panel on the screen, and not a cover of the machine.
_PANEL = r"(?<!front )(?<!rear )(?<!side )(?<!back )(?<!guard )(?<!cover )(?<!control )(?<!access )panel"
# What a short request without a verb may ask for: "Info card for the shark", "Sweep manual please", "Switch G history lane 2".
_SHORT = 10
_TO_LOOK_AT = _any(
    r"\b(?:info(?:rmation)? |detail |data |parts? )?(?:cards?|data ?sheets?)\b|\b(?:manual|catalog(?:ue)?|handbook) (?:pages?|sections?|entry)\b|\b(?:manual|catalog(?:ue)?|handbook)\b(?= (?:for|of|on|about)\b|\W*(?:please|pls)?\W*$)"
    r"|\btime ?lines?\b|\b(?:histor(?:y|ies)|log|logbook)\b|\bdash ?board\b|\btelemetry\b|\b(?:live|sensor) (?:readings|data)\b"
    rf"|\b(?:status|lane|error|fault|info) (?:\d )?panel\b|\b{_PANEL} (?:for|of|on|with|showing|that|to)\b|\boverview (?:of|for|on)\b")
_PLEASE = _any(r"\b(?:please|pls|plz)\b")
# Any of these makes it a question in words or a report: "Lane 2 has a history of jams", "Manual cycle not working".
_SAYS_MORE = _any(
    r"\b(?:what|why|how|when|who|which|whose|where|is|are|was|were|be|been|do|does|did|has|have|had|will|would|should|shall|can|could|may|might|must|not|never|any|anything|if|because|since|\w+n't|\w+'ll|"
    r"says?|said|shows?|reads?|reports?|keeps?|stops|stopped|stuck|broken|loose|missing|wrong|bad|blank|dead|empty|full|closed?|open|made|tripped|jammed|failed|fails|works?|working|means?|tell|explain|describe|compare|list|give|count|"
    r"adjust|check|clean|clear|fix|repair|replace|reset|restart|start|stop|turn|remove|install|test|bypass|run|running|help)\b")
# "Show me how to adjust it" and "Show me why it stopped" want an explanation in words.
_IN_WORDS = _any(r"\b(?:show|tell|explain(?: to)?) (?:me |us )?(?:exactly )?(?:how\b(?![^.?!]*\bdoing\b)|(?:why|whether|if)\b)|\bhow (?:do|can|should|would|to)\b")
# "How do I open the guard and find the switch?" goes on asking how. "… and show me the switch" is an order.
_TO_THE_ASSISTANT = _any(r"\b(?:me|us|you|please|pls|highlight|mark|outline|label)\b")

_AWAY = _any(
    r"\b(?:clear|remove|hide|erase|delete|dismiss|drop|wipe|undo|cancel|reset|get rid of|(?:turn|switch) off|take (?:away|off|down|back)|stop (?:showing|using)|no more|without)\b"
    rf"(?:(?!\b(?:errors?|faults?|codes?|stops?|jams?)\b)[^.;?!]){{0,40}}\b{_MARKS}\b|\bun(?:highlight|mark)\w*\b|\bstop (?:highlighting|marking|labell?ing)\b"
    rf"|\b{_MARKS}\b[^.;?!]{{0,30}}\b(?:off|away|gone|disappear|vanish|any ?more|no longer)\b|\b(?:clear|clean up|tidy) (?:the |my |this )?(?:screen|view|scene)\b")

_DOES_IT = _any(r"^\W*(?:does|do|did)\b")

# "No manual needed", "do not open the timeline": what somebody does not want to see is not ordered.
_NOT_WANTED = _any(
    r"\b(?:no|not|without|never|don't|do not|doesn't|needn't|won't|instead of|rather than)\b"
    r"(?: (?:need|needing|want|wanting|require|open|opening|show|showing|provide|give|send|display|bring|pull|use|using|like|the|an?|any|me|us|to|up|for|your|this|that|its|parts?|service|operations?|whole|full)\b){0,6}"
    r" (?:manuals?|catalog(?:ue)?|handbook|pages?|cards?|panels?|dash ?boards?|time ?lines?|histor(?:y|ies)|overlays?|diagrams?|drawings?|graphs?|charts?)\b(?: (?:pages?|sections?|needed|required|necessary|please|pls)\b)*")

_PAGE = _any(r"\b(?:pages?|pg\.?|p\.)\s*(?:no\.?\s*|number\s+)?(\d{1,2}\s?-\s?\d{1,3}|\d{1,3}\s?[A-HJ-NP]?)\b(?!\s*(?:pages?|seconds?|lanes?))")
# What the manuals are called, and the words that tell them apart. The first that fits counts.
_MANUALS: tuple[tuple[str, str, re.Pattern[str]], ...] = (
    ("bb_parts_47_902712_000", "Parts Catalog", _any(r"\bparts?\b.{0,12}\b(?:manual|catalog(?:ue)?|book|list)\b|\b902[- ]?712\b")),
    ("GS-TS-47-902739-000", "Troubleshooting section", _any(r"\btrouble ?shooting\b|\b902[- ]?739\b")),
    ("bb_osm_47_902735_000", "Operations & Service Manual", _any(r"\b(?:operations?|operating|operators?) (?:and|&) service\b|\bservice (?:manual|handbook|book|guide)\b|\b902[- ]?735\b")),
    ("bb_om_47_902005_gbr", "Operation Manual", _any(r"\b(?:operations?|operating|operator'?s?|user'?s?) (?:manual|handbook|book|guide|instructions?)\b|\b902[- ]?005\b")),
)
MANUALS = {document: name for document, name, _ in _MANUALS}
_MANUAL = _any(r"\b(?:manuals?|documentation|pages?|sections?|chapters?|diagrams?|schematics?|drawings?|figures?|handbook|catalog(?:ue)?)\b")

_SUSPECTS = _any(
    r"\bwhat(?:'s| is| was| has| had| could be| might be| may be)? (?:been )?(?:caus(?:ing|ed)|behind)\b|\bsuspects?\b|\bsuspected\b|\bculprits?\b|\bto blame\b|\bat fault\b|\b(?:possible|likely|probable|potential) (?:\w+ )?(?:causes?|parts?|components?|reasons?|sources?)\b"
    r"|\b(?:diagnostics?|fault|trouble|error) (?:overlay|map|colou?rs?|colou?ring)\b|\boverlay\b"
    r"|\b(?:could|might|may) (?:\w+ )?(?:be (?:behind|causing|responsible|the (?:cause|reason|problem))|have caused|cause)\b"
    # "Mark the parts that maybe made lane 3 stop."
    r"|\b(?:parts?|components?|things?|pieces?) (?:that |which )?(?:(?:maybe|perhaps|possibly|probably|likely|have|had|might|may|could) ){0,3}(?:made|stopped|caused|led to)\b")

_SENSORS = _any(r"\b(?:sensors?|switch(?:es)?|contacts?)\b")
# "Sensor readings" and "switch history" are about something else than one sensor.
_SENSOR = r"(?:(?:sensors?|switch(?:es)?|contacts?)\b(?! (?:readings?|data|values?|states?|status|activity|histor\w+|changes|logs?)\b))"
_TROUBLE = r"(?:errors?|faults?|codes?|stops?|stoppages?|problems?|jams?|alarms?|trouble|issues?|failures?|shutdown|display)"
_AFFECTED = _any(
    rf"\b(?:affected|faulty|failed|failing|responsible|offending|bad|tripped|tripping|triggered|triggering|activated|problem(?:atic)?|guilty|relevant|involved|concerned|corresponding|jammed|stuck|broken|"
    rf"related|malfunctioning|misbehaving|defective|error|fault|culprit) (?:\w+ )?{_SENSOR}"
    rf"|\b{_SENSOR} (?:that |which |who |what )?(?:(?:is|was|are|has|had|have|just|got|been|actually|probably) )*(?:affected|responsible|at fault|to blame|faulty|involved|stuck|jammed|acting|caus\w+|tripp\w+|"
    rf"trigger\w+|stopp\w+|made|set|rais\w+|shut|halt\w+|behind|gave|giving|fail\w+|report\w+|detect\w+|brought)\b"
    rf"|\b{_SENSOR} (?:[^.;?!]{{0,30}} )?(?:behind|for|causing|of|to|with|from) (?:this |that |the |my |an? |our )?(?:\w+ ){{0,2}}{_TROUBLE}\b")
# "The switch", and "show switch" as in a telegram.
_SOME_SENSOR = _any(
    r"\b(?:which|what|the|that|this)(?: \w+)? (?:sensor|switch|contact)\b"
    r"|\b(?:show|display|highlight|mark|outline|circle|locate|find|see|where(?:'s| is)?|point (?:out|to|at))(?: me| us)? (?:sensor|switch|contact)\b"
    r"(?! (?:readings?|data|values?|states?|status|activity|activations?|histor\w+|changes|logs?|panels?|and|or)\b)")
# "Switch Q" is none of this machine. It is asked back, and nothing else is opened in its place.
_UNKNOWN_SWITCH = _any(r"\b(?:sensor|switch|contact) (?!(?:is|on|in|of|at|to|or|by|for|and|the|has|had|was|are|off|it|its|my|me|us|we|no|not|now|can|did|do|if|so|up|out|set|due|a|an|as|be|he|i|you|per|via|too|yet|pls)\b)[a-z]{1,3}\d?\b"
                       r"|\b(?:sensor|switch|contact) (?:no\.? ?|number |#)?\d{1,2}\b")
_OVER_TIME = _any(
    r"\bhistor(?:y|ies)\b|\btime ?lines?\b|\bover time\b|\bactivations?\b|\bactivity\b|\btraces?\b|\bsignals?\b|\bpulses?\b|\btrends?\b|\bchanges\b|\bwave ?forms?\b|\bplot\b|\bgraph\b|\bchart\b"
    r"|\b(?:readings?|states?|status)\b|\bwhen\b.{0,50}\b(?:open\w*|clos\w*|trip\w*|activat\w*|chang\w*|made|fired|switched|triggered|went|turned|on|off)\b")

# "Show switch G lane 1 open close sequence", "the opening and closing of TS1": how a contact changed. "Open or closed" is how it stands.
_OPEN_AND_CLOSE = _any(r"\bopen(?:s|ed|ings?)?(?:\s*[/&,-]\s*|\s+(?:and|then)\s+|\s+)clos(?:e|es|ed|ings?)\b")

_CARD = _any(r"\binfo(?:rmation)?\b|\bdetails?\b|\bdata ?sheet\b|\bspec(?:s|ifications?)?\b|\bpropert(?:y|ies)\b|\bfacts?\b|\bcard\b|\bprofile\b")
_MACHINE = r"(?:lane|machine|pinsetter)"
_CYCLES = _any(
    rf"\bcycles?\b|\bcycling\b|\b(?:activity|movements?|motion|{_MACHINE})(?: (?:\d|one|two|three|four))?(?:'s)? time ?line\b|\btime ?line (?:of|for) (?:the |this |my )?{_MACHINE}\b"
    rf"|\bwhat (?:the |this |my )?{_MACHINE}(?: \w+)? (?:just |last )?(?:did|has done|was doing|has been doing)\b|\b{_MACHINE} (?:\d|one|two|three|four)(?:'s)? (?:last |latest |whole |full )?(?:process|sequence)\b")
_STOPS = _any(
    r"\b(?:faults|errors|stops|stoppages|failures|jams|breakdowns|codes|problems|incidents|alarms|repairs)\b|\b(?:fault|error|stop|failure|maintenance|repair|service|alarm|jam) (?:history|log|list|records?|timeline|overview)\b"
    r"|\b(?:last|latest|previous|past|recent) (?:\w+ )?(?:fault|error|stop|failure|breakdown|jam|repair)\b|\blogs?\b|\blogbook\b|\bhistory\b|\brestart tests?\b"
    r"|\b(?:everything|anything|all|what) (?:that |which )?(?:(?:ever|has|have) ){0,2}(?:went|gone|go) wrong\b")
_LANE = _any(
    r"\btelemetry\b|\breadings?\b|\b(?:live|current|present|actual|real[- ]?time) (?:\w+ )?(?:data|values?|status|state|view|feed|numbers|information|info|picture|panel|overview|condition)\b"
    rf"|\b(?:sensor|{_MACHINE}) (?:\w+ )?(?:data|values?|status|state|numbers|information|info|condition)\b|\b(?:status|state|condition)\b|\bdoing\b|\binfo(?:rmation)? (?:on|of|about|for) {_MACHINE}\b")
# These hold what is looked at. "The panel with the past stops" is the one of the stops, a panel alone that of the lane.
_FRAME = _any(rf"\b(?:dash ?boards?|overviews?|monitor|gauges?|{_PANEL})\b")
_BARE_LANE = _any(r"^\W*(?:\w+ ){0,4}?(?:show|open|display|view|see)\b(?: me| up)? (?:the )?(?:lane|machine|pinsetter) (?:no\.? |number )?(?:\d|one|two|three|four)\W*(?:please)?\W*$")
_PANELS: tuple[tuple[Thing, re.Pattern[str]], ...] = (("cycles", _CYCLES), ("stops", _STOPS), ("lane", _LANE))
# Something in the hall is meant, even when it is not clear what.
_IN_THE_HALL = _any(_order(r"(?:highlight|mark|outline|circle)") + r"|\b3 ?-?d\b|\bin the (?:hall|scene|view|model)\b|\bon the (?:machine|model)\b")
_POINTS = _any(r"\b(?:it|this|that|them|these|those|one)\b")
_ITS = _any(r"\b(?:its|their)\b")
_APART = _any(r",|\b(?:on|with|in|at|from|that|which|where|while|when|and|because|as|if|is|has|had)\b")
_ASKS_WHAT = _any(r"\b(?:what|when|who|how)\b")

_SENTENCES = _any(r"\s*[.?!;]+(?:\s+|$)")
# "Lane 3: show switch EC" addresses the lane first.
_HALVES = _any(r"\s*(?:,|:(?=\s)|\s-\s(?=[a-z])|\b(?:and|then|also|plus)\b)\s*")
# What a second half may begin with to share the verb of the first: "… and its history", "… and the manual page".
_SHARES = _any(r"^(?:the|its|their|this|that|a|an|all|my|lane|machine|some|both)\b")


def _thing(text: str, named: Names, sensors: Collection[str], codes: bool, looks: bool, orders: bool) -> Wish | None:
    """The thing one half of a question speaks of. The first rule that fits: "the history of switch G"
    is no mark, "the manual page of the sweep motor" no card."""
    parts = tuple(named(text))
    a_sensor = any(part in sensors for part in parts)
    affected = not a_sensor and bool(_AFFECTED.search(text))
    some_sensor = bool(_SENSORS.search(text))
    if orders and not a_sensor and _UNKNOWN_SWITCH.search(text):
        return Wish("part")
    if _SUSPECTS.search(text) and not a_sensor:
        return Wish("suspects")
    if _MANUAL.search(text):
        return Wish("page", parts)
    if orders and _OVER_TIME.search(text) and (a_sensor or affected or some_sensor and _SOME_SENSOR.search(text)):
        return Wish("contact", parts, affected=not a_sensor)
    if _CARD.search(text) and (parts or affected or _POINTS.search(text) and not _LANE.search(text)):
        return Wish("card", parts, affected=affected)
    if affected:
        return Wish("sensor", affected=True)
    spoken = [(match.start(), thing) for thing, pattern in _PANELS if (match := pattern.search(text))]
    if not spoken and (frame := _FRAME.search(text)) is not None:
        spoken = [(frame.start(), "lane")]
    # "The errors of the sweep" are errors, "the sweep on lane 2 with the errors" is a part, and "the sweep motor history" has no panel.
    if parts and orders and spoken and named(before := text[: min(spoken)[0]]) and not _APART.search(before):
        return None
    if parts and (not orders or not spoken or named(text[: min(spoken)[0]])):
        return Wish("part", parts) if looks or not orders else None
    if some_sensor and (codes or _SOME_SENSOR.search(text)) and not _LANE.search(text):
        return Wish("sensor", affected=True) if looks or not orders else None
    if spoken and orders:
        return Wish(min(spoken)[1])
    if _BARE_LANE.search(text):
        return Wish("lane")
    if looks and _IN_THE_HALL.search(text):
        return Wish("part")
    return Wish("part") if _POINTS.search(text) and not spoken and (looks and not _ASKS_WHAT.search(text) or not orders) else None


def called(text: str) -> str:
    """The name that an order gives to what it wants to see, and nothing when it only says "it" or "that part"."""
    return _name_behind(_BEFORE_IT, text)


def asked_about(text: str) -> str:
    """The name in "What does the sweep motor do?" and "Tell me about the shark"."""
    return _name_behind(_ASKED_ABOUT, text)


def _name_behind(verb: re.Pattern[str], text: str) -> str:
    for order in verb.finditer(text):
        said: list[str] = []
        points = False
        for word in re.findall(r"[A-Za-z0-9]+|[.;?!,]", re.sub(r"'(?:s|re|ll|d|ve)\b", "", text[order.end():])):
            plain = {word.lower(), *words_of(word)}
            if not plain or plain & _ENDS or not word.isalnum() or said and plain & (_GOES_ON_BEHIND | _POINTING):
                break
            points = points or bool(plain & _POINTING)
            if not plain & (_NO_NAME | _GOES_ON_BEHIND | _POINTING) and not word.endswith("ly"):
                said.append(word)
        if said or points:
            return " ".join(said)
    return ""


def _named_so(wish: Wish | None, text: str) -> Wish | None:
    return replace(wish, called=called(text)) if wish is not None and wish.thing in ("part", "card") and not wish.parts and not wish.affected else wish


def named_page(text: str) -> tuple[str, str] | None:
    """The page that a question names, as ("6-8", document_id). The document is empty when it names none."""
    page = _PAGE.search(text)
    return (re.sub(r"\s", "", page.group(1)).upper(), next((document for document, _, pattern in _MANUALS if pattern.search(text)), "")) if page is not None else None


def clears_marks(text: str) -> bool:
    return bool(_AWAY.search(text)) and not _DOES_IT.search(text)


def read_wishes(text: str, named: Names, sensors: Collection[str], codes: bool, lanes_in: Lanes = lambda text: ()) -> tuple[Wish, ...]:
    """What the question wants shown. ``named`` gives the parts that a text names and ``lanes_in`` its lanes, ``codes`` tells whether it names an error code."""
    text = _OPEN_AND_CLOSE.sub("changes", text)
    if not clears_marks(text):
        return _shown(_NOT_WANTED.sub(" ", text), named, sensors, codes, lanes_in)
    # "Show me switch G and clear the other marks": the old ones go first, in whatever order it is said.
    rest = [half for sentence in _SENTENCES.split(text) for half in _HALVES.split(sentence) if half and not clears_marks(half)]
    return (Wish("away"), *_shown(", ".join(rest), named, sensors, codes, lanes_in))[:MAX_WISHES]


def gives_an_order(text: str) -> bool:
    """Whether something is to be looked at, also when these rules cannot tell what it is."""
    return any(_order_in(half, _is_short(sentence))[1] or _WHERE.search(half) for sentence in _SENTENCES.split(_NOT_WANTED.sub(" ", text)) for half in _not_in_words(sentence))


def _not_in_words(sentence: str) -> list[str]:
    """The halves of a sentence that may order something. "Highlight switch SM and tell me how often it changed" orders only its first one."""
    left: list[str] = []
    asks_how = False
    for half in filter(None, _HALVES.split(sentence)):
        if _IN_WORDS.search(half):
            asks_how = True
        elif not asks_how or _WHERE.search(half) or _TO_THE_ASSISTANT.search(half):
            left.append(half)
    return left


def _is_short(sentence: str) -> bool:
    """"Info card for the shark", "Lane 1's cycle, please": names a thing to look at and says nothing about it."""
    return len(sentence.split()) <= _SHORT and bool(_TO_LOOK_AT.search(sentence) or _PLEASE.search(sentence)) and not _SAYS_MORE.search(sentence)


def _order_in(half: str, short: bool) -> tuple[bool, bool]:
    """Whether one half of a question orders something to be looked at in the hall, and whether it orders anything at all."""
    asks = bool(_QUESTION.search(half))
    looks = bool(_LOOKS.search(half) or _MARK_WANTED.search(half) and not asks) and not _MARKS_DONE.search(half)
    opens = bool(_OPENS.search(half) or _OPEN_WANTED.search(half) and not asks or _NEEDS.search(half) and _TO_LOOK_AT.search(half))
    return looks, looks or opens or short and not _WHERE.search(half)


def _shown(text: str, named: Names, sensors: Collection[str], codes: bool, lanes_in: Lanes) -> tuple[Wish, ...]:
    halves = [([(half, *_order_in(half, _is_short(sentence))) for half in _not_in_words(sentence)]) for sentence in _SENTENCES.split(text)]
    text = ". ".join(", ".join(half for half, _, _ in sentence) for sentence in halves if sentence)
    looks, orders = (any(half[n] for sentence in halves for half in sentence) for n in (1, 2))
    if _PAGE.search(text) and (orders or len(text.split()) <= 8):
        return (Wish("page"),)
    if not (orders or _WHERE.search(text)):
        return ()
    found: list[Wish] = []
    # What is said about each of them. "The sweep motor of lanes 2 and 3" goes on after its "and".
    said: list[str] = []
    for sentence in halves:
        # A second half shares the verb: "Highlight the sweep motor and the brake".
        verb: tuple[bool, bool] | None = None
        for half, *own in sentence:
            if own[1] or _WHERE.search(half):
                verb = own[0], own[1]
            elif verb is None or not _SHARES.search(half):
                said[-1:] = [f"{last}, {half}" for last in said[-1:]]
                continue
            # "Switch G and its history"
            switches = tuple(part for part in found[-1].parts if part in sensors) if found and _ITS.search(half) and _OVER_TIME.search(half) else ()
            wish = Wish("contact", switches) if switches else _named_so(_thing(half, named, sensors, codes, *verb), half)
            if wish is not None and wish not in found and (wish != Wish("part") or not found):
                found.append(wish)
                said.append(half)
            else:
                said[-1:] = [f"{last}, {half}" for last in said[-1:]]
    if len(found) > 1:
        # "The pin holders of lane 2 and the readings of lane 3": each has its own. "Its history" stays on the lane before.
        lanes: tuple[int, ...] = ()
        for n, words in enumerate(said):
            lanes = tuple(lanes_in(words)) or lanes
            found[n] = replace(found[n], lanes=lanes)
        return tuple(found[:MAX_WISHES])
    if found and found[0].thing != "part":
        return tuple(found)
    # "Which parts could be to blame? Show them to me", "Show me switch A and B"
    whole = _named_so(_thing(text, named, sensors, codes, looks, orders), text)
    return (whole,) if whole is not None else tuple(found)
