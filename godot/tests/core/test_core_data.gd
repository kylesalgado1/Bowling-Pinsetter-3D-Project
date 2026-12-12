extends GutTest
## CoreData loads every data file the core needs, through the one data root.

var data: CoreData


func before_all() -> void:
	data = CoreData.load_from(CoreData.default_root())


func test_loads_without_errors() -> void:
	assert_true(data.ok, "load errors: %s" % ", ".join(data.errors))
	assert_eq(data.errors.size(), 0)
	assert_eq(data.root, "res://data")


func test_codes_are_strings_in_data_order() -> void:
	assert_eq(data.code_order.size(), data.error_codes.size())
	assert_eq(data.code_order[0], "01")
	for code: String in data.code_order:
		assert_true(data.error_codes.has(code), code)
		var entry: Dictionary = data.error_codes[code]
		assert_true(entry["code"] is String, "code %s is a String" % code)
	assert_true(data.error_codes.has("J1"))
	assert_true(data.error_codes.has("01"), "leading zero survives")


func test_components_indexed_by_id() -> void:
	assert_true(data.components.has("table.switch_ts1"))
	assert_true(data.components.has("wiring.switch_ts1"))
	var entry: Dictionary = data.components["wiring.switch_ts1"]
	assert_eq(str(entry["parent_id"]), "table.switch_ts1")


func test_procedures_for_j1() -> void:
	assert_true(data.procedures.has("J1"))
	var procedures: Array = data.procedures["J1"]
	var ids: PackedStringArray = PackedStringArray()
	for procedure: Dictionary in procedures:
		ids.append(str(procedure["procedure_id"]))
	assert_eq(ids, PackedStringArray(["j1_foreign_object", "j1_ts1_adjust", "j1_ts1_short"]))


func test_procedures_for_j2() -> void:
	assert_true(data.procedures.has("J2"))
	var ids: PackedStringArray = PackedStringArray()
	for procedure: Dictionary in data.procedures["J2"]:
		ids.append(str(procedure["procedure_id"]))
	assert_eq(ids, PackedStringArray(["j2_wedged_object", "j2_table_height", "j2_ts2_spring", "j2_wiring"]))


func test_machine_probabilities_and_schema_enums() -> void:
	assert_true((data.machine.get("transitions") as Array).size() > 0)
	assert_true(data.probabilities.has("base_probabilities"))
	assert_true(data.interaction_types.has("clear_obstruction"))
	assert_true(data.interaction_types.has("measure"))
	assert_eq(data.doc_ids, PackedStringArray(["GS-TS-47-902739-000", "bb_osm_47_902735_000", "bb_parts_47_902712_000", "bb_om_47_902005_gbr"]))


func test_missing_root_reports_errors() -> void:
	var missing: CoreData = CoreData.load_from("res://no_such_data_root")
	assert_false(missing.ok)
	assert_gt(missing.errors.size(), 0)
