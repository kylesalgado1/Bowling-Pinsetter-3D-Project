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


## The title of an error code as error_codes.json states it ("" for an unknown or blank code).
static func code_title(code: String) -> String:
	if code.is_empty():
		return ""
	var entry: Variant = Config.core_data().error_codes.get(code, {})
	return str((entry as Dictionary).get("title", "")) if entry is Dictionary else ""


## What a displayed value means: an error code's title (error_codes.json), else the machine state
## whose display_code it is (data/machine_states.json: "PF" is the power_failure state's display,
## bb_om_47_902005_gbr p.46, never an error code; docs/adr/0006). "" for blank or unknown.
static func display_title(code: String) -> String:
	var title: String = code_title(code)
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
static func display_line(code: String, powered: bool) -> String:
	if not powered:
		return "(dark: no power to the Nexgen box)"
	if code.is_empty():
		return "(blank)"
	var title: String = display_title(code)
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
	var power: Dictionary = lane.safety_controller_state()
	match id:
		OperatorControls.STOP_RUN, OperatorControls.PARTNER_STOP_RUN:
			var index: int = LaneController.PARTNER if id == OperatorControls.PARTNER_STOP_RUN else LaneController.PLAYABLE
			var view: Dictionary = lane.lane_view(index)
			var stopped: bool = bool(view["stop_run_at_stop"])
			state = "STOP" if stopped else "RUN"
			action = "Switch to RUN" if stopped else "Switch to STOP"
			effect = ("Requests a restart on lane %d." if stopped else "Stops the pinsetter on lane %d.") % int(view["lane_number"])
		OperatorControls.MECHANIC_STOP:
			var stopped: bool = bool(lane.safety_flags()["mechanic_stop_switch_off"])
			state = "STOP" if stopped else "RUN"
			action = "Switch to RUN" if stopped else "Switch to STOP"
			effect = "Releases the rear stop. Use STOP/RUN to restart." if stopped else "Stops lane 1 from the rear of the machine."
		OperatorControls.RESET, OperatorControls.PARTNER_RESET:
			var index: int = LaneController.PARTNER if id == OperatorControls.PARTNER_RESET else LaneController.PLAYABLE
			var view: Dictionary = lane.lane_view(index)
			state = str(view["displayed_code"]) if bool(view["nexgen_powered"]) else "NO POWER"
			action = "Press RESET"
			effect = "Clears the display on lane %d. Mechanical faults remain." % int(view["lane_number"])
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
	var title: String = ComponentRegistry.display_name(id)
	if not state.is_empty():
		title += "    ·    " + state
	return {"title": title, "action": action, "effect": effect, "lockout": lockout}


## The mechanic's controls, one line (keyboard and mouse; the controller has the same actions).
static func controls_help() -> String:
	var parts: PackedStringArray = PackedStringArray([
		"%s%s%s%s move" % [key_name(&"move_forward"), key_name(&"move_left"), key_name(&"move_back"), key_name(&"move_right")],
		"%s jump / climb" % key_name(&"jump"),
		"%s (hold) sprint" % key_name(&"sprint"),
		"%s (hold) crouch" % key_name(&"crouch"),
		"%s crawl (from a crouch)" % key_name(&"crawl"),
		"%s flashlight" % key_name(&"flashlight"),
		"%s / click operate" % key_name(&"operate_machine"),
		"%s power lockout" % key_name(&"toggle_lockout"),
		"%s details" % key_name(&"mechanic_details"),
		"%s select / grab / put down" % key_name(&"interact"),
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
		HandGrab.KIND_PIN:
			return "pin"
		HandGrab.KIND_BALL:
			return "ball"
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
		return "STOP THE PINSETTER FIRST"
	return "STOP THE PINSETTER FIRST\n(%s p.%s)" % [str((source as Dictionary).get("doc_id", "")), str((source as Dictionary).get("page", ""))]


## The HUD's warning in full (the banner's tooltip): the documented step and its citation.
static func stop_first_warning() -> String:
	var step: Dictionary = stop_first_step()
	if step.is_empty():
		return "STOP THE PINSETTER FIRST"
	return "STOP THE PINSETTER FIRST\n%s\n(%s)" % [str(step.get("description", "")), citation(step.get("source"))]
