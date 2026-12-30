class_name MechanicUiText
extends RefCounted
## Text the mechanic HUD and the Nexgen panel read from the repository data (never typed here):
## machine state names (data/machine_states.json), error code titles and cause descriptions
## (data/error_codes/error_codes.json through Config.core_data()), component names
## (ComponentRegistry.display_name) and citations as stored ({doc_id, page, section} or the
## provenance string a data file holds instead). Key names come from the input map Config
## registered.

## The mechanic stop switch: the documented "stop the pinsetter first" step names it.
const STOP_SWITCH_ID: String = "controls.mechanic_stop_switch"

## Keep the cited CE procedure intact and label the gameplay exception separately.
const GAME_STOP_NOTE := "Simulator only   ·   STOP permits service. Stop both lanes for the shared return. Main power shutdown and lockout are optional in the game."


static func timing_note(manual_timing: bool) -> String:
	if manual_timing:
		return "01–10 wait %d s. The simulator checks 50–59 at the diagnostic sample." % (ControllerMonitors.MANUAL_LOAD_MS / 1000)
	return "Codes 01–10 and 50–59 take %d seconds without confirmation." % (ControllerMonitors.LOAD_MS / 1000)


## The display name of a machine state (machine_states.json), else its id.
static func state_name(state: StringName) -> String:
	var states: Variant = Config.core_data().machine.get("states", [])
	if states is Array:
		for value: Variant in states:
			if value is Dictionary:
				var entry: Dictionary = value
				if str(entry.get("state_id", "")) == String(state):
					return str(entry.get("display_name", String(state)))
	return String(state)


## RUN is a switch position. The lane can still be waiting for a start key.
static func machine_status(lane: LaneController, number: int) -> String:
	if lane.needs_elevator_guard(number) and lane.machine_state(number) != &"running":
		return "Rear elevator guard off · Refit before starting"
	if ba_return_clear(lane, number):
		var wait := ba_reset_wait(lane, number)
		if not wait.is_empty():
			return "Return clear · " + wait
		if lane.can_request_restart(number):
			return "Return clear · Press SET or RESET"
		if lane.machine_state(number) not in [&"powered_off", &"power_failure"]:
			return "Return clear · " + lane.set_blocker(number).trim_suffix(".")
	if lane.can_request_restart(number):
		if lane.elevator_pin_cleared(number):
			return "Pin clear · Guard off · SET or RESET" if lane.machine(number).elevator_guard_off() else "Pin clear · Press SET or RESET"
		if lane.machine(number).elevator_guard_off() and lane.case_code(number) == "EJ":
			return "Guard off · SET or RESET to test elevator"
		var code := retry_code(lane, number)
		if not code.is_empty() and lane.verification_status(number) == DiagnosticEngine.STATUS_FAILED and lane.displayed_code(number) == code:
			return "%s detected again · SET or RESET to retry" % code
		if _names_pin(lane, number) and (ba_pin_left(lane, number) or (lane.can_retry_ba(number) and ba_pin_alone(lane, number))):
			return "Pin in accelerator · SET or RESET to run"
		if lane.can_retry_ba(number):
			return "Return blocked · SET or RESET to retry"
		if not code.is_empty():
			return "%s · Stopped · SET or RESET to retry" % code
		return "Stopped · Press SET or RESET"
	var state := lane.machine_state(number)
	# Timed faults can clear the LCD before the running test is over.
	if state == &"running" and lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING and not lane.is_case_open(number):
		if lane.case_code(number) == "EJ":
			return "Running · Waiting for elevator pulse"
		if ba_pin_left(lane, number):
			# The controller cannot see the pin.
			return "Running · Pin still in the accelerator" if _names_pin(lane, number) else "Running · BA repair not verified"
		return "%s · Retrying %s" % [state_name(state), lane.case_code(number)]
	if state == &"running" and lane.machine(number).elevator_guard_off():
		return "Running · Rear elevator guard off"
	return state_name(state)


## The controller decides whether a start key works. This only distinguishes a
## retry of a current fault from a restart with verification still pending.
static func retry_code(lane: LaneController, number: int) -> String:
	if not lane.is_case_open(number):
		return ""
	var code := lane.case_code(number)
	if code == "BA":
		return "" if ba_return_clear(lane, number) else code
	if code == "J1":
		return code if lane.j1_detected(number) else ""
	if lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING and _switch_reading(lane, number, code).is_empty():
		return ""
	return code


## These inputs can change while the player is looking at a stopped machine.
static func affects_retry_hint(id: StringName) -> bool:
	return id in [&"table.switch_ts1", &"tower.switch_ts2", &"shark.pin_count_switch"] or String(id).begins_with("table.pinholder_switch.")


static func _switch_reading(lane: LaneController, number: int, code: String) -> String:
	if NexgenCycle.is_load(code) and lane.sensor_reading(NexgenCycle.holder(int(code)), number) == "open":
		return "Holder %s switch is open. Allow up to %d s for loading." % [code, lane.machine(number).monitors.load_ms / 1000]
	match code:
		"J1":
			if lane.j1_detected(number):
				return "TS1 is closed."
		"J2":
			if lane.sensor_reading(&"tower.switch_ts2", number) == "closed":
				return "TS2 is closed."
		"EL":
			if lane.sensor_reading(&"shark.pin_count_switch", number) == "closed":
				return "The pin count switch is closed."
	return ""


## A ball can roll back into a repaired channel before the next start.
static func return_blocked(lane: LaneController, number: int) -> bool:
	var service := lane.service_for(number)
	return lane.machine_pair(number).link.blocked() or (service != null and (service.detects_ball() or service.stuck_pin() != null))


## The old BA display and the last failed verification can outlive both
## the physical obstruction and the overload latch. Check the shared drive.
static func ba_return_clear(lane: LaneController, number: int) -> bool:
	return lane.case_code(number) == "BA" and lane.is_case_open(number) \
		and not lane.machine_pair(number).link.has_drive_fault() and not return_blocked(lane, number)


## Rear mechanic stops permit service. Only the affected Nexgen switches
## count toward a timed reset. A practice start can rearm a thermal trip.
static func ba_reset_wait(lane: LaneController, number: int) -> String:
	if not ba_return_clear(lane, number) or lane.can_retry_ba(number):
		return ""
	var pair := lane.machine_pair(number)
	var link := pair.link
	if not link.latched_for((number - 1) % 2):
		return ""
	if link.reset_switches_off():
		return "Nexgen STOP · %d s left" % ceili(link.next_deadline_ms() / 1000.0)
	var missing := PackedStringArray()
	var first := 3 if number > 2 else 1
	for slot in link.slots:
		if link.latched_for(slot) and not pair.lane(slot).safety.stop_run_at_stop:
			missing.append("%02d" % (first + slot))
	return "Nexgen STOP %s for %d s" % ["/".join(missing), AcceleratorLink.OFF_CLEAR_MS / 1000]


## The last ball can move and the countdown can change without an LCD
## event. Watch the open side even when the panel is showing its partner.
static func ba_pair_status(lane: LaneController, number: int) -> String:
	if lane == null:
		return ""
	var first := 3 if number > 2 else 1
	for side: int in [first, first + 1]:
		if lane.case_code(side) == "BA" and lane.is_case_open(side):
			return machine_status(lane, side) if ba_return_clear(lane, side) else "BA"
	return ""


const PIN_DRAG_OFFER := "Or hold left mouse and drag down to slide it out."


static func drag_offer(service: AcceleratorJam, side: int = -1) -> String:
	var count := service.ball_count(side)
	var target := "1 ball left"
	if count > 1:
		var first := "newest ball" if service.jammed_pin() == null and service.newest_first(side) else "nearest ball"
		target = "%d balls  ·  %s first" % [count, first]
	elif service.jammed_pin() != null:
		target = "Ball first, then pin"
	var number := service.first + side if side >= 0 else service.inspection_lane()
	var instruction := service.drag_start_instruction(side)
	return "Lane %02d  ·  %s  ·  [%s] Grip\n%s" % [number, target, key_name(&"interact"), instruction]


static func drag_status(hand: HandGrab) -> String:
	var progress := hand.drag_progress()
	var hint := "Release mouse to let go"
	if progress == 0.0 and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		hint = "Grip ready"
	return "%s\nLane %02d  ·  %d%%  ·  %s" % [
		hand.drag_instruction(), hand.drag_lane(), floori(progress * 100), hint]


## A pin is left in the accelerator, but no ball loads the motor through it.
static func ba_pin_alone(lane: LaneController, number: int) -> bool:
	var service := lane.service_for(number)
	return service != null and service.jammed_pin() != null and not service.detects_ball() \
		and service.waiting_ball() == null and not lane.machine_pair(number).link.has_drive_fault() \
		and not lane.machine_pair(number).link.blocked()


## The pair was restarted before the pin was out. The BA case is closed, but its
## repair has not passed its check.
static func ba_unverified(lane: LaneController, number: int) -> bool:
	return lane.case_code(number) == "BA" and not lane.is_case_open(number) \
		and lane.verification_status(number) == DiagnosticEngine.STATUS_PENDING


static func ba_pin_left(lane: LaneController, number: int) -> bool:
	var service := lane.service_for(number)
	return ba_unverified(lane, number) and service != null and service.jammed_pin() != null


## Only the beginner level points at a cause before it is confirmed.
static func _names_pin(lane: LaneController, number: int) -> bool:
	return Config.assistance_level == AssistanceFilter.LEVEL_BEGINNER or lane.confirmed_root_cause(number).get("cause_id") == "stuck_object"


static func ba_retry_effect(lane: LaneController, number: int) -> String:
	return "SET or RESET restarts with the pin inside. " + ba_retry_warning(lane, number) if ba_pin_alone(lane, number) and _names_pin(lane, number) \
		else "SET or RESET retries the return. " + ba_retry_warning(lane, number)


static func ba_retry_warning(lane: LaneController, number: int) -> String:
	if ba_pin_alone(lane, number) and _names_pin(lane, number):
		return "BA comes back if a ball jams against the pin and the motor overheats."
	return "BA trips again if the return stays blocked for %d s after restart." % (AcceleratorLink.STALL_TRIP_MS / 1000)


## PF can remain on the display after the player has cycled STOP/RUN.
static func needs_pf_acknowledgement(lane: LaneController, number: int) -> bool:
	return lane.machine_state(number) == &"power_failure" and not lane.machine(number).pf_acknowledged


## Keep the manual's title in the reference data. Display the active timeout.
static func code_title(code: String, load_ms: int = ControllerMonitors.LOAD_MS) -> String:
	if code.is_empty():
		return ""
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if NexgenCycle.is_load(code) and not entry.is_empty():
		return "Pin holder %d did not load within %d seconds" % [int(code), load_ms / 1000]
	return str((entry as Dictionary).get("title", "")) if entry is Dictionary else ""


## What a displayed value means: an error code's title (error_codes.json), else the machine state
## whose display_code it is (data/machine_states.json: "PF" is the power_failure state's display,
## bb_om_47_902005_gbr p.46, never an error code; docs/adr/0006). "" for blank or unknown.
static func display_title(code: String, load_ms: int = ControllerMonitors.LOAD_MS) -> String:
	var title: String = code_title(code, load_ms)
	if not title.is_empty() or code.is_empty():
		return title
	var states: Variant = Config.core_data().machine.get("states", [])
	if states is Array:
		for value: Variant in states:
			if value is Dictionary and str((value as Dictionary).get("display_code", "")) == code:
				return str((value as Dictionary).get("display_name", ""))
	return ""


## The display line of a Nexgen display: the code and its meaning, "(blank)" or, without Nexgen
## power, "(dark: no power to the Nexgen box)".
static func display_line(code: String, powered: bool, load_ms: int = ControllerMonitors.LOAD_MS) -> String:
	if not powered:
		return "(dark: no power to the Nexgen box)"
	if code.is_empty():
		return "(blank)"
	var title: String = display_title(code, load_ms)
	return code + ("  (%s)" % title if not title.is_empty() else "")


## The Safety Power Controller as a short status: switch, lockout, e-stop and the lit LEDs.
static func safety_controller_line(state: Dictionary) -> String:
	if state.is_empty():
		return ""
	var leds: PackedStringArray = PackedStringArray()
	for item: Array in [["power_on_led", "red Power On"], ["ready_for_restart_led", "yellow Ready For Restart"], ["restart_photosensors_led", "green Restart Photosensors"]]:
		if bool(state.get(item[0], false)):
			leds.append(str(item[1]))
	return "%s: %s%s, %s: %s\nLEDs lit: %s" % [
		ComponentRegistry.display_name(&"safety_controller.main_power_switch"),
		"ON" if bool(state.get("main_power_on", true)) else "OFF",
		" (locked out)" if bool(state.get("locked_out", false)) else "",
		ComponentRegistry.display_name(&"safety_controller.emergency_stop_button"),
		"PRESSED" if bool(state.get("estop_pressed", false)) else "released",
		", ".join(leds) if not leds.is_empty() else "none",
	]


## The description of a documented cause of a code ("" when the data has none).
static func cause_description(code: String, cause_id: String) -> String:
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	if not entry is Dictionary:
		return ""
	var causes: Variant = (entry as Dictionary).get("causes", [])
	if causes is Array:
		for value: Variant in causes:
			if value is Dictionary and str((value as Dictionary).get("cause_id", "")) == cause_id:
				return str((value as Dictionary).get("description", ""))
	return ""


## Display names of component ids, joined.
static func component_names(ids: Variant) -> String:
	var names: PackedStringArray = PackedStringArray()
	if ids is Array or ids is PackedStringArray:
		for id: Variant in ids:
			names.append(ComponentRegistry.display_name(StringName(str(id))))
	return ", ".join(names)


## A citation as stored: "doc_id p.page, section"; a provenance string is shown as it is.
static func citation(source: Variant) -> String:
	if source is Dictionary:
		var cite: Dictionary = source
		var text: String = "%s p.%s" % [str(cite.get("doc_id", "")), str(cite.get("page", ""))]
		var section: String = str(cite.get("section", ""))
		if not section.is_empty():
			text += ", " + section
		return text
	return str(source)


## The first doc_ref of a registry component whose section names a figure ({} when none).
static func figure_reference(component_id: StringName) -> Dictionary:
	var refs: Variant = ComponentRegistry.entry(component_id).get("doc_refs", [])
	if refs is Array:
		for value: Variant in refs:
			if value is Dictionary and str((value as Dictionary).get("section", "")).contains("Figure"):
				return value
	return {}


## A value the core observed, as text.
static func value_text(value: Variant) -> String:
	if value is bool:
		return "yes" if value else "no"
	if value == null or (value is String and (value as String).is_empty()):
		return "-"
	return str(value)


## The first key (or mouse button) bound to an action, as text ("E", "Space", "Click").
static func key_name(action: StringName) -> String:
	if not InputMap.has_action(action):
		return "-"
	for event: InputEvent in InputMap.action_get_events(action):
		var key: InputEventKey = event as InputEventKey
		if key != null:
			return OS.get_keycode_string(key.physical_keycode if key.physical_keycode != KEY_NONE else key.keycode)
		var mouse: InputEventMouseButton = event as InputEventMouseButton
		if mouse != null:
			return "Click" if mouse.button_index == MOUSE_BUTTON_LEFT else "Mouse %d" % mouse.button_index
	return "-"


## Switch positions and indicators are independent of whether a machine is running.
## Describes the game's OperatorControls events (GS-TS p.6-3 to 6-6, GS-X OM p.15 to
## 17 and docs/adr/0006). In particular, releasing a stop does not promise a restart.
static func control_hint(id: StringName, lane: LaneController) -> Dictionary:
	var state: String = ""
	var action: String = ""
	var effect: String = ""
	var lockout: String = ""
	var number := maxi(1, ComponentRegistry.instance_lane(id))
	var first := 3 if number > 2 else 1
	var power: Dictionary = lane.safety_controller_state(first)
	match ComponentRegistry.base_id(id):
		OperatorControls.STOP_RUN, OperatorControls.MECHANIC_STOP:
			var rear := ComponentRegistry.base_id(id) == OperatorControls.MECHANIC_STOP
			var safety := lane.machine(number).safety
			var stopped := safety.mechanic_stop_switch_off if rear else safety.stop_run_at_stop
			state = "STOP" if stopped else "RUN"
			action = "Switch to RUN" if stopped else "Switch to STOP"
			if stopped:
				effect = "Lane %d stays off. With power ready and both switches at RUN, press SET or RESET." % number
			elif lane.can_request_restart(number):
				var code := retry_code(lane, number)
				if code == "J1":
					effect = "SET or RESET rechecks TS1. The lane stays stopped while J1 is active."
				elif code == "BA" and lane.can_retry_ba(number):
					effect = ba_retry_effect(lane, number)
				elif not code.is_empty():
					effect = "Press SET or RESET to retry lane %02d." % number
				else:
					effect = "STOP keeps the machine and pin light off. Press SET or RESET to start."
			elif not rear and needs_pf_acknowledgement(lane, number):
				effect = "PF. Switch to STOP, then RUN. Press SET or RESET when ready."
			else:
				effect = "Stops lane %d and turns off its pin light." % number
		OperatorControls.SET_PINS, OperatorControls.REAR_SET:
			state = "Lane %02d" % number
			action = "Press SET"
			if lane.can_request_restart(number):
				effect = _restart_effect(lane, number, "the last leave")
			elif not lane.accepts_rack_request(number):
				effect = lane.set_blocker(number)
			else:
				effect = "Restore the last standing pins on lane %02d without scoring a ball." % number
		OperatorControls.RESET:
			var index := number - first
			var view: Dictionary = lane.lane_view(index, first)
			state = str(view["displayed_code"]) if bool(view["nexgen_powered"]) else "NO POWER"
			action = "Press RESET"
			if lane.can_request_restart(number):
				effect = _restart_effect(lane, number, "a full rack")
			elif lane.accepts_rack_request(number):
				effect = "Sweep and set all ten pins on lane %02d without changing the score." % number
			elif not bool(view["nexgen_powered"]) or lane.machine_state(number) == &"power_failure":
				effect = lane.set_blocker(number)
			else:
				effect = "Only acknowledges the display on lane %02d. Mechanical faults remain." % number
		OperatorControls.MAIN_POWER:
			var on: bool = bool(power["main_power_on"])
			state = "ON" if on else "OFF"
			action = "Turn off" if on else "Turn on"
			effect = "Cuts power to both pinsetters and the accelerator." if on else "Powers the controller. The restart sequence still applies."
			if not on:
				lockout = "Apply lockout"
			if bool(power["locked_out"]):
				state = "LOCKED OFF"
				effect = "The lockout device blocks the power switch."
				action = ""
				lockout = "Remove lockout"
		OperatorControls.EMERGENCY_STOP:
			var pressed: bool = bool(power["estop_pressed"])
			state = "PRESSED" if pressed else "RELEASED"
			action = "Twist to release" if pressed else "Push to stop"
			effect = "Releases the emergency stop. Power stays off." if pressed else "Cuts power to both pinsetters immediately."
		OperatorControls.PHOTOSENSOR_RESTART:
			state = "RESET NEEDED" if bool(power["restart_photosensors_led"]) else "ARMED"
			if not bool(power["main_power_on"]):
				state = "NO POWER"
			action = "Press to reset"
			effect = "Rearms the photosensors when the beam is clear."
		OperatorControls.SAFETY_RESTART:
			state = "READY" if bool(power["ready_for_restart_led"]) else "NOT READY"
			if bool(power["nexgen_powered"]):
				state = "POWER ON"
			action = "Press to restart"
			effect = "Restores Nexgen power when the yellow light is on."
	if ComponentRegistry.base_id(id) in [OperatorControls.STOP_RUN, OperatorControls.MECHANIC_STOP,
			OperatorControls.SET_PINS, OperatorControls.REAR_SET, OperatorControls.RESET]:
		var wait := ba_reset_wait(lane, number)
		if not wait.is_empty():
			effect = "Return clear · " + wait
	var title: String = ComponentRegistry.display_name(id)
	if not state.is_empty():
		title += "    ·    " + state
	return {"title": title, "action": action, "effect": effect, "lockout": lockout}


static func _restart_effect(lane: LaneController, number: int, rack: String) -> String:
	var code := retry_code(lane, number)
	if not code.is_empty():
		var detail := _switch_reading(lane, number, code)
		if lane.can_retry_ba(number):
			detail = ba_retry_warning(lane, number)
		elif NexgenCycle.is_detector_test(code):
			var delay_ms := lane.machine(number).monitors.detector_ms
			detail = "The detector test runs for up to %d s." % (delay_ms / 1000) if delay_ms > 0 else "The next detector sample checks the pin again."
		elif detail.is_empty():
			detail = "The display shows any fault detected again."
		return "Retry lane %02d (%s). " % [number, code] + detail
	return "Restart lane %02d. Resume the paused cycle or set %s if idle." % [number, rack]


static func sock_keys(tree: SceneTree) -> String:
	var rig := CameraRig.find(tree)
	var key := "[%s]" % key_name(&"feed_sock")
	return key if rig != null and rig.is_focusing() else "Right-click or " + key


## The mechanic's keyboard and mouse controls.
static func controls_help() -> String:
	var parts: PackedStringArray = PackedStringArray([
		"%s%s%s%s move" % [key_name(&"move_forward"), key_name(&"move_left"), key_name(&"move_back"), key_name(&"move_right")],
		"%s jump / climb" % key_name(&"jump"),
		"%s climb down / cross sweep" % key_name(&"cross_sweep"),
		"%s stand from crouch / hold to sprint" % key_name(&"sprint"),
		"{key} crouch → {key} crawl → {key} stand".format({"key": key_name(&"crouch")}),
		"%s flashlight" % key_name(&"flashlight"),
		"%s / click operate" % key_name(&"operate_machine"),
		"%s power lockout" % key_name(&"toggle_lockout"),
		"%s details" % key_name(&"mechanic_details"),
		"%s repair guide" % key_name(&"repair_guide"),
		"%s unstuck" % key_name(&"unstuck"),
		"%s lane 01 Nexgen panel" % key_name(&"toggle_nexgen"),
		"%s select / grab / put down" % key_name(&"interact"),
		"Hold left mouse and drag down, then sideways through open door",
		"Right-drag to turn or tilt a held pin",
		"Scroll down to pull the pin closer, up to push it away",
		"Right-click or %s feed nearby sock chute" % key_name(&"feed_sock"),
		"%s toss" % key_name(&"toss"),
		"%s actions" % key_name(&"action_menu"),
		"%s / %s tool" % [key_name(&"tool_next"), key_name(&"tool_prev")],
		"%s close-up" % key_name(&"close_up"),
		"%s exploded" % key_name(&"exploded_view"),
		"%s bowler" % key_name(&"toggle_role"),
	])
	return "   ".join(parts)


## What the hand holds, for the prompt.
static func held_name(hand: HandGrab) -> String:
	if hand == null or not hand.is_holding():
		return "nothing"
	match hand.held_kind:
		HandGrab.KIND_SPARE:
			return HandGrab.SpareShelf.part_name(hand.spare_id)
		HandGrab.KIND_PIN:
			return "pin"
		HandGrab.KIND_BALL:
			return "ball"
		HandGrab.KIND_CARRY:
			return str(hand.held.call(&"carry_name"))
		HandGrab.KIND_TOOL:
			return String(InteractionSystem.tool_of_prop(ComponentRegistry.prop_of(hand.held)))
	return str(hand.held.get_meta(StuckObject.META_KIND, "object")).replace("_", " ")


## The documented step "stop the pinsetter for the side you approach from" ({"description",
## "source"}), read from data/error_codes (diagnostic_procedure, GS-TS-47-902739-000 p.6-3); {} when
## the data has none.
static func stop_first_step() -> Dictionary:
	var codes: Dictionary = Config.core_data().error_codes
	var keys: Array = codes.keys()
	keys.sort()
	for code: Variant in keys:
		var entry: Variant = codes[code]
		if not entry is Dictionary:
			continue
		for value: Variant in (entry as Dictionary).get("diagnostic_procedure", []):
			if value is Dictionary and ((value as Dictionary).get("component_ids", []) as Array).has(STOP_SWITCH_ID):
				return value
	return {}


## The HUD's compact banner: one line and its citation (document and page).
static func stop_first_banner() -> String:
	var step: Dictionary = stop_first_step()
	var source: Variant = step.get("source")
	if not source is Dictionary:
		return "STOP THE PINSETTER BEFORE SERVICE"
	return "STOP THE PINSETTER BEFORE SERVICE\n(%s p.%s)" % [str((source as Dictionary).get("doc_id", "")), str((source as Dictionary).get("page", ""))]


## The HUD's warning in full (the banner's tooltip): the documented step and its citation.
static func stop_first_warning() -> String:
	var step: Dictionary = stop_first_step()
	if step.is_empty():
		return "STOP THE PINSETTER BEFORE SERVICE"
	return "STOP THE PINSETTER BEFORE SERVICE\n%s\n(%s)" % [str(step.get("description", "")), citation(step.get("source"))]
