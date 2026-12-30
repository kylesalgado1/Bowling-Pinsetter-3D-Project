extends GutTest
## MachineStateMachine: every data transition reachable through its event and payload, the restart
## guard, Table 6-2 invalid states and return home, reset self-loop, diagnostics enter/leave.

var data: CoreData
var store: ComponentStore
var sensors: SensorModel
var safety: SafetyState
var sm: MachineStateMachine
var taken: PackedStringArray


func before_each() -> void:
	data = CoreTestSupport.data()
	store = ComponentStore.new(data.components)
	sensors = SensorModel.new(store)
	sensors.recompute()
	safety = SafetyState.new()
	sm = MachineStateMachine.new(data)
	taken = PackedStringArray()


func _handle(event: StringName, payload: Dictionary = {}) -> bool:
	var moved: bool = sm.handle(event, payload, store, safety)
	if moved:
		taken.append(str(sm.last_transition["transition_id"]))
	return moved


func _stop_run(run: bool) -> bool:
	safety.set_flag(SafetyState.FLAG_STOP_RUN_AT_STOP, not run)
	return _handle(&"stop_run_changed", {"run": run})


func _rear(on: bool) -> bool:
	safety.set_flag(SafetyState.FLAG_MECHANIC_STOP_SWITCH_OFF, not on)
	return _handle(&"mechanic_stop_switch_changed", {"on": on})


## Sets ST, A, G, SM readings through SensorModel (the only writer of readings).
func _switches(st: bool, a: bool, g: bool, sm_made: bool) -> void:
	sensors.report_switch(&"table.switch_st", st)
	sensors.report_switch(&"table.switch_a", a)
	sensors.report_switch(&"sweep.switch_g", g)
	sensors.report_switch(&"sweep.switch_sm", sm_made)


func _home() -> void:
	_switches(false, true, false, true)


func test_cpu_stop_and_clearing_and_restart() -> void:
	watch_signals(sm)
	assert_eq(sm.state, &"running")
	assert_true(_handle(&"fault_raised", {"code": "J1"}))
	assert_eq(sm.state, &"stopped_fault")
	assert_eq(sm.last_transition["transition_id"], "cpu_stop")
	assert_eq((sm.last_transition["source"] as Dictionary)["page"], "6-3")
	assert_signal_emitted_with_parameters(sm, "machine_state_changed", [&"running", &"stopped_fault"])
	assert_true(_stop_run(false))
	assert_eq(sm.last_transition["transition_id"], "begin_clearing_front")
	assert_eq(sm.state, &"clearing")
	assert_true(_stop_run(true))
	assert_eq(sm.last_transition["transition_id"], "restart")
	assert_eq(sm.state, &"running")
	assert_eq((sm.last_transition["source"] as Dictionary)["page"], "6-6")


func test_rear_stop_paths() -> void:
	assert_true(_rear(false))
	assert_eq(sm.last_transition["transition_id"], "operator_stop_rear")
	assert_eq(sm.state, &"stopped_by_operator")
	assert_false(_rear(true), "turning the rear switch back on does nothing by itself")
	assert_eq(sm.state, &"stopped_by_operator")
	assert_true(_stop_run(true), "STOP/RUN to RUN restarts even if it was already at RUN")
	assert_eq(sm.last_transition["transition_id"], "restart_from_operator_stop")
	_handle(&"fault_raised")
	assert_true(_rear(false))
	assert_eq(sm.last_transition["transition_id"], "begin_clearing_rear")
	assert_eq(sm.state, &"clearing")


func test_front_operator_stop() -> void:
	assert_true(_stop_run(false))
	assert_eq(sm.last_transition["transition_id"], "operator_stop_front")
	assert_false(_stop_run(false), "already stopped")


func test_restart_needs_rear_switch_on() -> void:
	_handle(&"fault_raised")
	_rear(false)
	assert_false(_stop_run(true))
	assert_eq(sm.state, &"clearing")
	assert_string_contains(sm.last_refusal_reason, "p.6-14")


func test_guard_refusal_without_invalid_match_stays_put() -> void:
	_handle(&"fault_raised")
	_stop_run(false)
	# A open but SM closed: the guard fails and no Table 6-2 row matches (every row has SM open).
	_switches(false, false, false, true)
	assert_false(_stop_run(true))
	assert_eq(sm.state, &"clearing")
	assert_string_contains(sm.last_refusal_reason, "6-6")


func test_every_invalid_state_and_return_home() -> void:
	var rows: Array = [
		[true, true, false, false], [true, false, false, false], [true, false, true, false],
		[false, true, false, false], [false, false, false, false], [false, false, true, false],
	]
	for n: int in rows.size():
		var row: Array = rows[n]
		_handle(&"fault_raised")
		_stop_run(false)
		assert_eq(sm.state, &"clearing")
		_switches(row[0], row[1], row[2], row[3])
		assert_true(_stop_run(true), "row %d" % n)
		assert_eq(sm.state, StringName("invalid_%d" % n))
		assert_eq(sm.last_transition["transition_id"], "restart_refused_%d" % n)
		assert_eq(sm.matching_invalid_state(store), StringName("invalid_%d" % n))
		# A switch change that keeps the row's signature does not leave the invalid state.
		sensors.report_switch(&"switch_cluster.switch_b", true)
		assert_false(_handle(&"switch_changed", {"component_id": &"switch_cluster.switch_b", "closed": true}))
		# p.6-6 step 6 / p.6-12: moving the sweep fully forward (SM made) returns home.
		sensors.report_switch(&"sweep.switch_sm", true)
		assert_true(_handle(&"switch_changed", {"component_id": &"sweep.switch_sm", "closed": true}))
		assert_eq(sm.last_transition["transition_id"], "return_home_%d" % n)
		assert_eq(sm.state, &"clearing")
		_home()
		assert_true(_stop_run(true))
		assert_eq(sm.state, &"running")


func test_controller_reset_is_a_silent_self_loop() -> void:
	_handle(&"fault_raised")
	watch_signals(sm)
	assert_true(_handle(&"controller_reset"))
	assert_eq(sm.state, &"stopped_fault")
	assert_eq(sm.last_transition["transition_id"], "controller_reset")
	assert_eq(sm.last_transition["source"], "gameplay_assumption")
	assert_signal_not_emitted(sm, "machine_state_changed")
	assert_false(MachineStateMachine.new(data).handle(&"controller_reset", {}, store, safety), "no reset transition while running")


func test_diagnostics_enter_detect_leave() -> void:
	_stop_run(false)
	assert_true(_handle(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true}))
	assert_eq(sm.state, &"machine_cycling_diagnostics")
	assert_eq(sm.last_transition["transition_id"], "enter_diagnostics")
	assert_eq(sm.last_transition["source"]["page"], "3-29")
	assert_true(_handle(&"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": false}))
	assert_eq(sm.last_transition["transition_id"], "leave_diagnostics")
	assert_eq(sm.state, &"stopped_by_operator")
	_handle(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_true(_handle(&"fault_raised", {"code": "50"}))
	assert_eq(sm.last_transition["transition_id"], "diagnostics_detect_stop")
	assert_eq((sm.last_transition["source"] as Dictionary)["page"], "6-9")
	assert_eq(sm.state, &"stopped_fault")


## GS-X Safety Power Controller (docs/adr/0006): losing the Nexgen power from every state goes to
## powered_off (display blank), restoring it shows PF (power_failure), and RUN after STOP clears it
## with the restart guard.
func test_power_lost_from_every_state_and_pf_cleared() -> void:
	for state: Dictionary in data.machine["states"]:
		var id: String = str(state["state_id"])
		if id == MachineStateMachine.STATE_POWERED_OFF or ["waiting_for_ball", "ready_to_sweep", "table_lowered", "table_home"].has(id):
			continue
		sm.state = StringName(id)
		assert_true(_handle(&"nexgen_power_changed", {"on": false}), "power lost from %s" % id)
		assert_eq(sm.state, &"powered_off")
		assert_eq(sm.last_transition["transition_id"], "power_lost_%s" % id)
	assert_false(_handle(&"nexgen_power_changed", {"on": false}), "already without power")
	assert_false(_stop_run(true), "no restart without Nexgen power")
	assert_string_contains(sm.last_refusal_reason, "Safety Power Controller")
	assert_true(_handle(&"nexgen_power_changed", {"on": true}))
	assert_eq(sm.state, &"power_failure")
	assert_eq(sm.last_transition["transition_id"], "power_restored")
	_switches(false, false, false, true)
	assert_false(_stop_run(true), "the restart guard holds for PF too (A not made)")
	_home()
	assert_true(_stop_run(true))
	assert_eq(sm.state, &"running")
	assert_eq(sm.last_transition["transition_id"], "clear_power_failure")


func test_validated_practice_step_allows_restart_without_moving_a_switch() -> void:
	assert_true(_handle(&"fault_raised", {"code": "75"}))
	assert_false(_handle(&"component_interacted", {}))
	assert_true(_handle(&"component_interacted", {"practice_repair": true}))
	assert_eq(sm.state, &"clearing")
	assert_false(safety.is_isolated())
	assert_true(_stop_run(true))
	assert_eq(sm.state, &"running")


func test_j1_recheck_still_requires_the_start_key_and_home_contacts() -> void:
	assert_true(_handle(&"fault_raised", {"code": "J1"}))
	assert_false(_stop_run(true), "a plain RUN command cannot clear a fault")
	var retry := {"run": true, "retry_j1": true}
	sensors.report_switch(&"table.switch_ts1", true)
	assert_false(_handle(&"stop_run_changed", retry))
	sensors.report_switch(&"table.switch_ts1", false)
	_switches(false, false, false, true)
	assert_false(_handle(&"stop_run_changed", retry))
	_switches(false, true, false, false)
	assert_false(_handle(&"stop_run_changed", retry))
	_home()
	assert_true(_handle(&"stop_run_changed", retry))
	assert_eq(sm.last_transition["transition_id"], "retry_j1")
	assert_eq(sm.state, &"running")


func test_ba_start_key_requires_the_table_and_sweep_at_home() -> void:
	assert_true(_handle(&"fault_raised", {"code": "BA"}))
	assert_false(_stop_run(true))
	var retry := {"run": true, "retry_ba": true}
	_switches(false, false, false, true)
	assert_false(_handle(&"stop_run_changed", retry))
	_switches(false, true, false, false)
	assert_false(_handle(&"stop_run_changed", retry))
	_home()
	assert_true(_handle(&"stop_run_changed", retry))
	assert_eq(sm.state, &"running")
	assert_eq(sm.last_transition["transition_id"], "retry_fault")


func test_no_transitions_between_running_phases() -> void:
	for t: Dictionary in data.machine["transitions"]:
		for phase: String in ["waiting_for_ball", "ready_to_sweep", "table_lowered", "table_home"]:
			assert_ne(str(t["from"]), phase)
			assert_ne(str(t["to"]), phase)


func test_every_transition_in_data_is_reachable() -> void:
	var all_taken: PackedStringArray = PackedStringArray()
	var scenarios: Array[Callable] = [
		test_cpu_stop_and_clearing_and_restart, test_rear_stop_paths, test_front_operator_stop,
		test_every_invalid_state_and_return_home, test_controller_reset_is_a_silent_self_loop,
		test_diagnostics_enter_detect_leave, test_power_lost_from_every_state_and_pf_cleared,
		test_validated_practice_step_allows_restart_without_moving_a_switch,
		test_j1_recheck_still_requires_the_start_key_and_home_contacts,
		test_ba_start_key_requires_the_table_and_sweep_at_home,
	]
	for scenario: Callable in scenarios:
		before_each()
		scenario.call()
		all_taken.append_array(taken)
	for id: String in sm.transition_ids():
		assert_true(all_taken.has(id), "transition %s reached" % id)
	assert_eq(sm.transition_ids().size(), 40, "23 Section 6 transitions + 14 power transitions + practice repair, J1 and BA retries")


func test_facade_keeps_diagnostic_mode_in_step_with_the_state() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(sim.state(), &"running", "diagnostics are entered only from stopped_by_operator")
	assert_false(sim.safety.diagnostic_mode)
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(sim.state(), &"machine_cycling_diagnostics")
	assert_true(sim.safety.diagnostic_mode)
	assert_true(sim.safety.enable_50_err)
	# J1 is not eligible in diagnostics (eligible_states: running), so nothing is drawn here.
	sim.handle_event(&"ball_detected")
	assert_eq(sim.state(), &"machine_cycling_diagnostics")
	# A switch that derives a code while cycling stops the machine (diagnostics_detect_stop).
	sim.handle_event(&"switch_changed", {"component_id": &"tower.switch_ts2", "closed": true})
	assert_eq(sim.state(), &"stopped_fault")
	assert_eq(sim.state_machine.last_transition["transition_id"], "diagnostics_detect_stop")
	assert_eq(sim.displayed_code(), "J2")
	assert_false(sim.safety.diagnostic_mode, "left diagnostics with the stop")


func test_facade_passes_enable_50_err_through() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	CoreTestSupport.isolate_front(sim)
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": false})
	assert_eq(sim.state(), &"machine_cycling_diagnostics")
	assert_true(sim.safety.diagnostic_mode)
	assert_false(sim.safety.enable_50_err, "Enable 50 Err = N (p.6-9)")
	var reasons: PackedStringArray = sim.faults.eligibility_reasons("50", sim.state(), PackedStringArray(), sim.store, sim.safety)
	assert_true(reasons.has(FaultEngine.REASON_DIAGNOSTIC_ONLY))
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"off", "enable_50_err": true})
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_true(sim.safety.enable_50_err)
	reasons = sim.faults.eligibility_reasons("50", sim.state(), PackedStringArray(), sim.store, sim.safety)
	assert_false(reasons.has(FaultEngine.REASON_DIAGNOSTIC_ONLY))


func test_diagnostics_need_the_rear_stop_switch_on() -> void:
	var sim: LaneSimulation = CoreTestSupport.new_sim(1)
	CoreTestSupport.isolate_rear(sim)
	assert_eq(sim.state(), &"stopped_by_operator")
	sim.handle_event(&"diagnostic_mode_changed", {"mode": &"machine_cycling", "enable_50_err": true})
	assert_eq(sim.state(), &"stopped_by_operator", "the pinsetter does not turn on with the rear switch off")
	assert_false(sim.safety.diagnostic_mode)
	assert_string_contains(sim.state_machine.last_refusal_reason, "p.3-29")
	assert_true(sim.safety.is_isolated())
