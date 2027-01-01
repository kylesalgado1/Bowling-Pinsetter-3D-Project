class_name PinsetterCycle
extends Node
## The pinsetter's cycle after a delivery: lowers the guard, detects and lifts the standing pins,
## sweeps the deadwood into the pit, sets the pins and raises the sweep.
##
## GS OSM section 4, first-ball detection and single-detect second ball.
## A first-ball gutter still requires detection and respotting of all ten.
## A strike is established by an empty detection pass before the sweep.
## An out-of-range stop returns the table to home, leaving the sweep guarding
## the pins. Clip timings and the capture radius are simulator estimates.
## A machine stop pauses every motion where it is (PinsetterView), so the cycle simply resumes
## after a restart. A table stroke waits while the view's table is blocked (J2: a wedged object
## holds it short of home, or it is still rising home after the repair): the table is never asked
## to move from two places at once.

signal cycle_finished()

const TABLE: StringName = &"table.assembly"
const SWEEP: StringName = &"sweep.assembly"
const FULL_RACK: int = 1023
## Service 4-11 steps 6–8 and 12–14. Keep the grip and release
## synchronized with the same inferred cam windows as shaft_contacts.gd.
const DETECT_B := 0.42
const DETECT_D := 0.54
const RESPOT_D := 0.23
const RESPOT_B := 0.73

var view: PinsetterView = null
var deck: PinDeck = null
var running: bool = false
## A parked guard and its return stroke also block new rack requests.
var guard_down: bool:
	get:
		return _cycle_guard or (view != null and (view.code_visuals.guard_parked() or view.driver.is_active(SWEEP, &"recover_parked_guard")))
var _cycle_guard := false
## The last unscored leave belongs to this lane. Neither an empty deck
## nor the ten newly placed by RESET should erase the stored combination.
var last_pattern: int = FULL_RACK
## The last cycle: "new_rack" or "respot" (tests and HUD).
var last_kind: String = ""
## Which throw this machine's rack is for: 1 for ten new pins, 2 for what a first throw left.
var throw_due: int = 1

var _generation: int = 0
## A delivery recorded while a cycle ran (a premature delivery, center_operations): its cycle
## runs next. -1 when none waits.
var _pending_mask: int = -1
var _pending_detect: bool = false
var _pending_gutter: bool = false
## Holders the new rack waits for (0 when the cycle is not waiting for pins).
var _waiting_holders: int = 0


func setup(pinsetter_view: PinsetterView, pin_deck: PinDeck) -> void:
	view = pinsetter_view
	deck = pin_deck
	if view.number == 1:
		EventBus.ball_detected.connect(_on_ball_detected)
		EventBus.delivery_recorded.connect(_on_delivery_recorded)
	# The view's reset clears the driver and emits pose_applied, which would resume a cycle waiting
	# in _detect: the cycle is dropped before that (reset_started), not after (lane_reset order).
	view.reset_started.connect(abort)
	EventBus.lane_reset.connect(_reset_cycle)


func _reset_cycle() -> void:
	abort()
	last_pattern = FULL_RACK
	throw_due = 1


func remember_leave(mask: int) -> void:
	if mask > 0 and mask < FULL_RACK:
		last_pattern = mask


## True while the new rack waits for the distributor to load empty holders.
func waiting_for_pins() -> bool:
	return running and _waiting_holders > 0


## Holders the waiting rack still needs (0 when not waiting).
func waiting_holders() -> int:
	return _waiting_holders if running else 0


## A manual rack request can wait behind the sweep return. Bowling stays
## blocked until the guard is home and the lane is ready for a delivery.
func is_ready(allow_guard_return: bool = false) -> bool:
	# A retained service stroke owns its motor even when no delivery is
	# active. A restart key must not also start an overlapping rack.
	if running or deck == null or deck.is_watching() or view.table_blocked() or view.driver.has_drive_command():
		return false
	if guard_down and not (allow_guard_return and view.driver.is_active(SWEEP, &"recover_parked_guard")):
		return false
	var lane: LaneController = LaneController.find(get_tree())
	return lane != null and lane.machine(view.number).state() == &"running"


## Only a guard, sweep or table stroke interrupted by STOP can leave a
## bad clearing position. Waiting at home for a load is not a stroke.
func interrupted() -> bool:
	if not (running or guard_down) or not view.driver.paused:
		return false
	for motion: Dictionary in view.driver.active_motions():
		if motion.component_id in [SWEEP, TABLE] and motion.action in [&"lower_guard", &"lower_to_detect", &"sweep_once", &"respot", &"lower_to_set", &"raise_waiting"]:
			return true
	return false


## Drops the running cycle (a new game or a loaded save resets the lane).
func abort() -> void:
	_generation += 1
	_pending_mask = -1
	_waiting_holders = 0
	if running:
		running = false
		view.manual_cycle = false
		if view.number == 1:
			EventBus.pinsetter_cycle_changed.emit(false)
	_cycle_guard = false


func _opportunity(kind: StringName, data: Dictionary = {}) -> void:
	var controller := LaneController.find(get_tree())
	if controller != null:
		controller.opportunity(view.number, kind, data)


func _on_ball_detected() -> void:
	if running or _cycle_guard:
		return
	_cycle_guard = true
	_opportunity(&"guard")
	# This same detection may have released the guard on a fault or
	# placed it on a pin. Let that stroke finish once, on restart.
	if view.driver.paused and (view.stuck_object(SWEEP) != null or view.code_visuals.guard_parked()):
		view.guard_held = true
		return
	view.driver.play(SWEEP, &"lower_guard")


func _on_delivery_recorded(_frame: int, ball: int, pinfall: int, foul: bool, next_mask: int, game_over: bool) -> void:
	var mask: int = FULL_RACK if game_over else next_mask
	last_pattern = mask
	var detect := ball == 1 and not foul
	if running:
		_pending_mask = mask
		_pending_detect = detect
		_pending_gutter = pinfall == 0 and detect
		return
	run_cycle(mask, detect, pinfall == 0 and detect)


## SET does not advance the score or use the tongs. Empty positions remain empty.
func set_pattern(wanted: int) -> void:
	view.manual_cycle = true
	run_cycle(wanted)


## Runs one cycle that leaves `next_mask` standing for the next ball.
func run_cycle(next_mask: int, detect_first: bool = false, keep_full_rack: bool = false) -> void:
	_generation += 1
	var generation: int = _generation
	running = true
	throw_due = 2 if keep_full_rack or (next_mask != FULL_RACK and next_mask != 0) else 1
	if view.number == 1:
		EventBus.pinsetter_cycle_changed.emit(true)
	# Reserve this one SET cycle immediately, but let the parked sweep
	# finish lifting before commanding a new drop. A reset cancels the wait.
	if view.driver.is_active(SWEEP, &"recover_parked_guard"):
		if not await _wait_motion(SWEEP, &"recover_parked_guard", generation):
			return
	if not _cycle_guard and view.code_visuals.guard_parked():
		_cycle_guard = true
		view.guard_held = true
	if not _cycle_guard:
		_cycle_guard = true
		if not await _motion(SWEEP, &"lower_guard", generation):
			return
	elif view.guard_held or view.driver.is_active(SWEEP, &"lower_guard"):
		if not await _wait_motion(SWEEP, &"lower_guard", generation):
			return
	var bridge := LaneController.find(get_tree())
	var cpu: RefCounted = bridge.machine(view.number).monitors.native if bridge != null else null
	var respot: bool
	if cpu != null:
		var plan: String = cpu.detection_plan(next_mask, view.manual_cycle, detect_first, keep_full_rack)
		respot = plan == "lift"
		detect_first = plan == "empty"
	else:
		respot = keep_full_rack or (not view.manual_cycle and next_mask != FULL_RACK and next_mask != 0)
	if respot:
		if not await _table_free(generation):
			return
		var controller := LaneController.find(get_tree())
		_opportunity(&"detect", {"standing_mask": next_mask, "uses_tongs": true})
		var blocked: bool = view.physical(NexgenCycle.SURFACE, ComponentStore.FIELD_OBSTRUCTION) == "pin"
		if controller != null and controller.sim.mode in FaultProfiles.MODES and (blocked or (view.number == 1 and deck.detect_out_of_range(next_mask))):
			last_kind = "out_of_range"
			# Hold the carriage at pin contact. The cam still turns a full
			# revolution and the controller samples the missing OOR at B.
			if not view.driver.play(TABLE, &"lower_to_detect"):
				return
			view.driver._active.back().off_spot = true
			if not await _wait_motion(TABLE, &"lower_to_detect", generation):
				return
			await _finish(generation)
			return
		if not await _detect(next_mask, generation):
			return
	elif detect_first:
		if not await _table_free(generation):
			return
		_opportunity(&"detect", {"standing_mask": 0, "uses_tongs": false})
		if not await _motion(TABLE, &"lower_to_detect", generation):
			return
	if not respot:
		# No other stroke comes before this rack's own. It drops while the sweep clears the deck.
		deck.receive_rack(next_mask if view.manual_cycle else FULL_RACK)
	if not await _motion(SWEEP, &"sweep_once", generation):
		return
	var gripped := _gripped_mask() if respot else 0
	var can_respot: bool = cpu.can_respot(respot, next_mask, gripped) if cpu != null else respot and (next_mask & ~gripped) == 0
	if can_respot:
		last_kind = "respot"
		if not await _table_free(generation):
			return
		deck.prepare_set(next_mask)
		if not await _motion(TABLE, &"respot", generation, PackedStringArray(), _tong_timing(next_mask, true)):
			return
		# The standing pins are back on the lane and the table is home. Its next stroke is a set.
		deck.receive_rack()
	else:
		last_kind = "new_rack"
		var wanted: int = next_mask if respot or view.manual_cycle else FULL_RACK
		deck.receive_rack(wanted)
		while true:
			var missing: PackedInt32Array = deck.prepare_set(wanted)
			if missing.is_empty():
				if not await _table_free(generation):
					return
				# Meanwhile a mechanic can have taken one of them out again.
				missing = deck.prepare_set(wanted)
				if missing.is_empty():
					break
			# Wait for the distributor to load the empty holders (pins travel from the pit). If pins
			# are out of the machine, they may never come: waiting_for_pins / PinDeck.pins_short.
			deck.await_loads(missing)
			_waiting_holders = missing.size()
			await deck.supply_changed
			_waiting_holders = 0
			if generation != _generation:
				return
		deck.hold_rack()
		# The solenoid opens the tongs on every clockwise turn that follows a pickup (Service 4-11
		# steps 12 to 14). It does not know that a tong missed its pin.
		var reopening := _tong_timing(next_mask, true, &"lower_to_set") if respot else {}
		if not await _motion(TABLE, &"lower_to_set", generation, PackedStringArray(), reopening):
			return
		if wanted != FULL_RACK:
			# The ball thrown at a partial rack is followed by a full one, as after a respot. The
			# pins that are not standing need its bows.
			deck.receive_rack()
	_opportunity(&"lift")
	await _finish(generation)


func _finish(generation: int) -> void:
	if not await _motion(SWEEP, &"raise_waiting", generation):
		return
	if release_command():
		return
	cycle_finished.emit()
	if view.number == 1:
		EventBus.ready_to_bowl.emit()


## A full cycle and a recovered stroke can both have a new scored
## delivery waiting. Return true when it has taken over the lane.
func release_command() -> bool:
	_cycle_guard = false
	running = false
	view.manual_cycle = false
	if _pending_mask >= 0:
		var pending: int = _pending_mask
		_pending_mask = -1
		run_cycle(pending, _pending_detect, _pending_gutter)
		return true
	if view.number == 1:
		EventBus.pinsetter_cycle_changed.emit(false)
	return false


## Detection stroke: the table lowers; the plates of the standing spots lift, their switch fingers
## are pushed and their tongs close; at the grip time the standing pins ride with the table.
func _detect(mask: int, generation: int) -> bool:
	remember_leave(mask)
	var extra: PackedStringArray = PackedStringArray()
	var timing := _tong_timing(mask, false)
	for spot: int in range(1, 11):
		if (mask & (1 << (spot - 1))) == 0:
			continue
		var plate := StringName("table.pin_detector_plate.%02d" % spot)
		if view.physical(plate, ComponentStore.FIELD_MECHANICAL) == "ok":
			for clip: String in _spot_clips(spot, ["table_pin_detector_plate_%02d__lift_on_pin", "table_pinholder_switch_finger_%02d__push_by_plate"]):
				extra.append(clip)
	view.driver.play(TABLE, &"lower_to_detect", extra, 0.0, -1.0, false, true, timing)
	var stroke_time: float = 0.0
	while generation == _generation and view.driver.is_active(TABLE, &"lower_to_detect"):
		stroke_time = view.driver.motion_time(TABLE, &"lower_to_detect")
		if stroke_time >= PinDeck.DETECT_GRIP_TIME and (timing.is_empty() or not view.stroke_probe.tongs_open()):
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
	# The rising table has already unloaded the detector plates and
	# switch fingers. Only contact on the next descent can lift them.
	return true


## Waits until the view's table may move (PinsetterView.table_blocked, J2) and no pin is falling
## into it. False when the cycle was aborted meanwhile.
func _table_free(generation: int) -> bool:
	while generation == _generation:
		if view.table_blocked():
			await view.table_released
		elif deck.rack_falls():
			await deck.rack_landed
		else:
			break
	return generation == _generation


func _gripped_mask() -> int:
	var mask: int = 0
	for pin: Pin in deck.pins:
		if pin.state == Pin.State.GRIPPED and pin.spot > 0:
			mask |= 1 << (pin.spot - 1)
	return mask


## Scale the imported hinge to the energized portion of the shaft turn.
## A stall, reversal or speed change then moves the solenoid linkage with the cam.
func _tong_timing(mask: int, opening: bool, stroke: StringName = &"respot") -> Dictionary:
	var action := stroke if opening else &"lower_to_detect"
	var seconds := view.driver.duration_of(view.driver.clips_of_motion(TABLE, action))
	var start := RESPOT_D if opening else DETECT_B
	var finish := RESPOT_B if opening else DETECT_D
	var timing: Dictionary = {}
	for spot: int in range(1, 11):
		if (mask & (1 << (spot - 1))) != 0:
			for clip: String in _spot_clips(spot, ["table_spotting_tong_%02d__close"]):
				timing[clip] = {"offset": seconds * start, "span": seconds * (finish - start), "reverse": opening}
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
	var start := 0.0
	match action:
		&"lower_guard": _opportunity(&"guard")
		&"sweep_once": _opportunity(&"sweep")
		&"respot", &"lower_to_set": _opportunity(&"set", {"uses_tongs": action == &"respot"})
		&"raise_waiting":
			# The imported lift starts with the complete drop. The board
			# is already down and must stay there if the drive just stopped.
			start = view.driver.duration_of(view.driver.clips_of_motion(SWEEP, &"lower_guard"))
	if not view.driver.play(component_id, action, extra, start, -1.0, false, true, timing):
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
