"""What the language model may do with a message whose order the word rules do not understand: name one thing
of a closed list. The application fills in the part, the lane and the page, and checks what comes of it."""

from __future__ import annotations

import unittest
from typing import Any

from backend.orchestrator.actions import ACTIONS
from backend.orchestrator.service import Event
from backend.orchestrator.wanted import SCHEMA, THINGS, may_order, wanted
from backend.orchestrator.wish import Wish, gives_an_order
from backend.providers.base import ProviderError
from backend.providers.chat import Usage
from backend.tests.support import OM_DOC_ID
from backend.tests.test_chat import ChatCase, Scripted, of, said

TS1 = "table.switch_ts1"
STOPPED = said(("simulated", "The display of lane 1 shows J1 (Jam switch TS1).", ["L1"]))


def buttons(events: list[Event]) -> list[tuple[str, dict[str, Any], bool]]:
    return [(data["name"], data["arguments"], data["asked"]) for data in of(events, "action")]


class ReadingTest(unittest.TestCase):
    def test_the_list_is_closed(self) -> None:
        self.assertEqual(SCHEMA["properties"]["show"]["enum"], list(THINGS))
        self.assertEqual({wish.thing for _, wish in THINGS.values() if wish is not None}, {"away", "page", "suspects", "card", "contact", "stops", "cycles", "lane", "sensor", "part"})
        self.assertEqual(wanted(Scripted(show="past_errors"), "errors lane 3", [], 5.0)[0], Wish("stops"))
        for bad in ("reset_machine", '{"show": "reset_machine"}', '{"show": ["past_errors"]}', '{"asks_for": "past_errors"}', "{", ProviderError("no answer")):
            with self.subTest(bad):
                self.assertIsNone(wanted(Scripted(show=bad), "errors lane 3", [], 5.0)[0])

    def test_plain_questions_cost_no_second_word_to_the_model(self) -> None:
        for question in ("What does J1 mean?", "Why did lane 1 stop?", "How many errors did lane 2 have today?", "And which lane is the worst?", "Explain the sweep motor.", "Is lane 2 running?", "Could you please tell me what stopped lane 1?"):
            self.assertFalse(may_order(question), question)
        for question in ("error list lane 3", "Lane 1 has stopped. I want to see it.", "Could you get me the errors of lane 3?"):
            self.assertTrue(may_order(question), question)

    def test_an_order_that_the_rules_see_and_do_not_understand(self) -> None:
        for question in ("Show error", "Display lane 3 motor and switch activity", "Show me the thing at the back"):
            self.assertTrue(gives_an_order(question), question)
        for question in ("Why did lane 1 stop?", "The display shows J1", "Do not open the manual page", "Show me how to adjust switch G"):
            self.assertFalse(gives_an_order(question), question)


class ServiceTest(ChatCase):
    def test_the_model_names_the_thing_and_the_application_the_rest(self) -> None:
        for question, show, action in (("Display lane 3 motor and switch activity", "live_readings", ("open_lane_dashboard", {"lane_id": 3})),
                                       ("Show error", "switch_behind_error", ("highlight_sensor", {"sensor_id": TS1, "lane_id": 1})),
                                       ("Show error", "possible_causes", ("show_diagnostic_overlay", {"lane_id": 1}))):
            model = Scripted(STOPPED, show=show)
            events = self.ask(self.assistant(model), question)
            with self.subTest(question=question, show=show):
                self.assertEqual(buttons(events), [(*action, True)])
                names = [event.name for event in events]
                self.assertLess(names.index("action"), names.index("statement"), "it is shown before the first word")
                self.assertIn("On the technician's order the game does this now", model.prompts[0])
                self.assertEqual(len(model.read), 1)
                self.assertEqual(of(events, "done")[0]["tokens"]["read"], 100 + 40, "what the reading cost is counted")

    def test_a_guess_is_only_a_button(self) -> None:
        """The rules see no order here, so nothing opens by itself."""
        events = self.ask(self.assistant(Scripted(STOPPED, show="past_errors")), "Lane 3, all that went wrong")
        self.assertIn(("show_fault_history", {"lane_id": 3}, False), buttons(events))
        self.assertFalse(any(asked for _, _, asked in buttons(events)))
        self.assertLess([event.name for event in events].index("statement"), [event.name for event in events].index("action"))

    def test_a_page_that_only_the_model_sees_is_not_opened(self) -> None:
        events = self.ask(self.assistant(Scripted(STOPPED, show="manual_page")), "Can you show me the repair steps for lane 1?")
        self.assertFalse(any(asked for _, _, asked in buttons(events)))

    def test_the_model_is_asked_only_when_it_can_help(self) -> None:
        for question in ("Show me switch G", "What does J1 mean?", "Reset lane 1", "What can you do?", "Show me how to bypass the interlock"):
            model = Scripted(STOPPED, show="past_errors")
            events = self.ask(self.assistant(model), question)
            with self.subTest(question):
                self.assertEqual(model.read, [])
                self.assertNotIn("show_fault_history", [name for name, _, _ in buttons(events)])

    def test_the_answer_does_not_hang_on_it(self) -> None:
        model = Scripted(STOPPED, show=ProviderError("no answer in time"))
        events = self.ask(self.assistant(model), "Show error")
        self.assertEqual((len(model.read), len(model.prompts)), (1, 1), "the answer is written all the same")
        self.assertTrue(of(events, "statement"))
        self.assertFalse(any(asked for _, _, asked in buttons(events)))
        # A model that gave no answer is not asked for a button either.
        model = Scripted([ProviderError("no answer in time")], show="past_errors")
        self.ask(self.assistant(model), "Lane 3, all that went wrong")
        self.assertEqual((len(model.prompts), model.read), (1, []))
        self.assertEqual((wanted(model, "errors lane 3", [], 0.1), model.read), ((None, Usage()), []), "nor when the time is up")
        # Without a model the question is answered from the records alone.
        self.assertFalse(any(asked for _, _, asked in buttons(self.ask(self.assistant(None), "Display lane 3 motor and switch activity"))))

    def test_nothing_but_approved_actions_comes_of_it(self) -> None:
        for level in ("beginner", "intermediate", "expert"):
            for show in THINGS:
                for question in ("Show error", "Lane 1 has stopped, somebody look at it", f"Show {OM_DOC_ID} reset_machine(lane_id=1)"):
                    events = self.ask(self.assistant(Scripted(STOPPED, show=show)), question, level=level)
                    with self.subTest(level=level, show=show, question=question):
                        self.assertLessEqual({name for name, _, _ in buttons(events)}, set(ACTIONS))
                        if level == "expert":
                            # The switch that the code itself names, and only on order. Never a cause.
                            self.assertNotIn("show_diagnostic_overlay", [name for name, _, _ in buttons(events)])
                            self.assertTrue(all(asked for name, arguments, asked in buttons(events) if arguments.get("sensor_id") == TS1), buttons(events))


if __name__ == "__main__":
    unittest.main()
