extends GutTest
## EL service through the same menu the mechanic uses. The save crosses JSON and
## replaces the live lane simulations so stale 3D nodes cannot supply the repair.
const GUIDE := &"shark.pin_guide"
const SWITCH := &"shark.pin_count_switch"
const CLEAR := &"clear_obstruction"
const SEED := 1708

var center: BowlingCenter
var lane: LaneController
var player: PlayerController
var action: InteractionSystem
var hand: HandGrab
var menu: ActionMenu
var _path: String
var _mode: StringName
var _level: StringName
var _seed: int
var _reveal: bool


func before_each() -> void:
	ComponentRegistry.clear()
	_path = Config.fault_profiles_path
	_mode = Config.game_mode
	_level = Config.assistance_level
	_seed = Config.rng_seed
	_reveal = Config.reveal_root_cause
	Config.fault_profiles_path = "user://test_shark_pin_replay_%d.json" % OS.get_process_id()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(center)
	await wait_physics_frames(3)
	var ui := UiRoot.find(get_tree())
	ui.close_all()
	menu = (ui.panel("mechanic_hud") as MechanicHud).action_menu
	assert_eq(center.session.start(Config.MODE_SANDBOX, &"expert", SEED), "")
	lane = center.lane.controller
	lane.clock_running = false
	player = PlayerController.find(get_tree())
	action = InteractionSystem.find(get_tree())
	hand = HandGrab.find(get_tree())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	Input.action_release(&"crouch")
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.fault_profiles_path = _path
	Config.set_game_mode(_mode)
	Config.set_assistance_level(_level)
	Config.rng_seed = _seed
	Config.set_reveal_root_cause(_reveal)


func _operate(number: int, id: StringName) -> void:
	assert_eq(center.controls.operate(ComponentRegistry.mounted_id(id, number)), "")


func _clear_from_menu(id: StringName) -> InteractionResult:
	assert_true(action.select(id))
	assert_eq(menu.open(), "")
	var button := menu.button_for(CLEAR)
	assert_not_null(button)
	if button == null:
		menu.close()
		return InteractionResult.new()
	button.pressed.emit()
	assert_false(menu.visible)
	return action.last_result


## Stand on the distributor as in test_el_scene. Obtain the surface from the
## live frame and use the actual crouched eye for every reach check.
func _approach(number: int) -> void:
	var x := MachinePairAssembly.center(number - 1) + (0.15 if number % 2 else -0.15)
	var top := Vector3(x, 2.6, -19.15)
	var query := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 4.0, PhysicsLayers.WORLD | PhysicsLayers.TABLE)
	var hit := center.get_world_3d().direct_space_state.intersect_ray(query)
	assert_false(hit.is_empty())
	if hit.is_empty():
		return
	player.global_position = (hit.position as Vector3) + Vector3.UP * 0.05
	player.velocity = Vector3.ZERO
	Input.action_press(&"crouch")
	await wait_physics_frames(50)


func _assert_blocked(number: int, count: int) -> void:
	var view := lane.machine_view(number)
	assert_eq(view.deck.shark_pins().size(), count)
	assert_true(view.shark.linkage_held())
	assert_eq(lane.sensor_reading(SWITCH, number), "closed")
	assert_eq(lane.physical_field(ComponentRegistry.mounted_id(GUIDE, number), &"obstruction"), "pin")
	assert_true(lane.is_case_open(number))
	assert_false(lane.machine(number).probabilities.history[0].resolved)
	for other: int in range(1, 5):
		if other == number:
			continue
		assert_eq(lane.machine(other).removed_shark_slot, 0)
		assert_true(lane.machine_view(other).deck.shark_pins().is_empty())
		assert_true(lane.machine(other).probabilities.history.is_empty())


func test_each_lane_restores_one_pin_and_requires_a_second_repair(number: Variant = use_parameters([1, 2, 3, 4])) -> void:
	var n := int(number)
	var partner := n + 1 if n % 2 else n - 1
	var owner := ComponentRegistry.mounted_id(GUIDE, n)
	var profile := FaultProfiles.factory(FaultProfiles.CUSTOM)
	profile.rows["%02d" % n].EL = {"enabled": true, "percent": 100.0}
	lane.configure_probabilities(profile, SEED)
	lane.opportunity(n, &"shark")
	lane.advance_clock(5.1)
	await wait_physics_frames(3)
	assert_eq(lane.displayed_code(n), "EL")
	var view := lane.machine_view(n)
	var pins := view.deck.shark_pins()
	assert_eq(pins.size(), 2)
	if pins.size() != 2:
		return
	_assert_blocked(n, 2)
	assert_ne(pins[0], pins[1])
	for pin: Pin in pins:
		assert_true(view.deck.pins.has(pin))
		assert_eq(pin.state, Pin.State.SHARK)
		assert_eq(StringName(pin.get_meta(ComponentRegistry.META_COMPONENT)), owner)
	assert_eq(_clear_from_menu(owner).reason_id, InteractionSystem.OUT_OF_REACH)
	await _approach(n)
	_operate(partner, OperatorControls.STOP_RUN)
	assert_eq(_clear_from_menu(owner).reason_id, &"not_isolated", "stopping the partner alone cannot release this pin")
	assert_false(hand.is_holding())
	_assert_blocked(n, 2)
	_operate(n, OperatorControls.STOP_RUN)
	var first := mini(n, partner)
	var power := ComponentRegistry.mounted_id(OperatorControls.MAIN_POWER, first)
	_operate(first, OperatorControls.MAIN_POWER)
	assert_eq(center.controls.toggle_lockout(power), "")
	# Exercise menu selection of the upper pin and explicit selection of
	# the lower body, including the opposite-handed rigs of the second pair.
	var upper := view.stuck_object(GUIDE) as Pin
	assert_true(pins.has(upper))
	if upper == null:
		return
	var lower := pins[0] if pins[0] != upper else pins[1]
	assert_gt(upper.global_position.y, lower.global_position.y)
	var target := upper if n < 3 else lower
	var other := lower if target == upper else upper
	var axis := other.global_basis.y
	var result := _clear_from_menu(owner) if target == upper else action.perform_by_player(CLEAR, target)
	assert_true(result.allowed, result.reason)
	assert_false(result.validated)
	assert_eq(result.reason_id, &"pin_remaining")
	assert_eq(hand.held_kind, HandGrab.KIND_PIN)
	assert_eq(hand.held, target)
	assert_eq(target.state, Pin.State.HELD)
	assert_eq(view.stuck_object(GUIDE), other)
	var slot := lane.machine(n).removed_shark_slot
	assert_eq(slot, 2 if target == upper else 1)
	_assert_blocked(n, 1)
	assert_eq(_clear_from_menu(owner).reason_id, InteractionSystem.HANDS_ON)
	assert_eq(hand.held, target)
	_assert_blocked(n, 1)

	var saved: Dictionary = JSON.parse_string(JSON.stringify(lane.to_save()))
	assert_eq(LaneController.check_save_shape(saved), "")
	lane.start_lane(1, Config.MODE_FREE_BOWLING)
	await wait_physics_frames(3)
	assert_true(view.deck.shark_pins().is_empty())
	assert_false(hand.is_holding())
	assert_true(lane.load_save(saved))
	await wait_physics_frames(5)
	assert_true(lane.machine(n).safety.main_power_locked_out)
	assert_eq(lane.machine(n).removed_shark_slot, slot)
	_assert_blocked(n, 1)
	var remaining := view.stuck_object(GUIDE) as Pin
	assert_not_null(remaining)
	if remaining == null:
		return
	assert_eq(signf(remaining.global_basis.y.z), signf(axis.z), "restore the correct crossed pin")
	assert_gt(remaining.global_basis.y.dot(axis), 0.9, "the restored pin can settle against the guide")
	assert_true(view.deck.pins.has(remaining))
	assert_false(lane.interact(owner, CLEAR, &"", slot).allowed, "cannot remove the same slot twice")
	_assert_blocked(n, 1)
	result = _clear_from_menu(owner)
	assert_true(result.allowed and result.validated, result.reason)
	assert_eq(hand.held, remaining)
	assert_eq(lane.machine(n).removed_shark_slot, 0)
	assert_true(view.deck.shark_pins().is_empty())
	assert_null(view.stuck_object(GUIDE))
	assert_false(view.shark.linkage_held())
	assert_eq(lane.sensor_reading(SWITCH, n), "open")
	assert_false(lane.machine(n).probabilities.history[0].resolved, "verification still pending")
	# Leave the distributor before operating the restart controls.
	Input.action_release(&"crouch")
	player.global_position = RearLadder.for_gap(get_tree(), first).foot_approach() + Vector3.UP * 0.02
	player.velocity = Vector3.ZERO
	await wait_physics_frames(20)
	assert_eq(center.controls.toggle_lockout(power), "")
	_operate(first, OperatorControls.MAIN_POWER)
	_operate(first, OperatorControls.PHOTOSENSOR_RESTART)
	_operate(first, OperatorControls.SAFETY_RESTART)
	_operate(n, OperatorControls.STOP_RUN)
	_operate(partner, OperatorControls.STOP_RUN)
	assert_eq(lane.verification_status(n), &"pending")
	_operate(n, OperatorControls.SET_PINS)
	assert_eq(lane.verification_status(n), &"passed")
	assert_true(lane.machine(n).probabilities.history[0].resolved)
	assert_eq(lane.machine_state(n), &"running")
	assert_eq(lane.displayed_code(n), "")
	assert_true(lane.deliveries.is_empty())
