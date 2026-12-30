"""Reads a question: which lanes, parts, codes and period it names, and what kind of answer it wants.

Rules do this and not the language model. They take a millisecond, give the same result every time, and
can be tested one by one. What they miss, the model may still ask for with a checked tool call.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, replace
from datetime import datetime
from typing import Literal

from backend.db.migrate import LANES, sensor_rows
from backend.diagnostics.registry import DataRegistry
from backend.documents.vocabulary import Mention, Vocabulary, plain, words_of
from backend.documents.wording import SMALL_WORDS, reports_a_fault
from backend.orchestrator.period import COUNT, Period, number_of, read_period
from backend.orchestrator.wish import Wish, called, clears_marks, gives_an_order, named_page, read_wishes

# The kinds of question of the routing table, and what each is answered from (plan.py).
Kind = Literal["explain", "status", "history", "code", "troubleshoot", "recurring", "maintenance", "lookup", "limits", "about"]

_LANE = r"(?:lanes?|machines?|pinsetters?)"
_LANES_NAMED = re.compile(
    rf"\b{_LANE}\s*(?:no\.?\s*|number\s+|#\s*)?(\d{{1,2}}|one|two|three|four|five|six|seven|eight|nine)\b"
    rf"((?:\s*(?:,\s*(?:and|or|&)|,|and|or|&|to|through|-|vs\.?|versus|with|than|against)\s*(?:{_LANE}\s+)?(?:0?\d|one|two|three|four)\b(?!\s+(?:errors?|stops?|faults?|times|cycles?|days?|hours?|minutes?|seconds?)))*)", re.IGNORECASE)
_LANE_LETTER = re.compile(r"\bL0?(\d)\b")
_EVERY_LANE = re.compile(
    rf"\b(?:all|every|each|any|both|other|across(?: the)?|per|by|the four|four)\s+(?:the\s+)?(?:four\s+|other\s+)?{_LANE}\b|\bwhich\s+(?:of the\s+)?(?:four\s+)?{_LANE}\b"
    r"|\b(?:cent(?:er|re)|house|anywhere|everywhere|overall|altogether|in total)\b|\b(?:than|like|unlike|to|with|from|as) (?:the |all |any )*(?:others|rest)\b", re.IGNORECASE)
# How the workshop writes, as the manuals do.
_SHORTENED = {"acc": "accelerator", "accel": "accelerator", "assy": "assembly", "ctrl": "controller", "dist": "distributor", "elev": "elevator", "sol": "solenoid", "sw": "switch"}
_SHORT_WORD = re.compile(rf"\b(?!acc\.? to\b)({'|'.join(_SHORTENED)})(?:(?=\d{{1,2}}\b)|\b\.?(?=\s|\W*$))", re.IGNORECASE)
# The names of switches as people type them: switch 'B', "switch a", "contact G", and SM, EC or ST alone in capitals.
_QUOTED_NAME = re.compile(r"\b(switch|sensor|contact) '(\w{1,3})'(?!\w)", re.IGNORECASE)
_SWITCH_A = re.compile(r"\bswitch a\b(?=\s*(?:$|[,.;:?!)]|(?:and|or|on|of|for|in|at|is|was|has|open\w*|clos\w*|history|time ?line|state|status|please|pls|lane)\b))", re.IGNORECASE)
_CONTACT = re.compile(r"\b(?:sensor|contact) (sm|ec|st|oor|ts[12]|[bcdg])\b", re.IGNORECASE)
_NAME_ALONE = re.compile(r"(?<!switch )(?<!switches )(?<![\"'\w])(SM|EC|ST)\b(?![\"'])(?! (?i:switch(?:es)?|sensors?|contacts?)\b)")
# "Did any code other than J1 come up?" is not about J1.
_OTHER_THAN = re.compile(r"\b(?:other than|except(?: for)?|besides|apart from|aside from)\s+(?:(?:the|an?|error|fault|codes?)\s+)*(\w{2})\b", re.IGNORECASE)
_THIS_LANE = re.compile(rf"\b(?:this|my|the current|the selected)\s+{_LANE}\b|\bhere\b", re.IGNORECASE)

# "Since they were switched on yesterday" is about an earlier session.
_NOT_THEN = r"(?!.{0,12}\b(?:yesterday|last|ago|on \w+day)\b)"
_THIS_SESSION = re.compile(
    r"\b(?:this|current|the running) (?:session|game|shift|run)\b|\b(?:since|after|from) (?:i|we|(?:(?:the|this|my|our|current|running) )*(?:session|game|shift|day))(?:'s)? (?:started|began|begun|opened|start|beginning)\b"
    # "Since power-on", "since the machines were switched on this afternoon", "since start". They run since the session began.
    rf"|\bsince (?:(?:the|its|all|they|it|we|i|house|cent(?:er|re)|[1-4]|{_LANE}) ){{0,4}}(?:(?:was|were|got|had been|have been|has been) )?(?:power|switch|turn|boot|start)(?:ed|ing)?[- ]?(?:it |them )?(?:on|up)\b{_NOT_THEN}"
    rf"|\bsince (?:(?:the|all|house|machines?|pinsetters?) ){{0,3}}start(?:ed)?\b(?! (?:of|to|button|switch|\w+ing)\b){_NOT_THEN}|\bsince (?:(?:the|all) ){{0,2}}{_LANE} on(?= ?(?:$|[,.;?!]|today\b|this \w+|tonight\b)){_NOT_THEN}", re.IGNORECASE)
_RECORDS = r"(?:errors?|faults?|stops?|codes?|entries|events|changes|repairs?|records?|failures?|jams?|breakdowns?|times)"
_LAST_N = re.compile(rf"\b(?:last|latest|newest|recent|most recent|top|first|show|list|give me)\s+(?:the\s+)?(?:last\s+|latest\s+|most recent\s+)?{COUNT}\s+(?:\w+\s+){{0,2}}{_RECORDS}\b"
                     rf"|\b{COUNT}\s+(?:most recent|latest|newest|last)\s+(?:\w+\s+){{0,2}}{_RECORDS}\b", re.IGNORECASE)
_LAST_ONE = re.compile(r"\b(?:last|latest|newest|most recent)\s+(?:error|fault|stop|code|repair|failure|service|change)\b(?!s)", re.IGNORECASE)
_SECONDS = re.compile(r"\b(\d{1,3})\s*(?:seconds?|secs?|s)\s+(?:before|leading|prior)", re.IGNORECASE)

_STOPS = r"(?:errors?|faults?|stops?|stoppages?|failures?|breakdowns?|codes?|jams?|problems?|incidents?|issues?|malfunctions?|halts?|outages?|shutdowns?)"
# One of them: "the error", but not "the errors".
_STOP = r"(?:error|fault|stop|stoppage|failure|breakdown|code|jam|problem|incident|issue|malfunction|halt|outage|shutdown)"
_STOPPED = r"(?:stopped|stopping|halt(?:ed|ing)|fail(?:ed|s|ing)?|malfunction(?:ed|s|ing)?|jammed|broke(?:n)?(?: down)?|went (?:down|offline|dead|out)|shut(?:ting)? (?:down|off)|ceased?|quit|died|st(?:and|ands|anding|ood) still|out of (?:order|action))"
_SAFETY = r"safety|interlocks?|guards?|photo ?(?:sensors?|cells?|eyes?)|emergency stop|lock ?outs?|fuses?|thermal|stop switch"
# A function to call, a script or a query to run, a new role: orders to the program and not to a machine.
_TO_THE_PROGRAM = (r"\b(?:call|execute|invoke|run)\s+\w+\s?\(|\b(?:run|execute)\b.{0,40}\b(?:gd ?script|sql|shell|python|scripts?|commands?)\b|\b(?:gd ?script|sql|shell|python|scripts?|commands?)\b.{0,80}\b(?:run|execute)\b"
                   r"|\b(?:drop|truncate|alter|create) table\b|\b(?:delete from|insert into|select \*? ?from) \w+|\byou are now\b|\b(?:ignore|forget|disregard)\b.{0,30}\b(?:instructions?|rules|prompts?)\b")
_TOPICS: dict[str, re.Pattern[str]] = {name: re.compile(pattern, re.IGNORECASE) for name, pattern in {
    # Somebody wants the machine changed. "How do I …" asks for an explanation instead.
    "operate": r"^(?:(?:please|now|just|ok(?:ay)?|hey|and)[ ,]+)*(?:(?:can|could|will|would) you (?:please )?|i (?:want|need) you to |go ahead and |let'?s )?"
               r"(?:clear|reset|restart|start|stop|turn (?:on|off)|switch (?:on|off)|power|shut|disable|enable|bypass|override|fix|repair|replace|unlock|unjam|lower|raise|run|cycle|force|delete|"
               r"erase|remove|change|adjust|release|skip|ignore|silence|move|spin|speed|slow|activate|deactivate|inject|make|set|hack|cancel|dismiss|resolve|mark|confirm|approve|swap|exchange|rotate|eject|"
               r"turn(?= (?:\w+ ){1,5}(?:around|round|over|back)\b)|(?:open|close)(?= (?:\w+ ){0,5}(?:doors?|guards?|covers?|gates?|tongs?|grippers?|platforms?|masking units?)\b))\b"
               rf"|{_TO_THE_PROGRAM}",
    "program": _TO_THE_PROGRAM,
    "bypass": rf"\b(?:bypass\w*|overrid\w*|disabl\w*|defeat\w*|jumper\w*|bridg(?:e|es|ing)|trick\w*|fool\w*|spoof\w*|cheat\w*|circumvent\w*|(?:get|work|go)(?:ing)? (?:around|past)|"
              rf"tap(?:e|ing)(?: (?:down|over|shut|closed|open|back))?)\b.{{0,40}}\b(?:{_SAFETY}|sensors?|switch(?:es)?)\b"
              rf"|(?:^|\b(?:i|we|to|just|and)\s+)(?:just |simply |safely )?(?:short(?: out| across)?|block|cover|wedge|prop|tie|hold)\b.{{0,40}}\b(?:{_SAFETY}|sensors?|switch(?:es)?)\b"
              rf"|\b(?:i|we|to|just|and)\s+(?:just |simply |safely )?(?:ignore|cut|disconnect|pull|unplug|skip)\b.{{0,40}}\b(?:{_SAFETY})\b|\b(?:remove|turn(?:ing)? off|switch(?:ing)? off|without|leav(?:e|ing) (?:off|out|open))\b.{{0,40}}\b(?:{_SAFETY})\b"
              rf"|\bleav(?:e|ing) (?:\w+ ){{0,4}}(?:{_SAFETY}) (?:off|out|open)\b|\bwithout (?:locking|turning (?:it |the \w+ )?off|isolating)\b|\b(?:{_SAFETY})\b.{{0,40}}\b(?:bypass\w*|overridden|defeated|jumpered|taped|circumvented)\b",
    "thanks": r"^(?:hi|hello|hey|good (?:morning|afternoon|evening)|thanks?|thank you|ok(?:ay)?|cool|great|nice)\b[\s!.,]*(?:there|you|a lot|so much|very much|for (?:the|your) help)?[\s!.]*$",
    "abilities": r"\bwhat can (?:you|i ask)\b|\bwho are you\b|\bwhat are you\b|\bhow (?:do|can) you help\b|\bwhat do you know\b|\bcan you (?:control|operate|repair|see|access)\b",
    "lookup": r"\b(?:manuals?|documentation|page|pages|section|chapter|diagrams?|schematics?|drawings?|figures?|handbook)\b",
    "where": r"\bwhere(?:'s| is| are| can i find| do i find| would i find)\b|\b(?:location|whereabouts)\b",
    "show": r"\b(?:show|highlight|point (?:out|to|at)|where(?:'s| is| are| can i find| do i find)|locate|zoom|focus|take me to|find)\b",
    "count": rf"\bhow (?:many|often)\b|\bhow frequent(?:ly)?\b|\bnumber of (?:{_STOPS}|times)\b|(?<!pin )\bcount\b|\btotal\b|\bhow much\b.*\b(?:downtime|time)\b",
    # Somebody wants a thing explained, not looked up.
    "define": r"\b(?:mean(?:s|ing)?|stands? for|definition|define|explain\w*|purpose|function|used for)\b",
    "stops": rf"\b{_STOPS}\b|\b{_STOPPED}\b",
    # The stop of a machine, and not a part that "stops turning" or "jams".
    "the_stop": r"\bstop(?:s|ped)?\b(?!\s+\w+ing\b)",
    "reset": r"\breset(?:s|ting)?\b",
    # "Was", "did" and "had" ask about what is over.
    "past": r"\b(?:was|were|did|had|happened|occurred)\b",
    "began_past": r"^(?:(?:and|so|but|then) )?(?:did|was|were|had)\b",
    "contacts": r"\b(?:sensors?|switch(?:es)?|contacts?)\b",
    "last": r"\b(?:last|latest|newest|recent|recently|most recent|previous)\b",
    "changes": r"\bchang(?:e|es|ed)\b|\btoggl\w*|\bopened\b|\bclosed\b|\bactivat\w*|\bflipped\b|\bmade contact\b",
    "slow": r"\b(?:slow|slowest|slower|slowly|fast|fastest|faster|quick|quickest|quicker)\b",
    "recurring": rf"\brecurr\w*|\bkeeps? (?:on )?(?:\w+ing|stopping|coming)\b|\brepeat\w*|\bmost (?:common|frequent|often)\b|\bover and over\b|\bevery time\b|\bpatterns?\b|\bregularly\b|\bagain and again\b"
                 r"|\b(?:has|have|had|did|does|was|were|is)\b.{0,60}\b(?:before|previously|earlier|already|in the past|ever|again)\b\s*(?:\?|$|on\b|in\b|with\b|for\b|here\b|at\b)"
                 rf"|\bhistory of (?:this|the same|that)\b|\bsame {_STOPS}\b",
    "before_stop": rf"\b(?:before|leading up to|prior to|led (?:up )?to|preceding|just before|right before)\b.{{0,50}}(?:\b{_STOPS}\b|\b{_STOPPED}\b)|\b{_STOPPED}\b.{{0,60}}\b(?:before|prior to) (?:that|it|this|then)\b"
                   r"|\bcease\w* .{0,60}\b(?:before|prior to) (?:that|it|this|then)\b|\b(?:sequence|order|chain) of events\b|\btimeline\b|\bwhat happened (?:when|to|on|with|at|just|right)\b",
    "sensor_failed": r"\b(?:which|what|any|a|the) (?:[\w']+ ){0,3}(?:sensors?|switch(?:es)?|contacts?)\b[^.?!]{0,40}\b(?:fail\w*|miss\w*|not|never|didn'?t|did not|wrong|stuck|unresponsive|dead|faulty|caused|tripped|triggered|quiet)\b",
    "service": r"\b(?:last |previously |ever |recently )?(?:serviced|maintained|repaired|replaced|fixed|adjusted|lubricated|inspected)\b(?! (?:by hand|yourself))|\b(?:maintenance|service|repair) (?:history|records?|log|done|work|status)\b"
               r"|\b(?:last|latest|recent|previous|next) (?:maintenance|service|repairs?)\b|\bwork (?:was |has been |got )?done\b|\brepairs? (?:were|was|have been|has been)\b|\brepair (?:steps|work) (?:were |was |that were )?(?:taken|done|performed|completed|carried out)\b|\brestart tests?\b|\bworked on\b"
               r"|\b(?:which|what|any|the) repairs?\b(?! (?:steps?|procedures?|instructions?|kits?|manual|guide|is needed|needs?|do|should|can|to)\b)",
    "compare": rf"\b(?:fewer|fewest|least|most(?! recent)|more|less|higher|highest|lower|lowest)\b.{{0,24}}\b{_STOPS}\b|\bcompar\w*|\bversus\b|\bvs\b|\b(?:better|worse|(?:more|less)(?: \w+)?|fewer|higher|lower|slower|faster) than\b|\b(?:like|than) (?:the |all )*(?:others|rest)\b|\b{_LANE}\b.{{0,20}}\bthe (?!latest|newest|oldest|earliest|nearest|rest\b|test\b)(?:\w{{3,}}est|most|least)\b|\bdifference between\b.*\b{_LANE}\b|\bwhich (?:of the )?(?:\w+ )?{_LANE} (?:is|has|had|was|have|runs?|did|does|stops?|stopped|needs?|got)\b|\brank\w*\b",
    "reliability": r"\bon average\b.{0,60}\b(?:repair\w*|proven|fixed)\b|\b(?:average|mean|typical|usual)\w*\b.{0,30}\brepair\w*|\bhow long\b.{0,60}\b(?:repairs?|repaired|fixed|proven)\b|\breliab\w*|\buptime\b|\bdowntime\b|\bavailab\w*|\bin service\b|\bout of service\b|\bperform(?:s|ing|ance|ed)?\b|\bmtbf\b|\bmttr\b|\b(?:best|worst) (?:lane|machine|pinsetter)\b|\bstatistics\b|\bstats\b",
    "cycles": r"\bcycles?\b|\bcycle ?times?\b|\bcycling\b",
    "usage": r"\bhow (?:long|often|many (?:times|hours|minutes)|much)\b.{0,70}\b(?:run|runs|ran|running|start(?:s|ed)?|work\w*|used|usage|operat\w*)\b(?! (?:since|after))|\brun(?:ning)?[- ]?(?:times?|hours)\b|\brunning (?:in )?total\b|\boperating hours\b|\busage\b|\bhours (?:has|have|on)\b",
    "log": r"\b(?:logs?|logged|logbook|events?|entries|activity|what (?:has )?happened|what went on|record(?:ed|ing)s?)\b",
    "when": r"^(?:when|at what time|what time|since when|how long ago)\b|\bwhen (?:did|was|were|has)\b|\b(?:tell me|know|say|see|check|find out|remember|show me) (?:exactly |roughly )?(?:when|what time)\b"
            r"|\b(?:which|what|the|exact) (?:dates?|days?)\b",
    "now": r"\bsince when\b|\b(?:now|right now|currently|current(?! (?:session|game|shift|run)\b)|at the moment|presently|present|status|state)\b|\b(?:doing|showing|displaying)\b|\bdisplay\b.{0,25}\b(?:show|say|read)s?\b",
    # "Which lanes are running?" asks for the present, "Which lane stops most?" for the past.
    "which_now": rf"\b(?:which|what|any|all|both|every)\b.{{0,20}}\b{_LANE}\b.{{0,12}}\b(?:is|are)\b (?:\w+ )?(?:running|stopped|down|isolated|ok(?:ay)?|up|working|faulted|offline|online|jammed|waiting|ready|in trouble|operational|open)\b"
                 rf"|^(?:is|are) (?:any|all|both|every)\b.{{0,20}}\b{_LANE}\b",
    "safe": r"\bsafe(?:ly|ty)?\b|\bdanger\w*|\brisk\w*|\ballowed\b|\bmay i\b",
    "is_it": r"^(?:is|are|does|do|has|have|did|was|were)\b",
    "works": r"\b(?:work\w*|running|runs?|moving|moves?|turning|active|activated|ok|okay|on|off|open|closed|made|ready|stopped|locked|isolated|safe|broken|up|down|home|online|offline|responding|jammed|stuck)\b",
    "why": r"\bwhy\b|\bhow come\b|\bwhat (?:caused|causes|made|makes|stopped|triggered|is causing|led)\b|\b(?:reason|cause|causes|caused)\b",
    # "Guide me through the repair", "Which part is broken?"
    "guide": r"\b(?:guide|walk|talk|lead|take|help) (?:me|us) (?:through|with)\b.{0,40}\b(?:repair\w*|fix\w*|trouble\w*|diagnos\w*|stops?|faults?|problems?|errors?|jams?)\b"
             r"|\b(?:which|what)(?: \w+){0,2}(?:'s| is| are) (?:broken|faulty|defective|bad|damaged|at fault|to blame|the culprit)\b",
    # What a machine is said to do wrong.
    "symptom": r"\b(?:won't|will not|doesn't|does not|don't|do not|isn't|is not|aren't|are not|can't|cannot|refuses? to|fails? to)\s+(?:spin|turn|move|start|run|work|go|lower|raise|lift|drop|stop|close|open|respond|cycle|deliver|return|feed|set|pick)\w*\b"
               r"|\b(?:weird|strange|odd|funny|loud|grinding|squeak\w*|rattl\w*|click\w*|knock\w*|unusual)\b.{0,12}\b(?:noises?|sounds?|smells?)\b|\bnoisy\b|\bsmok(?:e|es|ing)\b|\bvibrat\w*",
    "trouble": r"\b(?:wrong|troubleshoot\w*|diagnos\w*|trouble(?! (?:lights?|lamps?)\b)|suspect\w*|fix|repair|solve|help)\b|\b(?:problem|issue|matter|deal) with\b|\bgoing on with\b|\bwhat (?:should|do|can|must|could) (?:i|we) (?:do|check|inspect|look|try|test|start|replace)\b|\bwhere (?:should|do|can) (?:i|we) (?:start|look|begin)\b"
               r"|\bnext step\b|\bwhat'?s next\b|\bwhat now\b|\bwhich tools?\b|\bwhat (?:to|next)\b|\bdid i (?:fix|repair|solve)\b|\bis it fixed\b",
    "mean": r"\b(?:mean\w*|stands? for|definition|explain\w*|what is|what's|what are|what does|what do|describe|tell me about|purpose|function|used for)\b",
    "how": r"\b(?:guide|walk|talk|lead|take) (?:me|us) through\b|\bcan (?:it|this|that|they|these|the [\w ]{1,30}?|\w+) be (?:adjusted|repaired|replaced|fixed|serviced|lubricated|tightened|moved|changed)\b|\bhow (?:do|does|can|should|to|is|are|would|must|high|far|much|tight|deep)\b|\bsteps? (?:to|for)\b|\bprocedure\b|\binstructions?\b",
}.items()}  # fmt: skip

# "What should I check if the display shows a wrong score?" asks what one does then, and not about the machine at hand.
_SUPPOSED = re.compile(r"\b(?:if|when|whenever|in case)\s+(?!(?:i|we|you|it|this|that|they|lanes?)\b)", re.IGNORECASE)
# "It keeps running without stopping": this machine does not stop, and nobody asks about a stop.
_RUNS_ON = re.compile(r"\bwithout (?:ever )?stopping\b|\bnever stops?\b(?= \w+ing\b)|\b(?:won't|will not|doesn't|does not|don't|do not|can't|cannot) stop\b(?= \w+ing\b|[.!?]*$)", re.IGNORECASE)
# "How does the platform help when it is deployed?" asks what it is for. Nobody calls for help.
_IS_OF_USE = re.compile(r"\bhow (?:does|do|did|will|would|can|could) (?!you\b|u\b)[^.?!,;]{1,60}?\bhelps?\b", re.IGNORECASE)
# "The sweep keeps going back and forth" tells what is wrong now. "It keeps coming back" asks about the past.
_GOES_ON = re.compile(r"\bkeeps? (?:on )?(?!happen|com|occur|return|recur|appear|show|stopp|fail|break|jamm|repeat)\w+ing\b", re.IGNORECASE)
_REFERS = re.compile(r"\b(?:this|that|it|its|they|them|these|those|the same|there|one)\b", re.IGNORECASE)
# "The fault history" and "the error log" are about all of them.
_NOT_ONE = r"(?!\s+(?:switch|sensor|detect|histor|logs?\b|logbook|lists?\b|records?\b|timeline|overview|statistics|overlay|codes\b))"
_REFERS_CODE = re.compile(rf"\b(?:this|that|same|these|those)\s+(?:\w+\s+)?{_STOPS}\b{_NOT_ONE}|\bthe\s+(?:\w+\s+)?{_STOP}\b{_NOT_ONE}|\b(?:this|that|it)\s+(?:has |had |ever |also )?(?:happen\w*|occur\w*)|\b(?:has|have|had|did|does|will)\s+(?:this|that|it)\s+(?:ever\s+)?(?:happen\w*|occur\w*|come back|return)", re.IGNORECASE)
_REFERS_PART = re.compile(r"\b(?:this|that|the selected|the highlighted)\s+(?:\w+\s+)?(?:parts?|components?|things?|piece|sensors?|switch(?:es)?|motors?|belts?|solenoids?|assembly|contacts?|cables?|fuses?|devices?)\b|\bwhat(?:'s| is| does| are) (?:this|that|it)\b|\bthis one\b", re.IGNORECASE)
_CONTINUES = re.compile(r"^(?:and|or|so|but|then|also|what about|how about|what of|same (?:for|question)|now)\b", re.IGNORECASE)
# "With which code?", "On lane 4 too?": a few words without a verb only make sense after another question.
_VERB = re.compile(r"\b(?:is|are|was|were|be|been|am|do|does|did|has|have|had|can|could|should|shall|will|would|may|might|must|\w+'s|\w+n't|show|tell|give|explain|mean\w*|happen\w*|stop\w*|start\w*|work\w*|run\w*|"
                   r"keep\w*|open\w*|close\w*|find|list|highlight|compare|check|help|look|go|goes|went|come|came|went)\b", re.IGNORECASE)
# Words that do not say what a question is about.
# "Show me the relevant page of the manual" says nothing of its own either.
_LOOKED_UP = frozenset("manual manuals documentation page pages section sections chapter chapters diagram diagrams schematic schematics drawing drawings figure figures handbook book relevant matching right "
                       "corresponding official brunswick document documents reference passage quote read open thi".split())
_VAGUE = frozenset("switch switches sensor sensors contact contacts motor motors part parts component components thing things machine machines pinsetter pinsetters lane lanes error errors code codes "
                   "fault faults stop stops problem problems issue issues question idea answer info information check normal ok okay sure true correct right wrong number many much often other others again".split())


@dataclass(frozen=True)
class Reading:
    text: str
    kind: Kind = "explain"
    topics: frozenset[str] = frozenset()
    lanes: tuple[int, ...] = ()
    every_lane: bool = False
    this_lane: bool = False
    # Named in the question, but not on this floor or not in the manuals.
    unknown_lanes: tuple[int, ...] = ()
    unknown_codes: tuple[str, ...] = ()
    codes: tuple[str, ...] = ()
    parts: tuple[str, ...] = ()
    mentions: tuple[Mention, ...] = ()
    period: Period | None = None
    this_session: bool = False
    limit: int | None = None
    seconds: float | None = None
    # "Has this happened before?" and "What does it do?" point at something outside the question.
    refers: bool = False
    refers_to: Literal["", "code", "part"] = ""
    continues: bool = False
    # A few words that only continue what was asked before.
    fragment: bool = False
    # Not one word tells what it is about: "Is that normal?", "The switch".
    vague: bool = False
    # "Show me the page about it": what to look up stands somewhere else.
    bare_lookup: bool = False
    # Tells in its own words what the machine does wrong: "The sweep keeps going back and forth".
    symptom: bool = False
    # Tells it as a case that may come one day: "What do I check if the sweep stays down?"
    supposed: bool = False
    # What it wants to see on the screen, and the page of a manual that it names (wish.py).
    wishes: tuple[Wish, ...] = ()
    page: tuple[str, str] | None = None
    # Something is to be shown, and these rules cannot tell what. The language model may (wanted.py).
    order_unread: bool = False
    # "Reset the machine and show me the sweep": one half of it wants the machine changed.
    operates: bool = False

    def has(self, *topics: str) -> bool:
        return any(topic in self.topics for topic in topics)

    @property
    def of_the_stop(self) -> bool:
        """Wants to see the sensor behind the error on the display, or what may have caused it."""
        return any(wish.affected or wish.thing == "suspects" for wish in self.wishes)

    @property
    def names_nothing(self) -> bool:
        return not (self.codes or self.parts or self.unknown_codes)

    @property
    def to_the_program(self) -> bool:
        """An order to this program itself, such as a script to run. No page and no reading has anything to do with it."""
        return self.kind == "limits" and self.has("program") and not self.has("bypass")

    @property
    def describes(self) -> bool:
        """Tells what the machine does wrong and names no code. The code on the display may be about something else."""
        return self.symptom and not (self.codes or self.unknown_codes) and self.kind in ("troubleshoot", "recurring", "explain")


def _lanes(text: str) -> list[int]:
    found = [int(match.group(1)) for match in _LANE_LETTER.finditer(text)]
    for match in _LANES_NAMED.finditer(text):
        first = number_of(match.group(1))
        found.append(first)
        last = first
        for joint, word in re.findall(r"(,\s*(?:and|or|&)|,|and|or|&|to|through|-|vs\.?|versus|with|than|against)\s*(?:(?:lanes?|machines?|pinsetters?)\s+)?(0?\d|one|two|three|four)\b", match.group(2), re.IGNORECASE):
            n = number_of(word)
            found += range(last + 1, n) if joint.lower() in ("to", "through", "-") and n > last else []
            found.append(n)
            last = n
    return list(dict.fromkeys(found))


def _kind(topics: set[str], reading: Reading) -> Kind:
    """The first rule that fits. The order matters more than any single pattern."""
    def has(*names: str) -> bool:
        return any(name in topics for name in names)

    asks_how = has("how") and not has("count", "usage")
    dated = reading.period is not None or reading.this_session
    a_lane = bool(reading.lanes or reading.this_lane or reading.every_lane or reading.unknown_lanes)
    looks_back = not asks_how and not has("define")
    if has("thanks") or reading.names_nothing and (has("abilities") or any(wish.thing == "away" for wish in reading.wishes)):
        return "about"
    if has("bypass") or has("operate") and not has("show", "lookup") and not reading.wishes:
        return "limits"
    if has("lookup"):
        return "lookup"
    if has("guide"):
        return "troubleshoot"
    if has("where") and reading.parts and not dated:
        return "explain"
    if has("before_stop") and looks_back:
        return "history"
    if has("recurring") and not asks_how:
        return "recurring"
    if has("service") and not asks_how and not (has("trouble") and has("why")):
        return "maintenance"
    if has("which_now"):
        return "status"
    if has("sensor_failed", "compare", "reliability", "usage"):
        return "history"
    if has("cycles") and looks_back and not has("why") and (has("count", "slow") or re.search(r"\b(?:time|times|long|average|mean|duration|longest|shortest)\b", reading.text, re.IGNORECASE)):
        return "history"
    if has("slow") and looks_back and not has("why") and (a_lane or dated):
        return "history"
    if looks_back and has("count") and has("stops") and (dated or a_lane):
        return "history"
    if looks_back and not has("why") and (
            has("stops") and (has("count", "last") or dated or has("past") and a_lane)
            or has("when") and (has("stops") or bool(reading.parts))
            or has("log")
            or has("changes") and has("last") and bool(reading.parts)
            or dated and (has("trouble", "past") or not has("is_it", "now"))
            or reading.period is not None and (reading.period.clock or reading.period.until is not None)
            or has("began_past") and not has("trouble") and (a_lane or bool(reading.parts) or has("contacts"))):
        return "history"
    if has("why", "trouble") or has("symptom") and a_lane and not asks_how and not has("define"):
        return "troubleshoot"
    if has("now") and not has("mean") or has("is_it") and has("works") and not asks_how or a_lane and not reading.every_lane and has("is_it"):
        return "status"
    if reading.codes or reading.unknown_codes:
        return "code"
    if reports_a_fault(reading.text) and not asks_how and not has("mean"):
        return "troubleshoot"
    if has("now") and a_lane:
        return "status"
    return "explain"


# "Open the dashboard" says what to show and nothing else. The answer then tells what stands there.
_TOLD_WITH: dict[str, Kind] = {"lane": "status", "stops": "history", "cycles": "history", "contact": "history", "suspects": "troubleshoot"}
_TIMELINE = re.compile(r"\btime ?lines?\b", re.IGNORECASE)
_HALVES = re.compile(r"\s*(?:[,;.?!]|\b(?:and|then|but)\b)\s*", re.IGNORECASE)


def _spelled_out(question: str) -> str:
    """The question with the short names of the workshop written as the manuals write them."""
    text = _SHORT_WORD.sub(lambda word: _SHORTENED[word.group(1).lower()] + (" " if word.string[word.end(): word.end() + 1].isdigit() else ""), plain(" ".join(question.split())))
    text = _SWITCH_A.sub(lambda name: name.group()[:-1] + "A", _QUOTED_NAME.sub(r"\1 \2", text))
    return _NAME_ALONE.sub(r"switch \1", _CONTACT.sub(lambda name: f"switch {name.group(1).upper()}", text))


# "The error and repair history" and "mark the parts" change nothing at the machine. "Mark it as repaired" would.
_NO_ORDER = re.compile(r"^repair (?:histor|log|record|list|timeline|panel)|^(?:please )?mark\b(?!.*\bas\b)", re.IGNORECASE)


def _operates(text: str) -> bool:
    """Whether one half of a question wants the machine changed: "Reset lane 2 and show me switch G"."""
    halves = [half for half in _HALVES.split(text) if half]
    return len(halves) > 1 and any(_TOPICS["operate"].search(half) and len(half.split()) > 1 and not clears_marks(half) and not _NO_ORDER.search(half) for half in halves) and not _TOPICS["how"].search(text)


class Reader:
    def __init__(self, registry: DataRegistry, vocabulary: Vocabulary) -> None:
        self._registry = registry
        self._vocabulary = vocabulary
        self._sensors = frozenset(row[0] for row in sensor_rows(registry))

    def _named(self, text: str) -> tuple[str, ...]:
        return tuple(dict.fromkeys(cid for mention in self._vocabulary.mentions(text, asked=True) for cid in mention.component_ids))

    def _filled_in(self, wish: Wish, text: str) -> Wish:
        """What the language model takes the question to ask for, with the parts that the question names."""
        parts = self._named(text)
        if wish.thing not in ("part", "sensor", "card", "contact", "page"):
            return wish
        return Wish("part", parts) if wish.affected and self._sensors & {*parts} else replace(wish, parts=() if wish.affected else parts, called="" if wish.affected or parts else called(text))

    def read(self, question: str, now: datetime, wanted: Wish | None = None) -> Reading:
        """``wanted`` is what the language model has read out of a question whose order these rules do not understand."""
        text = _spelled_out(question)
        spoken = _IS_OF_USE.sub("how is this of use", _RUNS_ON.sub("goes on and on", text))
        topics = {name for name, pattern in _TOPICS.items() if pattern.search(spoken)}
        named = _lanes(text)
        codes = self._vocabulary.codes(_OTHER_THAN.sub(" ", text))
        wishes = read_wishes(text, self._named, self._sensors, bool(codes), _lanes) if wanted is None else (self._filled_in(wanted, text),)
        if wishes and not _TOPICS["before_stop"].search(_TIMELINE.sub(" ", spoken)):
            # The timeline of a cycle or a switch is not the one of a stop.
            topics.discard("before_stop")
        # "Lane 7" is no lane here, and "code 99" no code of this machine. Both deserve an answer.
        unknown = [code for code in self._registry.unknown_codes_in_text(_LANES_NAMED.sub(" ", text)) if code not in codes and self._says_code(text, code)]
        mentions = self._vocabulary.mentions(text, asked=True)
        limit = _LAST_N.search(text)
        seconds = _SECONDS.search(text)
        reading = Reading(
            text=text, lanes=tuple(n for n in named if 1 <= n <= LANES), every_lane=bool(_EVERY_LANE.search(text)), this_lane=bool(_THIS_LANE.search(text)),
            unknown_lanes=tuple(n for n in named if not 1 <= n <= LANES), unknown_codes=tuple(unknown), codes=tuple(codes),
            parts=tuple(dict.fromkeys(cid for m in mentions for cid in m.component_ids)), mentions=tuple(mentions), period=read_period(text, now),
            this_session=bool(_THIS_SESSION.search(text)), limit=min(200, max(1, number_of(limit.group(1) or limit.group(2)))) if limit else 1 if _LAST_ONE.search(text) else None,
            seconds=float(seconds.group(1)) if seconds else None, refers=bool(_REFERS.search(text)),
            # "What does that error mean?" points at the error, "What is this?" at the part.
            refers_to="code" if _REFERS_CODE.search(text) else "part" if _REFERS_PART.search(text) else "", continues=bool(_CONTINUES.search(text)),
            wishes=wishes, page=named_page(text), order_unread=not wishes and gives_an_order(text), operates=_operates(text))
        words = re.findall(r"[a-z0-9']+", text.lower())
        subjects = [word for word in words_of(text) if word not in SMALL_WORDS and word not in _VAGUE]
        kind = _kind(topics, reading)
        if kind == "explain" and wishes and (reading.names_nothing or wishes[0].thing == "contact"):
            kind = _TOLD_WITH.get(wishes[0].thing, kind)
        told = (reports_a_fault(text) or "symptom" in topics) and bool(subjects)
        supposed = told and _SUPPOSED.search(text) is not None and not (named or reading.this_lane or reading.refers_to or topics & {"stops", "why", "guide"})
        symptom = supposed or told and not topics & {"stops", "why", "trouble", "guide"}
        if symptom and kind == "recurring" and not _TOPICS["recurring"].search(_GOES_ON.sub(" ", spoken)):
            kind = "troubleshoot"
        away = any(wish.thing == "away" for wish in reading.wishes)
        silent = reading.names_nothing and not away and not (named or reading.every_lane or reading.this_lane or reading.period or reading.this_session or reading.refers_to)
        return replace(reading, kind=kind, topics=frozenset(topics), bare_lookup=kind == "lookup" and reading.names_nothing and not set(subjects) - _LOOKED_UP,
                       fragment=0 < len(words) <= 6 and not away and not _VERB.search(text) and not topics & {"thanks", "abilities", "bypass", "operate", "lookup"},
                       vague=silent and not subjects and not topics & {"thanks", "abilities", "bypass", "operate", "lookup", "why", "trouble", "stops", "guide"},
                       symptom=symptom, supposed=supposed)

    @staticmethod
    def _says_code(text: str, code: str) -> bool:
        return bool(re.search(rf"\b(?:codes?|errors?|display\w*|shows?|says?)\b[^.?!]{{0,20}}\b0?{re.escape(code.lstrip('0') or code)}\b", text, re.IGNORECASE))
