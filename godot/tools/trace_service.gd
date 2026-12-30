extends "res://tools/trace_simulation.gd"
## The second recorded scenario: a jam, its repair and a mechanic's round by key presses. It records what
## tools/trace_simulation.gd does and, tick by tick, every change of every contact and of the mechanic's stance.
##
##   godot --headless --fixed-fps 120 --path godot res://tools/trace_service.tscn -- --out=service.json
##
## A foreign object waits in the table of lane 1. The next ball brings the machine to a stop with J1, and
## RESET and SET leave it standing. The mechanic isolates it, inspects the jam, takes it out and restarts the
## machine, while the other three set pins. Then the mechanic switches lane 1 off again and makes the whole
## round: up the rear ladder, sideways between the machines, along the front catwalk, down to the lane, lying
## under the pinsetter, up again over the edge and back down the ladder.
## It needs nothing that was not there before the redesign, so the same file runs on the old project.

signal stepped

const JAMMED: StringName = &"table.swing_shaft"

var player: PlayerController = null
var building: CenterBuilding = null
var deck: ServiceAisle.Catwalk = null
var _readings: Array[Dictionary] = [{}, {}, {}, {}]
var _stance: Array = []


func _init() -> void:
	seconds = 90


func _script_step() -> void:
	if tick == 0:
		_round_trip()
	# The other lanes go on working the whole time. A machine that is not ready refuses.
	if tick % (18 * HZ) == 0:
		for number: int in [2, 3, 4]:
			_note_args(&"set_pins", [number, hall.lane.request_set(number)])
	stepped.emit()


func _record() -> void:
	super()
	for index: int in 4:
		var now: Dictionary = lanes.sensor_readings(index + 1)
		for contact: Variant in now:
			if now[contact] != _readings[index].get(contact):
				_note_args(&"contact", [index + 1, str(contact), now[contact]])
		_readings[index] = now
	if player != null:
		var stance: Array = [player.is_sideways(), player.is_prone(), player.is_crouched(), player.is_climbing(), player.is_on_floor()]
		if stance != _stance:
			_stance = stance
			_note_args(&"stance", stance)


# --- the round ------------------------------------------------------------------------------------

func _round_trip() -> void:
	player = hall.services.player
	building = CenterBuilding.find(get_tree())
	deck = building.aisle.catwalk
	_check(lanes.force_fault("J1", "foreign_object", 0), "the jam was refused")
	_check(hall.lane.bowler.throw_ball(power), "the delivery was refused")
	if not await _until(func() -> bool: return lanes.machine_state() == &"stopped_fault", 30.0, "lane 1 did not stop"):
		return
	_check(lanes.displayed_code() == "J1", "the display shows " + lanes.displayed_code())
	await _ticks(HZ)
	_check(player.set_role(PlayerController.ROLE_MECHANIC).is_empty(), "the mechanic was refused")
	if await _repair():
		await _trip()


func _repair() -> bool:
	_do(OperatorControls.RESET, &"operate_control")
	_restart()
	_check(lanes.machine_state() != &"running", "the machine ran although it was jammed")
	await _ticks(2 * HZ)
	_do(OperatorControls.MECHANIC_STOP, &"operate_control")
	_check(lanes.is_isolated(), "lane 1 is not isolated")
	_do(JAMMED, &"inspect")
	_check(lanes.confirmed_root_cause() == {"code": "J1", "cause_id": "foreign_object"}, "the cause was not found")
	await _ticks(HZ)
	_do(JAMMED, &"clear_obstruction")
	if not await _until(func() -> bool: return lanes.reported_switch(&"table.switch_ts1") == "open", 3.0, "TS1 stayed closed"):
		return false
	await _ticks(HZ)
	# Both hands must be free for the ladder.
	_check(hall.services.hand.drop(), "nothing was taken out of the machine")
	_do(OperatorControls.RESET, &"operate_control")
	_check(lanes.verification_status() != &"passed", "RESET counted as a repair")
	_do(OperatorControls.MECHANIC_STOP, &"operate_control")
	_restart()
	_check(lanes.machine_state() == &"running", "the machine did not restart")
	_check(lanes.verification_status() == &"passed", "the repair was not proven")
	return await _until(func() -> bool: return hall.lane.cycle.is_ready(), 40.0, "lane 1 did not get ready")


## The front switch to STOP and back to RUN, then SET.
func _restart() -> void:
	if hall.controls.stop_run_at_run():
		_do(OperatorControls.STOP_RUN, &"operate_control")
	_do(OperatorControls.STOP_RUN, &"operate_control")
	hall.services.interaction.select(OperatorControls.SET_PINS)
	hall.services.interaction.perform(&"operate_control")


func _do(part: StringName, what: StringName) -> void:
	var interaction: InteractionSystem = hall.services.interaction
	_check(interaction.select(part), "%s cannot be selected" % part)
	var result: InteractionResult = interaction.perform(what)
	_check(result.allowed, "%s %s: %s" % [what, part, result.reason])


## Only the first place is set by hand. Everything after it is walked, climbed and crawled.
func _trip() -> void:
	_check(hall.controls.operate(OperatorControls.MECHANIC_STOP).is_empty() and hall.controls.operate(OperatorControls.MAIN_POWER).is_empty(), "lane 1 stayed on")
	var gap_x: float = deck.passage_for_gap(1).center_x
	var rear: float = deck.GALLERY_REAR_Z
	var aisle_y: float = building.aisle.mechanic_top_y
	player.global_position = Vector3(gap_x, aisle_y + 0.03, rear - 0.63)
	player.velocity = Vector3.ZERO
	await _ticks(25)
	await _climb_ladder(PI, deck.DECK_Y)
	await _press(Config.TOGGLE_SIDEWAYS, 3)
	await _ticks(3)
	_check(player.is_sideways(), "not sideways")
	await _walk_to(Vector2(gap_x, deck.ladder_z))
	await _walk_to(Vector2(building.lane_center_x(1), deck.ladder_z))
	# Forward over the edge, down to the lane.
	player.set_look(PI, -0.5)
	await _press(&"move_forward", 120)
	await _ticks(25)
	_check(absf(player.global_position.y - deck.floor_y) < 0.03, "not at the level of the lane")
	Input.action_press(&"crouch")
	await _ticks(30)
	await _press(&"crawl", 2)
	_check(player.is_prone(), "not lying down")
	player.set_look(0.0, 0.0)
	await _press(&"move_forward", 260)
	await _ticks(25)
	_check(player.global_position.z < deck.REAR_Z - 0.2, "not under the pinsetter")
	Input.action_press(&"move_back")
	var slot: float = (deck.FRONT_Z + deck.mask_z) * 0.5
	await _until(func() -> bool: return player.global_position.z >= slot - 0.03, 4.0, "stuck under the pinsetter")
	Input.action_release(&"move_back")
	Input.action_release(&"crouch")
	await _ticks(24)
	var edge: Vector3 = Vector3(player.global_position.x, deck.DECK_Y - deck.THICKNESS * 0.5, deck.FRONT_Z) - player.eye.global_position
	player.set_look(0.0, atan2(edge.y, -edge.z))
	await _ticks(6)
	await _send_interact()
	_check(player.is_climbing(), "no way up")
	await _until(func() -> bool: return not player.is_climbing(), 3.0, "the climb did not end")
	await _ticks(32)
	_check(player.is_sideways() and absf(player.global_position.y - deck.DECK_Y) < 0.03, "not on the catwalk")
	await _walk_to(Vector2(gap_x, deck.ladder_z))
	await _walk_to(Vector2(gap_x, rear + 0.44))
	await _climb_ladder(0.0, aisle_y)
	_check(not player.is_sideways(), "still sideways in the aisle")


# --- steps ----------------------------------------------------------------------------------------

func _ticks(count: int) -> void:
	for i: int in count:
		await stepped


func _until(done: Callable, limit_s: float, problem: String) -> bool:
	for i: int in int(limit_s * HZ):
		if done.call():
			return true
		await stepped
	_check(false, problem)
	return false


func _press(action: StringName, for_ticks: int) -> void:
	Input.action_press(action)
	await _ticks(for_ticks)
	Input.action_release(action)


func _send_interact() -> void:
	for pressed: bool in [true, false]:
		var event: InputEventAction = InputEventAction.new()
		event.action = &"interact"
		event.pressed = pressed
		Input.parse_input_event(event)
		await _ticks(2)


func _walk_to(goal: Vector2) -> void:
	Input.action_press(&"move_forward")
	for i: int in 600:
		var way: Vector2 = goal - Vector2(player.global_position.x, player.global_position.z)
		if way.length() < 0.065:
			break
		player.set_look(atan2(-way.x, -way.y), 0.0)
		await stepped
	Input.action_release(&"move_forward")
	await _ticks(35)
	var left: float = goal.distance_to(Vector2(player.global_position.x, player.global_position.z))
	_check(left < 0.11, "%.2f m from %s" % [left, goal])


func _climb_ladder(yaw: float, to_y: float) -> void:
	player.set_look(yaw, 0.0)
	await _press(&"jump", 1)
	_check(player.is_climbing(), "the ladder was refused")
	await _until(func() -> bool: return not player.is_climbing(), 4.0, "the ladder has no end")
	await _ticks(20)
	_check(absf(player.global_position.y - to_y) < 0.055, "at %.2f instead of %.2f" % [player.global_position.y, to_y])
