extends GutTest

const Pages := preload("res://scripts/ui/repair_pages.gd")
const Shelf := preload("res://scripts/mechanics/spare_shelf.gd")


func _steps(code: String) -> String:
	return " ".join(Pages.page(code).steps)


func test_every_playable_code_and_pf_have_a_complete_page() -> void:
	var codes := FaultEffects.supported_codes()
	assert_eq(codes.size(), 47)
	codes.append("PF")
	for code: String in codes:
		var guide := Pages.page(code)
		for field: String in ["title", "meaning", "check"]:
			assert_false(str(guide.get(field, "")).strip_edges().is_empty(), "%s %s" % [code, field])
		var steps: Variant = guide.get("steps")
		assert_true(steps is PackedStringArray, code)
		if steps is PackedStringArray:
			assert_gte(steps.size(), 2, code)
			for step: String in steps:
				assert_false(step.strip_edges().is_empty(), code)
			assert_string_contains(" ".join(steps), "[R]" if code == "PF" else "[E]")
	for invalid: String in ["", "00", "1", "+1", "001", "49", "68", "69", "77", "96", "PO", "J3", "JAM"]:
		assert_eq(Pages.page(invalid), {}, invalid)


func test_pages_follow_the_simulators_station_and_detector_numbering() -> void:
	for n: int in range(1, 11):
		var load_code := "%02d" % n
		var test_code := str(50 + n % 10)
		assert_string_contains(_steps(load_code), "station %d " % n)
		assert_string_contains(_steps(load_code), "[Q]")
		assert_string_contains(_steps(test_code), "plate %d." % n)
		assert_string_contains(_steps(test_code), "[F] → adjust")


func test_ba_guide_covers_both_orders_of_balls_and_pins() -> void:
	var steps := _steps("BA")
	assert_string_contains(steps, "balls in front of a pin")
	assert_string_contains(steps, "pin is in front")
	assert_false(steps.contains("newest ball first"))


func test_spares_and_meter_readings_match_the_repair_data() -> void:
	var listed := {}
	for code: String in FaultEffects.supported_codes():
		var steps := _steps(code)
		for procedure: Dictionary in Config.core_data().procedures[code]:
			for step: Dictionary in procedure.steps:
				var id := StringName(step.target_component_id)
				var label := "%s %s" % [code, id]
				if step.interaction_type == "connect":
					assert_true(steps.to_lower().contains("connect"), label)
				if step.interaction_type != "replace":
					continue
				var bin := Shelf.slot_name(id)
				if bin.is_empty():
					# Leads, motors, solenoids and holder parts come without a bin. The page has to name them.
					assert_true(steps.contains(_plain_name(id)), label)
				else:
					listed[id] = true
					assert_true(steps.contains("bin %s (%s)" % [bin, Shelf.part_name(id)]), label)
				if code.is_valid_int():
					assert_true(steps.contains(step.precondition.value), label)
					assert_true(steps.contains("ohmmeter"), label)
					assert_true(steps.contains("measure"), label)
		if code.is_valid_int() and int(code) / 10 in [6, 7] and code != "75":
			assert_eq(Pages.page(code).title, Shelf.part_name(NexgenCycle.CONTACTS[int(code) % 10]), code)
	assert_eq(listed.size(), Shelf.STOCK.size())


func _plain_name(id: StringName) -> String:
	var part := String(id).get_slice(".", 1)
	if part.begins_with("pinholder_"):
		return "Pin holder %s %d" % [part.trim_prefix("pinholder_"), int(String(id).get_slice(".", 2))]
	for word: String in ["motor", "solenoid"]:
		if part.contains(word) and not String(id).begins_with("wiring."):
			return word
	return "wiring"


func test_hidden_parts_and_special_restarts_are_explained() -> void:
	for code: String in ["60", "70"]:
		assert_string_contains(_steps(code), "Mounted parts")
	for cue: String in ["front catwalk", "Mounted parts → G switch", "Equip ohmmeter", "Measure", "short circuit", "Replace"]:
		assert_string_contains(_steps("65"), cue)
	assert_string_contains(Pages.page("65").check, "SET or RESET")
	assert_string_contains(_steps("75"), "lift")
	assert_string_contains(_steps("P0"), "standing")
	assert_string_contains(_steps("EJ"), "refit")
	assert_string_contains(_steps("EL"), "Nexgen cover")
	assert_string_contains(_steps("J1"), "pin 7")
	assert_string_contains(_steps("J2"), "above")
	assert_string_contains(_steps("BA"), "five seconds")
	assert_string_contains(_steps("PF"), "STOP")
	assert_string_contains(_steps("PF"), "SET or RESET")
	var poses := {}
	for n: int in range(90, 96):
		poses[Pages.page(str(n)).meaning] = true
		assert_string_contains(_steps(str(n)), "sweep assembly")
	assert_eq(poses.size(), 6)
