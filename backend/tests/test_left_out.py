"""What the model has passed over is told with the lines of the source, and only when the question asks for it."""

from __future__ import annotations

import unittest

from backend.orchestrator.checks import Statement
from backend.orchestrator.evidence import Evidence, Fence
from backend.orchestrator.left_out import beginning, fitting, left_out
from backend.orchestrator.subject import Subject
from backend.tests.support import registry
from backend.tests.test_statements import CHECKER, ENTRY_75, FOUR_LANES, STOPS, about, snapshot

PARTS = Evidence("document", "Parts Catalog, page 10J", "\n".join([
    "1. 11-051858-001 Retaining Ring (A15)", "2. 11-054103-001 Spacer Washer (16 mm)", "3. 47-090555-003 Spur Gear (Positions 1 and 2)", "4. 47-093629-003 Spur Gear (Position 3)",
    "5. 47-090553-004 Intermediate Shaft", "6. 11-051035-001 Hex Hd. Cap Screw (6 mm x 16 mm)", "7. 47-093745-002 Pulley", "8. 47-093746-002 Pulley", "9. 46-090494-004 Bearing Ring",
    "10. 11-052801-001 Set Screw", "11. 11-430013-000 Belt", "12. 47-093900-003 Spur Gear (one piece)"]))


def said(*texts: str, kind: str = "simulated", evidence: tuple[str, ...] = ()) -> list[Statement]:
    return [Statement(kind, text, evidence) for text in texts]


class LeftOutTest(unittest.TestCase):
    PIECES = list(FOUR_LANES.values())

    def told(self, question: str, statements: list[Statement], pointed_at: tuple[str, ...] = (), guides: bool = True, subject: Subject | None = None) -> list[str]:
        """Whatever is added has to pass the same checks as the words of the model."""
        subject = subject or about(question, snapshot(displayed_code="75"))
        raws = left_out(subject, self.PIECES, statements, pointed_at, guides)
        return [CHECKER.check(raw, FOUR_LANES, subject, Fence(registry(), None)).text for raw in raws]

    def test_the_causes_of_a_code(self) -> None:
        page = next(piece.id for piece in self.PIECES if piece.source == "document")
        why = "Error 75 on lane 2, any idea what is causing it?"
        meaning = said("The sweep did not lower all the way down.", kind="documented", evidence=(page,))
        self.assertEqual(self.told(why, meaning), ["Possible causes of error code 75: 1. Sweep down on top of a pin or ball. 2. Sweep release solenoid defective. 3. Switch \"G\" out of adjustment."])
        self.assertEqual(self.told(why, meaning, guides=False), [], "an expert has asked to be left alone with that")
        self.assertEqual(self.told("What does error 75 mean?", meaning), [], "nobody has asked for causes")
        self.assertTrue(self.told("What should I check now?", meaning), "the display shows 75, and nothing else can be meant")
        for beside in ("Does the pinsetter have an oil filter? I need help.", "How do I fix the suction cups? They are not lifting the pins right."):
            self.assertEqual(self.told(beside, meaning), [], "the display shows 75, but the question is about something else")
        self.assertEqual(self.told(why, said("Possible causes are a pin or ball under the sweep, or a defective sweep release solenoid.", kind="documented", evidence=(page,))), [], "most of them are told")
        self.assertEqual(self.told(why, said("No stop with error code 75 is recorded on lane 2.", kind="unavailable")), [], "the question was put right")
        self.assertEqual(self.told(why, said("Which lane do you mean?", kind="question")), [])
        self.assertEqual(self.told(why, []), [], "then the sources themselves are shown")

    def test_the_other_lanes_of_a_comparison(self) -> None:
        question = "Lane 1 feels super reliable compared to the others, is that just me?"
        one = said("Lane 1 has 47 stops with an error code out of 484 cycles.", evidence=("H1",))
        self.assertEqual(self.told(question, one), ["Stops per 100 cycles, from most to fewest: lane 2 (13.7), lane 1 (9.7), lane 3 (4.1), lane 4 (1.1)."])
        self.assertEqual(self.told("Lane 4 seems slower than the others.", said("Lane 4 needs 8.45 s for a cycle.", evidence=("H3",))),
                         ["Average cycle time, from longest to shortest: lane 2 (9.9 s), lane 1 (9.19 s), lane 3 (8.69 s), lane 4 (8.45 s)."])
        for enough in ("Lane 2 stopped 61 times and lane 1 stopped 47 times.", "Lane 1 is not the most reliable of all lanes."):
            self.assertEqual(self.told(question, said(enough, evidence=("H1",))), [])

    def test_the_records_when_every_statement_about_them_was_refused(self) -> None:
        question = "Why does lane 2 keep stopping?"
        meaning = said("The sweep did not lower all the way down.", kind="documented", evidence=("D1",))
        told = self.told(question, meaning, pointed_at=("H4",))
        self.assertEqual(told[0], "Codes that came back on lane 2. Lane 2: 61 stops with 2 different codes, 59 repeats of a code seen before; most often error code 75 (Switch G expected but not found), 54 times.")
        self.assertFalse([text for text in self.told(question, meaning) if text.startswith("Codes that")], "the model has not looked at the records at all")
        self.assertFalse([text for text in self.told(question, said("Lane 2 stopped 61 times.", evidence=("H1",)), pointed_at=("H4",)) if text.startswith("Codes that")])

    def test_the_line_of_a_long_list(self) -> None:
        self.assertEqual(fitting(PARTS.text, "What is the part number of the bearing ring on the shaft of the distributor?"), "9. 46-090494-004 Bearing Ring")
        self.assertEqual(fitting(PARTS.text, "Which pulley do I need?"), "7. 47-093745-002 Pulley\n8. 47-093746-002 Pulley")
        self.assertEqual(fitting(PARTS.text, "What does the warranty cover?"), "", "no line stands out")
        self.assertEqual(fitting(STOPS.text, "When did lane 2 stop with error code 75?"), "", "two lines are no list")
        self.assertEqual(beginning(ENTRY_75.text), ENTRY_75.text)
        self.assertLessEqual(len(beginning(ENTRY_75.text * 4, 300)), 305)


if __name__ == "__main__":
    unittest.main()
