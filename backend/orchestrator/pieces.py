"""Reads the model's JSON while it is still arriving.

The answer is one object of lists. Each finished element is handed out at once, so the first
statement can be checked and shown while the model writes the second.
"""

from __future__ import annotations

import json
import re
from typing import Any

_SPACE = re.compile(r"[\s,]*")
_KEY = re.compile(r'"([a-z_]+)"\s*:\s*\[')


class MalformedAnswer(ValueError):
    pass


class Pieces:
    """``feed`` returns the elements that became complete, each with the name of its list."""

    def __init__(self) -> None:
        self._text = ""
        self._at = 0
        self._list: str | None = None
        self._open = False
        self.done = False

    def feed(self, text: str) -> list[tuple[str, Any]]:
        self._text += text
        found: list[tuple[str, Any]] = []
        while not self.done:
            self._skip(_SPACE)
            if self._at >= len(self._text):
                break
            here = self._text[self._at]
            if not self._open:
                # Some models put a fence or a word in front of the object.
                start = self._text.find("{", self._at)
                if start < 0:
                    self._at = len(self._text)
                    break
                self._at, self._open = start + 1, True
            elif self._list is None:
                if here == "}":
                    self.done = True
                elif (match := _KEY.match(self._text, self._at)) is not None:
                    self._list, self._at = match.group(1), match.end()
                elif here != '"' or re.match(r'"[a-z_]*("\s*(:\s*)?)?$', self._text[self._at :]) is None:
                    raise MalformedAnswer(f"unexpected text in the answer: {self._text[self._at : self._at + 40]!r}")
                else:
                    break
            elif here == "]":
                self._list, self._at = None, self._at + 1
            else:
                try:
                    value, self._at = json.JSONDecoder(strict=False).raw_decode(self._text, self._at)
                except json.JSONDecodeError:
                    break  # Not finished yet.
                found.append((self._list, value))
        return found

    def _skip(self, pattern: re.Pattern[str]) -> None:
        match = pattern.match(self._text, self._at)
        self._at = match.end() if match is not None else self._at
