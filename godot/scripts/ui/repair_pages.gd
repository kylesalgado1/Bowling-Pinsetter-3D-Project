extends RefCounted
## In-game controls for the paths implemented by data/repair_procedures.
## A page can be read without selecting a lane or revealing its fault variant.

const SpareShelf := preload("res://scripts/mechanics/spare_shelf.gd")

const CLUSTER := "Climb the rear ladder with [Space]. Tap [C] twice on the distributor to reach the ABCD cluster above the table."
const SWITCH_LOCATIONS := {
	NexgenCycle.A: CLUSTER,
	NexgenCycle.B: CLUSTER,
	NexgenCycle.C: CLUSTER,
	NexgenCycle.D: "Climb the rear ladder with [Space]. Crouch with [C] on the distributor to reach the ABCD cluster above the table.",
	NexgenCycle.SM: "Tap [C] twice to crawl under the front of the setting table. Look up near the sweep drive.",
	NexgenCycle.ST: "Tap [C] twice to crawl and look up under the middle of the table.",
	NexgenCycle.OOR: "Look at the guide tower from the platform over the shared ball return.",
}

## Where the lead of each switch can be reached. These leads have no bin of their own.
const LEADS := {
	NexgenCycle.A: "from under the table",
	NexgenCycle.B: "from the platform over the shared ball return",
	NexgenCycle.C: "from the platform over the shared ball return",
	NexgenCycle.D: "from under the table",
	NexgenCycle.SM: "from under the table",
	NexgenCycle.G: "from the side aisle beside the distributor",
	NexgenCycle.ST: "from under the table",
	NexgenCycle.OOR: "from a crouch on the distributor",
}

## What else the manual names for a switch that stays closed or open, when the drive behind it is at fault.
const DRIVES := {
	"60": "If the table never left home, test the table motor too. Press [E] on it from the side of the table, standing. For open_circuit, use [F] → replace.",
	"64": "If the sweep never moved, test its motor from the side aisle beside the distributor and the motor wiring from the front catwalk. If the plug is out, use [F] → connect. For open_circuit, use [F] → replace.",
	"66": "If the tongs never closed, crouch beside the table and test the spotting tong solenoid. For open_circuit, use [F] → replace.",
	"76": "If the plug of the ST switch is out, use [F] → connect.",
}

## The six sweep interruptions share one adjustment. The switch positions
## distinguish their starting poses (docs/GS_NEXGEN_DIAGNOSTICS.md).
const POSES := {
	"90": "the table home, guard up and tongs open",
	"91": "the table away from home, guard up and tongs open",
	"92": "the table away from home, guard down and tongs open",
	"93": "the table home, guard up and tongs closed",
	"94": "the table away from home, guard up and tongs closed",
	"95": "the table away from home, guard down and tongs closed",
}


static func page(code: String, timers: ControllerMonitors = null) -> Dictionary:
	match code:
		"EJ": return _elevator()
		"EL": return _shark()
		"J1": return _swing_shaft()
		"J2": return _table()
		"BA": return _return_channel()
		"P0": return _off_spot()
		"65": return _g_switch()
		"75": return _guard()
		"PF": return _power()
	if code in POSES:
		return _interrupted(code)
	if code.length() != 2 or not code.is_valid_int() or code != "%02d" % int(code):
		return {}
	if NexgenCycle.is_load(code):
		return _load_pin(int(code), timers.load_ms if timers != null else ControllerMonitors.LOAD_MS)
	if NexgenCycle.is_detector_test(code):
		return _detector(10 if code == "50" else int(code) - 50, timers.detector_ms if timers != null else ControllerMonitors.LOAD_MS)
	if NexgenCycle.is_cycle_code(code):
		return _switch(code)
	return {}


static func _entry(title: String, meaning: String, steps: Array, check: String) -> Dictionary:
	return {"title": title, "meaning": meaning, "steps": PackedStringArray(steps), "check": check}


static func _bin(id: StringName) -> String:
	return "bin %s (%s)" % [SpareShelf.slot_name(id), SpareShelf.part_name(id)]


static func _spare(id: StringName) -> String:
	return "In the mechanic room, use [E] on %s left of the workbench." % _bin(id)


## The step for the lead of a switch, for the codes that have this cause.
static func _lead(code: String, id: StringName) -> String:
	var lead := StringName("wiring." + String(id).get_slice(".", 1))
	for procedure: Dictionary in Config.core_data().procedures.get(code, []):
		for step: Dictionary in procedure.steps:
			if StringName(step.target_component_id) == lead:
				return "If the switch itself tests OK, test its wiring %s. Use [F] → measure, and for %s use [F] → replace." % [
						LEADS[id], step.precondition.value]
	return ""


static func _load_pin(spot: int, load_ms: int) -> Dictionary:
	return _entry("Empty holder %d" % spot,
		"Holder %d waited %d seconds for a pin." % [spot, load_ms / 1000], [
			"Find distributor station %d above the setting table. Use [Space] at the rear ladder and [C] to crouch." % spot,
			"If a pin is wedged in the slot, aim at the pin and press [E] to pull it free.",
			"Only the holder marked? Check for loose pins missing from this lane and pick them up with [E].",
			"Carry each pin near a sock chute beside the distributor. Right-click or press [Q] when the feed prompt appears.",
			"If a pin lies in the holder, or waits in the slot above it, test the holder itself. From below the table, press [E] on detector plate %d and choose [F] → Mounted parts → Pin holder switch %d or Pin holder solenoid %d." % [spot, spot, spot],
			"Select the ohmmeter with [T] or [G] and use [F] → measure. For open_circuit, use [F] → replace.",
		], "Watch holder %d fill after restart. If it stays empty, check the slot and pin supply again." % spot)


static func _detector(spot: int, detector_ms: int) -> Dictionary:
	var retry := "A missed reading can bring the code back at the next sample."
	if detector_ms > 0:
		retry = "A missed reading can bring the code back after %d seconds." % (detector_ms / 1000)
	return _entry("Detector plate %d" % spot,
		"The table missed standing pin %d during its detection test." % spot, [
			"Approach the table from the side. Tap [C] twice to crawl and look up at the plates.",
			"Press [E] on pin detector plate %d. Check the selected number." % spot,
			"Choose [F] → inspect. If the plate is out of adjustment, use [F] → adjust.",
		], "The next test should count pin %d. %s" % [spot, retry])


static func _g_switch() -> Dictionary:
	return _entry(SpareShelf.part_name(NexgenCycle.G),
		"The controller reads the sweep as down when it should be up.", [
			"On the front catwalk, face the pins. Crouch with [C] at the left side of this lane. Look down below the sweep release.",
			"Press [E] on the G switch bracket. If you select the release, keep aiming there and choose [F] → Mounted parts → G switch.",
			"Compare the guard position with G on [Shift+F3]. Use [F] → Field service to inspect the switch mounting and connector.",
			"In Beginner, open [F] and choose Equip ohmmeter. At any level you can also select the ohmmeter with [T/G] before opening [F].",
			"Choose Measure. If the measurement shows a short circuit, choose Replace to swap the shorted switch. Reopen [F] if needed.",
			"To carry a spare instead, take the switch from %s left of the workbench with [E]. Press [E] at the G switch to fit it." % _bin(NexgenCycle.G),
			_lead("65", NexgenCycle.G),
		], "Press [R] on SET or RESET at the rear box or catwalk. Check that 65 clears.")


static func _switch(code: String) -> Dictionary:
	var id: StringName = NexgenCycle.CONTACTS[int(code) % 10]
	var shorted := int(code) < 70
	var part := SpareShelf.part_name(id)
	var reading := "shorted" if shorted else "open_circuit"
	var steps := [SWITCH_LOCATIONS[id] + " Cycle [T] or [G] to the ohmmeter."]
	if id in [NexgenCycle.A, NexgenCycle.B, NexgenCycle.C, NexgenCycle.D, NexgenCycle.SM]:
		steps.push_front("Compare shaft travel with [Shift+F3] switch timing. If motion stops early, select the motor with [E] and inspect its drive and supply in [F] → Field service.")
	steps.append("Check alignment and connector seating. Use [F] → Field service → Meter to test the wiring separately from the switch.")
	if id == NexgenCycle.A:
		steps.append("A is behind the cluster. Aim at B, C or D, press [E], then [F] → Mounted parts… → Switch A.")
		steps.append("With A selected, choose measure in that menu. Look for %s." % reading)
	else:
		steps.append("Get close and press [E] on %s. Use [F] → measure and look for %s." % [part, reading])
	steps.append("If confirmed, get a spare. " + _spare(id))
	if id == NexgenCycle.A:
		steps.append("With the Switch A spare in hand, press [E] on B, C or D to fit it behind the cluster. You can also use [F] → replace with A selected.")
	else:
		steps.append("Carry the spare back and press [E] on %s to install it." % part)
	for more: String in [_lead(code, id), DRIVES.get(code, "")]:
		if not more.is_empty():
			steps.append(more)
	return _entry(part,
		"%s stayed %s when the controller expected it to %s." % [
			part, "closed" if shorted else "open", "open" if shorted else "close"],
		steps, "Watch the stroke and the %s transition on [Shift+F3]. If the code repeats, check the rest of the circuit." % part)


static func _interrupted(code: String) -> Dictionary:
	var steps := [
		"Approach the long sweep board across the lane from the side aisle.",
		"Press [E] on the board. Press [E] again on the same spot to select the sweep assembly.",
		"Use [F] → inspect, then [F] → adjust. This returns the linked parts to their starting positions.",
	]
	if code == "90":
		steps.append("If the sweep is already all the way forward, test the SM switch. " + SWITCH_LOCATIONS[NexgenCycle.SM]
				+ " Use the ohmmeter and [F] → measure. For open_circuit, get a spare. " + _spare(NexgenCycle.SM) + " Press [E] on the switch to install it.")
	return _entry("Sweep out of position",
		"The controller did not see the sweep at the front with %s." % POSES[code], steps, "Check for the sweep forward, guard up, table home and tongs open. If stuck, confirm the assembly was selected.")


static func _guard() -> Dictionary:
	return _entry("Blocked sweep",
		"The controller did not see the sweep reach guard position.", [
			"Face the bar across the lane. Tap [C] twice to crawl under the front catwalk.",
			"Press [E] on the pin or ball under the bar. If the pin is hidden, use [E] on the bar to lift it, then [E] to pull the pin.",
			"Press [E] to put a ball on the pit belt or a pin clear of the sweep. Check the full width of the bar.",
			"To check the other side, face the center of the stopped sweep with empty hands. Press [J] when the path is clear.",
			"If nothing is under the bar and it never came down, test the sweep release solenoid and its wiring. Stand in the side aisle beside the distributor and look down at them. Select the ohmmeter with [T] or [G] and use [F] → measure.",
			"If the bar is all the way down, test the G switch wiring from the side aisle beside the distributor. For open_circuit in any of these parts, use [F] → replace.",
		], "The bar drops as soon as the pin clears. If it stays up, check for another obstruction. Restart to verify the repair.")


static func _off_spot() -> Dictionary:
	return _entry("Table out of range",
		"The controller did not see the table come down to its detecting height.", [
			"Approach the pin deck from the side. Tap [C] twice to crawl below the sweep.",
			"Aim at the marked pin and press [E]. The game can put a standing pin back on its spot for you.",
			"If the pin comes out in your hand, use [E] away from the deck to put it down. Leave the other standing pins in play.",
			"If every pin is on its spot, test the OOR switch. " + SWITCH_LOCATIONS[NexgenCycle.OOR] + " Use the ohmmeter and [F] → measure. For open_circuit, get a spare. " + _spare(NexgenCycle.OOR) + " Press [E] on the switch to install it.",
			_lead("P0", NexgenCycle.OOR),
		], "The table should read the remaining pins. Check for more loose pins if P0 returns.")


static func _elevator() -> Dictionary:
	return _entry("Elevator stopped",
		"Six seconds passed without an EC pulse under drive demand.", [
			"Look at the rear elevator. Check the bottom shovels and the top bracket with the green dot.",
			"If the guard covers the jam, press [E] on its handle, turn away and press [E] over clear floor to set it down.",
			"Press [E] on the trapped pin. Right-drag to turn it. Scroll down to pull it closer or up to push it away.",
			"Put the pin down clear with [E] or right-click at a sock chute. [Q] also works. For a flipped shovel, press [E] on that shovel.",
			"Use [E] to pick the guard back up, then [E] at its mount to refit it. Expert requires this before restart.",
			"If shovels pass but EC never pulses, inspect its switch and connector. If the elevator stands still, inspect the distributor motor with [E] then [F] → Field service → Drive.",
			"Already clear? Try SET or RESET. A stopped display can still show EJ until a shovel moves.",
			"If EJ returns with no blockage, use [E] then [F] → inspect on the transport drive and distributor belt. Use [F] → adjust on a binding drive or loose belt.",
			"From the side aisle, check the distributor motor with [E] and [F] → inspect. If it looks OK, select the ohmmeter with [T] or [G] and use [F] → measure.",
			"If the motor itself tests bad, get a spare. " + _spare(&"distributor.motor") + " Press [E] on the motor to install it.",
		], "Watch the shovels turn after restart. Six seconds without a pulse will stop the lane again.")


static func _shark() -> Dictionary:
	return _entry("Pin count stuck",
		"The pin count switch at the shark stayed closed for five seconds.", [
			"Use [Space] at the rear ladder. Look for the white lever where pins leave the elevator and split left or right.",
			"Press [E] on each trapped pin near the guides or lever. Right-click or press [Q] at a sock chute. To put it down elsewhere, press [E] away from the guides.",
			"If the lever drops and the switch opens, retry the lane. Otherwise press [E] on the pin count switch and use [F] → inspect.",
			"If the switch binds, use [F] → adjust. To replace it instead, use [E] at %s left of the mechanic room workbench and [E] on the switch." % _bin(&"shark.pin_count_switch"),
			"If it moves freely, use [T] or [G] for the ohmmeter. From the rear walkway, select the pin count wiring with [E] and choose [F] → measure.",
			"If the wiring tests OK, use [E] to remove the front Nexgen cover and [E] to set it aside. Select the CPU board with [E] and use [F] → measure.",
			"For a short, take the matching spare with [E] left of the mechanic room workbench. Use %s or %s." % [_bin(&"wiring.pin_count_switch"), _bin(&"nexgen.cpu_pcb")],
			"Press [E] on the faulty part to install its spare. Refit any cover you removed with [E].",
		], "The switch should open between pins. If EL returns, check for another pin holding up the white lever.")


static func _swing_shaft() -> Dictionary:
	return _entry("Table shaft jam",
		"The TS1 switch reports that the rear pin holders could not swing back into place.", [
			"Tap [C] twice to crawl and look up under the back-left corner of the setting table near pin 7.",
			"If a pin, tool or broken part blocks the shaft, press [E] on it. Use [E] to put it down clear of the table.",
			"If the path is clear but TS1 stays closed, select the TS1 mechanism with [E] from the table side. Use [F] → inspect, then [F] → adjust if misaligned.",
			"Use [T/G] for the ohmmeter. [E] Select the TS1 switch from the table side, then [F] → measure. Test its wiring from the aisle beside the distributor.",
			"For a short, take the matching spare with [E] left of the mechanic room workbench. Use %s or %s." % [_bin(&"table.switch_ts1"), _bin(&"wiring.switch_ts1")],
			"Return to the part that read shorted and press [E] on it to install the spare.",
		], "Give the arm a moment to drop. TS1 should open. If J1 returns, check the shaft again before testing the circuit.")


static func _table() -> Dictionary:
	return _entry("Table lift jam",
		"The TS2 switch reports that the setting table could not rise to its home position.", [
			"Look above the setting table, in the gap below the distributor. Use [Space] at the rear ladder to see the top.",
			"If a pin, tool or broken part is wedged there, use [E] to pull it out. Press [E] again to put it down clear of the gap.",
			"If TS2 stays closed, select each table adjustment with [E] and use [F] → inspect. Check height from below and angles 1 and 2 from above.",
			"Also inspect the TS2 spring on the guide tower. Use [F] → adjust on the part that reads out of adjustment.",
			"If those checks pass, crouch on the distributor. Select TS2 wiring with [E]. Choose the ohmmeter with [T] or [G] and use [F] → measure.",
			"If shorted, replace the wiring. " + _spare(&"wiring.switch_ts2") + " Press [E] on the wiring to install it.",
		], "TS2 should open and the table should rise home on restart. If J2 returns, check the gap above the table again.")


static func _return_channel() -> Dictionary:
	return _entry("Ball accelerator overload or AS cable fault",
		"A pin can trigger BA only if it traps a ball and the accelerator motor overheats. A powered stall takes four seconds from cold. An AS cable fault can also trigger BA. A ball jam farther down the return has no error code.", [
			"Check which lanes show BA. Look between the pair at the rear for a trapped ball, pin or damaged AS cable.",
			"Set both lanes to STOP with [R] on 01 and 02 or 03 and 04. Each lane accepts its NEXGEN switch or rear stop. Wait for the shared accelerator to stop before gripping a ball.",
			"You can retrieve a stopped ball even when the AS cable caused BA. Removing the ball leaves the cable fault for you to repair.",
			"If the red ladder blocks access, use [E] to take it down. Turn away and press [E] over clear floor.",
			"Crouch with [C]. Aim at the trapped ball or the mini door on the side you want to use. Tap [E] or [R] to open it. The door stops at 90°. Clear the opening before switching sides.",
			"With the door open, press [V] to inspect deeper. Hold [W] to lean in or [S] to back out. Back all the way out or press [V] again to return to your original view.",
			"Pull out all balls in front of a pin before removing it. If a pin is in front, take it out first with [E]. Turn away and tap [E] to put it down.",
			"Aim at the ball or open door. Hold the left mouse button and drag down until the ball reaches the door. You can press [E] to grip the ball first.",
			"Drag left or right as shown. Release the mouse button to let go. Once clear of the door, the ball drops onto the belt by the cushion. If it’s still inside, aim at the ball or open door and drag again to continue.",
			"If the ball is between you and the open panel, drag down through the rear opening, then sideways onto the walkway.",
			"Keep clearing the nearest ball or pin until the channel is empty.",
			"Once clear, use [E] to remove any pin propping the door and set it aside. Close the door with [R] and refit the ladder with [E].",
			"If the AS plug is disconnected, press [E] on it to reconnect it. To inspect the lead, select it and use [F] → Field service. Test continuity in Meter and inspect the terminals in Connector.",
			"For a broken cable, get a spare. " + _spare(&"ball_accelerator.as_cable") + " Use [E] on the cable to install it.",
			"If the panel requests a wait, keep the affected NEXGEN switches at STOP together for five seconds. Use both if both lanes show BA.",
		], "Restore RUN and press SET or RESET at each stopped lane’s rear box or catwalk panel. If BA returns, check for another ball or one that rolled back.")


static func _power() -> Dictionary:
	return _entry("Power restored",
		"Power is back and the controller is waiting for you to acknowledge the interruption.", [
			"Find the NEXGEN STOP/RUN switch for the lane showing PF at the rear box or catwalk.",
			"If it is at RUN, press [R] to switch to STOP. From STOP, press [R] to return it to RUN.",
			"Check that the rear stop switch is also at RUN. Use [R] on SET or RESET to start the lane.",
			"Repeat for the other lane if it also shows PF.",
		], "PF may stay visible until you press a start button. If another code appears, open its page with [I].")
