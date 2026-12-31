extends Node
## Run with --headless --fixed-fps 120 res://tools/benchmark_transfers.tscn.
## Observe the mounted rigs from outside. No direct solver calls, forced faults,
## clock advances or pin positioning on the incoming side of a transfer.

const MAIN := preload("res://scenes/bowling_center/main.tscn")
const HZ := 120
const SEED_VALUE := 431
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const MAX_STEP := 0.045 # m per tick, above free fall from the highest slot
const MAX_SUNK := 0.006 # m, as in test_overflow_return.gd

class Trial:
	var number: int
	var deck: PinDeck
	var source: Pin
	var outgoing: Pin
	var spot: int
	var start: Vector3
	var target: Vector3
	var previous: Vector3
	var intermediate := 0
	var max_step := 0.0
	var loaded := -1
	var obstacle: StaticBody3D
	var inserted := -1
	var cleared := -1
	var stopped := 0
	var longest_stop := 0

var hall: BowlingCenter
var lanes: LaneController
var owners: Dictionary[int, int] = {}
var errors := PackedStringArray()
var results: Array[Dictionary] = []


func _ready() -> void:
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.rng_seed = SEED_VALUE
	hall = MAIN.instantiate() as BowlingCenter
	add_child(hall)
	UiRoot.find(get_tree()).close_all()
	lanes = hall.lane.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), SEED_VALUE)
	# Ten pins in the holders, and the spares in the first slots above them.
	for view: PinsetterView in hall.lane.views:
		view.deck.reset_all(PinDeck.FULL_RACK, true)
	for i: int in 12:
		await get_tree().physics_frame
	_check(Engine.physics_ticks_per_second == HZ, "expected 120 Hz")
	for view: PinsetterView in hall.lane.views:
		_check(view.elevator.physics != null and lanes.machine(view.number).monitors.native != null, "native engines required")
		for pin: Pin in view.deck.pins:
			owners[pin.get_instance_id()] = view.number
	_check(owners.size() == 88, "expected 88 original pins")
	await _exchange(false)
	if errors.is_empty():
		await _exchange(true)
	print("GS_TRANSFERS ", JSON.stringify({"lanes": hall.lane.views.size(), "distinct_pins": owners.size(),
		"exchanges": results, "errors": errors}))
	get_tree().quit(0 if errors.is_empty() else 1)


func _check(ok: bool, detail: String) -> void:
	if not ok and not errors.has(detail):
		errors.append(detail)


func _exchange(obstruct: bool) -> void:
	var trials: Array[Trial] = []
	for view: PinsetterView in hall.lane.views:
		var t := Trial.new()
		t.number = view.number
		t.deck = view.deck
		t.source = t.deck.free_distributor_pin()
		if t.source == null:
			_check(false, "no spare on lane %d" % t.number)
			return
		t.spot = t.source.spot
		t.outgoing = t.deck.holder_pin(t.spot)
		if t.outgoing == null:
			_check(false, "empty starting holder on lane %d" % t.number)
			return
		t.start = t.source.global_transform * MID
		t.previous = t.start
		t.target = t.outgoing.global_transform * MID
		# Remove the occupied load through the same ownership change as a
		# hand pickup, leaving both its holder and the incoming path clear.
		t.deck.take_carried_pin(t.outgoing)
		t.outgoing.global_position += Vector3.UP * 3.0
		trials.append(t)
	for tick: int in range(1, 4 * HZ + 1):
		await get_tree().physics_frame
		var seated := 0
		for t: Trial in trials:
			_observe(t, tick, obstruct)
			if t.loaded > 0:
				seated += 1
		if seated == 4 or not errors.is_empty():
			break
	for t: Trial in trials:
		_check(t.loaded > 0 and t.intermediate > 1, "missing continuous transfer on lane %d" % t.number)
		_check(t.deck.loaded_mask() == 1023 and t.deck.standing_mask() == 1023, "incomplete rack on lane %d" % t.number)
		_check(lanes.displayed_code(t.number).is_empty(), "unexpected fault on lane %d" % t.number)
		if obstruct:
			_check(t.inserted > 0 and t.cleared > t.inserted and t.loaded > t.cleared and t.longest_stop >= 15,
				"missing obstruction and recovery on lane %d" % t.number)
		results.append({"lane": t.number, "holder": t.spot, "moving_samples": t.intermediate,
			"max_step_mm": t.max_step * 1000.0, "insert": t.inserted, "stop_ticks": t.longest_stop,
			"clear": t.cleared, "seated": t.loaded})


func _observe(t: Trial, tick: int, obstruct: bool) -> void:
	var suffix := " on lane %d" % t.number
	var seen := {}
	for pin: Pin in t.deck.pins:
		var id := pin.get_instance_id()
		seen[id] = true
		_check(owners.get(id, 0) == t.number and pin.get_parent() == t.deck and not pin.is_queued_for_deletion(),
			"pin changed owner" + suffix)
	_check(t.deck.pins.size() == 22 and seen.size() == 22 and t.outgoing.state == Pin.State.HELD, "lost inventory" + suffix)
	var current := t.source.global_transform * MID
	var step := current.distance_to(t.previous)
	t.max_step = maxf(step, t.max_step)
	_check(current.is_finite() and step <= MAX_STEP, "discontinuous trajectory" + suffix)
	var seated := t.deck.holder_pin(t.spot) == t.source
	_check(lanes.sensor_reading(NexgenCycle.holder(t.spot), t.number) == ("closed" if seated else "open"),
		"switch disagrees with physical load" + suffix)
	if seated:
		_check(t.source.state == Pin.State.HOLDER and current.distance_to(t.target) < 0.005, "wrong final seat" + suffix)
		if t.loaded < 0:
			t.loaded = tick
	else:
		_check(t.loaded < 0 and t.source.state == Pin.State.DISTRIBUTOR and t.deck.holder_pin(t.spot) == null,
			"incorrect transfer ownership" + suffix)
		var progress := current.distance_to(t.start)
		if progress > 0.002 and current.distance_to(t.target) > 0.002 and step > 0.00001:
			t.intermediate += 1
		if obstruct and t.inserted < 0 and progress > 0.01:
			_insert(t, tick)
		elif is_instance_valid(t.obstacle):
			_check(_sunk(t.source, t.obstacle) < MAX_SUNK, "pin overlaps barrier" + suffix)
			t.stopped = t.stopped + 1 if step < 0.0001 else 0
			t.longest_stop = maxi(t.longest_stop, t.stopped)
			# Independent clearance times expose shared transfer state.
			if tick - t.inserted >= 210 + 15 * t.number:
				t.obstacle.free()
				t.cleared = tick
	t.previous = current


## How deep the pin is in the barrier. A pin that lands on it goes in a little before it stops.
func _sunk(pin: Pin, barrier: Node3D) -> float:
	var depth := 0.0
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	for i: int in state.get_contact_count():
		if state.get_contact_collider_object(i) == barrier:
			var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
			depth = maxf(depth, -gap.dot(state.get_contact_local_normal(i)))
	return depth


func _insert(t: Trial, tick: int) -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.11, 0.032, 0.22)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	t.obstacle = StaticBody3D.new()
	t.obstacle.collision_layer = PhysicsLayers.WORLD if t.number % 2 == 0 else PhysicsLayers.LOOSE
	t.obstacle.collision_mask = 0
	t.obstacle.add_child(collider)
	hall.add_child(t.obstacle)
	t.obstacle.global_position = t.target
	t.inserted = tick
