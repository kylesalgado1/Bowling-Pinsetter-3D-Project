"""What a question wants to see on the screen, and which approved action comes of it."""

from __future__ import annotations

import time
import unittest
from typing import Any
from uuid import uuid4

from backend.db.migrate import sensor_rows
from backend.documents.vocabulary import Vocabulary, plain
from backend.orchestrator.actions import MAX_ORDERED, Actions, Ordered
from backend.orchestrator.evidence import WEAK, Evidence, Fence, Place
from backend.orchestrator.question import Reader
from backend.orchestrator.subject import Subject, settle
from backend.orchestrator.wish import MAX_WISHES, Wish, named_page, read_wishes
from backend.telemetry.live import LiveState, Moment
from backend.telemetry.models import TelemetryBatch
from backend.tests.support import OM_DOC_ID, OSM_DOC_ID, PARTS_DOC_ID, registry
from backend.tests.test_questions import NOW
from backend.tests.test_statements import fence, snapshot

VOCABULARY = Vocabulary(registry())
READER = Reader(registry(), VOCABULARY)
SENSORS = frozenset(row[0] for row in sensor_rows(registry()))
ACTIONS = Actions(registry(), SENSORS)
TS1, EC, SM, G, A = "table.switch_ts1", "elevator.switch_ec", "sweep.switch_sm", "sweep.switch_g", "table.switch_a"
WATCHED = {"J1": (TS1,), "EJ": (EC,), "75": (G,)}
PAGE_52 = Evidence("document", "Operation Manual, page 52", "Error code J1: Jam switch TS1", codes=frozenset({"J1"}), parts=frozenset({TS1}), place=Place(OM_DOC_ID, "Operation Manual", "52", 52, "Error codes"))
PAGE_2_25 = Evidence("document", "Operations & Service Manual, page 2-25", "The sweep motor is a 1/4 hp motor.", parts=frozenset({"sweep.motor"}), place=Place(OSM_DOC_ID, "Service Manual", "2-25", 60, "Motors"))


def wishes(question: str) -> tuple[Wish, ...]:
    text = plain(" ".join(question.split()))

    def named(words: str) -> tuple[str, ...]:
        return tuple(dict.fromkeys(part for mention in VOCABULARY.mentions(words, asked=True) for part in mention.component_ids))

    return read_wishes(text, named, SENSORS, bool(VOCABULARY.codes(text)))


def moment(**codes: str) -> Moment:
    """``lane_2="J1"``: the lanes that have stopped, each with the code it shows. The others run."""
    session, now = uuid4(), time.time()
    lanes: list[dict[str, Any]] = [{"lane": n, "state": "stopped_fault" if (code := codes.get(f"lane_{n}", "")) else "running", "status": "fault" if code else "operational", "display": code, "isolated": False, "case_open": bool(code),
              "case_code": code, "verification": "none", "contacts": {}, "cycles": 40, "mean_cycle_ms": 9000, "stops": 0, "drives": {}, "availability": 0.9} for n in range(1, 5)]
    live = LiveState()
    live.take(TelemetryBatch.model_validate({"session": {"id": str(session), "mode": "sandbox", "level": "beginner", "seed": 7, "at": now}, "sent_at": now, "sim_ms": 1, "paused": False, "rate": 1.0, "dropped": 0,
                                             "lanes": lanes, "events": []}), [])
    return live.now(session)


class WishTest(unittest.TestCase):
    def test_what_each_order_wants_to_see(self) -> None:
        for question, thing in {
            # The examples of the project brief, one for each of its actions.
            "Can you show me where the affected sensor is?": "sensor", "Highlight the sweep motor": "part", "Highlight switch SM": "part", "Show me the details of the sweep motor": "card",
            "Open the telemetry panel of lane 2": "lane", "Show me the fault history of lane 1": "stops", "Show me the relevant manual section": "page", "Show me the cycle timeline of lane 2": "cycles",
            "Show me the history of switch G on lane 2": "contact", "Show the diagnostic overlay": "suspects", "Clear the highlights": "away",
            # Other ways to say the same.
            "Which switch is it? Show me.": "sensor", "Where do I find the switch for J1?": "sensor", "Could you point me to the broken switch?": "sensor", "I'd like to see the sensor that stopped the machine": "sensor",
            "Put a marker on switch SM": "part", "Where is switch EC and what does it do?": "part", "Show me this part": "part", "Highlight it": "part", "Can I see the timing of the last cycle?": "cycles",
            "Which parts could be to blame? Show them to me": "suspects", "Highlight the possible causes": "suspects", "Show me when switch A opened and closed": "contact", "Draw a graph of switch G": "contact",
            "Show SM switch lane 1 open close sequence": "contact", "Show lane 4 switch G open and close now": "contact", "Show me the opening and closing of TS1 on lane 2": "contact",
            "Show me what lane 2 is doing": "lane", "Open lane 2": "lane", "Bring up the past faults of this machine": "stops", "Show me the maintenance history of lane 3": "stops",
            "Show me the list of everything that went wrong on lane 2": "stops", "Please mark the parts that maybe made lane 3 stop": "suspects",
            "Hide the labels again": "away", "Turn off the highlighting": "away", "p. 52": "page", "Open page 6-8 of the troubleshooting manual": "page", "Show me the manual page for the sweep motor": "page",
            "How do I adjust switch G and where is it?": "part", "Tell me how the sweep motor works and show me the manual page": "page",
            "Highlight switch SM and tell me how often it changed today": "part", "Open the information card of switch EC": "card",
        }.items():
            with self.subTest(question):
                self.assertEqual([wish.thing for wish in wishes(question)], [thing])

    def test_the_short_ways_of_the_workshop(self) -> None:
        for question, thing in {
            # The lane is addressed first, or the verb stands at the end.
            "Lane 3: show switch EC": "part", "Lane 2 - highlight the sweep motor": "part", "Switch C needs to be marked": "part", "Sweep motor on lane 2 needs marking": "part",
            "The fault history of lane 2 needs to be opened": "stops", "Elevator chain, where?": "part", "Shark solenoid location please": "part", "Location of switch G on lane 4": "part",
            # No verb at all, but a thing that can be opened.
            "Info card for the shark solenoid": "card", "Sweep motor data sheet": "card", "Distributor manual please": "page", "Manual page for code 75": "page", "Switch G history lane 2": "contact",
            "Error log lane 3": "stops", "Lane 4's last cycle please": "cycles", "Telemetry lane 2": "lane", "I need the manual page about the sweep": "page", "We need the info card of switch EC": "card",
            # What stands in a panel counts, and not the word panel.
            "Open the panel with the past stops of lane 1": "stops", "Pull up the dashboard with all error codes of lane 2": "stops", "Open the panel for lane 1": "lane", "Show me an overview of the cycles on lane 2": "cycles",
            "Show me the panel with the current readings": "lane", "Show me what lane 3 did": "cycles", "Show me lane 2's activity timeline": "cycles", "Show me what's causing the error": "suspects",
        }.items():
            with self.subTest(question):
                self.assertEqual([wish.thing for wish in wishes(question)], [thing])

    def test_short_words_that_order_nothing(self) -> None:
        for question in (
            "Front panel loose on lane 2", "Open the front panel", "Manual reset not working on lane 1", "Manual cycle on lane 2", "Display blank on lane 3", "I need the errors to stop", "We need a new sweep motor",
            "Lane 2 needs a new belt", "Does the chain need marking before I take it off?", "Should the shaft be marked?", "Any history of J1 on lane 2?", "What is causing the error on lane 1?", "What did lane 3 do before it stopped?",
            "Is the location of switch G important?", "Mark the repair as done", "Mark the sweep motor as replaced", "Switch A open, please", "OOR switch closed", "Sweep motor on lane 1", "Lane 2 has a history of jams", "Tell me where",
            "The manual is wrong about switch G", "Lane 1 switch G issue, need help?", "Do I need the manual for that?", "Lane 3, please",
        ):
            with self.subTest(question):
                self.assertEqual(wishes(question), ())

    def test_what_wants_nothing_shown(self) -> None:
        for question in (
            # These would move the machine. The verbs that open a panel open no guard.
            "Open the rear guard of lane 2", "Bring up the sweep", "Turn on the sweep motor", "Close the rear door", "Clear the error", "Reset the machine", "Fix the sweep", "Start lane 2",
            # These want an explanation, not a picture.
            "How do I use the buttons and display to check error codes?", "How do I open the guard and find the switch?",
            "Show me how to bypass the interlock", "Show me why it stopped", "Show me how the sweep works", "Can you find out why lane 2 stopped?", "How do I adjust switch G?",
            # And these only speak of the machine.
            "The display shows J1", "The machine shows J1 again", "Switch C is open", "What do you see on lane 2?", "What does the sweep motor do?", "Is switch SM closed?", "Why did lane 1 stop?",
            "How often did lane 2 stop today?", "What does the manual say about J1?", "What stands on page 52 of the operation manual?", "When did lane 2 last show error 75?",
        ):
            with self.subTest(question):
                self.assertEqual(wishes(question), ())

    def test_the_affected_sensor_is_described_and_not_named(self) -> None:
        self.assertEqual(wishes("Can you show me where the affected sensor is?"), (Wish("sensor", affected=True),))
        self.assertEqual(wishes("Highlight the faulty switch G"), (Wish("part", (G,)),))

    def test_a_sensor_without_an_article(self) -> None:
        """"Show switch" is an order as much as "Show me the switch"."""
        for question in ("Lane 1 error, show the switch", "Lane 1 error, show switch", "Lane 1 has an error. Show sensor on the machine.", "Highlight sensor", "L1 stopped. Show me switch."):
            with self.subTest(question):
                self.assertEqual(wishes(question), (Wish("sensor", affected=True),))
        self.assertEqual([wish.thing for wish in wishes("Show sensor readings of lane 2")], ["lane"])

    def test_to_see_where_we_stand_is_no_place_in_the_hall(self) -> None:
        self.assertEqual(wishes("How many tests failed? I would like to see where we have to repair twice."), ())
        self.assertEqual([wish.thing for wish in wishes("I would like to see where the sweep motor is.")], ["part"])

    def test_what_nobody_wants_to_see(self) -> None:
        for question, thing in {
            "Highlight the sweep motor, no manual needed": "part", "I don't need the manual. Show me switch G.": "part", "Highlight the sweep motor but do not open the manual": "part",
            "Show me the info card of switch G instead of the manual page": "card", "Show me the fault history of lane 2, not the timeline": "stops", "Show me the manual page for switch G, no info card": "page",
        }.items():
            with self.subTest(question):
                self.assertEqual([wish.thing for wish in wishes(question)], [thing])
        self.assertEqual([wishes(question) for question in ("Do not open the manual page", "What is the sweep motor? I don't want the manual page.")], [(), ()])

    def test_a_switch_that_nobody_knows(self) -> None:
        """Nothing else is opened in its place."""
        for question in ("Show switch Q history for lane 2", "Show me sensor XY on lane 2", "Highlight switch 14"):
            with self.subTest(question):
                self.assertEqual(wishes(question), (Wish("part"),))
        # No panel shows the history of a motor. The one with the stops of the lane is another thing.
        self.assertEqual(wishes("Show me the sweep motor history for lane 1"), ())

    def test_several_at_once(self) -> None:
        self.assertEqual([(wish.thing, wish.parts) for wish in wishes("Show me the sweep motor and its manual page")], [("part", ("sweep.motor",)), ("page", ())])
        self.assertEqual(wishes("Show me switch A and B on lane 2"), (Wish("part", (A, "switch_cluster.switch_b")),))
        self.assertEqual(wishes("Highlight switch G and show me its history"), (Wish("part", (G,)), Wish("contact", (G,))))
        self.assertLessEqual(len(wishes("Show me switch A, the sweep motor, the elevator, the tower and the manual page")), MAX_WISHES)

    def test_the_old_marks_go_first(self) -> None:
        for question in ("Clear the highlights and show me switch G", "Show me switch G and remove the other markers", "Hide the labels. Where is switch G?"):
            with self.subTest(question):
                self.assertEqual(wishes(question), (Wish("away"), Wish("part", (G,))))
        self.assertEqual(wishes("Remove the boxes and labels"), (Wish("away"),))

    def test_the_page_that_a_question_names(self) -> None:
        for text, page in {"Open page 6-8 of the troubleshooting manual": ("6-8", "GS-TS-47-902739-000"), "Show me page 6 - 8": ("6-8", ""), "page 12a of the parts catalog": ("12A", PARTS_DOC_ID),
                           "page 52 of the operation manual": ("52", OM_DOC_ID), "p. 2-25 in the service manual": ("2-25", OSM_DOC_ID), "Show me the manual": None, "It has 52 pages": None}.items():
            with self.subTest(text):
                self.assertEqual(named_page(text), page)


class OrderTest(unittest.TestCase):
    """From a question to checked actions, without a model."""

    def subject(self, question: str, here: int | None = 1, now: Moment | None = None, before: Subject | None = None, selected: str | None = None, level: str = "beginner", shown: str = "") -> Subject:
        context = snapshot(level, lane_id=f"lane_{here:02d}", displayed_code=shown, camera_target=selected) if here is not None else None
        return settle(READER.read(question, NOW), context, now or moment(), before, registry(), WATCHED)

    def ordered(self, question: str, *evidence: Evidence, level: str = "", **more: Any) -> Ordered:
        # Without a level nobody plays, and no rule of a level holds.
        within = fence(level, question, displayed_code=more.get("shown", "")) if level else Fence(registry())
        return ACTIONS.asked_for(self.subject(question, level=level or "beginner", **more), within, evidence)

    def calls(self, question: str, *evidence: Evidence, **more: Any) -> list[tuple[str, dict[str, Any]]]:
        got = self.ordered(question, *evidence, **more)
        self.assertTrue(all(action.asked for action in got.actions))
        return [(action.name, action.arguments) for action in got.actions]

    def told(self, question: str, *evidence: Evidence, **more: Any) -> str:
        got = self.ordered(question, *evidence, **more)
        self.assertEqual(got.actions, ())
        return " ".join(got.refused)

    def test_a_name_that_nobody_knows_never_means_the_part_before(self) -> None:
        before = self.subject("What does the sweep motor do?")
        for question, name in {"Show me switch Q": "switch Q", "Highlight switch Q on lane 2": "switch Q", "Highlight the flux capacitor on lane 2": "flux capacitor", "Mark the gizmo": "gizmo",
                               "Show me the details of that gizmo": "gizmo", "Show me that gizmo that rattles": "gizmo", "Highlight the chute thing": "chute"}.items():
            with self.subTest(question):
                self.assertEqual(self.told(question, before=before), f'No part here is known as "{name}", so nothing is shown. Use another name, or select the part in the hall.')
                self.assertEqual(self.subject(question, before=before).parts, (), "the answer is not about the part before either")
        for question, lane in {"Highlight it": 1, "Highlight that one on lane 2": 2, "Highlight the motor": 1, "Highlight the big motor": 1, "Mark the same part on lane 3": 3, "Show me where it is": 1, "Highlight it on the machine, please": 1, "Show me a picture of it": 1}.items():
            with self.subTest(question):
                self.assertEqual(self.calls(question, before=before), [("highlight_component", {"component_id": "sweep.motor", "lane_id": lane})])

    def test_the_example_of_the_brief(self) -> None:
        question = "Can you show me where the affected sensor is?"
        for level in ("beginner", "intermediate", "expert"):
            with self.subTest(level):
                self.assertEqual(self.calls(question, level=level, shown="J1"), [("highlight_sensor", {"sensor_id": TS1, "lane_id": 1})])
        self.assertEqual(self.subject(question, shown="J1").described, (TS1,))

    def test_the_lane_that_has_stopped_is_the_one_that_is_meant(self) -> None:
        question = "Where is the affected sensor?"
        self.assertEqual(self.calls(question, now=moment(lane_3="J1")), [("highlight_sensor", {"sensor_id": TS1, "lane_id": 3})])
        self.assertEqual(self.ordered(question, now=moment(lane_3="J1")).actions[0].label, "Highlight the Jam switch TS1 on lane 3")
        # One's own machine comes first, and a lane that is named before both.
        self.assertEqual(self.calls(question, now=moment(lane_1="J1", lane_3="J1"), shown="J1"), [("highlight_sensor", {"sensor_id": TS1, "lane_id": 1})])
        self.assertEqual(self.calls("Where is the affected sensor on lane 4?", now=moment(lane_1="J1", lane_4="75"), shown="J1"), [("highlight_sensor", {"sensor_id": G, "lane_id": 4})])
        self.assertEqual(self.told("Show me the affected sensor on lane 2", now=moment(lane_1="J1"), shown="J1"), "Lane 2 shows no error code, so there is no affected sensor to mark.")
        # A rule without a contact is no reason to guess one.
        self.assertIn("no sensor for error code BA", self.told(question, now=moment(lane_1="BA"), shown="BA"))

    def test_the_short_words_of_the_workshop(self) -> None:
        for question, part in {"Highlight the accel motor": "ball_accelerator.motor", "Where is sw G?": G, "Show me the shark sol.": "shark.solenoid", "Highlight the dist. motor belt": "distributor.motor_belt"}.items():
            with self.subTest(question):
                self.assertEqual([next(iter(arguments.values())) for _, arguments in self.calls(question)], [part])

    def test_the_names_of_switches_as_people_type_them(self) -> None:
        for question, part in {"Show switch a on lane 1": A, "Highlight switch 'G'": G, "Where is sensor EC": EC, "Highlight contact g": G, "Show me SM": SM, "Highlight pin holder sw3": "table.pinholder_switch.03"}.items():
            with self.subTest(question):
                self.assertEqual(self.calls(question), [("highlight_sensor", {"sensor_id": part, "lane_id": 1})])
        self.assertEqual(self.calls("Where is the acc belt?"), [("highlight_component", {"component_id": "ball_accelerator.flat_belt", "lane_id": 1})])
        self.assertEqual(self.calls("Show switch a open/close history for lane 2"), [("show_sensor_timeline", {"sensor_id": A, "lane_id": 2})])
        # An article stays an article, and a word in quotes a word.
        for question in ("Does the switch a mechanic pressed matter?", "Is it 'on' now?", "acc. to the manual"):
            self.assertEqual(READER.read(question, NOW).text, question)
        self.assertIn("No part here is known as \"switch Q\"", self.told("Show switch Q history for lane 2"))

    def test_a_mark_stands_on_the_lane_that_was_named(self) -> None:
        self.assertEqual(self.calls("Highlight the sweep motor"), [("highlight_component", {"component_id": "sweep.motor", "lane_id": 1})])
        self.assertEqual(self.calls("Highlight the sweep motor on lane 3"), [("highlight_component", {"component_id": "sweep.motor", "lane_id": 3})])
        self.assertEqual(self.calls("Show me switch G on lanes 2 and 4"), [("highlight_sensor", {"sensor_id": G, "lane_id": n}) for n in (2, 4)])
        self.assertEqual(self.calls("Highlight switch G on every lane"), [("highlight_sensor", {"sensor_id": G, "lane_id": n}) for n in (1, 2, 3, 4)])
        self.assertEqual(self.calls("Highlight the sweep motor on lane 7"), [])
        # Somebody asks from outside the game: the game puts it on the lane at hand.
        self.assertEqual(self.calls("Highlight the sweep motor", here=None), [("highlight_component", {"component_id": "sweep.motor"})])
        every = self.ordered("Highlight the pin holders on every lane")
        self.assertEqual(len(every.actions), MAX_ORDERED)
        self.assertEqual(every.refused, ("40 places are too many to mark at once. These are the first 10.",))
        # Ten marks take no room from what else was ordered.
        self.assertEqual(self.calls("Show me the pin holders on lane 2 and the history of switch G")[-1], ("show_sensor_timeline", {"sensor_id": G, "lane_id": 2}))

    def test_panels_of_the_lane_that_is_meant(self) -> None:
        for question, call in {
            "Open the telemetry panel of lane 2": ("open_lane_dashboard", {"lane_id": 2}), "Open the dashboard": ("open_lane_dashboard", {"lane_id": 3}), "Show me the fault history of lane 1": ("show_fault_history", {"lane_id": 1}),
            "Open the fault history": ("show_fault_history", {"lane_id": 3}), "Show me the cycle timeline": ("show_cycle_timeline", {"lane_id": 3}),
            "Show the timeline of switch EC": ("show_sensor_timeline", {"sensor_id": EC, "lane_id": 3}), "Show me the details of the sweep motor": ("show_component_information", {"component_id": "sweep.motor", "lane_id": 3}),
        }.items():
            with self.subTest(question):
                self.assertEqual(self.calls(question, here=3), [call])
        # One panel cannot show four lanes, and somebody who asks for them hears why none opens.
        for question in ("Show me the stops of all lanes", "Open the dashboards of lanes 2 and 3", "Show me the history of switch SM on lanes 2 and 3"):
            with self.subTest(question):
                self.assertEqual(self.told(question), "An instrument shows one lane at a time, so none is opened. Name one lane.")
        self.assertEqual(self.told("Open the dashboard", here=None), "It is not clear which lane is meant. Name one.")

    def test_each_half_has_its_own_lane(self) -> None:
        holders = [("highlight_component", {"component_id": f"table.pinholder.{n:02d}", "lane_id": 2}) for n in range(1, 11)]
        motors = [("highlight_component", {"component_id": "sweep.motor", "lane_id": n}) for n in (2, 3)]
        self.assertEqual(self.calls("Highlight the pin holders of lane 2 and open the dashboard of lane 3"), [*holders, ("open_lane_dashboard", {"lane_id": 3})])
        self.assertEqual(self.calls("Highlight the sweep motor of lanes 2 and 3 and open the log of lane 4"), [*motors, ("show_fault_history", {"lane_id": 4})])
        self.assertEqual(self.calls("Mark the sweep motor on lane 3. Open the log of lane 2."), [motors[1], ("show_fault_history", {"lane_id": 2})])
        # What names no lane stays on the one before.
        self.assertEqual(self.calls("Highlight switch G of lane 2 and show me its history, then open the log of lane 3"),
                         [("highlight_sensor", {"sensor_id": G, "lane_id": 2}), ("show_sensor_timeline", {"sensor_id": G, "lane_id": 2}), ("show_fault_history", {"lane_id": 3})])
        mixed = self.ordered("Highlight the sweep motor of lane 2 and open the dashboard of lane 7")
        self.assertEqual(([action.arguments for action in mixed.actions], mixed.refused), ([{"component_id": "sweep.motor", "lane_id": 2}], ("There is no lane 7 here.",)))

    def test_the_possible_causes(self) -> None:
        self.assertEqual(self.calls("Highlight the possible causes", level="intermediate", shown="J1"), [("show_diagnostic_overlay", {"lane_id": 1})])
        self.assertEqual(self.told("Highlight the possible causes", level="expert", shown="J1"), "At the Expert level the assistant does not point at possible causes.")
        self.assertEqual(self.told("Highlight the possible causes"), "Lane 1 shows no error code, so there are no possible causes to mark.")

    def test_a_page(self) -> None:
        self.assertEqual(self.calls("Show me the relevant manual section", PAGE_52, shown="J1"), [("open_manual_reference", {"document_id": OM_DOC_ID, "page": "52"})])
        self.assertEqual(self.ordered("Open page 52 of the operation manual", PAGE_52).actions[0].label, "Open page 52 of the Operation Manual")
        self.assertEqual(self.told("Open page 99 of the operation manual", PAGE_52), "There is no page 99 in the Operation Manual.")
        # After a weak search only a page on the part itself is opened.
        weak = Evidence("limits", WEAK, "Nothing fits well.")
        self.assertEqual(self.calls("Show me the manual page for the sweep motor", PAGE_52, PAGE_2_25, weak), [("open_manual_reference", {"document_id": OSM_DOC_ID, "page": "2-25"})])
        self.assertEqual(self.told("Show me the manual page for the sweep motor", PAGE_52, weak), "No page of the manuals clearly fits, so none is opened.")

    def test_this_part_is_the_selected_one(self) -> None:
        self.assertEqual(self.calls("Highlight it", selected="sweep.motor", level="expert"), [("highlight_component", {"component_id": "sweep.motor", "lane_id": 1})])
        self.assertIn("not clear which part", self.told("Highlight it"))
        # An order that nobody can carry out is not dropped in silence.
        for question in ("Highlight all parts of lane 1", "Can you show all parts in the 3D view?"):
            self.assertIn("not clear which part", self.told(question))

    def test_an_expert_gets_no_hint_in_passing(self) -> None:
        """At the Expert level a mark may stand on what the player named and on what the display names, and on nothing else."""
        self.assertEqual(self.calls("Show me the sweep motor", level="expert", shown="J1"), [("highlight_component", {"component_id": "sweep.motor", "lane_id": 1})])
        # The manual names switch EC for EJ. The display alone does not say so.
        self.assertIn("At the Expert level only parts that you name yourself are marked.", self.told("Where is the affected sensor?", level="expert", shown="EJ", now=moment(lane_1="EJ")))
        self.assertEqual(self.calls("Where is the affected sensor?", level="beginner", shown="EJ", now=moment(lane_1="EJ")), [("highlight_sensor", {"sensor_id": EC, "lane_id": 1})])

    def buttons(self, question: str, *evidence: Evidence, level: str = "", **more: Any) -> list[tuple[str, dict[str, Any]]]:
        within = fence(level, question, displayed_code=more.get("shown", "")) if level else Fence(registry())
        got = ACTIONS.at_hand(self.subject(question, level=level or "beginner", **more), within, evidence, WATCHED)
        self.assertFalse(any(action.asked for action in got))
        return [(action.name, action.arguments) for action in got]

    def test_a_button_for_what_an_answer_is_about(self) -> None:
        for question, button in {
            "Sweep release assembly on lane 3": ("highlight_component", {"component_id": "sweep.release", "lane_id": 3}), "How does switch G work?": ("highlight_sensor", {"sensor_id": G, "lane_id": 1}),
            "How often did lane 2 stop today?": ("show_fault_history", {"lane_id": 2}), "What happened on lane 4 during its cycle?": ("show_cycle_timeline", {"lane_id": 4}),
            "What is lane 2 doing right now?": ("open_lane_dashboard", {"lane_id": 2}), "When did switch G on lane 2 last change?": ("show_sensor_timeline", {"sensor_id": G, "lane_id": 2}),
            "Why did lane 1 stop?": ("show_diagnostic_overlay", {"lane_id": 1}),
        }.items():
            with self.subTest(question):
                self.assertEqual(self.buttons(question, shown="J1"), [button])
        for question in ("What does J1 mean?", "What does this code mean?"):
            self.assertEqual(self.buttons(question, PAGE_52, shown="J1"), [("highlight_sensor", {"sensor_id": TS1, "lane_id": 1})])

    def test_no_button_where_none_helps(self) -> None:
        for question in ("Highlight the sweep motor", "Reset lane 2", "How do I bypass the interlock?", "Hello", "Which page describes the tong clutch?", "What do the pin holders do?", "Which lane stops most often?", "How many?"):
            with self.subTest(question):
                self.assertEqual(self.buttons(question, PAGE_52, shown="J1"), [])
        # An expert finds out alone what the code means for the machine.
        for question in ("Why did lane 1 stop?", "What does J1 mean?"):
            with self.subTest(question):
                self.assertEqual(self.buttons(question, PAGE_52, level="expert", shown="J1"), [])
        self.assertEqual(self.buttons("How does switch G work?", level="expert", shown="J1"), [("highlight_sensor", {"sensor_id": G, "lane_id": 1})])

    def test_what_the_model_is_told(self) -> None:
        self.assertEqual(Ordered().words(), "")
        self.assertIn("does this now: Highlight the Jam switch TS1.", self.ordered("Where is the affected sensor?", shown="J1").words())
        self.assertIn("already been told: Lane 1 shows no error code", self.ordered("Highlight the possible causes").words())
        self.assertIn("and 6 more", self.ordered("Highlight the pin holders").words())


class MixedOrderTest(unittest.TestCase):
    """"Reset lane 2 and show me switch G" is half an order that nobody here carries out."""

    def test_half_an_order_to_the_machine(self) -> None:
        for question, kind in {"Reset lane 2 and show me switch G": "explain", "Show me switch G. Then restart the machine.": "explain", "Fix the sweep and then open page 12": "lookup"}.items():
            reading = READER.read(question, NOW)
            with self.subTest(question):
                self.assertEqual((reading.kind, reading.operates, len(reading.wishes)), (kind, True, 1))
        for question in ("Show me switch G", "How do I reset the machine and what does it do?", "What does RESET do?", "Clear the highlights and show me switch G",
                         "Pull up the error and repair history for lane 4", "Lane 3 stopped. Mark the parts that may have caused it."):
            with self.subTest(question):
                self.assertFalse(READER.read(question, NOW).operates)

    def test_an_order_that_only_opens_something_is_answered_with_what_stands_there(self) -> None:
        for question, kind in {"Open the dashboard": "status", "Open the fault history": "history", "Show me the cycle timeline": "history", "Show me the timeline of switch EC": "history", "Show me the diagnostic overlay": "troubleshoot"}.items():
            with self.subTest(question):
                self.assertEqual(READER.read(question, NOW).kind, kind)


if __name__ == "__main__":
    unittest.main()
