extends RefCounted
## The causes Mechanic Training offers for a code, one button each, in the order of the
## manual's cause list. Every one of them has a repair that the tests play to the end.
## RANDOM draws one of them at the start and never tells which.
const RANDOM := "random"

## What the player reads on the buttons. The ids are FaultEffects variants. The families
## 01-10, 50-59 and 90-95 share the part after their number.
const LABELS := {
	"pin_in_table": "Pin in the table",
	"broken_part_in_table": "Broken part in the table",
	"tool_in_table": "Tool in the table",
	"ts1_mechanism_out_of_adjustment": "TS1 out of adjustment",
	"ts1_switch_shorted": "TS1 switch shorted",
	"ts1_wiring_shorted": "TS1 wiring shorted",
	"pin_wedged": "Pin above the table",
	"broken_part_wedged": "Broken part above the table",
	"tool_wedged": "Tool above the table",
	"table_height_wrong": "Table height wrong",
	"angle_1_wrong": "Angle 1 wrong",
	"angle_2_wrong": "Angle 2 wrong",
	"ts2_spring_tension_wrong": "TS2 spring tension wrong",
	"ts2_wiring_shorted": "TS2 wiring shorted",
	"pin_jam_at_shark_guides": "Pin at the shark guides",
	"pins_hold_solenoid_linkage": "Pins hold the white arm up",
	"pin_count_switch_stuck_closed": "Pin count switch stuck",
	"pin_count_wiring_shorted": "Pin count wiring shorted",
	"cpu_pcb_defective": "CPU board defective",
	"flipped_shovel": "Flipped shovel",
	"pin_at_bottom": "Pin stuck underneath",
	"pin_at_top_bracket": "Pin caught at the top",
	"transport_bind": "Transport drive binds",
	"distributor_motor_open_circuit": "Distributor motor dead",
	"distributor_motor_broken": "Distributor motor broken",
	"belt_loose": "Drive belt loose",
	"distributor_jam": "Pin stuck at the station",
	"pinholder_switch": "Holder switch broken",
	"pinholder_solenoid": "Holder solenoid dead",
	"detector_plate": "Detector plate not level",
	"position_check": "Sweep out of position",
	"sm_switch": "SM switch broken",
	"gs_p0_pin_off_spot": "Pin off its spot",
	"gs_p0_oor_switch": "OOR switch broken",
	"gs_p0_oor_wiring": "OOR wiring broken",
	"gs_60_table_motor": "Table motor dead",
	"gs_60_wiring": "A switch wiring shorted",
	"gs_60_switch": "A switch shorted",
	"gs_61_switch_shorted": "B switch shorted",
	"gs_61_wiring_shorted": "B switch wiring shorted",
	"gs_62_switch_shorted": "C switch shorted",
	"gs_62_wiring_shorted": "C switch wiring shorted",
	"gs_63_switch_shorted": "D switch shorted",
	"gs_63_wiring_shorted": "D switch wiring shorted",
	"gs_64_sweep_motor": "Sweep motor dead",
	"gs_64_motor_unplugged": "Sweep motor unplugged",
	"gs_64_motor_wiring": "Sweep motor wiring broken",
	"gs_64_switch_shorted": "SM switch shorted",
	"gs_64_wiring_shorted": "SM switch wiring shorted",
	"gs_65_switch_shorted": "G switch shorted",
	"gs_65_wiring_shorted": "G switch wiring shorted",
	"gs_66_solenoid": "Tong solenoid dead",
	"gs_66_switch_or_wiring": "ST switch shorted",
	"gs_66_wiring_shorted": "ST switch wiring shorted",
	"gs_67_switch": "OOR switch shorted",
	"gs_67_wiring": "OOR wiring shorted",
	"gs_70_switch": "A switch broken",
	"gs_70_wiring": "A switch wiring broken",
	"gs_71_switch": "B switch broken",
	"gs_71_wiring": "B switch wiring broken",
	"gs_72_switch": "C switch broken",
	"gs_73_switch": "D switch broken",
	"gs_73_wiring": "D switch wiring broken",
	"gs_74_switch": "SM switch broken",
	"gs_75_obstruction": "Pin under the sweep",
	"gs_75_ball": "Ball under the sweep",
	"gs_75_solenoid": "Release solenoid dead",
	"gs_75_release_wiring": "Solenoid wiring broken",
	"gs_75_switch_wiring": "G switch wiring broken",
	"gs_76_switch": "ST switch broken",
	"gs_76_switch_unplugged": "ST switch unplugged",
	"gs_76_wiring": "ST switch wiring broken",
	"as_cable_disconnected": "AS cable unplugged",
	"as_cable_broken": "AS cable broken",
}
## Real balls and pins stop the accelerator of a lane pair, so these are staged on the
## ball return (GameSession.start's target). The two cable causes are ordinary variants.
const BA := {
	"ball_lane_01": ["Ball stuck, lane 01", "A ball stalls the accelerator on its way back to lane 01."],
	"ball_lane_02": ["Ball stuck, lane 02", "A ball stalls the accelerator on its way back to lane 02."],
	"ball_both_lanes": ["Ball stuck, both lanes", "A ball stalls the accelerator where both lanes share it."],
	"ball_behind_pin": ["Ball blocked by a pin", "A pin traps a ball in the accelerator."],
	"two_balls": ["Two balls stuck", "Two balls stall the accelerator. Drag the newest one through the open mini door first."],
}


## The choices for `code` in the order of the buttons, without RANDOM.
static func ids(code: String) -> PackedStringArray:
	var result := PackedStringArray()
	if code == "BA":
		result.append_array(BA.keys())
		result.append_array(FaultEffects.variant_ids(code, "as_cable"))
		return result
	for cause: Dictionary in Config.core_data().error_codes.get(code, {}).get("causes", []):
		result.append_array(FaultEffects.variant_ids(code, cause.cause_id, true))
	return result


static func has(code: String, id: String) -> bool:
	return id == RANDOM or ids(code).has(id)


static func draw(code: String, from: RandomNumberGenerator) -> String:
	var all := ids(code)
	return all[from.randi_range(0, all.size() - 1)]


static func label(code: String, id: String) -> String:
	if id == RANDOM:
		return "Random"
	if BA.has(id):
		return BA[id][0]
	return LABELS[id.substr(6) if _is_family(code) and id.begins_with("gs_") else id]


## The session line and the save list. Nothing is added for a game saved before the buttons.
static func title(code: String, id: String) -> String:
	if id.is_empty():
		return code
	return "%s · %s" % [code, "Random cause" if id == RANDOM else label(code, id)]


## What the chosen cause is and where the manual lists it.
static func note(code: String, id: String) -> String:
	if id == RANDOM:
		return "Each start draws one of these causes. Find out which one it is." if ids(code).size() > 1 else "The game has one cause for this code so far."
	var cause_id := "stuck_object"
	var text := ""
	if BA.has(id):
		text = BA[id][1]
	else:
		var found := FaultEffects.find_variant(code, id)
		cause_id = found.cause_id
		match FaultEffects.variant_note(code, cause_id, found.variant_index).get("source_tag"):
			"gameplay_assumption": text = " How the part fails is the game's choice."
			"field_experience": text = " Where the pin sits is field experience, not from the manual."
	for cause: Dictionary in Config.core_data().error_codes[code].causes:
		if cause.cause_id != cause_id:
			continue
		if not BA.has(id):
			var described: String = cause.description
			for variant: Dictionary in cause.get("variants", []):
				if variant.variant_id == id:
					described = variant.description
			# Some descriptions name the component for the developers.
			text = described.get_slice(" (obstruction on", 0).trim_suffix(".") + "." + text
		# The manual prints the G switch of 65 on a line of its own, without a number.
		var place := "the line below cause (%d)" if code == "65" and cause_id == "switch_shorted" else "cause (%d)"
		return "%s Troubleshooting manual, page %s, %s." % [text, FaultEffects.source_of(code, cause_id).page, place % cause.manual_items[0]]
	return text


## GameSession.start's BA target for one of the staged choices, or -1 for a cable cause.
static func ba_target(id: String) -> int:
	return BA.keys().find(id) + 1 if BA.has(id) else -1


## The choice behind a target, for saves from before the buttons. 0 was the random exercise.
static func of_ba_target(target: int) -> String:
	return RANDOM if target == 0 else BA.keys()[target - 1]


static func _is_family(code: String) -> bool:
	return NexgenCycle.is_load(code) or NexgenCycle.is_detector_test(code) or NexgenCycle.is_interruption(code)
