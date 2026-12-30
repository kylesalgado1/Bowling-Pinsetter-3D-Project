extends GutTest
const Station := preload("res://scripts/interaction/field_station.gd")
const Meter := Station.Meter
const Circuit := Station.Circuit
var hall: BowlingCenter
var lanes: LaneController
var hands: InteractionSystem
var player: PlayerController
var menu: ActionMenu
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX,&"beginner",449), "")
	lanes = hall.lane.controller
	lanes.clock_running = false
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM),449)
	player = hall.services.player
	hands = hall.services.interaction
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC),"")
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu


func after_each() -> void:
	UiRoot.find(get_tree()).close_all()
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _at(id: StringName) -> Station:
	assert_true(hands.select(id))
	player.global_position += ComponentRegistry.world_aabb(id).get_center() - player.eye.global_position + Vector3.BACK * 0.25
	var stand := Station.new(hands,id)
	assert_eq(stand.access(),"")
	return stand


func _apply(number: int, id: StringName, action: String) -> void:
	lanes.machine_input(number, Circuit.EVENT, {"id":String(id),"action":action})
	assert_eq(lanes.machine(number).last_event_error,"",action)


func _key(number: int, id: StringName) -> void:
	assert_eq(hall.controls.operate(ComponentRegistry.mounted_id(id,number)),"")


func test_lost_release_and_lost_g_share_75_but_only_one_blade_falls() -> void:
	_apply(1,Circuit.RELEASE,"open_coil")
	_apply(3,NexgenCycle.G,"damage")
	_apply(4,Circuit.RELEASE,"blow")
	for n: int in [1,3,4]:
		assert_eq(lanes.displayed_code(n),"")
		assert_eq(hall.lane.request_set(n),"")
	await wait_physics_frames(155)
	for n: int in [1,3,4]:
		assert_eq(lanes.displayed_code(n),"75")
		assert_eq(lanes.machine(n).sensors.position_closed(NexgenCycle.G),n == 3)
		assert_eq(lanes.sensor_reading(NexgenCycle.G,n),"open")
	_key(4,OperatorControls.STOP_RUN)
	_apply(4,Circuit.RELEASE,"new_fuse")
	_key(4,OperatorControls.STOP_RUN)
	_key(4,OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[3].is_ready,10.0))
	assert_eq(lanes.verification_status(4),&"passed")
	assert_eq(lanes.displayed_code(1),"75")
	assert_eq(lanes.displayed_code(3),"75")


func test_motor_and_wire_readings_follow_real_command_and_persist_when_interrupted() -> void:
	var meter := Meter.new()
	const MOTOR := &"sweep.motor"
	_apply(2,MOTOR,"damage")
	assert_eq(hall.lane.request_set(2),"")
	await wait_physics_frames(68)
	meter.sample(lanes,2,MOTOR)
	assert_eq(meter.volts,230.0)
	assert_eq(meter.reading(Meter.VOLTS,Meter.FEED,Meter.LEAD),"230.00 V AC")
	assert_eq(meter.reading(Meter.VOLTS,Meter.DEVICE,Meter.COMMON),"0.00 V AC")
	assert_eq(meter.reading(Meter.OHMS,Meter.FEED,Meter.LEAD),"LIVE")
	await wait_physics_frames(130)
	assert_eq(lanes.displayed_code(2),"64")
	assert_eq(lanes.drive_condition(2,NexgenCycle.SWEEP).current_a,0.0)
	var save: Dictionary = JSON.parse_string(JSON.stringify(lanes.to_save()))
	assert_true(lanes.load_save(save))
	assert_false(lanes.machine_view(2).driver.sweep_condition.line_ok)
	meter.sample(lanes,2,MOTOR)
	assert_eq(meter.volts,0.0)
	assert_eq(meter.reading(Meter.CONTINUITY,Meter.FEED,Meter.LEAD),"OL")
	assert_eq(meter.reading(Meter.OHMS,Meter.DEVICE,Meter.COMMON),"9.20 Ω")
	_key(2,OperatorControls.STOP_RUN)
	_apply(2,MOTOR,"unplug")
	_apply(2,MOTOR,"new_wire")
	_key(2,OperatorControls.STOP_RUN)
	_key(2,OperatorControls.RESET)
	assert_eq(lanes.verification_status(2),&"failed")
	_key(2,OperatorControls.STOP_RUN)
	_apply(2,MOTOR,"connect")
	_key(2,OperatorControls.STOP_RUN)
	_key(2,OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[1].is_ready,10.0))
	assert_eq(lanes.verification_status(2),&"passed")


func test_selected_direction_only_even_with_three_open_paths() -> void:
	var target := _at(&"table.motor@4")
	assert_eq(target.apply("link_open", true),"")
	assert_eq(target.apply("feed_open", true),"")
	target.ccw = true
	assert_eq(target.apply("link_open",true),"")
	assert_ne(target.apply("link"),"")
	_key(4,OperatorControls.STOP_RUN)
	var meter := target.meter
	meter.sample(lanes,4,target.id,true)
	assert_eq(meter.fuse,"HV F2")
	assert_eq(meter.reading(Meter.OHMS,0,1),"OL")
	assert_eq(target.apply("link"),"")
	meter.sample(lanes,4,target.id,true)
	assert_eq(meter.reading(Meter.CONTINUITY,0,1),"CLOSED")
	assert_eq(meter.reading(Meter.CONTINUITY,1,2),"OL")
	meter.sample(lanes,4,target.id,false)
	assert_eq(meter.fuse,"HV F4")
	assert_eq(meter.reading(Meter.CONTINUITY,0,1),"OL")
	assert_eq(lanes.machine_view(3).driver.table_condition.fuse_cw,0.0)


func test_disconnected_switch_can_be_measured_independently_of_an_open_header() -> void:
	var meter := Meter.new()
	_apply(4,Circuit.P23,"damage")
	_key(4,OperatorControls.STOP_RUN)
	_apply(4,NexgenCycle.A,"unplug")
	_key(4,OperatorControls.MAIN_POWER)
	meter.sample(lanes,4,NexgenCycle.A)
	assert_eq(meter.reading(Meter.CONTINUITY,4,5),"CLOSED")
	assert_eq(meter.reading(Meter.CONTINUITY,3,4),"OL")
	assert_eq(meter.reading(Meter.CONTINUITY,1,2),"OL")
	assert_eq(meter.reading(Meter.CONTINUITY,2,3),"CLOSED")
	meter.sample(lanes,4,Circuit.TONG)
	assert_eq(meter.reading(Meter.OHMS,4,5),"12.00 Ω")
	_apply(4,Circuit.TONG,"open_coil")
	meter.sample(lanes,4,Circuit.TONG)
	assert_eq(meter.reading(Meter.OHMS,4,5),"OL")


func test_expert_checks_both_stops_and_reach_with_the_pair_still_powered() -> void:
	assert_eq(hall.session.set_level(&"expert"),"")
	player.set_physics_process(false)
	var target := _at(&"ball_accelerator.as_cable@3")
	assert_eq(menu.open(),"")
	menu.service_button.pressed.emit()
	await wait_process_frames(4)
	var field := menu.field
	assert_true(field.is_visible_in_tree())
	assert_eq(field.station.number,3)
	field._equip()
	assert_eq(field._screen.text,"5.00 V DC")
	field._show("Connector")
	_key(3,OperatorControls.STOP_RUN)
	field._apply("unplug")
	assert_string_contains(field._note.text,"03 and 04")
	field._show("Meter")
	field._range(Meter.OHMS)
	assert_eq(field._screen.text,"LIVE")
	_key(4,OperatorControls.STOP_RUN)
	assert_true(lanes.machine_pair(3).power.contactors_on)
	assert_false(lanes.machine_pair(3).power.locked_out)
	field._range(Meter.VOLTS)
	assert_eq(field._screen.text,"5.00 V DC")
	field._range(Meter.CONTINUITY)
	field._move_probe(Meter.LEAD,true)
	field._move_probe(Meter.DEVICE,false)
	assert_eq(field._screen.text,"CLOSED")
	field._show("Connector")
	field._apply("unplug")
	assert_true(target.circuit.unplugged(Circuit.AS_LEAD))
	field._show("Meter")
	field._range(Meter.OHMS)
	field._move_probe(Meter.LEAD,true)
	field._move_probe(Meter.DEVICE,false)
	assert_eq(field._screen.text,"OL")
	field._show("Connector")
	_key(3,OperatorControls.STOP_RUN)
	field._apply("connect")
	assert_string_contains(field._note.text,"03 and 04")
	_key(3,OperatorControls.MECHANIC_STOP)
	assert_true(lanes.machine_pair(3).link.all_stopped())
	assert_false(lanes.machine_pair(3).link.all_off(), "rear STOP does not move STOP/RUN")
	assert_eq(target.apply("connect"),"")
	assert_eq(target.apply("unplug"),"")
	player.global_position += Vector3.BACK * 5
	field._apply("connect")
	assert_eq(field._note.text,Station.NO_REACH)
	assert_true(target.circuit.unplugged(Circuit.AS_LEAD))


func test_no_tong_current_keeps_the_rack_open_until_a_repaired_stroke_resumes() -> void:
	_apply(1,Circuit.TONG,"open_coil")
	var view := lanes.machine_view()
	var cycle := hall.lane.cycles[0]
	view.manual_cycle = true
	cycle.run_cycle(1023, true, true)
	assert_true(await wait_until(func() -> bool: return lanes.displayed_code() == "66", 6.0))
	assert_true(view.stroke_probe.tongs_open())
	assert_eq(cycle._gripped_mask(),0)
	_key(1,OperatorControls.STOP_RUN)
	_apply(1,Circuit.TONG,"new_fuse")
	_key(1,OperatorControls.STOP_RUN)
	_key(1,OperatorControls.RESET)
	assert_eq(lanes.verification_status(),&"failed", "a healthy fuse does not restore coil current")
	_key(1,OperatorControls.STOP_RUN)
	for operation: String in ["unplug","remove","replace","connect"]:
		_apply(1,Circuit.TONG,operation)
	_key(1,OperatorControls.STOP_RUN)
	_key(1,OperatorControls.RESET)
	assert_true(await wait_until(cycle.is_ready,12.0))
	assert_true(view.stroke_probe.tongs_open())
	assert_eq(lanes.displayed_code(),"")
	assert_eq(lanes.verification_status(),&"passed")


func test_ec_cable_repair_waits_for_real_shovel_and_rejects_a_false_retry() -> void:
	_apply(3,Circuit.EC,"break_terminal")
	lanes.advance_clock(6.1)
	assert_eq(lanes.displayed_code(3),"EJ")
	_key(3,OperatorControls.STOP_RUN)
	_apply(3,Circuit.EC,"unplug")
	_apply(3,Circuit.EC,"new_wire")
	_apply(3,Circuit.EC,"connect")
	_key(3,OperatorControls.STOP_RUN)
	_key(3,OperatorControls.RESET)
	assert_eq(lanes.verification_status(3), &"pending")
	lanes.advance_clock(6.1)
	assert_eq(lanes.displayed_code(3),"EJ")
	_key(3,OperatorControls.STOP_RUN)
	_apply(3,Circuit.EC,"unplug")
	_apply(3,Circuit.EC,"new_terminal")
	_apply(3,Circuit.EC,"connect")
	_key(3,OperatorControls.STOP_RUN)
	_key(3,OperatorControls.RESET)
	assert_eq(lanes.verification_status(3), &"pending")
	lanes.advance_clock(3.0)
	assert_eq(lanes.verification_status(3), &"passed")


func test_short_opens_protection_only_under_demand_and_reblows_on_retry() -> void:
	var service := lanes.machine(2).service
	_apply(2,Circuit.RELEASE,"short_coil")
	assert_false(service.fuse_open(Circuit.RELEASE))
	assert_eq(hall.lane.request_set(2),"")
	await wait_physics_frames(155)
	assert_eq(lanes.displayed_code(2),"75")
	assert_true(service.fuse_open(Circuit.RELEASE))
	var meter := Meter.new()
	meter.sample(lanes,2,Circuit.RELEASE)
	assert_eq(meter.reading(Meter.OHMS,0,1),"OL")
	assert_eq(meter.reading(Meter.OHMS,4,5),"0.00 Ω")
	_key(2,OperatorControls.STOP_RUN)
	_apply(2,Circuit.RELEASE,"new_fuse")
	assert_false(service.fuse_open(Circuit.RELEASE))
	_key(2,OperatorControls.STOP_RUN)
	_key(2,OperatorControls.RESET)
	assert_true(service.fuse_open(Circuit.RELEASE))
	assert_eq(lanes.verification_status(2),&"failed")
	_key(2,OperatorControls.STOP_RUN)
	for action: String in ["unplug","remove","replace","connect","new_fuse"]:
		_apply(2,Circuit.RELEASE,action)
	_key(2,OperatorControls.STOP_RUN)
	_key(2,OperatorControls.RESET)
	assert_true(await wait_until(hall.lane.cycles[1].is_ready,10.0))
	assert_eq(lanes.verification_status(2),&"passed")


func test_voltage_logging_tracks_a_brief_command_after_the_mechanic_closes_the_panel() -> void:
	player.set_physics_process(false)
	var target := _at(&"sweep.motor")
	assert_eq(target.apply("damage",true),"")
	assert_eq(menu.open(),"")
	menu.button_for(&"measure").pressed.emit()
	var panel := menu.field
	assert_true(panel.is_visible_in_tree())
	if not panel.is_visible_in_tree():
		return
	panel._equip()
	panel._move_probe(Meter.FEED,true)
	panel._move_probe(Meter.LEAD,false)
	panel._toggle_log()
	menu.close()
	assert_eq(hall.lane.request_set(1),"")
	await wait_physics_frames(210)
	assert_eq(lanes.displayed_code(1),"64")
	assert_eq(menu.open(),"")
	menu.service_button.pressed.emit()
	assert_string_contains(panel._history.text,"MIN 0.00")
	assert_string_contains(panel._history.text,"MAX 230.00 V")
	assert_eq(panel._red,Meter.FEED)
	assert_eq(panel._black,Meter.LEAD)
	panel._toggle_log()
	assert_false(panel._recorder.running)


func test_a_missed_shark_contact_neither_flips_the_fin_nor_creates_a_replay_pulse() -> void:
	var guide := lanes.machine_view(3).shark
	_apply(3,SharkDrive.SWITCH,"misalign")
	guide.on_pin_passed()
	assert_eq(guide.flips,0)
	_key(3,OperatorControls.STOP_RUN)
	_apply(3,SharkDrive.SWITCH,"closer")
	_apply(3,SharkDrive.SWITCH,"tighten")
	_key(3,OperatorControls.STOP_RUN)
	guide.on_pin_passed()
	assert_eq(guide.flips,1)
	var count := 0
	for entry: Dictionary in lanes.machine(3).event_log:
		if entry.event == "pin_count_pulsed":
			count += 1
	assert_eq(count,1)
