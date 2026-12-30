"""What a question means in the manuals' own words, and what kind of page would answer it.

A mechanic says "the elevator never stops". The manual says "Pin elevator turns continuously". The full
text search compares words, so each everyday expression below brings the manual's words along. They only
help to find a page: an answer quotes the page, never this list.

The list was written from the words of the manuals (what else is this called?), not from questions.
"""

from __future__ import annotations

import re
from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from functools import lru_cache
from typing import Literal

from backend.documents.vocabulary import Mention, plain, words_of

# (the manual's words, everyday words for the same). Endings do not matter: "turn" is also "turning".
# "not" stands for never, cannot, won't and without.
OTHER_WORDS: tuple[tuple[str, str], ...] = (
    # What a machine does wrong.
    ("continuously", "not stop|not switch off|not turn off|not shut off|not end|keep run|keep turn|keep go|keep move|keep spin|keep cycle|nonstop|non stop|endless|"
                     "again and again|over and over|all the time|forever|for ever"),
    ("turn on", "start up|power up|switch on|boot|not start|come on|come to life|dead"),
    ("turn off|shut off|stop", "shut off|shut down|switch off|turn off|go off|cut out|quit|die"),
    ("independently", "by itself|by themselves|on its own|on their own|without a ball|no ball|nobody|spontaneous"),
    ("erratically", "strange|weird|random|crazy|unpredictable|intermittent|irregular|unreliable|now and then|from time to time|on and off|act up|play up"),
    ("jammed|jam|stuck", "stuck|stick|clog|wedge|trap|hang up|pile up|lodge|seize|jam"),
    ("blocked|obstructed", "in the way|obstruct|block|cover"),
    ("release", "let go|hold on to|not give|stay in|remain in|keep hold"),
    ("pick up", "grab|grip|grasp|lift|catch|collect|take hold"),
    ("fall over|wobble", "tip|topple|knock over|tumble|unstable|shaky|shake|sway|wiggle|lean"),
    ("drop", "slip|lose|fall out|slide out|let fall"),
    ("set", "put down|place|spot|stand up|put up|deliver"),
    ("lower", "go down|come down|move down|descend|let down"),
    ("raise|raised", "go up|come up|move up|lift|rise|ascend"),
    ("long stroke", "all the way down|whole way down|right down|down to the lane|too far down"),
    ("short stroke", "far enough|low enough|half way|halfway|part of the way|not all the way"),
    ("full rack", "ten pin|all pin|new rack|complete rack|whole rack|every pin|new pin|fresh pin|some pin"),
    ("stays down", "not lift|not rise|not go up|not come up|stay low"),
    ("does not lower", "stay up|not come down|not go down|not descend|not lower"),
    ("incorrect", "wrong|false|not right|mistake"),
    ("score", "scoreboard|scoring|scorer"),
    ("detect", "see|sense|notice|recognise|recognize|register|know"),
    ("double loads", "two pin|twice"),
    ("centering", "one side|off centre|off center|run off|drift|wander|creep|to the side"),
    ("operate", "work|run|function|move|do anything|respond|behave"),
    ("diagnostics|test", "whether work|if work|check whether|check if|test whether|test if|see whether|see if|find out whether|find out if"),
    ("individual", "single|one of the|only one"),
    # Parts.
    ("deadwood", "fallen pin|lying pin|loose pin|pin lie"),
    ("overflow", "surplus|extra pin|excess|spare pin|too many"),
    ("ball door", "opening|hatch|gate"),
    ("ball return|return", "come back|bring back|get back|give back|send back"),
    ("transport band", "conveyor|carpet|transport belt"),
    ("elevator", "pin wheel|pin lift|hoist"),
    ("spotting tongs", "claw|finger|jaw|clamp"),
    ("setting table", "spotting table|pin table|spotter"),
    ("sweep", "rake|sweeper|sweep bar|clear away|push away|wipe away|brush away"),
    ("LCD display", "screen|readout"),
    ("Nexgen Controller", "control box|electronics box|computer|control panel|controller"),
    ("ball detect", "ball sensor|trigger"),
    ("photocell", "light barrier|light sensor|electric eye|photo eye"),
    ("solenoid", "magnet|coil"),
    ("cable|wiring", "wire|lead|cord|harness"),
    ("shovel", "scoop|paddle|bucket"),
    ("pcb", "circuit board|card"),
    ("fuse", "breaker"),
    ("status light", "lamp|led|light"),
    # Work on the machine.
    ("adjustment|adjust", "set up|align|tune|calibrate|aim|readjust|how do i set"),
    ("tension", "tighten|tight|slack|loose|sag"),
    ("replacement|replace|changing", "swap|exchange|renew|change|new"),
    ("removal|remove", "take off|take out|get out|dismantle|disassemble|take apart|pull out|detach"),
    ("repair", "fix|mend|join|patch|glue"),
    ("reinstall|install", "put in|put on|put back|fit"),
    ("grease|lubricate|oil", "lube|lubricant|lubrication|lubricate"),
    ("clean|cleaning", "wash|wipe|dust|vacuum|dirt"),
    ("inspect|check", "look at|look after|examine|test|verify|find out"),
    ("broken|damaged|worn", "tear|torn|tore|crack|snap|rip|bend|bent|bust|wear"),
    ("clearance|gap", "distance|space|room|gap|clearance|how far"),
    ("height", "how high|how low|too high|too low|how tall"),
    ("rotation|direction", "which way|right way round|wrong way|backward|way round"),
    ("manually", "by hand|without power"),
    ("procedure", "step by step|steps"),
    ("connector|connected", "plug|plug in|hook up"),
    ("seconds|minutes|time", "how long|how many second|how many minute|how much time"),
    ("schedule|once per|daily|weekly|biweekly|monthly|quarterly|semi-annual|annual", "how often|interval|regular"),
    ("VAC|volt", "voltage"),
    ("hertz", "frequency"),
    ("highest position|up position", "at the top|all the way up|fully up|fully raised"),
    ("lowest position|down position", "at the bottom|fully down|fully lowered"),
    ("L.H.", "left hand"),
    ("R.H.", "right hand"),
    ("commissioning", "first use|before first|very first time|brand new"),
    ("daily", "every day|each day"),
    ("weekly", "every week|once a week|each week"),
    ("biweekly", "every two week|every second week|every other week"),
    ("monthly", "every month|once a month|each month"),
    ("quarterly", "every three month|every quarter"),
    ("semi-annual", "twice a year|every six month"),
    ("annual", "every year|once a year|yearly"),
    # People.
    ("personnel|trained", "who may|who can|who is allowed|allow to|authorise|authorize|qualified"),
    ("hazard|injury|danger", "dangerous|risk|hurt|careful|safe"),
    ("access|stand|platform", "climb|step on|walk on|get into|get onto|go into"),
    ("liability|responsible", "liable|to blame"),
    ("emergency stop", "e stop|panic button|red button|emergency off"),
    ("restart", "start again|get going|run again|resume|back on"),
)  # fmt: skip
_NOT = {"never", "cannot", "without", "hardly", "nothing", "neither", "nor"}
_IRREGULAR = {
    "goes": "go", "going": "go", "comes": "come", "coming": "come", "kept": "keep", "keeps": "keep", "stuck": "stuck", "fell": "fall", "fallen": "fallen",
    "caught": "catch", "held": "hold", "lost": "lose", "losing": "lose", "tore": "tear", "torn": "tear", "bent": "bend", "slid": "slide", "ran": "run",
    "lay": "lie", "lying": "lie", "dying": "die", "died": "die", "took": "take", "taken": "take", "went": "go", "got": "get", "left": "left", "this": "this",
}  # fmt: skip
_PARTICLES = {"off", "out", "down", "up", "on", "back", "over", "in", "again", "away"}
# Words that say nothing about the subject, however rare they are in a manual.
SMALL_WORDS = frozenset(
    "a an the is are be been am was were do does did done will would can could should shall may might must has have had having it its he she they them their me my mine our "
    "us your i we you that this these those there here and or but nor so if then than as at by with from into onto when while what which who whom whose where why how to of for "
    "on in off out up down over under about after before again also always any another anything around away because best better between both case certain different either "
    "else enough even ever every everything exactly few first get getting give go good happen happens happening help instead just keep keeps kind last least let like likely "
    "look looks lot make makes making many matter matters maybe mean means more most much my myself need needed needs next none now often once one only other others own people "
    "per perhaps please possible put putting quite rather really right? same say says see seem seems several show shows showing sit sits some somebody someone something "
    "sometimes still such sure take tell thing things think time times today together too try two use used using usual usually very want way ways well whether whole will "
    "without yes yet yourself gs x".replace("right? ", "").split()
)
# A word of the question counts fully, its other names nearly so.
ALTERNATIVE = 0.8

Subject = Literal["describes", "adjusts", "troubleshoots", "clears", "maintains", "replaces", "protects", "parts"]


@dataclass(frozen=True)
class Concept:
    """One thing that the question speaks of: its own words and the manual's words for it."""

    own: tuple[str, ...]
    manual: tuple[str, ...] = ()
    # The component id of a part whose name the full text search cannot find: "switch A" is an article to it.
    part: str = ""


# "47-142672-000" and "P-23" are one thing each. The database reads them in one piece only as they are printed.
NUMBERED = r"\b\d+(?:-\d+)+(?:-\d+)*\b|\b[a-z]{1,2}-?\d{1,3}\b"


def _stem(word: str) -> str:
    if word in _IRREGULAR:
        word = _IRREGULAR[word]
    for end in ("ing", "ed", "es", "s"):
        if word.endswith(end) and not word.endswith("ss") and len(word) - len(end) >= 3:
            word = word[: -len(end)]
            break
    if len(word) > 3 and word[-1] == word[-2] and word[-1] not in "ls":
        word = word[:-1]
    return word[:-1] if len(word) > 3 and word.endswith("e") else word


def stems(text: str) -> set[str]:
    """The words of a line without their endings."""
    return {_stem(word) for word in re.findall(r"[a-z]\.[a-z]\.|[a-z0-9]+(?:-\d+)*", plain(text).lower())}


def _says_nothing(word: str) -> bool:
    return word in SMALL_WORDS or word == "not" or _stem(word) in SMALL_WORDS


def tokens(text: str) -> list[str]:
    """The words of a question, with "won't" and "never" as "not"."""
    text = plain(text).lower().replace("won't", "will not").replace("can't", "can not").replace("n't", " not").replace("'s", "")
    return ["not" if word in _NOT else word for word in re.findall(rf"{NUMBERED}|[a-z0-9]+", text)]


@lru_cache(maxsize=1)
def _expressions() -> dict[tuple[str, ...], tuple[str, ...]]:
    found: dict[tuple[str, ...], tuple[str, ...]] = {}
    for manual, everyday in OTHER_WORDS:
        for phrase in everyday.split("|"):
            key = tuple(_stem(word) for word in phrase.split())
            found[key] = tuple(dict.fromkeys((*found.get(key, ()), *manual.split("|"))))
    return found


def _spellings(word: str) -> tuple[str, ...]:
    """The plug "P-23" also stands as "P23" and, in "P-1/P-23", behind a stroke."""
    plug = re.fullmatch(r"([a-z]{1,2})-?(\d{1,3})", word)
    return (word, f"{plug.group(1)}-{plug.group(2)}", f"{plug.group(1)}{plug.group(2)}", f"/{plug.group(1)}-{plug.group(2)}") if plug else (word,)


def _match(words: Sequence[str], stems: Sequence[str], start: int, phrase: tuple[str, ...], used: set[int]) -> tuple[int, ...] | None:
    """Where the words of an expression stand, from ``start`` on. "Take the bent tong off" is "take off"."""
    places = [start]
    for word in phrase[1:]:
        between = 3 if word in _PARTICLES else 1
        at = places[-1] + 1
        while at < len(stems) and (stems[at] != word or at in used):
            between -= not _says_nothing(words[at])
            if between < 0:
                return None
            at += 1
        if at == len(stems):
            return None
        places.append(at)
    return tuple(places)


def concepts(text: str, mentions: Iterable[Mention] = (), names: Iterable[Sequence[str]] = ()) -> list[Concept]:
    """Splits a question into the things it speaks of. ``names`` holds the manual's names of each mentioned part."""
    # "Part number" tells what is wanted, not of which part.
    words = tokens(_PART_NUMBER.sub(" ", text) if not is_a_name(text) else text)
    stems = [_stem(word) for word in words]
    used: set[int] = set()
    found: list[tuple[int, Concept]] = []
    singular = [(words_of(word) or [word])[0] for word in words]
    for mention, manual in zip(mentions, names, strict=False):
        own = mention.words.lower().split()
        part = mention.component_ids[0] if mention.words == "switch A" else ""
        at = next((i for i in range(len(words)) if singular[i : i + len(own)] == own), None)
        if at is None:
            found.append((len(words), Concept((), tuple(manual), part)))
            continue
        used.update(range(at, at + len(own)))
        found.append((at, Concept((" ".join(words[at : at + len(own)]),), tuple(manual), part)))
    expressions = _expressions()
    for length in range(max(map(len, expressions)), 0, -1):
        for start in range(len(words)):
            if start in used:
                continue
            for phrase, manual_words in expressions.items():
                if len(phrase) == length and phrase[0] == stems[start] and (places := _match(words, stems, start, phrase, used)):
                    used.update(places)
                    found.append((start, Concept(tuple(words[i] for i in places if not _says_nothing(words[i])), manual_words)))
                    break
    found += [(i, Concept(_spellings(word))) for i, word in enumerate(words) if i not in used and not _says_nothing(word)]
    return [concept for _, concept in sorted(found, key=lambda item: item[0])]


def _steps(a: str, b: str, most: int) -> int:
    """How many letters to change, add, drop or swap to turn one word into the other, or most + 1."""
    if abs(len(a) - len(b)) > most:
        return most + 1
    before: list[int] = []
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, start=1):
        older, before, row = before, row, [i]
        for j, y in enumerate(b, start=1):
            cost = min(before[j] + 1, row[j - 1] + 1, before[j - 1] + (x != y))
            if i > 1 and j > 1 and x == b[j - 2] and a[i - 2] == y:
                cost = min(cost, older[j - 2] + 1)
            row.append(cost)
        if min(row) > most:
            return most + 1
    return row[-1]


# English words that are a slip or two away from a name below, but mean something else.
_ENGLISH = frozenset(
    "accelerate accelerated acceleration activation adopter angel ankle annually annul assemble assembler beard boiler boiling bower brave breach broke broker brawling "
    "browsing buttons chair charging charming chatting cheating cheek chick chuck cleanse cleansing clutter clunky collection collector conception concerted concoction "
    "conduction conductor confection congested congestion contention contented contrail convection convention converted converter conviction county court crane cranky crass "
    "crutch dagger dairy daisy dancer defect defection defector derive detection detest diagnosis digestion director displace dissection distribute distributed distribution "
    "doubler doubly driver drove ejection elected election elevated elevation emergent erector executor finder finer flinger frost getter glide glitter glutter greasy greaser "
    "guile guise hairless hardness harmless hoarse horse inert insect inspector instill intercom interview invert inverse invest leger level liver lover manage managed mangle "
    "marking marching mashing matching meaning meddle mentally mutually muddle operative overblown overgrown paying palate photon place placed plane plant planting pleading "
    "pleasing poker poster powder praying procedural punisher ranger reality really recent refining rehearse release released relegate remover repay resent resist resort "
    "responsive restore restraining retiring revealing revise rigid safely scare scarf scone scope scorn senior sensory sewing shack shake shape share sharp sheep shift shirt "
    "shock shoot shooting shore shout shouting situation sleep sling smart sneak snore spare spark spider spitting splendid split spoiling spore sport sporting stack staff stain "
    "stake stark start starvation state stated statue steep stitch stock stoke stone store strand strike string strode struck sweat sweating sweet swore tablet terminate "
    "terminus towel towels trace tract tradition trainer transaction transform translate translation transpose trick trouble truck trunk weakly whirling worried wrong".split()
)


class Spelling:
    """Corrects a slip of the keyboard in the name of a part or in another word that decides what is found."""

    def __init__(self, manual_words: Iterable[str], names: Iterable[str]) -> None:
        self._known = {word for word in manual_words if word.isalpha()} | _ENGLISH
        self._known |= {word for pair in OTHER_WORDS for phrase in pair for word in re.findall(r"[a-z]+", phrase.lower())}
        self._stems = {_stem(word) for word in self._known}
        targets = {*names, *(word for manual, _ in OTHER_WORDS for word in re.findall(r"[a-z]+", manual.lower())), "bowling", "display", "error", "gutter", "machine", "pinsetter", "sensor"}
        self._targets: list[str] = sorted(word for word in targets if len(word) >= 5 and word.isalpha() and not _says_nothing(word))

    def corrected(self, text: str) -> str:
        return re.sub(r"[A-Za-z]{5,}", lambda match: self._nearest(match.group()), text)

    def knows(self, text: str) -> bool:
        """Whether every word of it stands in a manual or in the name of a part. "Plate" does, "wobble plate" does not."""
        return all(word in self._known or _stem(word) in self._stems for word in re.findall(r"[a-z]+", text.lower()) if not _says_nothing(word))

    def _nearest(self, written: str) -> str:
        word = written.lower()
        if word in self._known or _stem(word) in self._stems or _says_nothing(word):
            # "Jamed" and "jammed" have the same stem here, but not in the database.
            twins = [known for known in self._targets if _stem(known) == _stem(word)] if word not in self._known else []
            return twins[0] if twins and _steps(word, twins[0], 1) == 1 and len(twins[0]) > len(word) else written
        most = 1 if len(word) < 8 else 2
        near = sorted((_steps(word, target, most), target) for target in self._targets if target[0] == word[0])
        # Two names that are equally near leave it open which one was meant.
        if not near or near[0][0] > most or (len(near) > 1 and near[1][0] == near[0][0] and _stem(near[1][1]) != _stem(near[0][1])):
            return written
        return near[0][1]


_PART_NUMBER = re.compile(r"\b(?:spare |service )?parts? (?:number|no\.?|#)|\border(?:ing)? (?:number|no\.?)", re.IGNORECASE)
_ASKS = re.compile(r"^(?:what|which|who|whom|whose|when|where|how|is|are|do|does|did|can|could|may|must|should|will|would|has|have|am)\b")
_TELLS = re.compile(r"^(?:please\s+)?(?:show|tell|give|list|compare|explain|describe|find|open|highlight|look up|search|translate|write|clear|name|summari[sz]e|help me)\b")
_WANTS: tuple[tuple[Subject, re.Pattern[str]], ...] = (
    ("troubleshoots", re.compile(r"\bdiagnos|\btest\b|\b(?:whether|if)\b.*\bworks?\b|\bnot working\b|\berror codes?\b|\btroubleshoot")),
    ("parts", re.compile(r"\bpart (?:number|no\b)|\border(?:ing)? number|\bspare part|\bnumber of the\b|\bwhich (?:\w+ ){0,3}(?:fits?|sits|belongs|do i order|do i need)\b")),
    ("adjusts", re.compile(r"\badjust|\balign|\baim\b|\bcalibrat|\btight|\btension|\bclearance|\bgap\b|\bdistance|\bhow (?:high|far|deep|much (?:gap|space|play))|\bheights?\b|\blevel\b|\btiming\b|\bset (?:the|them|it)\b")),
    ("maintains", re.compile(r"\bhow often|\bclean|\bwash|\bgreas|\blubric|\boil(?:ed|ing)?\b|\bmaintenance|\binspect|\bschedule|\bevery (?:day|week|month|year|\w+ (?:weeks|months))|\bonce a (?:day|week|month|year)|\b(?:dai|week|month|quarter|year)ly\b")),
    ("replaces", re.compile(r"\breplac|\bchang(?:e|ing) (?:the|a)\b|\bswap|\bremov|\btake\b.*\b(?:off|out|apart)\b|\b(?:re)?install|\bput (?:in|on|back)\b|\bnew \w+ motor|\bnew (?:motor|belt|chain|tong)|\bweld|\bjoin|\brepair|\bmend|\bby hand\b")),
    ("clears", re.compile(r"\bclear\b|\bfree\b|\bunjam|\bstuck\b|\bjam(?:med)?\b|\brestart|\bget (?:it|the)\b.*\b(?:out|running)\b|\bstop(?:ped)? (?:the machine|mid)")),
    ("protects", re.compile(r"\bsafe|\ballowed|\bmay i\b|\bdanger|\brisk|\block ?out|\bguards?\b|\bclimb|\bwarning|\bresponsib|\bliab|\bwho (?:may|can|is)\b|\bstand on\b|\bemergency")),
    ("describes", re.compile(r"^what (?:does|do|is|are|happens|drives|moves)\b|\bhow (?:does|do) (?:the|a|it)\b|\bexplain|\bdescribe|\bpurpose|\bfunction of|\bwhat\b.*\bfor$|\bwhich \w+ (?:drives|moves|turns|releases)\b")),
)  # fmt: skip


def covered(name: str, text: str) -> float:
    """The share of a name's words that a question says, in its own words or in the manual's: "wrong score" says "incorrect score"."""
    wanted = {_stem(word) for word in tokens(name) if not _says_nothing(word)}
    said = stems(text).union(*(stems(manual) for concept in concepts(text) for manual in concept.manual))
    return len(wanted & said) / len(wanted) if wanted else 0.0


# "What should I check if the sweep does not come up?"
_REMEDY = re.compile(r"^(?:what|where|how|which)\b.{0,25}\b(?:(?:should|can|could|do|must|might) (?:i|we|you) (?:check|do|look|try|fix|stop)|causes?|caused|causing|(?:is|goes|went) wrong|reasons?)\b")
_SYMPTOM = re.compile(r"\bnot\b|\bno longer\b|\bkeeps?\b|\bstuck\b|\bjam|\bfail|\bstop|\bstay|\bslip|\bwrong|\bnois|\btoo (?:early|late|slow|fast|high|low|long|far)\b|\bcauses?\b|\bcausing\b")


def reports_a_fault(text: str) -> bool:
    """Whether a question describes what goes wrong: "Why …?", or a sentence such as "The sweep stays down"."""
    first = re.split(r"(?<=[.!?])\s+", plain(text).strip().lower())[0]
    if _REMEDY.search(first) and _SYMPTOM.search(" ".join(tokens(first))):
        return True
    if first.startswith("why"):
        return not re.match(r"^why (?:do|should|must|would) (?:i|we)\b", first)
    if _ASKS.match(first) or _TELLS.match(first) or first.endswith("?"):
        return False
    return len(tokens(first)) >= 4 and bool(re.search(r"\b(?:the|a|an|it|some|all|two|none|only|after|pins?|i|we|my|there)\b", first)) and not dict(_WANTS)["parts"].search(first)


def subjects_asked(text: str) -> tuple[Subject, ...]:
    """The kinds of pages that a question asks for, empty when it could be any."""
    plain_text = plain(text).strip().lower().rstrip("?!. ")
    if reports_a_fault(text) and not re.search(r"\bhow (?:do|can|should) (?:i|we|you)\b", plain_text):
        return ("troubleshoots",)
    if _PART_NUMBER.search(plain_text):
        return ("parts",)
    return tuple(subject for subject, pattern in _WANTS if pattern.search(plain_text))


def asks_for_all_codes(text: str) -> bool:
    return bool(re.search(r"\b(?:all|every|list|table|overview|which)\b.*\bcodes\b", plain(text).lower()))


def asks_for_a_picture(text: str) -> bool:
    """Whether a figure's caption and callouts may answer: "Where is …?", "Show me …"."""
    return bool(re.search(r"^where (?:is|are|do|can)\b|\bfigure|\bpicture|\bdrawing|\bdiagram|\bshow me\b|\blook like\b|\blocated\b", plain(text).lower()))


def is_a_name(text: str) -> bool:
    """Whether the text is only a name, such as "smart shark cable", and not a sentence."""
    return not any(_says_nothing(word) for word in tokens(text)) and not _ASKS.match(plain(text).lower()) and not _TELLS.match(plain(text).lower())


_SUBJECTS: tuple[tuple[Subject, re.Pattern[str]], ...] = (
    ("clears", re.compile(r"clearing|removing pin|correcting ball return|stopping machine", re.IGNORECASE)),
    ("maintains", re.compile(r"^section 7|machine cleaning|care and maintenance|lubricat", re.IGNORECASE)),
    ("adjusts", re.compile(r"^section 5|adjustment", re.IGNORECASE)),
    ("replaces", re.compile(r"^section 8|repair|removal|replacement", re.IGNORECASE)),
    ("troubleshoots", re.compile(r"^section 6|troubleshooting", re.IGNORECASE)),
    ("protects", re.compile(r"^safety|machine guards|work areas|access points|safety", re.IGNORECASE)),
)


def subject_of(kind: str, section: str, heading: str) -> Subject:
    """What a passage is for, from its place in the manual."""
    if kind == "parts":
        return "parts"
    if kind in ("problem", "error_code_table"):
        return "troubleshoots"
    place = f"{section} › {heading}" if section else heading
    return next((subject for subject, pattern in _SUBJECTS if pattern.search(place)), "describes")
