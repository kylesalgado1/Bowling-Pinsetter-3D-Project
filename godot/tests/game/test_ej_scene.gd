extends GutTest
## EJ (GS-TS-47-902739-000 p.6-12: "Elevator shovels not rotating properly. "EC" switch on elevator
## not being pulsed by a pin shovel at least once every 6 seconds") on the real main scene, with the
## core's clock advanced by the game clock from the physics steps (LaneController; TestCoreClock
## measures it). The core decides every state; the
## scene shows it and the hands act on it:
## - in normal running the shovels pass EC (ElevatorDrive, from the chain's real advance) and EJ
##   never fires;
## - each EJ variant stops the elevator where the core says it stops; EJ comes from the 6 s watchdog;
## - pin at the top bracket / at the bottom, flipped shovel: GS-X OM p.38 by real input: refused
##   while running, allowed at STOP with the pair powered, the rear guard off first (grabbed by
##   its handles, slid off, carried, set down on the floor), the object or the shovel freed by hand,
##   the guard carried back and reinstalled on its mount, power restored, verify and recover;
## - the variants with no object (transport bind, loose belt, distributor motor) leave nothing in
##   the machine and their targets are selectable.
## EC and the shark's pin count switch are never reported by the scene with switch_changed.

const MAIN: String = "res://scenes/bowling_center/main.tscn"
const GUARD: StringName = &"elevator.rear_guard"
const ELEVATOR: StringName = &"elevator.assembly"
const BRACKET: StringName = &"elevator.top_bracket"
const SHOVEL: StringName = &"elevator.shovel"
## On the distributor inside the stopped machine (x, z), as test_procedure_reach's INSIDE_SPOTS.
const INSIDE_SPOT: Vector2 = Vector2(0.0, -19.6)

var center: BowlingCenter = null
var clock: TestCoreClock = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	Config.set_assistance_level(&"beginner")
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	clock = TestCoreClock.attach(center, center.lane.controller)


func after_each() -> void:
	for action: StringName in [&"interact", &"crouch", &"move_forward"]:
		Input.action_release(action)
	center = null
	clock = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


## Normal running: the elevator turns, its shovels pulse EC about every 2.5 s, EJ never fires.
func test_ec_pulses_keep_ej_from_firing_in_normal_running() -> void:
	var lane: LaneController = center.lane.controller
	var elevator: ElevatorDrive = center.lane.view.elevator
	assert_eq(lane.machine_state(), &"running")
	assert_eq(str(lane.physical_field(ELEVATOR, &"operational_status")), "running", "the core says the elevator turns")
	var shovel: Node3D = ComponentRegistry.node_of(&"elevator.shovel.01")
	var start: Vector3 = shovel.global_position
	await wait_seconds(14.0)
	assert_true(lane.clock_running, "the game clock drives the core")
	assert_gt(clock.advanced_ms, 13000, "the core's clock ran with the scene (%d ms)" % clock.advanced_ms)
	assert_gt(elevator.advance, 0.5, "the chain moved (%.2f m)" % elevator.advance)
	assert_gt(shovel.global_position.distance_to(start), 0.3, "shovel 1 rode the chain")
	assert_between(elevator.pulses_sent, 4, 7, "EC pulsed about every 2.5 s (%d pulses)" % elevator.pulses_sent)
	assert_eq(lane.displayed_code(), "", "no EJ while the shovels pass EC")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.reported_switch(&"elevator.switch_ec"), "", "EC is pulsed, never reported as a switch")
	assert_true(elevator.has_chain_scroll(), "the chain's scroll material (build record scroll_elevator_chains) is driven")
	assert_eq(elevator.belt_scroll_count(), 11, "all exported drive belts and the pit band have individual motion")


## One full chain length: every shovel goes round the whole path (both runs, both gears) with no
## jump between steps and ends exactly where it started; one EC pulse per shovel pitch.
func test_chain_goes_round_without_jumps() -> void:
	var elevator: ElevatorDrive = center.lane.view.elevator
	var shovels: Array[Node3D] = []
	var starts: Array[Transform3D] = []
	for index: int in range(1, 15):
		var node: Node3D = ComponentRegistry.node_of(StringName("elevator.shovel.%02d" % index))
		shovels.append(node)
		starts.append(node.global_transform)
	var length := elevator._length
	var steps := roundi(ElevatorDrive.PULSE_INTERVAL_S * shovels.size() * Engine.physics_ticks_per_second)
	var largest: float = 0.0
	var lowest: float = INF
	var highest: float = -INF
	var pulses: int = elevator.pulses_sent
	var last: Array[Vector3] = []
	for node: Node3D in shovels:
		last.append(node.global_position)
	# The controller advances the axles. The actual pans only move when
	# Jolt solves their joints, so observe every physics step for a turn.
	assert_true(elevator.is_turning(), "the core says the elevator turns")
	for i: int in steps:
		await get_tree().physics_frame
		for k: int in shovels.size():
			var at: Vector3 = shovels[k].global_position
			largest = maxf(largest, at.distance_to(last[k]))
			lowest = minf(lowest, at.y)
			highest = maxf(highest, at.y)
			last[k] = at
	assert_lt(largest, 0.02, "no jump along the path (largest step %.4f m for %.4f m of chain)" % [largest, length / float(steps)])
	assert_almost_eq(highest, elevator._upper_centre.y + elevator._radius, 0.001, "over the drive gear")
	assert_almost_eq(lowest, elevator._lower_centre.y - elevator._radius, 0.001, "under the idler")
	for k: int in shovels.size():
		assert_true(shovels[k].global_transform.is_equal_approx(starts[k]) or shovels[k].global_position.distance_to(starts[k].origin) < 0.001, "shovel %d back where it started" % (k + 1))
	assert_eq(elevator.pulses_sent - pulses, 14, "one EC pulse per shovel pitch: 14 a turn")


## Every EJ variant: the core stops the elevator, the scene's chain stops with it, no pulse comes,
## and the 6 s watchdog raises EJ. Each variant shows what the core holds.
func test_every_ej_variant_stops_the_elevator_and_ej_follows() -> void:
	var expected: Dictionary = {
		"flipped_shovel": "shovel",
		"pin_at_top_bracket": BRACKET,
		"pin_at_bottom": ELEVATOR,
		"transport_bind": "",
		"distributor_motor_open_circuit": "",
		"distributor_motor_broken": "",
		"belt_loose": "",
	}
	for variant: String in expected:
		await _fresh_lane()
		var lane: LaneController = center.lane.controller
		var view: PinsetterView = center.lane.view
		await _force_on_ball("EJ", variant)
		assert_ne(str(lane.physical_field(ELEVATOR, &"operational_status")), "running", "%s: the core stops the elevator" % variant)
		var advance: float = view.elevator.advance
		var pulses: int = view.elevator.pulses_sent
		await wait_seconds(6.5)
		assert_almost_eq(view.elevator.advance, advance, 0.0001, "%s: the chain stands still" % variant)
		assert_eq(view.elevator.pulses_sent, pulses, "%s: no EC pulse" % variant)
		assert_eq(lane.displayed_code(), "EJ", "%s: EJ after 6 s without a pulse" % variant)
		var shown: String = str(expected[variant])
		assert_eq(view.stuck_object(BRACKET) != null, shown == String(BRACKET), "%s: pin at the top bracket shown only for it" % variant)
		assert_eq(view.stuck_object(ELEVATOR) != null, shown == String(ELEVATOR), "%s: pin at the bottom shown only for it" % variant)
		assert_eq(view.elevator.flipped_shovel != null, shown == "shovel", "%s: flipped shovel only for it" % variant)
		if shown == String(BRACKET):
			var pin: Vector3 = _center_of(view.stuck_object(BRACKET))
			var bracket: AABB = ComponentRegistry.world_aabb(BRACKET)
			assert_lt(pin.distance_to(pin.clamp(bracket.position, bracket.end)), 0.12, "the pin lies against the top bracket")
		if shown == "shovel":
			var flipped: Node3D = view.elevator.flipped_shovel
			var handle: Node = flipped.find_child("WorkHandle_adjust", true, false)
			assert_not_null(handle, "the flipped shovel carries a grab handle for adjust")
	# The no-object variants: their targets are selectable for inspect (the core's diagnose).
	var interaction: InteractionSystem = _interaction()
	for id: StringName in [&"distributor.transport_drive", &"distributor.motor_belt", &"distributor.motor"]:
		assert_true(interaction.select(id), "%s selectable" % id)


func test_retry_ej_keeps_the_same_stalled_chain_and_rechecks_for_six_seconds() -> void:
	var lane := center.lane.controller
	var view := center.lane.view
	lane.clock_running = false
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	var jam := view.stuck_object(ELEVATOR)
	assert_not_null(jam)
	var advance := view.elevator.advance
	var pulses := view.elevator.pulses_sent
	for key: StringName in [OperatorControls.RESET, OperatorControls.SET_PINS]:
		assert_eq(center.controls.operate(key), "")
		assert_eq(lane.machine_state(), &"running")
		assert_eq(lane.displayed_code(), "")
		assert_eq(lane.verification_status(), &"pending")
		assert_false(view.driver.paused)
		assert_false(view.elevator.is_turning(), "the stalled chain cannot move through a pin")
		lane.advance_clock(5.999)
		assert_eq(lane.displayed_code(), "")
		lane.machine_input(1, &"elevator_pulsed")
		assert_eq(lane.sim.monitors.elapsed_ms("EJ"), 5999)
		assert_eq(view.elevator.advance, advance)
		assert_eq(view.elevator.pulses_sent, pulses)
		lane.advance_clock(0.001)
		assert_eq(lane.displayed_code(), "EJ")
		assert_eq(lane.machine_state(), &"stopped_fault")
		assert_same(view.stuck_object(ELEVATOR), jam)
		assert_true(view.driver.paused)
		assert_eq(lane.machine_state(2), &"running")
	assert_true(lane.interact(GUARD, &"remove").validated)
	assert_true(lane.interact(ELEVATOR, &"clear_obstruction").validated)
	assert_true(lane.interact(GUARD, &"reinstall").validated)
	assert_eq(center.controls.operate(OperatorControls.RESET), "")
	lane.advance_clock(6.0)
	assert_gt(view.elevator.pulses_sent, pulses)
	assert_eq(lane.displayed_code(), "")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.verification_status(), &"passed")


func test_retry_ej_with_guard_off_keeps_the_remaining_repair_accessible(pin_cleared: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	lane.clock_running = false
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	lane.advance_clock(6.0)
	assert_eq(lane.displayed_code(), "EJ")
	assert_true(lane.interact(GUARD, &"remove").validated)
	if pin_cleared:
		assert_true(lane.interact(ELEVATOR, &"clear_obstruction").validated)
	center.controls.operate(OperatorControls.SET_PINS)
	lane.advance_clock(6.0)
	assert_eq(lane.physical_field(GUARD, &"connection_status"), "disconnected")
	if not pin_cleared:
		var clear := lane.interact(ELEVATOR, &"clear_obstruction")
		assert_true(clear.validated, clear.reason)
	var mount := lane.interact(GUARD, &"reinstall")
	assert_true(mount.validated, mount.reason)
	assert_eq(lane.physical_field(GUARD, &"connection_status"), "connected")


## Pin at the top bracket: GS-X OM p.38 by real input, then verify and recover.
func test_ej_pin_at_top_bracket_cleared_in_documented_order() -> void:
	assert_eq(center.session.set_level(&"expert"), "")
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	# Keep this single-fault service case free of a second pit jam.
	# A gutter delivery still has to trip the detector and return.
	center.lane.bowler.set_stance(-0.45, 4.4)
	center.lane.bowler.set_aim(-4.0)
	await _force_on_ball("EJ", "pin_at_top_bracket")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0, "EJ"), "EJ raised by the watchdog")
	assert_eq(lane.machine_state(), &"stopped_fault")
	var stuck: Node3D = view.stuck_object(BRACKET)
	assert_not_null(stuck, "the pin is shown at the top bracket")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")

	# Before the guard is off the core refuses the pin (OM p.38: the guard comes off first).
	assert_true(await _find_spot_inside(stuck), "the pin is under the dot from a spot inside (%s %s at %s, eye %s, pin %s)" % [interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("component_id"), interaction.hovered_hit.get("position"), _player().eye.global_position, _center_of(stuck)])
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while running")
	assert_eq(interaction.last_result.component_id, BRACKET)
	assert_not_null(view.stuck_object(BRACKET), "the pin stays")
	await _stand_up()

	# Not isolated: the guard's removal is refused by the core.
	var handle: Vector3 = _guard_handle()
	await _stand_facing(handle, 0.6)
	await _nudge_onto(handle, HandGrab.KIND_WORK)
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_WORK, "a guard handle is under the dot (%s at %s; eye %s feet %s share %.2f crouched %s; handle %s; guard place %s at %s)" % [interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("position"), _player().eye.global_position, _player().global_position, _player().standing_share(), _player().is_crouched(), handle, view.rear_guard.place, view.rear_guard.guard.global_position])
	await _press(&"interact")
	assert_false(interaction.last_result.allowed, "refused while running")
	assert_eq(interaction.last_result.component_id, GUARD)
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "connected")
	# A deliberate lane stop is sufficient in the game.
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_true(lane.nexgen_powered())
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "disconnected")
	assert_true(await wait_until(func() -> bool: return _hand().held_kind == HandGrab.KIND_CARRY, 3.0, "guard in hands"), "the guard slid off its quick-locks into both hands")
	await _park_guard_on_rear_floor()
	assert_false(_hand().is_holding(), "the guard is set down (%s)" % _hand().last_refusal)
	assert_eq(view.rear_guard.place, ElevatorRearGuard.Place.LOOSE)

	# Also exercise the optional power cycle and recovery path.
	_lock_out(lane)
	assert_eq(lane.machine_state(), &"powered_off")
	# The bracket with the green sticker (Kyle, field_experience) is highlighted as the suspected or confirmed place.
	var highlight: HighlightService = get_tree().get_first_node_in_group(HighlightService.GROUP) as HighlightService
	assert_true(_perform(BRACKET, &"inspect").allowed, "the top bracket inspected")
	highlight.refresh_diagnosis()
	assert_true(highlight.role_of(BRACKET) in [HighlightService.ROLE_CONFIRMED, HighlightService.ROLE_SUSPECTED], "the top bracket highlighted (%s)" % highlight.role_of(BRACKET))

	# The pin on the bracket across the elevator's front opening: reached from inside the stopped
	# machine, crouched on the distributor (the route in is test_procedure_reach's), and grabbed out
	# (clear_obstruction on the top bracket).
	assert_true(await _find_spot_inside(stuck), "the pin is under the dot (%s)" % interaction.hovered_hit.get("collider"))
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(str(lane.physical_field(BRACKET, &"obstruction")), "none")
	assert_null(view.stuck_object(BRACKET))
	assert_eq(_hand().held_kind, HandGrab.KIND_PIN)
	assert_same(_hand().held, stuck, "the hand removes the original pin from the bracket")
	# Carry the pin back to the walkway. Face along the aisle so both
	# ends clear the elevator and the guard lying on the rear floor.
	var removed_pin := _hand().held as RigidBody3D
	await _stand_up()
	await _stand_facing(_guard_mount(view.rear_guard), 0.7)
	_player().set_look(PI / 2.0, -0.6)
	await wait_physics_frames(45)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "the pin is set down (%s)" % _hand().last_refusal)
	assert_false(removed_pin.freeze, "the loose pin is free of the hand")
	assert_eq(removed_pin.collision_layer, PhysicsLayers.PINS)
	assert_true(view.deck.pins.has(removed_pin))

	# Guard back: picked up off the floor, carried to its mount, reinstalled through the core.
	await _pick_up_guard(view.rear_guard)
	await _stand_facing(_guard_mount(view.rear_guard), 0.7)
	await _press(&"interact")
	assert_false(_hand().is_holding(), "reinstalled (%s)" % _hand().last_refusal)
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "connected")
	assert_true(await wait_until(func() -> bool: return view.rear_guard.place == ElevatorRearGuard.Place.MOUNTED, 2.0, "mounted"), "the guard slid back on")
	assert_true(view.rear_guard.guard.global_transform.is_equal_approx(view.rear_guard.mount_transform()), "on its own place")

	# Acknowledge PF with STOP/RUN, then press SET to start the elevator.
	_power_up(lane)
	assert_eq(lane.machine_state(), &"power_failure")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_ne(lane.machine_state(), &"running")
	assert_false(view.elevator.is_turning())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")
	assert_eq(lane.displayed_code(), "")
	var advance: float = view.elevator.advance
	await wait_seconds(8.0)
	assert_gt(view.elevator.advance, advance + 0.2, "the elevator turns again")
	assert_eq(lane.displayed_code(), "", "no EJ again")


## Flipped shovel: guard off (locked out), the flipped shovel freed by hand (adjust), guard back on.
func test_ej_flipped_shovel_freed_by_hand() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	await _force_on_ball("EJ", "flipped_shovel")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0, "EJ"), "EJ raised by the watchdog")
	var flipped: Node3D = view.elevator.flipped_shovel
	assert_not_null(flipped)
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	_lock_out(lane)
	await _stand_facing(_guard_handle(), 0.6)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed, interaction.last_result.reason)
	assert_true(await wait_until(func() -> bool: return _hand().held_kind == HandGrab.KIND_CARRY, 3.0, "guard in hands"), "guard in both hands")
	await _park_guard_on_rear_floor()
	assert_false(_hand().is_holding(), "guard set down (%s)" % _hand().last_refusal)
	# The flipped shovel at the bottom of the elevator (OM p.38 step 3c), from the walkway through
	# the open back: its handle under the dot within reach.
	var handle: Node3D = flipped.find_child("WorkHandle_adjust", true, false) as Node3D
	var lower_gear_y: float = ComponentRegistry.world_aabb(ELEVATOR).position.y
	assert_lt(flipped.global_position.y - lower_gear_y, 0.6, "the flipped shovel is at the bottom of the elevator (%.2f m above its lowest point)" % (flipped.global_position.y - lower_gear_y))
	assert_true(await _find_handle_behind(handle, SHOVEL), "a walkway spot with the flipped shovel under the dot (%s)" % interaction.hovered_hit.get("collider"))
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_WORK, "the flipped shovel is under the dot (%s)" % interaction.hovered_hit.get("collider"))
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(interaction.last_result.component_id, SHOVEL)
	assert_eq(str(lane.physical_field(SHOVEL, &"mechanical_condition")), "ok")
	assert_null(view.elevator.flipped_shovel, "the shovel hangs on the chain again")
	assert_false(_hand().is_holding(), "nothing comes loose")
	await _stand_up()
	await _pick_up_guard(view.rear_guard)
	await _stand_facing(_guard_mount(view.rear_guard), 0.7)
	await _press(&"interact")
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "connected", _hand().last_refusal)
	_power_up(lane)
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	assert_ne(lane.machine_state(), &"running")
	assert_false(view.elevator.is_turning())
	assert_eq(center.controls.operate(OperatorControls.SET_PINS), "")
	assert_eq(lane.verification_status(), &"passed")
	assert_eq(lane.machine_state(), &"running")


func test_turn_and_release_the_same_pin_after_clearing_the_lower_elevator(wheel: Variant = use_parameters([false, true])) -> void:
	var lane := center.lane.controller
	assert_true(lane.inject_variant("EJ", "pin_at_bottom"))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0, "EJ"))
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	_lock_out(lane)
	await _stand_facing(_guard_handle(), 0.6)
	await _press(&"interact")
	assert_true(await wait_until(func() -> bool: return _hand().held_kind == HandGrab.KIND_CARRY, 3.0))
	await _park_guard_on_rear_floor()
	await _maneuver_lower_pin(center.lane.view, wheel)


func test_wheel_extraction_on_each_elevator(number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	var lane := center.lane.controller
	var pair := lane.machine_pair(number)
	var index := (int(number) - 1) % 2
	assert_true(pair.inject_variant(index, "EJ", "pin_at_bottom"))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(number) == "EJ", 8.0, "EJ"))
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	pair.set_run(index, false)
	var removal := lane.interact(ComponentRegistry.mounted_id(GUARD, number), &"remove")
	assert_true(removal.allowed, removal.reason)
	await wait_physics_frames(130)
	await _maneuver_lower_pin(lane.machine_view(number), true)


## A shovel clamps the pin, underneath or against the top bracket. The hand
## that pulls turns the stopped elevator back until the pin has room. From
## the front the frame keeps the upper pin inside. It drops onto the
## shovel once the hand lets go, and rides up after the restart.
func test_a_clamped_pin_comes_free_as_the_pull_turns_the_elevator_back(where: Variant = use_parameters([
		[2, ELEVATOR, true], [1, BRACKET, false], [4, BRACKET, true]])) -> void:
	var number: int = where[0]
	var id: StringName = where[1]
	var view := await _stop_with_clamped_pin(number, id)
	var pin := view.stuck_object(id) as Pin
	var found := await _find_spot_behind(pin) if where[2] else await _find_spot_inside(pin, view.deck._center_x)
	assert_true(found)
	var before := view.elevator.advance
	var pulses := view.elevator.pulses_sent
	await _press(&"interact")
	assert_same(_hand().held, pin)
	await wait_physics_frames(230)
	assert_between(_hand()._turned_back_m, 0.05, HandGrab.TURN_BACK_M + 0.001)
	assert_ne(view.elevator.advance, before)
	assert_eq(view.elevator.pulses_sent, pulses, "nothing counts on a stopped machine")
	if id == ELEVATOR:
		assert_lt(pin.to_global(Vector3.UP * (Pin.HEIGHT_M * 0.5)).z, view.rear_guard.mount_aabb().position.z, "out through the rear opening")
	await _let_go_and_start(number)
	assert_true(pin.is_free() or pin.is_machine_carried())


## From behind, the fingers of the shovel cover most of the pin. They do not keep
## the hand off it. A shovel that hangs clear of the pin takes the aim itself.
func test_the_shovel_does_not_hide_the_clamped_pin_from_the_hand() -> void:
	var view := await _stop_with_clamped_pin(2, ELEVATOR)
	var pin := view.stuck_object(ELEVATOR) as Pin
	var opening := view.rear_guard.mount_aabb()
	var floor_y := ComponentRegistry.world_aabb(&"lane.mechanic_walkway").end.y
	for height: float in [0.9, 1.5]:
		var eye := Vector3(opening.get_center().x, floor_y + height, opening.position.z - 0.55)
		for along: float in [0.05, 0.12, 0.19, 0.26, 0.33]:
			var hit := _interaction().pick(eye, pin.to_global(Vector3.UP * along) - eye)
			assert_same(hit.get("collider"), pin, "%.2f m along the pin from %.1f m" % [along, height])
			assert_eq(HandGrab.kind_of(hit), HandGrab.KIND_STUCK)
		var clear := 0
		for index: int in range(1, 15):
			var rod := ComponentRegistry.node_of(ComponentRegistry.mounted_id(StringName("elevator.shovel.%02d" % index), 2)).global_position
			if rod.z < pin.global_position.z and rod.y > pin.global_position.y + 0.2 and rod.y < opening.end.y:
				assert_eq(_interaction().pick(eye, rod - eye).get("component_id"), ComponentRegistry.mounted_id(SHOVEL, 2))
				clear += 1
		assert_gt(clear, 2)


## Straight behind the machine the head shaft covers the middle of the pin at
## the top. The ring moves to the part beside the shaft, and aiming there takes it.
func test_the_ring_on_the_upper_pin_sits_where_the_hand_can_take_it() -> void:
	var view := await _stop_with_clamped_pin(1, BRACKET)
	var pin := view.stuck_object(BRACKET) as Pin
	var back := _center_of(pin).z - view.rear_guard.mount_aabb().position.z + 0.6
	await _stand_facing(_center_of(pin), back)
	await _look_at(_center_of(pin))
	assert_ne(_interaction().pick_from_camera().get("collider"), pin, "the shaft is in front")
	await wait_physics_frames(30)
	var marked := (get_tree().root.find_child("MachineMarkers", true, false).get("targets") as Array).filter(func(item: Dictionary) -> bool: return item.node == pin)
	assert_eq(marked.size(), 1)
	if marked.is_empty():
		return
	await _look_at(pin.to_global(marked[0].anchor))
	assert_same(_interaction().pick_from_camera().get("collider"), pin)
	await _press(&"interact")
	assert_same(_hand().held, pin)


## Letting go halfway leaves the pin under the shovel. The next grip has
## to turn the elevator back as well.
func test_a_clamped_pin_let_go_halfway_can_be_taken_again() -> void:
	var view := await _stop_with_clamped_pin(3, ELEVATOR)
	var pin := view.stuck_object(ELEVATOR) as Pin
	assert_true(await _find_spot_behind(pin))
	await _press(&"interact")
	assert_same(_hand().held, pin)
	await wait_physics_frames(20)
	await _press(&"interact")
	assert_false(_hand().is_holding())
	await wait_physics_frames(30)
	assert_true(view.elevator.touches(pin), "still under the shovel")
	await _aim_at_stuck(pin)
	await _press(&"interact")
	assert_same(_hand().held, pin)
	await wait_physics_frames(230)
	assert_lt(pin.to_global(Vector3.UP * (Pin.HEIGHT_M * 0.5)).z, view.rear_guard.mount_aabb().position.z)
	await _let_go_and_start(3)


func _stop_with_clamped_pin(number: int, id: StringName) -> PinsetterView:
	var lane: LaneController = center.lane.controller
	EventBus.lane_reset.emit()
	assert_true(lane.machine_pair(number).inject_variant((number - 1) % 2, "EJ", "pin_at_bottom" if id == ELEVATOR else "pin_at_top_bracket"))
	assert_true(await wait_until(func() -> bool: return lane.displayed_code(number) == "EJ", 20.0))
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	lane.machine_pair(number).set_run((number - 1) % 2, false)
	assert_true(lane.interact(ComponentRegistry.mounted_id(GUARD, number), &"remove").validated)
	await wait_physics_frames(130)
	return lane.machine_view(number)


func _let_go_and_start(number: int) -> void:
	var lane: LaneController = center.lane.controller
	_player().set_look(_player().eye.global_rotation.y, -0.6)
	await wait_physics_frames(45)
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	await wait_physics_frames(60)
	assert_true(lane.interact(ComponentRegistry.mounted_id(GUARD, number), &"reinstall").validated)
	lane.machine_pair(number).set_run((number - 1) % 2, true)
	if lane.machine_state(number) != &"running":
		assert_true(lane.request_restart(number))
	await wait_physics_frames(1000)
	assert_eq(lane.displayed_code(number), "")
	assert_eq(lane.verification_status(number), &"passed")


func _maneuver_lower_pin(view: PinsetterView, wheel: bool) -> void:
	var pin := view.stuck_object(ELEVATOR) as Pin
	assert_not_null(pin)
	if pin == null:
		return
	assert_true(await _find_spot_behind(pin))
	await _press(&"interact")
	assert_same(_hand().held, pin)
	if not wheel:
		await wait_physics_frames(45)
	var mid := Vector3.UP * (Pin.HEIGHT_M * 0.5)
	var eye := _player().eye.global_position
	var start := pin.to_global(mid)
	var initial := pin.global_basis.y
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = true
	get_viewport().push_input(mouse)
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	if wheel:
		# The angle between the flights varies as the loose pin settles.
		# Drag it level and parallel to the opening using screen pixels.
		var angles := Vector2(atan2(initial.z, -initial.x), asin(initial.y))
		motion.screen_relative = angles / (Config.mouse_sensitivity * 2.5)
		motion.relative = motion.screen_relative
	else:
		motion.relative = Vector2(100, -25)
	get_viewport().push_input(motion)
	if wheel:
		var opening := view.rear_guard.mount_aabb()
		assert_gt(start.z, opening.end.z, "the pin starts inside the elevator")
		await _scroll_pin(MOUSE_BUTTON_WHEEL_DOWN, 8)
		# The pull goes on while the elevator turns back off the pin.
		await wait_until(func() -> bool: return is_zero_approx(_hand()._scroll_reach), 4.0)
		assert_between(_hand()._turned_back_m, 0.05, HandGrab.TURN_BACK_M, "the shovel made room")
		var near := pin.to_global(mid)
		assert_lt(eye.distance_to(near), eye.distance_to(start) - 0.30, "scroll down pulls the grip closer during a turn")
		assert_lt(near.z, opening.position.z, "the pin comes out through the rear opening")
		assert_lt(pin.global_basis.y.angle_to(Vector3.LEFT), 0.02, "the pin reached the requested level orientation")
		assert_gte(_hand()._grip_sweep(_hand()._item_transform(), Vector3.ZERO, 0.0), 0.0)
		await _scroll_pin(MOUSE_BUTTON_WHEEL_UP, 2)
		assert_almost_eq(eye.distance_to(pin.to_global(mid)), eye.distance_to(near) + 0.12, 0.01, "two clicks away in clear air")
		assert_same(_hand().held, pin)
	else:
		# The shovel on the pin has to give way before it can turn.
		await wait_until(func() -> bool: return initial.angle_to(pin.global_basis.y) > 0.2, 4.0)
		assert_gt(initial.angle_to(pin.global_basis.y), 0.2)
	mouse.pressed = false
	get_viewport().push_input(mouse)
	await _press(&"interact")
	assert_false(_hand().is_holding(), _hand().last_refusal)
	assert_true(pin.is_free())
	assert_false(pin.freeze)
	assert_null(view.stuck_object(ELEVATOR))
	assert_eq(view.deck.pins.size(), 22)


func _scroll_pin(button: MouseButton, clicks: int) -> void:
	for click: int in clicks:
		var wheel := InputEventMouseButton.new()
		wheel.button_index = button
		wheel.button_mask = MOUSE_BUTTON_MASK_RIGHT
		wheel.pressed = true
		get_viewport().push_input(wheel)
		wheel.pressed = false
		get_viewport().push_input(wheel)
		await wait_physics_frames(8)


## Pin at the bottom: the carried guard is refused where it does not fit, set down on the rear floor,
## the pin grabbed out from the walkway through the open back; a lane reset empties the hands and
## leaves the guard where the core says; reinstalled through the core it slides back on.
func test_rear_guard_put_down_rules_pin_at_bottom_and_reset() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	await _force_on_ball("EJ", "pin_at_bottom")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0, "EJ"), "EJ")
	assert_not_null(view.stuck_object(ELEVATOR), "the pin at the bottom is shown")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	_lock_out(lane)
	await _stand_facing(_guard_handle(), 0.6)
	await _press(&"interact")
	assert_true(await wait_until(func() -> bool: return _hand().held_kind == HandGrab.KIND_CARRY, 3.0, "guard in hands"), "guard in both hands")
	# Facing the elevator: no floor of the mechanic's there (the machine and its pit), refused.
	var frame_spot: Vector3 = ComponentRegistry.world_aabb(ELEVATOR).get_center()
	await _look_at(Vector3(_player().global_position.x, frame_spot.y, frame_spot.z))
	await _press(&"interact")
	assert_true(_hand().is_holding(), "refused where it does not fit: still in the hands (guard at %s, player %s)" % [view.rear_guard.guard.global_position, _player().global_position])
	assert_ne(_hand().last_refusal, "", "with the reason")
	# Set down on the rear floor. The pin at the bottom of the elevator grabbed out by hand from the
	# walkway, crouched, through the open back (clear_obstruction on elevator.assembly).
	await _park_guard_on_rear_floor()
	assert_false(_hand().is_holding(), "the guard set down (%s)" % _hand().last_refusal)
	var pin: Node3D = view.stuck_object(ELEVATOR)
	var interaction: InteractionSystem = _interaction()
	assert_true(await _find_spot_behind(pin), "a walkway spot with the pin at the bottom under the dot")
	assert_eq(HandGrab.kind_of(interaction.hovered_hit), HandGrab.KIND_STUCK, "the pin at the bottom under the dot (%s %s)" % [interaction.hovered_hit.get("collider"), interaction.hovered_hit.get("component_id")])
	assert_lte(interaction.hit_distance(interaction.hovered_hit), InteractionSystem.HAND_REACH_M)
	await _press(&"interact")
	assert_true(interaction.last_result.allowed and interaction.last_result.validated, interaction.last_result.reason)
	assert_eq(str(lane.physical_field(ELEVATOR, &"obstruction")), "none")
	assert_eq(_hand().held_kind, HandGrab.KIND_PIN)
	assert_same(_hand().held, pin, "the hand removes the original pin from the elevator")
	await _stand_up()
	# A lane reset empties the hands; the guard goes where the core says (off: set aside).
	EventBus.lane_reset.emit()
	await wait_physics_frames(3)
	assert_false(_hand().is_holding(), "the hands are empty after the reset")
	assert_eq(view.rear_guard.place, ElevatorRearGuard.Place.LOOSE, "the core still has it off: set aside on the floor")
	# Reinstalled through the core (a sandbox repair): back on its mount at once on the next sync.
	assert_true(_perform(GUARD, &"reinstall").allowed)
	assert_true(await wait_until(func() -> bool: return view.rear_guard.place == ElevatorRearGuard.Place.MOUNTED, 2.0, "mounted"), "the guard slid back on")


## The action menu's remove and reinstall on the guard keep the hands rules (InteractionSystem.
## perform_by_player -> ElevatorRearGuard.player_refusal): a menu removal brings the guard into
## both hands (never a jump to the set-aside spot); a menu reinstall is refused unless the guard is
## carried in the hands within arm's reach of its mount (never a jump across the floor onto it).
## Carried crouched, the guard stays above the floor.
func test_the_action_menu_moves_the_guard_only_through_the_hands() -> void:
	var lane: LaneController = center.lane.controller
	var view: PinsetterView = center.lane.view
	var interaction: InteractionSystem = _interaction()
	var guard: ElevatorRearGuard = view.rear_guard
	await _force_on_ball("EJ", "pin_at_bottom")
	assert_true(await wait_until(func() -> bool: return lane.displayed_code() == "EJ", 8.0, "EJ"), "EJ")
	assert_eq(_player().set_role(PlayerController.ROLE_MECHANIC), "")
	assert_eq(center.controls.operate(OperatorControls.STOP_RUN), "")
	_lock_out(lane)
	await _stand_facing(_guard_handle(), 0.6)
	# Remove from the menu: into both hands, beside the player.
	assert_true(interaction.select(GUARD))
	var removed: InteractionResult = interaction.perform_by_player(&"remove")
	assert_true(removed.allowed, removed.reason)
	assert_true(await wait_until(func() -> bool: return _hand().held_kind == HandGrab.KIND_CARRY, 3.0, "guard in hands"), "the menu removal brought the guard into both hands")
	assert_eq(guard.place, ElevatorRearGuard.Place.HELD)
	assert_lt(guard.carry_grip_point().distance_to(_player().eye.global_position), 1.5, "in front of the player, not at the set-aside spot")
	# Carried crouched: its lowest point stays above the floor the player is on.
	Input.action_press(&"crouch")
	await wait_physics_frames(60)
	assert_true(_player().is_crouched())
	var lowest: float = guard.world_box().position.y
	assert_gte(lowest, _player().global_position.y, "the carried guard is not in the floor (lowest %.3f, feet %.3f)" % [lowest, _player().global_position.y])
	await _stand_up()
	await _park_guard_on_rear_floor()
	assert_false(_hand().is_holding(), "set down (%s)" % _hand().last_refusal)
	var lying: Transform3D = guard.guard.global_transform
	# Reinstall from the menu while it lies on the floor: refused, nothing moves.
	assert_true(interaction.select(GUARD))
	var loose: InteractionResult = interaction.perform_by_player(&"reinstall")
	assert_false(loose.allowed, "refused while it lies on the floor")
	assert_eq(loose.reason_id, InteractionSystem.HANDS_ON, loose.reason)
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "disconnected", "the core was not asked")
	await wait_physics_frames(5)
	assert_true(guard.guard.global_transform.is_equal_approx(lying), "the guard did not move")
	# Carried, but out of arm's reach of the mount: refused.
	await _pick_up_guard(guard)
	await _stand_facing(_guard_mount(guard), 1.8)
	assert_true(interaction.select(GUARD))
	var far: InteractionResult = interaction.perform_by_player(&"reinstall")
	assert_false(far.allowed, "refused out of reach of the mount")
	assert_string_contains(far.reason, "mount is out of reach")
	assert_true(_hand().is_holding(), "still in the hands")
	# The pin at the bottom cleared (its own hands-on route is test_rear_guard_put_down_rules...), so
	# the core's step order allows the reinstall.
	assert_true(_perform(ELEVATOR, &"clear_obstruction").allowed)
	# At the mount: the menu reinstall goes to the core, the guard slides on and leaves the hands.
	await _stand_facing(_guard_mount(guard), 0.7)
	assert_true(interaction.select(GUARD))
	var back: InteractionResult = interaction.perform_by_player(&"reinstall")
	assert_true(back.allowed, back.reason)
	assert_eq(str(lane.physical_field(GUARD, &"connection_status")), "connected")
	assert_true(await wait_until(func() -> bool: return guard.place == ElevatorRearGuard.Place.MOUNTED, 2.0, "mounted"), "slid back on")
	assert_false(_hand().is_holding(), "the hands let go of it")


## EJ stops the elevator in the core before the 6 s watchdog stops the machine: in that window the
## pin path (PinDeck) carries no pin up the stopped elevator, and none reaches the shark's pin count
## switch (no pin_passed_shark, no pin_count_pulsed).
func test_pins_do_not_ride_a_stopped_elevator() -> void:
	var lane: LaneController = center.lane.controller
	var deck: PinDeck = center.lane.deck
	var shark_passes: Array[int] = [0]
	deck.pin_passed_shark.connect(func() -> void: shark_passes[0] += 1)
	await _force_on_ball("EJ", "pin_at_bottom")
	assert_ne(str(lane.physical_field(ELEVATOR, &"operational_status")), "running", "the core stopped the elevator")
	var top_y: float = ComponentRegistry.world_aabb(ELEVATOR).end.y
	var highest: float = -INF
	var reached_pit := false
	var start_ms: int = lane.clock_ms()
	while lane.displayed_code() != "EJ" and lane.clock_ms() - start_ms < 9000:
		await wait_physics_frames(1)
		for pin: Pin in deck.pins:
			if pin.state == Pin.State.PIT:
				reached_pit = true
				if pin.freeze:
					fail_test("the stopped band captured a loose pin")
					return
			if pin.state == Pin.State.PATH:
				highest = maxf(highest, pin.global_position.y)
	assert_eq(lane.displayed_code(), "EJ")
	assert_true(reached_pit, "pinfall reaches the pit while the elevator is stalled")
	assert_eq(deck.pins_on_path(), 0, "no deadwood advances onto the stopped drive")
	assert_eq(shark_passes[0], 0, "no pin reached the shark")
	assert_lt(highest, top_y - 0.5, "no pin climbed the elevator (highest %.2f, elevator top %.2f)" % [highest, top_y])


func _perform(id: StringName, kind: StringName) -> InteractionResult:
	assert_true(_interaction().select(id), "selected %s" % id)
	return _interaction().perform(kind)


# --- Helpers ---------------------------------------------------------------------------------------

## The fault forced for the next ball (the core applies it when the ball is detected), then a ball.
func _force_on_ball(code: String, variant: String) -> void:
	var lane: LaneController = center.lane.controller
	assert_true(lane.force_variant(code, variant), "%s %s forced: %s" % [code, variant, lane.sim.faults.last_error])
	assert_true(center.lane.bowler.throw_ball(0.7), "a ball thrown")
	assert_true(await wait_until(func() -> bool: return lane.sim.faults.active_codes().has(code), 20.0, "applied"), "%s %s applied on the ball" % [code, variant])

func _fresh_lane() -> void:
	ComponentRegistry.clear()
	if center != null:
		center.queue_free()
	await wait_physics_frames(2)
	center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child_autofree(center)
	TestPhysicsWorld.load_tables(center.lane)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	clock = TestCoreClock.attach(center, center.lane.controller)


## OM p.38 step 1 on the Safety Power Controller: the main power switch turned off, then locked
## (OperatorControls, the same control as the switch in the world: EventBus -> LaneController ->
## LanePair, logged in the pair's input_log). Reach to the controller is test_lane_pair_game's.
func _lock_out(lane: LaneController) -> void:
	var logged: int = lane.pair.input_log.size()
	assert_true(bool(lane.safety_controller_state()["main_power_on"]), "the main power is on")
	assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", "main power off")
	assert_eq(center.controls.toggle_lockout(), "", "locked out")
	assert_true(bool(lane.safety_controller_state()["locked_out"]), "the controller has the lockout")
	assert_true(bool(lane.safety_flags().get("main_power_locked_out", false)), "the core's safety flag")
	var events: Array[String] = _logged_events(lane, logged)
	assert_true(events.has("main_power_switch_changed") and events.has("main_power_lockout_changed"), "both inputs in the pair's input_log (%s)" % [events])


## OM p.38 step 5: lockout off, main power on, then the restart buttons the LEDs ask for (green
## Restart Photosensors LED -> photosensor restart; yellow Ready For Restart -> restart).
func _power_up(lane: LaneController) -> void:
	assert_eq(center.controls.toggle_lockout(), "", "lockout off")
	assert_eq(center.controls.operate(OperatorControls.MAIN_POWER), "", "main power on")
	if bool(lane.safety_controller_state()["restart_photosensors_led"]):
		assert_eq(center.controls.operate(OperatorControls.PHOTOSENSOR_RESTART), "", "photosensor restart")
	assert_true(bool(lane.safety_controller_state()["ready_for_restart_led"]), "yellow Ready For Restart LED")
	assert_eq(center.controls.operate(OperatorControls.SAFETY_RESTART), "", "restart")
	assert_true(bool(lane.safety_controller_state()["nexgen_powered"]), "the Nexgen has power again")


## The plain event names the pair logged after `from` (lane entries only).
func _logged_events(lane: LaneController, from: int) -> Array[String]:
	var events: Array[String] = []
	for i: int in range(from, lane.pair.input_log.size()):
		var item: Dictionary = lane.pair.input_log[i]
		if item.has("entry"):
			events.append(str((item["entry"] as Dictionary).get("event", "")))
	return events


## Face away from the machine. A sideways drop beside the new paired grating
## would leave the 1.69 m sheet across the rising service ramp.
func _park_guard_on_rear_floor() -> void:
	_player().set_look(0.0, -0.3)
	await wait_physics_frames(5)
	await _press(&"interact")
	assert_true(await wait_until(center.lane.view.rear_guard.at_rest, 1.5, "cover settles on the floor"))
	var box: AABB = center.lane.view.rear_guard.world_box()
	var floor_box: AABB = ServiceAisle.prop_aabb(&"mechanic_floor")
	assert_almost_eq(box.position.y, floor_box.end.y, 0.01, "flat against the rear floor")
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	assert_lt(box.end.z, walkway.position.z, "entire guard behind the grating")


## Crouched beside the guard lying on the floor, the dot on its near half, E: into both hands.
func _pick_up_guard(guard: ElevatorRearGuard) -> void:
	var at: Vector3 = guard.carry_grip_point()
	var player: PlayerController = _player()
	var across: Vector3 = (guard.guard.global_basis.x * Vector3(1.0, 0.0, 1.0)).normalized()
	var feet: Vector3 = Vector3(at.x, guard.guard.global_position.y + 0.1, at.z) - across * 0.7
	player.global_position = feet + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _look_at(at - across * 0.2)
	assert_eq(HandGrab.kind_of(_interaction().hovered_hit), HandGrab.KIND_CARRY, "the guard on the floor is under the dot (%s)" % _interaction().hovered_hit.get("collider"))
	await _press(&"interact")
	assert_eq(_hand().held_kind, HandGrab.KIND_CARRY, "the guard in both hands (%s / %s)" % [_hand().last_refusal, _interaction().last_blocked_reason])
	await _stand_up()


## Crouched on the floor under (x, z) inside the machine (the highest floor below 2.6 m), the view
## on `target`.
func _crouch_inside(spot: Vector2, target: Vector3) -> void:
	var player: PlayerController = _player()
	var from: Vector3 = Vector3(spot.x, 2.6, spot.y)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(floor_hit.is_empty(), "a floor inside the machine at %s" % spot)
	player.global_position = (floor_hit["position"] as Vector3) + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)
	await _look_at(target)


## Walkway spots behind the elevator (guard off), standing and crouched, until the stuck object is
## under the dot within arm's reach. Returns true when found.
func _find_spot_behind(stuck: Node3D) -> bool:
	var at: Vector3 = _center_of(stuck)
	for crouch: bool in [true, false]:
		for distance: float in [0.7, 0.85]:
			for side: float in [0.0, 0.15, -0.15, 0.3]:
				await _stand_facing(at + Vector3(side, 0.0, 0.0), distance)
				if crouch:
					Input.action_press(&"crouch")
					await wait_physics_frames(50)
				await _aim_at_stuck(stuck)
				var hit: Dictionary = _interaction().hovered_hit
				if HandGrab.kind_of(hit) == HandGrab.KIND_STUCK and _interaction().hit_distance(hit) <= InteractionSystem.HAND_REACH_M:
					return true
				await _stand_up()
	return false


## Nudges the view around `point` (as a player moves the mouse) until a `kind` grab is under the dot.
func _nudge_onto(point: Vector3, kind: StringName) -> void:
	for dy: float in [0.0, -0.05, -0.1, -0.15, 0.05, -0.2, -0.25]:
		await _look_at(point + Vector3(0.0, dy, 0.0))
		if HandGrab.kind_of(_interaction().hovered_hit) == kind:
			return


## Walkway spots behind the elevator (guard off), crouched then standing, until the work handle of
## `component` is under the dot within arm's reach. Returns true when found.
func _find_handle_behind(handle: Node3D, component: StringName) -> bool:
	var at: Vector3 = handle.global_position
	for crouch: bool in [true, false]:
		for distance: float in [0.6, 0.75, 0.9]:
			for side: float in [0.0, 0.15, -0.15, 0.3, -0.3]:
				await _stand_facing(at + Vector3(side, 0.0, 0.0), distance)
				if crouch:
					Input.action_press(&"crouch")
					await wait_physics_frames(50)
				await _look_at(at)
				var hit: Dictionary = _interaction().hovered_hit
				var collider: Node = hit.get("collider") as Node
				if HandGrab.kind_of(hit) == HandGrab.KIND_WORK and collider != null and StringName(str(collider.get_meta(StuckObject.META_GRAB_COMPONENT, ""))) == component and _interaction().hit_distance(hit) <= InteractionSystem.HAND_REACH_M:
					return true
				await _stand_up()
	return false


## Spots on the distributor inside the stopped machine, crouched, until the stuck object is under
## the dot within arm's reach. Returns true when found.
func _find_spot_inside(stuck: Node3D, lane_x := 0.0) -> bool:
	for spot: Vector2 in [Vector2(0.0, -19.6), Vector2(0.0, -19.75), Vector2(0.15, -19.7), Vector2(-0.15, -19.7), Vector2(0.25, -19.5), Vector2(-0.25, -19.5)]:
		await _crouch_inside(spot + Vector2(lane_x, 0.0), _center_of(stuck))
		# The mechanic can still be sliding off a moving pin. Keep the
		# handle under the dot through the next input frame before pressing E.
		for attempt: int in 3:
			await _aim_at_stuck(stuck)
			var stance := _player().global_position
			var stable := true
			for frame: int in 4:
				await get_tree().physics_frame
				var hit: Dictionary = _interaction().pick_from_camera()
				if _player().global_position.distance_to(stance) > 0.001 or HandGrab.kind_of(hit) != HandGrab.KIND_STUCK or _interaction().hit_distance(hit) > InteractionSystem.HAND_REACH_M:
					stable = false
					break
			if stable:
				return true
		await _stand_up()
	return false


## Nudges the view along the stuck object (as a player moves the mouse) until it is under the dot.
func _aim_at_stuck(stuck: Node3D) -> void:
	if stuck is Pin:
		# A bottom pin can settle diagonally between two flights. Follow
		# its actual base-to-head axis before looking across the housing.
		for fraction: float in [0.5, 0.625, 0.375, 0.75, 0.25, 0.875, 0.125]:
			await _look_at(stuck.to_global(Vector3.UP * Pin.HEIGHT_M * fraction))
			var hit := _interaction().hovered_hit
			if hit.get("collider") == stuck and _interaction().hit_distance(hit) <= InteractionSystem.HAND_REACH_M:
				return
	var box: AABB = stuck.global_transform * StuckObject.local_bounds(stuck)
	for step: int in 9:
		var along: float = (float(step) / 8.0 - 0.5) * 0.9
		await _look_at(box.get_center() + Vector3(box.size.x * along, 0.0, 0.0))
		if HandGrab.kind_of(_interaction().hovered_hit) == HandGrab.KIND_STUCK:
			return


func _stand_up() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(30)
	for i: int in 120:
		if _player().standing_share() >= 0.999:
			break
		await wait_physics_frames(1)
	await wait_physics_frames(5)


func _guard_handle() -> Vector3:
	var handles: Array[Node] = center.lane.view.rear_guard.guard.find_children("WorkHandle_remove", "StaticBody3D", true, false)
	return (handles[0] as Node3D).global_transform * ((handles[0].get_child(0) as CollisionShape3D).position)


func _guard_mount(guard: ElevatorRearGuard) -> Vector3:
	return guard.mount_aabb().get_center() + Vector3.UP * 0.3


func _player() -> PlayerController:
	return center.services["player"] as PlayerController


func _interaction() -> InteractionSystem:
	return center.services["interaction"] as InteractionSystem


func _hand() -> HandGrab:
	return center.services["hand"] as HandGrab


func _center_of(stuck: Node3D) -> Vector3:
	return stuck.global_transform * StuckObject.center_of(stuck)


## The mechanic `distance` behind `target` (toward the walkway), on the floor, the view on it.
func _stand_facing(target: Vector3, distance: float) -> void:
	var player: PlayerController = _player()
	# Guard work starts on the lower walkway or the adjacent machine-room floor. A ray
	# from above the target can now hit the elevated catwalk over the same floor spot.
	var walkway: AABB = ComponentRegistry.world_aabb(&"lane.mechanic_walkway")
	var feet: Vector3 = Vector3(target.x, walkway.end.y, target.z - distance)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(feet + Vector3.UP * 0.2, feet + Vector3.DOWN * 0.2, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var floor_hit: Dictionary = center.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(floor_hit.is_empty(), "floor beneath the rear guard work area at %s" % feet)
	if not floor_hit.is_empty():
		feet.y = (floor_hit["position"] as Vector3).y
	player.global_position = feet + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	await wait_physics_frames(10)
	# Up to full height first when not crouching (a stand-up left under the machine finishes here).
	if not Input.is_action_pressed(&"crouch"):
		for i: int in 150:
			if player.standing_share() >= 0.999:
				break
			await wait_physics_frames(1)
	await _look_at(target)


func _look_at(target: Vector3) -> void:
	var player: PlayerController = _player()
	# From the camera the view is drawn with (the ray's origin).
	var camera: Camera3D = _interaction().active_camera()
	var to: Vector3 = target - (camera.global_position if camera != null else player.eye.global_position)
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await wait_physics_frames(3)
	await wait_process_frames(2)


func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await wait_process_frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await wait_process_frames(2)
