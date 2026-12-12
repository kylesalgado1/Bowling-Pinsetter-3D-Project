class_name PinsetterCycle
extends Node
## The pinsetter's cycle after a delivery: lowers the guard, detects and lifts the standing pins,
## sweeps the deadwood into the pit, sets the pins and raises the sweep.
##
## gameplay_assumption (TODO(UNVERIFIED) in the contract): the GS operating cycle is not documented
## in the troubleshooting manual, and the core never emits motion_commanded, so the order and
## timing here are this track's. Only the motions are scripted; the pins move by physics (the
## sweep board pushes them, the table carries the pins it grips, see PinDeck), and the score comes
## from where the pins end up.
##
## Order (SPEC section 6 names the parts; the clips are Track 2's):
## - ball_detected: the sweep lowers to guard the deck.
## - delivery_recorded: if the next ball needs a new rack (strike, spare, frame done, game over):
##   sweep_once -> lower_to_set (holders swing, a full rack) -> raise_waiting.
##   Otherwise: lower_to_detect (detector plates and switch fingers of the standing spots, tongs
##   close and grip) -> sweep_once -> respot (the table sets the gripped pins back) -> raise_waiting.
## The motions it reports (PinsetterView.REPORTED_MOTIONS) are machine events: on a ball the core
## draws a fault on ball_detected, pins_settled and on each reported motion (3 on a new rack, 4 on
## a respot, plus lower_guard: 4 or 5 motion_completed per ball).
## A machine stop pauses every motion where it is (PinsetterView), so the cycle simply resumes
## after a restart. A table stroke waits while the view's table is blocked (J2: a wedged object
## holds it short of home, or it is still rising home after the repair): the table is never asked
## to move from two places at once.

signal cycle_finished()

const TABLE: StringName = &"table.assembly"
const SWEEP: StringName = &"sweep.assembly"
const FULL_RACK: int = 1023
## gameplay_assumption: the tongs close as the detection stroke nears the pins and open as the
## respot nears the deck (times into the clips, 30 fps).
const TONG_CLOSE_OFFSET_S: float = 0.62
const TONG_OPEN_OFFSET_S: float = 0.66

var view: PinsetterView = null
var deck: PinDeck = null
var running: bool = false
var guard_down: bool = false
## The last cycle: "new_rack" or "respot" (tests and HUD).
var last_kind: String = ""

var _generation: int = 0
## A delivery recorded while a cycle ran (a premature delivery, center_operations): its cycle
## runs next. -1 when none waits.
var _pending_mask: int = -1
## Holders the new rack waits for (0 when the cycle is not waiting for pins).
var _waiting_holders: int = 0


func setup(pinsetter_view: PinsetterView, pin_deck: PinDeck) -> void:
	view = pinsetter_view
	deck = pin_deck
	EventBus.ball_detected.connect(_on_ball_detected)
	EventBus.delivery_recorded.connect(_on_delivery_recorded)
	# The view's reset clears the driver and emits pose_applied, which would resume a cycle waiting
	# in _detect: the cycle is dropped before that (reset_started), not after (lane_reset order).
	view.reset_started.connect(abort)
	EventBus.lane_reset.connect(abort)


## True while the new rack waits for the distributor to load empty holders.
func waiting_for_pins() -> bool:
	return running and _waiting_holders > 0


## Holders the waiting rack still needs (0 when not waiting).
func waiting_holders() -> int:
	return _waiting_holders if running else 0


## True when a ball may be bowled: no cycle runs, the machine runs, the deck is not being watched.
func is_ready() -> bool:
	if running or deck == null or deck.is_watching() or view.table_blocked():
		return false
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and lane.machine_state() == &"running"


## Drops the running cycle (a new game or a loaded save resets the lane).
func abort() -> void:
	_generation += 1
	_pending_mask = -1
	_waiting_holders = 0
	if running:
		running = false
		EventBus.pinsetter_cycle_changed.emit(false)
	guard_down = false


func _on_ball_detected() -> void:
	if running or guard_down:
		return
	guard_down = true
	view.driver.play(SWEEP, &"lower_guard")


func _on_delivery_recorded(_frame: int, _ball: int, _pinfall: int, _foul: bool, next_mask: int, game_over: bool) -> void:
	var mask: int = FULL_RACK if game_over else next_mask
	if running:
		_pending_mask = mask
		return
	run_cycle(mask)


## Runs one cycle that leaves `next_mask` standing for the next ball.
func run_cycle(next_mask: int) -> void:
	_generation += 1
	var generation: int = _generation
	running = true
	EventBus.pinsetter_cycle_changed.emit(true)
	if not guard_down:
		guard_down = true
		if not await _motion(SWEEP, &"lower_guard", generation):
			return
	elif view.driver.is_active(SWEEP, &"lower_guard"):
		if not await _wait_motion(SWEEP, &"lower_guard", generation):
			return
	var respot: bool = next_mask != FULL_RACK and next_mask != 0
	if respot:
		if not await _table_free(generation):
			return
		if not await _detect(next_mask, generation):
			return
	if not await _motion(SWEEP, &"sweep_once", generation):
		return
	if respot and (next_mask & ~_gripped_mask()) == 0:
		last_kind = "respot"
		if not await _table_free(generation):
			return
		deck.prepare_set(next_mask)
		if not await _motion(TABLE, &"respot", generation, PackedStringArray(), _tong_timing(next_mask, true)):
			return
	else:
		last_kind = "new_rack"
		var wanted: int = FULL_RACK if not respot else next_mask
		var missing: PackedInt32Array = deck.prepare_set(wanted)
		while not missing.is_empty():
			# Wait for the distributor to load the empty holders (pins travel from the pit). If pins
			# are out of the machine, they may never come: waiting_for_pins / PinDeck.pins_short.
			_waiting_holders = missing.size()
			await deck.holder_loaded
			_waiting_holders = 0
			if generation != _generation:
				return
			missing = deck.prepare_set(wanted)
		if not await _table_free(generation):
			return
		if not await _motion(TABLE, &"lower_to_set", generation):
			return
	if not await _motion(SWEEP, &"raise_waiting", generation):
		return
	guard_down = false
	running = false
	if _pending_mask >= 0:
		var pending: int = _pending_mask
		_pending_mask = -1
		run_cycle(pending)
		return
	EventBus.pinsetter_cycle_changed.emit(false)
	cycle_finished.emit()
	EventBus.ready_to_bowl.emit()


## Detection stroke: the table lowers; the plates of the standing spots lift, their switch fingers
## are pushed and their tongs close; at the grip time the standing pins ride with the table.
func _detect(mask: int, generation: int) -> bool:
	var extra: PackedStringArray = PackedStringArray()
	var timing: Dictionary = {}
	for spot: int in range(1, 11):
		if (mask & (1 << (spot - 1))) == 0:
			continue
		for clip: String in _spot_clips(spot, ["table_pin_detector_plate_%02d__lift_on_pin", "table_pinholder_switch_finger_%02d__push_by_plate"]):
			extra.append(clip)
		for clip: String in _spot_clips(spot, ["table_spotting_tong_%02d__close"]):
			timing[clip] = {"offset": TONG_CLOSE_OFFSET_S}
	view.driver.play(TABLE, &"lower_to_detect", extra, 0.0, -1.0, false, true, timing)
	var stroke_time: float = 0.0
	while generation == _generation and view.driver.is_active(TABLE, &"lower_to_detect"):
		stroke_time = view.driver.motion_time(TABLE, &"lower_to_detect")
		if stroke_time >= PinDeck.DETECT_GRIP_TIME:
			break
		# A signal of the lane's own driver (not the tree): the wait ends with the lane.
		await view.driver.pose_applied
	if generation != _generation:
		return false
	if stroke_time < PinDeck.DETECT_GRIP_TIME and not view.driver.is_active(TABLE, &"lower_to_detect"):
		# The stroke was cleared before the tongs reached the pins (the machine was sent home):
		# nothing was gripped, so the cycle cannot go on.
		abort()
		return false
	deck.grip_standing(mask)
	if view.driver.is_active(TABLE, &"lower_to_detect"):
		if not await _wait_motion(TABLE, &"lower_to_detect", generation):
			return false
	# The plates and fingers drop back as the table rises off the pins (played back to rest).
	var back: PackedStringArray = PackedStringArray()
	for clip: String in extra:
		back.append(clip)
	if not back.is_empty():
		view.driver.play(TABLE, &"detector_return", back, view.driver.duration_of(back), 0.0)
	return true


## Waits until the view's table may move (PinsetterView.table_blocked, J2). False when the cycle
## was aborted meanwhile.
func _table_free(generation: int) -> bool:
	while generation == _generation and view.table_blocked():
		await view.table_released
	return generation == _generation


func _gripped_mask() -> int:
	var mask: int = 0
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.GRIPPED and pin.spot > 0:
			mask |= 1 << (pin.spot - 1)
	return mask


## The tongs of `mask` open during the respot (their close clips played backwards).
func _tong_timing(mask: int, opening: bool) -> Dictionary:
	var timing: Dictionary = {}
	for spot: int in range(1, 11):
		if (mask & (1 << (spot - 1))) != 0:
			for clip: String in _spot_clips(spot, ["table_spotting_tong_%02d__close"]):
				timing[clip] = {"offset": TONG_OPEN_OFFSET_S, "reverse": opening}
	return timing


func _spot_clips(spot: int, patterns: Array) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for pattern: Variant in patterns:
		var clip: String = str(pattern) % spot
		if view.driver.has_clip(clip):
			result.append(clip)
	return result


## Plays a motion and waits for it. False when the cycle was aborted meanwhile.
func _motion(component_id: StringName, action: StringName, generation: int, extra: PackedStringArray = PackedStringArray(), timing: Dictionary = {}) -> bool:
	if not view.driver.play(component_id, action, extra, 0.0, -1.0, false, true, timing):
		if not view.driver.is_active(component_id, action):
			push_error("PinsetterCycle: motion %s %s did not start" % [component_id, action])
			return false
	return await _wait_motion(component_id, action, generation)


func _wait_motion(component_id: StringName, action: StringName, generation: int) -> bool:
	while true:
		var args: Array = await view.motion_completed_local
		if generation != _generation:
			return false
		if args[0] == component_id and args[1] == action:
			return true
	return false
