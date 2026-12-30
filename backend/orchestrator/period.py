"""Which period a question names: "yesterday", "since 2 pm", "between 8 and 9 AM on December 20th", "in the last 7 days".

Everything is in the local time of the computer the service runs on, where the technician is too. A week
starts on Monday. What was understood is put into words, so an answer always says what it counted.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date, datetime, timedelta

_WORDS = {word: n for n, word in enumerate(
    "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split())}
NUMBERS = _WORDS | {"thirty": 30, "forty": 40, "fifty": 50, "hundred": 100, "a": 1, "an": 1, "couple of": 2, "a couple of": 2, "few": 3, "a few": 3}
WORD_NUMBER = "|".join(sorted((re.escape(word) for word in NUMBERS), key=len, reverse=True))
COUNT = rf"(\d{{1,4}}|{WORD_NUMBER})"

_UNIT_HOURS = {"second": 1 / 3600, "minute": 1 / 60, "hour": 1.0, "day": 24.0, "week": 168.0, "month": 720.0, "year": 8760.0}
_ONE = {"day": "24 hours", "week": "7 days", "month": "30 days", "year": "365 days"}
_UNIT = "second|minute|min|hour|day|week|month|year"
_ROLLING = re.compile(rf"\b(?:last|past|previous)\s+(?:{COUNT}\s+)?({_UNIT})s?\b(?!\s+(?:before|leading|prior))|\bsince\s+{COUNT}\s+({_UNIT})s?\s+ago\b|\bwithin\s+{COUNT}\s+({_UNIT})s?\b", re.IGNORECASE)

_WEEKDAYS = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
_MONTHS = ("january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december")
_MONTH = "|".join(f"{month}|{month[:3]}" for month in _MONTHS) + "|sept"
_NAMED = re.compile(
    rf"(?:\b(?P<joint>since|after|before|until|till|by|on|in|during|from)\s+(?:the\s+)?)?(?:"
    rf"\b(?P<today>today|tonight|this (?:morning|afternoon|evening))\b|\b(?P<yesterday>yesterday)\b|\b(?P<night>last (?:night|evening))\b"
    rf"|\b(?P<this>this|last|previous) (?P<unit>week|month|quarter|year)\b|\b(?P<last>last )?(?P<weekday>{'|'.join(_WEEKDAYS)})\b|\b(?P<iso>\d{{4}}-\d\d-\d\d)\b"
    rf"|\b(?P<month>{_MONTH})\.? (?P<day>\d{{1,2}})(?:st|nd|rd|th)?\b(?:,? (?P<year>20\d\d))?|\b(?P<day2>\d{{1,2}})(?:st|nd|rd|th)?(?: of)? (?P<month2>{_MONTH})\b(?:,? (?P<year2>20\d\d))?"
    rf"|\b(?P<month3>{_MONTH})\b(?:,? (?P<year3>20\d\d))?)", re.IGNORECASE)

_CLOCK = r"(\d{1,2})(?::(\d\d)(?::\d\d)?)?\s*(am|pm|a\.m\.|p\.m\.|o'?clock)?"
_CLOCK_WORDS = ((re.compile(r"\bmidnight\b", re.IGNORECASE), "0:00"), (re.compile(r"\b(?:noon|midday)\b", re.IGNORECASE), "12:00"))
# "14:30 hours" is a time of day.
_HOURS = re.compile(r"(?<=\d:\d\d)\s*(?:hours|hrs|h)\b", re.IGNORECASE)
# "Since the switch-on at 14:40" and "since yesterday at 15:00" begin at that time.
_SINCE_THEN = re.compile(r"\bsince\s+(?:[^\s,;.?!]+\s+){0,5}$", re.IGNORECASE)
_BETWEEN = re.compile(rf"(?<![\w:./-]){_CLOCK}\s*(?:and|to|until|till|-|–)\s*{_CLOCK}(?![\w:])", re.IGNORECASE)
_AT = re.compile(rf"(?:\b(at|around|about|since|after|from|before|until|till|by)\s+(?:the\s+)?)?(?<![\w:./-]){_CLOCK}(?![\w:/-])", re.IGNORECASE)


# The hours in which a part of the day begins and ends.
_PARTS = {"this morning": (0, 12), "this afternoon": (12, 18), "this evening": (18, 0), "tonight": (18, 0)}


@dataclass(frozen=True)
class Period:
    since: datetime | None
    until: datetime | None
    # How an answer calls it: "today", "in the last 5 minutes".
    words: str
    # Named down to the hour.
    clock: bool = False


class _Calendar:
    """Midnights and clock times where ``now`` is. The clocks may have changed in between, so every day gets its own offset."""

    def __init__(self, now: datetime) -> None:
        self.now = now
        self.today = now.date()
        self._ours = now.replace(tzinfo=None).astimezone().utcoffset() == now.utcoffset()

    def at(self, day: date, hour: int = 0, minute: int = 0) -> datetime:
        naive = datetime(day.year, day.month, day.day, hour, minute)
        return naive.astimezone() if self._ours else naive.replace(tzinfo=self.now.tzinfo)


def number_of(word: str) -> int:
    return int(word) if word.isdigit() else NUMBERS[" ".join(word.lower().split())]


def read_period(text: str, now: datetime) -> Period | None:
    calendar = _Calendar(now)
    for word, clock_time in _CLOCK_WORDS:
        text = word.sub(clock_time, text)
    text = _HOURS.sub("", text)
    match = next((found for found in _NAMED.finditer(text) if _days(found, calendar.today) is not None), None)
    first, end, name = (_days(match, calendar.today) if match is not None else None) or (calendar.today, None, "")
    clock = _clock(text, first, calendar)
    if clock is not None and match is None and clock.since is not None and clock.since > now:
        # "At 16:20", asked at half past three, was yesterday.
        clock, name = _clock(text, first - timedelta(days=1), calendar), "yesterday"
    if clock is not None:
        return Period(clock.since, clock.until, f"{clock.words}{f' {name}' if name not in ('', 'today') else ''}", clock=True)
    if match is None:
        return _rolling(text, now)
    joint = (match["joint"] or "").lower()
    if match["night"]:
        return Period(calendar.at(first, 18), None, "since yesterday evening")
    if match["today"] and joint not in ("before", "until", "till", "after") and (part := _PARTS.get(name_ := match["today"].lower())) is not None and (begins := calendar.at(first, part[0])) <= now:
        # "This evening", asked in the afternoon, has not begun and is read as today.
        ends = calendar.at(first, part[1]) if part[1] else None
        return Period(begins, ends if joint not in ("since", "from") and ends is not None and ends <= now else None, f"{name_}, from {begins:%H:%M} on" if begins.hour else name_)
    if joint in ("before", "until", "till"):
        return Period(None, calendar.at(first), f"before {name.removeprefix('on ').removeprefix('in ')}")
    if joint in ("since", "from"):
        return Period(calendar.at(first), None, f"since {name.removeprefix('on ').removeprefix('in ')}")
    if joint == "after" and end is not None:
        return Period(calendar.at(end), None, f"after {name.removeprefix('on ').removeprefix('in ')}")
    # What has not ended yet needs no end: entries of this second still count.
    return Period(calendar.at(first), calendar.at(end) if end is not None and end <= calendar.today else None, name)


def _days(match: re.Match[str], today: date) -> tuple[date, date | None, str] | None:
    """The first day, the day after the last one, and a name."""
    one = timedelta(days=1)
    if match["today"]:
        return today, today + one, "today"
    if match["yesterday"]:
        return today - one, today, "yesterday"
    if match["night"]:
        return today - one, None, "last night"
    if unit := (match["unit"] or "").lower():
        quarter = date(today.year, (today.month - 1) // 3 * 3 + 1, 1)
        if match["this"].lower() != "this":
            # "Last week" can mean two things. It is read as the last 7 days, and the answer says so.
            before = date(quarter.year - (quarter.month == 1), (quarter.month - 4) % 12 + 1, 1)
            return (before, quarter, "last quarter") if unit == "quarter" else None
        return {"week": today - timedelta(days=today.weekday()), "month": today.replace(day=1), "quarter": quarter, "year": date(today.year, 1, 1)}[unit], None, f"this {unit}"
    if match["weekday"]:
        back = (today.weekday() - _WEEKDAYS.index(match["weekday"].lower())) % 7 or (7 if match["last"] else 0)
        return today - timedelta(days=back), today - timedelta(days=back - 1), f"on {match['weekday'].capitalize()}"
    if match["month2"] == "may" or match["month3"] and not match["joint"]:
        return None  # "Lane 2 may stop" names no day, and a bare month no period.
    try:
        if match["iso"]:
            day = date.fromisoformat(match["iso"])
        else:
            named = (match["month"] or match["month2"] or match["month3"]).lower()
            month = next(n for n, name in enumerate(_MONTHS, 1) if name.startswith(named[:3]))
            year = match["year"] or match["year2"] or match["year3"]
            if match["month3"]:
                first = date(int(year or today.year), month, 1)
                first = first if year or first <= today else first.replace(year=first.year - 1)
                return first, date(first.year + month // 12, month % 12 + 1, 1), f"in {first:%B %Y}"
            day = date(int(year or today.year), month, int(match["day"] or match["day2"]))
            day = day if year or day <= today else day.replace(year=day.year - 1)
    except (TypeError, ValueError):
        return None
    return day, day + one, f"on {day:%B} {day.day}{f', {day.year}' if day.year != today.year else ''}"


def _clock(text: str, day: date, calendar: _Calendar) -> Period | None:
    def time(hour: str, minute: str | None, half: str | None) -> datetime | None:
        # "At 3" alone could be anything. A clock time has minutes, or an am, pm or o'clock.
        if minute is None and not half or int(hour) > 23 or int(minute or 0) > 59:
            return None
        letter = (half or "").lower()[:1]
        return calendar.at(day, int(hour) % 12 + 12 if letter == "p" else int(hour) % 12 if letter == "a" else int(hour), int(minute or 0))

    for match in _BETWEEN.finditer(text):
        first, last = match.group(1, 2, 3), match.group(4, 5, 6)
        until = time(*last)
        since = time(first[0], first[1], first[2] or last[2])
        if since and until and not first[2] and since > until:
            since = time(first[0], first[1] or "00", "am")  # "Between 10 and 2 pm" begins in the morning.
        if since and until and since < until:
            return Period(since, until, f"between {since:%H:%M} and {until:%H:%M}")
    for match in _AT.finditer(text):
        at = time(*match.group(2, 3, 4))
        if at is None:
            continue
        how = (match.group(1) or "").lower()
        if how in ("", "at", "around", "about") and _SINCE_THEN.search(text[: match.start()]):
            how = "since"
        if how in ("since", "after", "from"):
            return Period(at, calendar.at(day + timedelta(days=1)) if day < calendar.today else None, f"after {at:%H:%M}")
        if how in ("before", "until", "till", "by"):
            # "Until midnight" is the midnight at the end of that day.
            return Period(calendar.at(day), at if at > calendar.at(day) else calendar.at(day + timedelta(days=1)), f"before {at:%H:%M}")
        return Period(at - timedelta(minutes=5), at + timedelta(minutes=5), f"around {at:%H:%M}")
    return None


def _rolling(text: str, now: datetime) -> Period | None:
    match = _ROLLING.search(text)
    if match is None:
        return None
    word, unit = next((match.group(i), match.group(i + 1)) for i in (1, 3, 5) if match.group(i + 1))
    n, unit = number_of(word or "one"), {"min": "minute"}.get(unit.lower(), unit.lower())
    return Period(now - timedelta(hours=n * _UNIT_HOURS[unit]), None, f"in the last {f'{n} {unit}s' if n > 1 else _ONE.get(unit, unit)}")
