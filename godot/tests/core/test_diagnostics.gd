extends GutTest
## DiagnosticEngine: the code comes only from sensor readings; suspects, ruled-out and confirmed
## causes come only from what the player observed.

var data: CoreData
var store: ComponentStore
var sensors: SensorModel
var diagnostics: DiagnosticEngine


func before_each() -> void:
	data = CoreTestSupport.data()
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	sensors.recompute()
	diagnostics = DiagnosticEngine.new(data)


func _raise_j1() -> void:
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	sensors.recompute()
	assert_eq(diagnostics.refresh(store, &"running"), "J1")


func test_code_is_derived_only_from_sensor_readings() -> void:
	store.set_field(&"table.swing_shaft", &"obstruction", "pin")
	assert_eq(diagnostics.derive_code(store), "", "root condition changed, readings not recomputed yet")
	sensors.recompute()
	assert_eq(diagnostics.derive_code(store), "J1")
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	sensors.recompute()
	assert_eq(diagnostics.derive_code(store), "")
	# A reading reported by the scenes is enough: the code follows the switch, not a fault record.
	sensors.report_switch(&"table.switch_ts1", true)
	assert_eq(diagnostics.derive_code(store), "J1")
	sensors.report_switch(&"table.switch_ts1", false)
	sensors.report_switch(&"tower.switch_ts2", true)
	assert_eq(diagnostics.derive_code(store), "J2", "J2 is derivable from TS2 (p.6-12)")


func test_invalid_states_are_not_derived_as_running_codes() -> void:
	sensors.report_switch(&"table.switch_st", false)
	sensors.report_switch(&"table.switch_a", true)
	sensors.report_switch(&"sweep.switch_g", false)
	sensors.report_switch(&"sweep.switch_sm", false)
	assert_eq(diagnostics.derive_code(store), "", "93's sensor conditions hold, but 90-95 come only from a refused restart")
	assert_eq(diagnostics.derive_invalid_state(store), "93")
	sensors.report_switch(&"sweep.switch_sm", true)
	assert_eq(diagnostics.derive_invalid_state(store), "")


func test_display_follows_derivation_and_latches_when_stopped() -> void:
	watch_signals(diagnostics)
	assert_eq(diagnostics.refresh(store, &"running"), "")
	assert_eq(diagnostics.displayed_code, "")
	_raise_j1()
	assert_false(diagnostics.has_signal("fault_raised"), "the facade emits fault_raised after the CPU stop")
	assert_signal_emitted_with_parameters(diagnostics, "display_changed", ["J1"])
	assert_eq(diagnostics.refresh(store, &"stopped_fault"), "", "no raise while stopped")
	assert_eq(diagnostics.displayed_code, "J1")
	store.set_field(&"table.swing_shaft", &"obstruction", "none")
	sensors.recompute()
	diagnostics.refresh(store, &"clearing")
	assert_eq(diagnostics.displayed_code, "J1", "held until the next restart")
	assert_eq(diagnostics.derived_code, "")
	diagnostics.refresh(store, &"invalid_3")
	assert_eq(diagnostics.displayed_code, "93", "an invalid state shows its code")
	diagnostics.refresh(store, &"running")
	assert_eq(diagnostics.displayed_code, "")


func test_no_fault_raised_outside_raising_states() -> void:
	store.set_field(&"table.swing_shaft", &"obstruction", "tool")
	sensors.recompute()
	assert_eq(diagnostics.refresh(store, &"stopped_by_operator"), "", "nothing raised while stopped")
	assert_eq(diagnostics.case_number, 0, "no case opened while stopped")
	assert_eq(diagnostics.refresh(store, &"machine_cycling_diagnostics"), "J1")


func test_suspects_are_all_documented_causes() -> void:
	_raise_j1()
	assert_eq(diagnostics.case_code, "J1")
	assert_true(diagnostics.is_case_open())
	var ids: PackedStringArray = PackedStringArray()
	for suspect: Dictionary in diagnostics.suspected_causes:
		ids.append(str(suspect["cause_id"]))
		assert_eq(suspect["code"], "J1")
	assert_eq(ids, PackedStringArray(["foreign_object", "ts1_adjust", "ts1_short"]))
	assert_eq((diagnostics.suspected_causes[0] as Dictionary)["component_ids"], ["table.assembly", "table.swing_shaft"])
	assert_true(diagnostics.confirmed_root_cause.is_empty())


func test_rule_out_and_confirm() -> void:
	_raise_j1()
	diagnostics.record_inspection(&"table.ts1_mechanism", &"inspect", {"mechanical_condition": "ok"})
	assert_eq(diagnostics.ruled_out_causes, PackedStringArray(["ts1_adjust"]))
	diagnostics.record_inspection(&"table.switch_ts1", &"measure", {"electrical_condition": "ok"})
	assert_false(diagnostics.ruled_out_causes.has("ts1_short"), "the wiring variant is still possible")
	diagnostics.record_inspection(&"wiring.switch_ts1", &"measure", {"electrical_condition": "ok"})
	assert_true(diagnostics.ruled_out_causes.has("ts1_short"))
	assert_eq(diagnostics.suspected_causes.size(), 1)
	assert_true(diagnostics.confirmed_root_cause.is_empty(), "elimination alone does not confirm")
	diagnostics.record_inspection(&"table.swing_shaft", &"inspect", {"obstruction": "pin", "position": ""})
	assert_eq(diagnostics.confirmed_root_cause, {"code": "J1", "cause_id": "foreign_object"})
	assert_eq(diagnostics.completed_inspections.size(), 4)
	# A later observation after the repair does not revoke the confirmation.
	diagnostics.record_inspection(&"table.swing_shaft", &"inspect", {"obstruction": "none"})
	assert_eq(diagnostics.confirmed_root_cause, {"code": "J1", "cause_id": "foreign_object"})
	assert_false(diagnostics.ruled_out_causes.has("foreign_object"))


func test_irrelevant_observation_changes_nothing() -> void:
	_raise_j1()
	diagnostics.record_inspection(&"sweep.drive_belt", &"inspect", {"mechanical_condition": "ok"})
	assert_eq(diagnostics.suspected_causes.size(), 3)
	assert_true(diagnostics.confirmed_root_cause.is_empty())


func test_visible_and_hidden_state_are_separate() -> void:
	_raise_j1()
	diagnostics.set_actual_fault(ActiveFault.new("J1", "foreign_object", 0, [{"component_id": "table.swing_shaft", "field": "obstruction", "value": "pin"}]))
	var visible: Dictionary = diagnostics.visible_state()
	assert_false(visible.has("actual_fault"))
	assert_false(visible.has("affected_components"))
	assert_eq(visible["displayed_code"], "J1")
	var hidden: Dictionary = diagnostics.hidden_state()
	assert_eq((hidden["actual_fault"] as Dictionary)["cause_id"], "foreign_object")
	assert_eq(hidden["affected_components"], ["table.swing_shaft"])


func test_no_code_is_displayed_directly_through_the_facade() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(5)
	# The scenes report TS1 made while running: the CPU derives J1 and stops, no fault record needed.
	sim.handle_event(&"switch_changed", {"component_id": &"table.switch_ts1", "closed": true})
	assert_eq(sim.displayed_code(), "J1")
	assert_eq(sim.state(), &"stopped_fault")
	assert_null(sim.diagnostics.actual_fault)
	assert_eq(sim.faults.active_faults.size(), 0)
	for method: Dictionary in sim.get_method_list():
		assert_false(str(method["name"]).begins_with("set_display"), "no display setter on the facade")
	for method: Dictionary in sim.diagnostics.get_method_list():
		assert_ne(str(method["name"]), "set_displayed_code")
