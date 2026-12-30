extends GutTest

const AS_LEAD := &"ball_accelerator.as_cable"
const P1 := &"nexgen.connector_p1"
const P23 := &"nexgen.connector_p23"
const EC := &"elevator.switch_ec"
const B := &"switch_cluster.switch_b"


func _do(pair: LanePair, id: StringName, action: String, side: int = 0) -> void:
	pair.handle_event(side, &"field_service", {"id": String(id), "action": action})
	assert_eq(pair.lane(side).last_event_error, "", action)


func test_as_and_p1_are_series_paths_and_a_new_terminal_cannot_repair_the_cable() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 14, &"sandbox")
	_do(pair, AS_LEAD, "damage")
	_do(pair, AS_LEAD, "break_terminal")
	_do(pair, P1, "unseat")
	assert_eq(pair.displayed_codes(), PackedStringArray(["BA","BA"]))
	pair.set_run_both(false)
	_do(pair, AS_LEAD, "unplug")
	_do(pair, AS_LEAD, "new_terminal")
	_do(pair, AS_LEAD, "connect")
	assert_true(pair.link.has_drive_fault())
	_do(pair, AS_LEAD, "unplug")
	_do(pair, AS_LEAD, "new_wire")
	_do(pair, AS_LEAD, "connect")
	assert_true(pair.link.has_drive_fault(), "P1 remains open")
	_do(pair, P1, "unplug")
	_do(pair, P1, "connect")
	assert_false(pair.link.has_drive_fault())
	assert_true(pair.link.latched)
	pair.advance_time_ms(5000)
	assert_false(pair.link.latched)
	pair.set_run_both(true)
	assert_eq(pair.displayed_codes(), PackedStringArray(["",""]))


func test_p23_breaks_only_the_even_bank_and_ec_observes_the_contact() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 1, &"sandbox")
	_do(pair, P23, "damage", 1)
	assert_eq(pair.lane(0).sensors.reading_for(NexgenCycle.A), "closed")
	assert_eq(pair.lane(1).sensors.reading_for(NexgenCycle.A), "open")
	assert_false(pair.link.has_drive_fault())
	_do(pair, EC, "misalign")
	pair.lane(0).sensors.position_contact(EC, true)
	assert_eq(pair.lane(0).sensors.reading_for(EC), "open")


func test_intermittent_path_replays_every_edge_even_after_clock_compaction() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 13, &"sandbox")
	_do(pair, AS_LEAD, "intermittent")
	assert_false(pair.link.has_drive_fault())
	pair.advance_time_ms(700)
	assert_true(pair.link.has_drive_fault())
	pair.advance_time_ms(700)
	assert_false(pair.link.has_drive_fault())
	assert_true(pair.link.latched)
	var copy := LanePair.new(CoreTestSupport.data(), 13, &"sandbox")
	_do(copy, AS_LEAD, "intermittent")
	copy.advance_time_ms(1400)
	assert_eq(pair.displayed_codes(), copy.displayed_codes())
	var log: Array = JSON.parse_string(JSON.stringify(pair.input_log))
	assert_eq(pair.snapshot(), LanePair.replay(CoreTestSupport.data(),13,&"sandbox",&"running",log).snapshot())


func test_misalignment_and_an_open_lead_both_miss_the_same_cam() -> void:
	for reason: String in ["misalign","damage","break_terminal"]:
		var bank := LanePair.new(CoreTestSupport.data(), 9, &"sandbox")
		_do(bank, B, reason)
		bank.handle_event(0, &"motion_completed", {"component_id": NexgenCycle.TABLE, "action": &"lower_to_set"})
		assert_eq(bank.lane(0).displayed_code(), "71", reason)


func test_an_even_side_open_lead_is_still_accessible_during_an_odd_side_jam() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 17, &"sandbox")
	pair.set_run_both(false)
	pair.lane(0).store.set_field(&"ball_accelerator.assembly", ComponentStore.FIELD_OBSTRUCTION, "ball")
	_do(pair, AS_LEAD, "unplug", 1)
	assert_eq(pair.accelerator_owner(),0)
	assert_eq(pair.as_owner(),1)
	_do(pair, AS_LEAD, "connect", pair.as_owner())
	assert_true(AcceleratorLink.obstructed(pair.lane(0).store))
	assert_false(pair.link.has_drive_fault())


func test_a_shorted_loom_still_reads_closed_with_the_switch_unplugged() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 17, &"sandbox")
	var sim := pair.lane(0)
	var wire := sim.service.wire_id(NexgenCycle.TS1)
	assert_ne(wire,&"")
	sim.store.set_field(wire,ComponentStore.FIELD_ELECTRICAL,"shorted")
	pair.set_run_both(false)
	_do(pair, NexgenCycle.TS1, "unplug")
	assert_eq(sim.sensors.reading_for(NexgenCycle.TS1),"closed")
	_do(pair, NexgenCycle.TS1, "new_wire")
	assert_eq(sim.sensors.reading_for(NexgenCycle.TS1),"open")


func test_ej_with_no_drop_command_cannot_blow_the_release_fuse() -> void:
	var pair := LanePair.new(CoreTestSupport.data(), 13, &"sandbox")
	var id := LaneSimulation.ServiceCircuit.RELEASE
	_do(pair,id,"short_coil")
	_do(pair,EC,"damage")
	pair.advance_time_ms(6100)
	assert_eq(pair.lane(0).displayed_code(),"EJ")
	assert_false(pair.lane(0).service.fuse_open(id))


func test_a_shelf_spare_repairs_the_same_as_lead_without_changing_the_socket() -> void:
	var sim := LaneSimulation.new(CoreTestSupport.data(),14,&"sandbox")
	for action: String in ["damage","break_terminal"]:
		sim.handle_event(&"field_service", {"id":String(AS_LEAD),"action":action})
	assert_eq(sim.displayed_code(),"BA")
	CoreTestSupport.isolate_front(sim)
	assert_true(CoreTestSupport.interact(sim,String(AS_LEAD),"inspect").allowed)
	assert_true(CoreTestSupport.interact(sim,String(AS_LEAD),"replace").validated)
	assert_false(sim.service.has_defect(AS_LEAD,"damage"))
	assert_true(sim.service.has_defect(AS_LEAD,"break_terminal"))
	assert_true(sim.accelerator.has_drive_fault())
