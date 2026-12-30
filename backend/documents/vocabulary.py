"""Finds the machine parts and error codes that a text names.

The names come from the component registry, whose terms are the manual's own. Longer names win, so
"ball door solenoid" is that solenoid and not also the ball door. The same rules read the manuals when
they are stored and a question when it is asked, so both speak of the same parts.
"""

from __future__ import annotations

import re
from collections.abc import Iterable
from dataclasses import dataclass

from backend.diagnostics.registry import DataRegistry

# Other names that the manuals use for a part: (name, component id). A test looks each of them up.
OTHER_NAMES: tuple[tuple[str, str], ...] = (
    ("nexgen controller", "nexgen.assembly"),
    ("nexgen controller box", "nexgen.assembly"),
    ("nexgen box", "nexgen.assembly"),
    ("nexgen cpu", "nexgen.cpu_pcb"),
    ("cpu pcb", "nexgen.cpu_pcb"),
    ("cpu board", "nexgen.cpu_pcb"),
    ("hv pcb", "nexgen.hv_pcb"),
    ("high voltage pcb", "nexgen.hv_pcb"),
    ("reversing fuse", "nexgen.reversing_fuse"),
    ("stop run switch", "nexgen.stop_run_switch"),
    ("setting table assembly", "table.assembly"),
    ("table assembly", "table.assembly"),
    ("chain lowering mechanism", "table.lowering_chain"),
    ("tong drive shaft clutch", "table.tong_clutch"),
    ("tong clutch", "table.tong_clutch"),
    ("tong solenoid", "table.tong_solenoid"),
    ("tong switch", "table.switch_st"),
    ("tong drive shaft", "table.square_shaft"),
    ("square shaft", "table.square_shaft"),
    ("tong drive gear", "table.tong_drive_gears"),
    ("tong gear", "table.tong_drive_gears"),
    ("detector plate", "table.pin_detector_plate"),
    ("pin detector", "table.pin_detector_plate"),
    ("swing shaft", "table.swing_shaft"),
    ("ts1 jam assembly arm", "table.ts1_actuator_arm"),
    ("shaft latch", "table.pinholder_shaft_latch"),
    ("holder switch", "table.pinholder_switch"),
    ("holder solenoid", "table.pinholder_solenoid"),
    ("guide tower", "tower.assembly"),
    ("tower assembly", "tower.assembly"),
    ("switch cluster", "switch_cluster.assembly"),
    ("switch cluster cam", "switch_cluster.cam"),
    ("sweep wagon", "sweep.wagon"),
    ("sweep wagon assembly", "sweep.wagon"),
    ("sweep arm", "sweep.arms"),
    ("pusher rod", "sweep.pusher_rod"),
    ("sweep pick up chain", "sweep.pickup_chain"),
    ("pick up chain", "sweep.pickup_chain"),
    ("sweep release", "sweep.release"),
    ("distributor assembly", "distributor.assembly"),
    ("pin distributor", "distributor.assembly"),
    ("distributor drive belt", "distributor.motor_belt"),
    ("pin station", "distributor.pin_station"),
    ("retaining bow", "distributor.retaining_bow"),
    ("ejector flap", "distributor.ejector_flap"),
    ("overflow chute", "distributor.overflow_chute"),
    ("overflow sock", "distributor.overflow_chute"),
    ("shark switch", "shark.assembly"),
    ("shark switch assembly", "shark.assembly"),
    ("count switch", "shark.pin_count_switch"),
    ("elevator assembly", "elevator.assembly"),
    ("pin shovel", "elevator.shovel"),
    ("elevator shovel", "elevator.shovel"),
    ("elevator chain", "elevator.chain"),
    ("transport band", "ball_return.transport_band"),
    ("ball cushion", "ball_return.ball_cushion"),
    ("ball accelerator assembly", "ball_accelerator.assembly"),
    ("accelerator motor", "ball_accelerator.motor"),
    ("ball accelerator motor", "ball_accelerator.motor"),
    ("accelerator belt", "ball_accelerator.flat_belt"),
    ("ball accelerator belt", "ball_accelerator.flat_belt"),
    ("accelerator cable", "ball_accelerator.as_cable"),
    ("ball detect", "ball_detector.assembly"),
    ("photo cell", "ball_detector.photocell"),
    ("rear control box", "controls.rear_control_box"),
    ("safety controller", "safety_controller.assembly"),
    ("power controller", "safety_controller.assembly"),
    ("photo sensor", "safety_controller.safety_photosensor"),
    ("safety photo sensor", "safety_controller.safety_photosensor"),
    ("rear door interlock", "safety_controller.rear_door_interlock"),
    ("masking unit interlock", "safety_controller.masking_unit_interlock"),
    ("table harness", "wiring.table_harness"),
    ("switch cluster cable", "wiring.switch_cluster_cable"),
    ("ball door cable", "wiring.ball_door_cable"),
    ("ball lift cable", "wiring.ball_lift_cable"),
)
# How a player may call a part, although no manual does.
PLAYER_NAMES: tuple[tuple[str, str], ...] = (
    ("pin holder release lever", "table.pin_release_lever"),
    ("magnetic activator", "switch_cluster.magnetic_activator"),
    ("distributor motor belt", "distributor.motor_belt"),
    ("pin elevator assembly", "elevator.assembly"),
    ("transport belt", "ball_return.transport_band"),
    ("ball pit cushion", "ball_return.ball_cushion"),
    ("pit cushion", "ball_return.ball_cushion"),
    ("ball detector photocell", "ball_detector.photocell"),
    ("safety photosensor", "safety_controller.safety_photosensor"),
    ("trouble light cable", "wiring.trouble_light_cable"),
)
# Names that count in a heading or a question, but not in running text: short names of an assembly,
# which nearly every page contains, and names that mean another part elsewhere in the manuals.
SHORT_NAMES: tuple[tuple[str, str], ...] = (
    ("ts1 jam assembly", "table.ts1_mechanism"),
    ("emergency stop", "safety_controller.emergency_stop_button"),
    ("emergency stop switch", "safety_controller.emergency_stop_button"),
    ("reset button", "nexgen.reset_button"),
    ("set button", "nexgen.set_button"),
    ("table", "table.assembly"),
    ("sweep", "sweep.assembly"),
    ("elevator", "elevator.assembly"),
    ("distributor", "distributor.assembly"),
    ("tower", "tower.assembly"),
    ("shark", "shark.assembly"),
    ("accelerator", "ball_accelerator.assembly"),
    ("tong", "table.spotting_tongs"),
    ("shovel", "elevator.shovel"),
    ("nexgen", "nexgen.assembly"),
    ("cushion", "ball_return.ball_cushion"),
    ("holder", "table.pinholder"),
)
SWITCHES: dict[str, str] = {
    "A": "table.switch_a", "B": "switch_cluster.switch_b", "C": "switch_cluster.switch_c", "D": "switch_cluster.switch_d",
    "G": "sweep.switch_g", "SM": "sweep.switch_sm", "ST": "table.switch_st", "OOR": "tower.switch_oor",
    "EC": "elevator.switch_ec", "TS1": "table.switch_ts1", "TS2": "tower.switch_ts2",
}  # fmt: skip
# Names in the registry that ordinary sentences use for other things as well.
_TOO_GENERAL = {"approach", "pit", "lane", "reflector", "capping", "gutter", "pinsetter", "gs series pinsetter", "ball return", "restart button", "arrow key",
                "main power switch", "sensor", "wiring", "foul line", "reset button", "set button", "mode key", "enter key"}

_ID = r"TS1|TS2|OOR|SM|ST|EC|[ABCDG]"
_LISTED = re.compile(rf'\b(?i:switch(?:es)?)\s+((?:"?(?:{_ID})"?(?:\s*,?\s*(?:and|or|&|AND|OR)\s+|\s*,\s*|(?![\w"])))+)')
# "OOR" pin is the pin, and Com "B" a light on the circuit board.
_QUOTED = re.compile(rf'(?<!Com )"({_ID})"(?!\s+(?i:pin)\b)')
_BEFORE = re.compile(rf"(?<![\w-])({_ID})\s+(?i:switch)")
_LOOSE = re.compile(r"\bswitch\s+([bcdg])\b|\b([bcdg])\s+switch\b", re.IGNORECASE)
# What a number in a question may count or measure. "The 75 error" is a code, "75 errors" are many.
_UNIT = (r"(?:percent|degrees?|mm|cm|inch|inches|feet|ft|kg|lbs?|pounds?|volts?|v|vac|vdc|amps?|hz|hertz|rpm|x|ms|s|secs?|seconds?|mins?|minutes?|h|hrs?|hours?|days?"
         r"|weeks?|months?|years?|errors|stops|faults|codes|cycles?|times|pins?|balls?|frames?|games?|entries|events|records|rows|lines|results|items|parts|bolts|screws|teeth)")
_COUNTED = re.compile(
    rf"\b(?:last|past|previous|first|next|top)\s+\d+\b|\b\d+[\s-]*{_UNIT}\b"
    r"|\b(?:lanes?|machines?|pinsetters?)\s+(?:no\.?\s*|number\s+)?\d+(?:\s*(?:,|and|or|&|to|vs\.?|versus|with|than|against)\s*(?:lanes?\s+)?0?\d\b)*", re.IGNORECASE)
_HOW_MANY = re.compile(r"\bhow\s+(?:many|often)\s+(?:an?\s+|the\s+)?(\d\d)\s+(?:errors?|faults?|stops?|codes?)\b", re.IGNORECASE)
# "How do I clear 75?" No pin, page or lane has such a number. 01 to 04 alone may be lanes, so they need a word such as "code".
_BARE_CODE = re.compile(r"(?<![\w.,:/#$-])(0[5-9]|[5-9]\d)(?![\w%°\"'/]|[.,:-]\d|-[a-z])", re.IGNORECASE)
_OTHER_NUMBER = re.compile(
    r"\b(?:pages?|tables?|figures?|fig|sections?|steps?|series|pins?|gs|items?|models?|versions?|numbers?|no|about|around|than|every|(?:bowl|scor|roll)\w*(?:\s+an?)?"
    r"|jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\.?\s*$", re.IGNORECASE)
_SHOWN_CODE = re.compile(r"\b(?:shows?|showing|says?|reads?|displays?|faults?|(?:stops?|stopped) with|(?:get|got|gets|gives?|getting)(?: me)?)\s+(?:an?\s+|the\s+)?(\d{1,2})(?![\w%-]|[.,:/]\d)", re.IGNORECASE)
_SHOWN_LETTERS = re.compile(r"\b(?:shows?|says?|reads?|displays?|codes?|errors?)\s+(?:an?\s+|the\s+)?(pf|il)\b", re.IGNORECASE)
# What the display shows for a code whose own entry in the registry has no longer text (OSM Tables 4 and 6-1).
_DISPLAYED = {"BA": "AcelOff", "PF": "PwrFail"}
_NUMBERED = re.compile(r"^(.*?)\s+(\d{1,2})$")


@dataclass(frozen=True)
class Mention:
    # One id for a single part, ten for "the pin holders".
    component_ids: tuple[str, ...]
    words: str
    # The assembly behind a short name such as "the sweep".
    short: bool = False


def plain(text: str) -> str:
    """Typographic quotes and dashes as typed on a keyboard."""
    return text.translate({0x201C: '"', 0x201D: '"', 0x2018: "'", 0x2019: "'", 0x2013: "-", 0x2014: "-", 0x00D8: "0"})


def _singular(word: str) -> str:
    if len(word) > 4 and word.endswith(("ches", "shes", "sses", "xes")):
        return word[:-2]
    if len(word) > 4 and word.endswith("ies"):
        return word[:-3] + "y"
    return word[:-1] if len(word) > 3 and word.endswith("s") and not word.endswith("ss") else word


def _spelled(text: str) -> str:
    """One spelling for what the manuals and players write in several ways."""
    text = plain(text).replace("H.V.", "HV").replace("h.v.", "hv").replace("'s", "")
    text = re.sub(r"\b(?:number|no\.)\s+(?=\d)", "#", text, flags=re.IGNORECASE)
    return re.sub(r"\b(pin)[- ]?(holder)", r"\1 \2", text, flags=re.IGNORECASE)


def words_of(text: str) -> list[str]:
    """Lower-case words in the singular. "Pinholder" is spelled "pin holder" everywhere."""
    return [_singular(word.lower()) for word in re.findall(r"[A-Za-z0-9]+", _spelled(text))]


class Vocabulary:
    def __init__(self, registry: DataRegistry) -> None:
        self._registry = registry
        self._names: dict[tuple[str, ...], tuple[str, ...]] = {}
        self._short: dict[tuple[str, ...], tuple[str, ...]] = {}
        groups: dict[str, list[str]] = {}
        for component_id in registry.components:
            groups.setdefault(re.sub(r"\.\d\d$", "", component_id), []).append(component_id)
        self._groups = {name: tuple(sorted(ids)) for name, ids in groups.items()}
        for component in registry.components.values():
            if component.component_id.startswith("wiring."):
                continue  # "Wiring: switch A to P-1/P-23" is a description, not a name.
            name = re.sub(r"\s*\([^)]*\)", "", component.display_name)
            words = words_of(re.sub(r'"[^"]*"', "", plain(name)))  # Switches have rules of their own.
            numbered = _NUMBERED.match(" ".join(words))
            if numbered and re.search(r"\.\d\d$", component.component_id):
                base = tuple(numbered.group(1).split())
                self._add(base, self._groups[component.component_id[:-3]])
                self._add((*base, numbered.group(2)), (component.component_id,))
            elif " ".join(words) not in _TOO_GENERAL and "switch" not in words[:1]:
                self._add(tuple(words), (component.component_id,))
        for name, component_id in (*OTHER_NAMES, *PLAYER_NAMES):
            self._add(tuple(words_of(name)), self.group(component_id), replace=True)
        for name, component_id in SWITCHES.items():
            if len(name) > 1:
                for called in (f"switch {name}", f"{name} switch", *([name] if len(name) == 3 else [])):
                    self._add(tuple(words_of(called)), (component_id,), replace=True)
        for name, component_id in SHORT_NAMES:
            self._short[tuple(words_of(name))] = self.group(component_id)
        self._longest = max(map(len, [*self._names, *self._short]))
        # What the display shows for a code: "Pin7 Ld", "Invld 3". A single letter must be a capital: "a found pin" is no code.
        self._shown = {
            code: re.compile(rf"(?<![A-Za-z0-9]){r' ?'.join(re.findall(r'[A-Z]+[a-z]*|[a-z]+|[0-9]+', info.extended_code))}(?![A-Za-z0-9])",
                             0 if re.match(r"[A-Z] ", info.extended_code) else re.IGNORECASE)
            for code, info in registry.error_codes.items() if len(info.extended_code) > 2
        }
        self._shown |= {code: re.compile(rf"\b{shown}\b", re.IGNORECASE) for code, shown in _DISPLAYED.items()}

    def group(self, component_id: str) -> tuple[str, ...]:
        """All parts behind an id: itself, or 01 to 10 for "table.pinholder"."""
        if component_id in self._registry.components:
            return (component_id,)
        return self._groups[component_id]

    def words(self) -> set[str]:
        """Every word that occurs in a name."""
        return {word for name in (*self._names, *self._short) for word in name}

    def _add(self, name: tuple[str, ...], ids: tuple[str, ...], replace: bool = False) -> None:
        if name and (replace or name not in self._names):
            self._names[name] = ids

    def mentions(self, text: str, asked: bool = False) -> list[Mention]:
        """The parts a text names, in the order of their first mention. ``asked`` reads a question,
        which may write "switch b" in lower case and call the setting table "the table"."""
        found: list[tuple[int, Mention]] = []
        for match in re.finditer(r"\b[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*(?:\.\d\d)?\b", text):
            if match.group() in self._registry.components:
                found.append((match.start(), Mention((match.group(),), match.group())))
                text = text[: match.start()] + "_" * len(match.group()) + text[match.end() :]
        text = _spelled(text)
        named = [(m.start(), letter) for m in _LISTED.finditer(text) for letter in re.findall(_ID, m.group(1))]
        named += [(m.start(), m.group(1)) for m in _QUOTED.finditer(text)]
        # "A switch is defective" starts a sentence with an article.
        named += [(m.start(), m.group(1)) for m in _BEFORE.finditer(text) if m.group(1) != "A" or re.search(r"\w\s$", text[: m.start()])]
        if asked:
            named += [(m.start(), (m.group(1) or m.group(2)).upper()) for m in _LOOSE.finditer(text)]
        found += [(at, Mention((SWITCHES[name],), f"switch {name}")) for at, name in named]

        spots = list(re.finditer(r"[A-Za-z0-9]+", text))
        words = [_singular(spot.group().lower()) for spot in spots]
        i = 0
        while i < len(words):
            for length in range(min(self._longest, len(words) - i), 0, -1):
                name = tuple(words[i : i + length])
                after = words[i + length] if i + length < len(words) else ""
                ids = self._names.get(name)
                short = ids is None and asked and not after.isdigit()
                if short:
                    ids = self._short.get(name)
                if ids is None or name == ("oor",) and after == "pin":
                    continue
                if len(ids) > 1 and i and words[i - 1].isdigit() and (asked or text[spots[i - 1].start() - 1] == "#"):
                    # "The #7 pin holder" is one of ten.
                    ids = self._names.get((*name, words[i - 1]), ids)
                found.append((spots[i].start(), Mention(ids, " ".join(name), short)))
                i += length
                break
            else:
                i += 1
        first: dict[tuple[str, ...], Mention] = {}
        for _, mention in sorted(found, key=lambda item: item[0]):
            first.setdefault(mention.component_ids, mention)
        return list(first.values())

    def names(self, component_ids: Iterable[str]) -> tuple[str, ...]:
        """The manuals' names of a part, without the player's own ones."""
        found: list[str] = []
        for component_id in dict.fromkeys(re.sub(r"\.\d\d$", "", cid) for cid in component_ids):
            shown = self._registry.display_name(self.group(component_id)[0])
            found.append(re.sub(r"\s*\([^)]*\)|\s+\d+$", "", plain(shown)))
            found += [name for name, other in OTHER_NAMES if other == component_id]
        return tuple(dict.fromkeys(found))

    def codes(self, text: str) -> list[str]:
        """The codes that a question names, as "75", "code 7", "EJ", "Invld 3" or "Pin7 Ld". Counts and lane numbers are none."""
        # The manuals print P0 with the letter O, and so does the one who reads it there.
        text = re.sub(r"\bPO\b|(?<=code )po\b", "P0", plain(text))
        rest = _COUNTED.sub(" # ", _HOW_MANY.sub(r"code \1", text))
        found = [(rest.find(code), code) for code in self._registry.codes_in_text(rest)]
        numbers = [(m.start(1), m.group(1)) for m in _BARE_CODE.finditer(rest) if not _OTHER_NUMBER.search(rest[: m.start()])]
        numbers += [(m.start(1), f"{int(m.group(1)):02d}") for m in _SHOWN_CODE.finditer(rest)]
        found += [(at, code) for at, code in numbers if code in self._registry.error_codes]
        found += [(match.start(), code) for code, pattern in self._shown.items() if (match := pattern.search(text))]
        found += [(match.start(), match.group()) for match in re.finditer(r"\b(?:PF|IL)\b", text)]
        found += [(match.start(1), match.group(1).upper()) for match in _SHOWN_LETTERS.finditer(text)]
        return list(dict.fromkeys(code for _, code in sorted(found)))

    def component_ids(self, text: str) -> list[str]:
        return list(dict.fromkeys(cid for mention in self.mentions(text) for cid in mention.component_ids))

    def about(self, headings: Iterable[str]) -> list[str]:
        """The parts that the innermost heading naming any part is about. What follows a dash is mostly
        a variant: "Reflector and Ball Detector Assemblies - Nexgen Controller Assembly"."""
        for heading in headings:
            for words in dict.fromkeys((heading.split(" - ")[0], heading)):
                found = [cid for mention in self.mentions(words, asked=True) for cid in mention.component_ids]
                if found:
                    # "Setting Table Swing Shafts" is about the shafts, not about the table.
                    inner = {cid.split(".")[0] for cid in found if not cid.endswith(".assembly")}
                    return list(dict.fromkeys(cid for cid in found if not cid.endswith(".assembly") or cid.split(".")[0] not in inner))
        return []


_CODE_CELL = re.compile(r"^(?:P[O0]|E[JL]|J[12]|BA|IL|PF|\d{1,2})$")
_CODE_NAMED = re.compile(r'\b[Ee]rror [Cc]odes?\s+"?(P[O0]|E[JL]|J[12]|BA|\d\d)\b')
_CODE_RANGE = re.compile(r"^(\d\d)\s*-\s*(\d\d)$")


def codes_in_table(lines: Iterable[str]) -> list[str]:
    """The error codes that a table lists, from lines such as "A FOUND | 60 | SWITCH A NOT …"."""
    found: list[str] = []
    for line in lines:
        cells = [cell.strip() for cell in line.split(" | ")]
        if len(cells) < 2:
            continue
        for cell in cells[:2]:
            span = _CODE_RANGE.match(cell)
            if span:
                found.extend(f"{n:02d}" for n in range(int(span.group(1)), int(span.group(2)) + 1))
            elif re.match(r"^\d\d \((?:Invld)", cell):
                found.append(cell[:2])
            elif _CODE_CELL.match(cell) and len(cell) == 2:
                found.append(cell)
            elif re.fullmatch(r"(?:\d{1,2}(?:, OR |, | OR )?){2,}", cell):
                found.extend(f"{int(n):02d}" for n in re.findall(r"\d{1,2}", cell))
    return list(dict.fromkeys("P0" if code == "PO" else code for code in found))


def codes_named(text: str) -> list[str]:
    """Codes that running text calls an error code: error code "J1"."""
    return list(dict.fromkeys("P0" if code == "PO" else code for code in _CODE_NAMED.findall(plain(text))))
