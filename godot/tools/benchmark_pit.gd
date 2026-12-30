extends Node
## --headless --fixed-fps 120 --path godot res://tools/benchmark_pit.tscn
## Append -- --full-rack for an endurance run across four complete
## chain revolutions. The original 50 second throughput check remains.
## --settle-ticks=N runs the drive for N ticks before requesting SET.
## This changes the chain angle and lets the parked spares settle.
## Four concurrent SET cycles. Observe both sides of the deck update so
## fast free flight in Jolt cannot be mistaken for a scripted reposition.
const HZ := 120
const DEADLINE := HZ * 50
const REVOLUTIONS := 4
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const TIP := Vector3.UP * Pin.HEIGHT_M
# No part of the pin should move during a deck update. Jolt has
# already advanced the body before the first sample of each tick.
const POSE_EPSILON := 0.000001
# Even the initial sweep strike in this trial travels under 50 mm in
# one tick. Catch a deep belt contact ejecting a loose pin through it.
const MAX_FREE_STEP := 0.090
# Compare displacement of the centre of *mass* with Jolt's post-step
# velocity. This catches penetration corrections even at low speed.
const MAX_CORRECTION := 0.010
# Clear of the throat and below the first top cam. A loose pin briefly
# touching the teeth or rolling off a passenger does not count.
const WEIGH_HEIGHT := 0.55

class Trial:
	var view: PinsetterView
	var deck: PinDeck
	var ids: Dictionary[int, bool] = {}
	var rack: Dictionary[Pin, Transform3D] = {}
	var previous: Dictionary[Pin, Vector3] = {}
	var entered: Dictionary[Pin, bool] = {}
	var cog: Dictionary[Pin, Vector3] = {}
	var velocity: Dictionary[Pin, Vector3] = {}
	var passed: Dictionary[Pin, bool] = {}
	var landed: Dictionary[Pin, bool] = {}
	var impacts: Dictionary[Pin, bool] = {}
	var last_crossing := -INF
	var clearance := INF
	var max_rise := 0.0
	var correction := 0.0
	var worst := ""
	var doubles := 0
	var tray_loads := {}
	var first_pick := -1
	var lifted: Dictionary[Pin, bool] = {}
	var discharged: Dictionary[Pin, bool] = {}
	var max_step := 0.0
	var max_end := 0.0
	var max_tick := 0.0
	var handoff := 0.0
	var last_entry := -1
	var first_full := -1
	var last_lift := -1
	var peak := 0
	var jumps := 0

var floor_scene: BowlingLane
var trials: Array[Trial] = []
var errors := PackedStringArray()
var tick := 0
var ready_to_measure := false
var deadline := DEADLINE
var settle_ticks := 3


func _ready() -> void:
	process_physics_priority = 1000
	Config.set_game_mode(Config.MODE_SANDBOX)
	Config.rng_seed = 779
	floor_scene = BowlingLane.new()
	add_child(floor_scene)
	var lanes := floor_scene.controller
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), Config.rng_seed)
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--settle-ticks="):
			var value := arg.trim_prefix("--settle-ticks=")
			if not value.is_valid_int() or value.to_int() < 3:
				push_error("--settle-ticks expects an integer of at least 3 for lane setup")
				get_tree().quit(2)
				return
			settle_ticks = value.to_int()
			lanes.clock_running = true
	for frame: int in settle_ticks:
		await get_tree().physics_frame
	_check(Engine.physics_ticks_per_second == HZ and floor_scene.views.size() == 4, "expected four lanes at 120 Hz")
	var all_ids := {}
	for view: PinsetterView in floor_scene.views:
		var t := Trial.new()
		t.view = view
		t.deck = view.deck
		if "--full-rack" in OS.get_cmdline_user_args():
			deadline = ceili(REVOLUTIONS * t.deck._lift._shovels.size() * ElevatorDrive.PULSE_INTERVAL_S * HZ)
		trials.append(t)
		_check(t.deck._pickup != null and lanes.machine(view.number).monitors.native != null, "native mechanics and controller required")
		for pin: Pin in t.deck.pins:
			t.ids[pin.get_instance_id()] = true
			all_ids[pin.get_instance_id()] = true
			if pin.state == Pin.State.DECK:
				t.rack[pin] = pin.global_transform
				t.previous[pin] = pin.global_transform * MID
				t.cog[pin] = pin.to_global(pin.center_of_mass)
				t.velocity[pin] = pin.linear_velocity
		_check(t.ids.size() == 22 and t.rack.size() == 10 and t.deck.standing_mask() == 1023, "bad starting rack")
	_check(all_ids.size() == 88, "expected 88 distinct pins")
	for t: Trial in trials:
		var reason := floor_scene.request_set(t.view.number)
		_check(reason.is_empty(), "SET refused %s" % reason)
	if not errors.is_empty():
		_report()
		return
	ready_to_measure = true
	while ready_to_measure:
		tick += 1
		for t: Trial in trials:
			for pin: Pin in t.rack:
				t.rack[pin] = pin.global_transform
		await get_tree().physics_frame


func _check(ok: bool, reason: String) -> void:
	if not ok and not errors.has(reason):
		errors.append(reason)


# A fast pin can strike a stationary one late in a CCD step. The solver
# reports post-impact velocity for both. Collect the pairs before updating
# any cached velocity so the result is independent of pin numbering.
func _swept_contacts(t: Trial) -> void:
	t.impacts.clear()
	for pin: Pin in t.rack:
		if not pin.continuous_cd or t.velocity[pin].length() <= 1.5 or pin.get_contact_count() == 0:
			continue
		t.impacts[pin] = true
		var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
		for i: int in state.get_contact_count():
			var other := state.get_contact_collider_object(i) as Pin
			if other != null and t.rack.has(other) and not state.get_contact_impulse(i).is_zero_approx():
				t.impacts[other] = true


func _physics_process(_delta: float) -> void:
	if not ready_to_measure:
		return
	var full := true
	for t: Trial in trials:
		var n := t.view.number
		var deck := t.deck
		var seen := {}
		for pin: Pin in deck.pins:
			if not is_instance_valid(pin) or pin.is_queued_for_deletion() or pin.get_parent() != deck or not t.ids.has(pin.get_instance_id()):
				_check(false, "inventory changed on lane %d" % n)
				_report()
				return
			seen[pin.get_instance_id()] = true
		_check(deck.pins.size() == 22 and seen.size() == 22, "inventory count on lane %d" % n)
		var queue := 0
		_swept_contacts(t)
		for pin: Pin in t.rack:
			var released: bool = deck._on_path.get(pin, {}).get("tray", 0) < 0
			if released:
				t.discharged[pin] = true
				if deck._on_path[pin].get("landed", false):
					t.landed[pin] = true
			if pin.freeze:
				_check(false, "lane %d %s froze during circulation" % [n, pin.name])
			var pose := pin.global_transform
			var old := t.rack[pin]
			var midpoint := pose * MID
			# An entire tick includes the sweep strike and free flight.
			# Test the guided part separately, after Jolt flushes its poses.
			var travel := midpoint.distance_to(t.previous[pin])
			t.max_tick = maxf(t.max_tick, travel)
			if pin.state == Pin.State.PIT and travel > MAX_FREE_STEP:
				# Keep contact-driven travel separate from any write to the
				# transform in the deck update measured below.
				var contacts := PackedStringArray()
				for body: Node3D in pin.get_colliding_bodies():
					contacts.append(body.name)
				_check(false, "lane %d tick %d %s moved %.1f mm in a physics step from %s to %s, speed %.2f m/s, spin %.2f rad/s, contacts [%s]" % [
					n, tick, pin.name, travel * 1000.0, t.previous[pin], midpoint,
					pin.linear_velocity.length(), pin.angular_velocity.length(), ", ".join(contacts)])
			var here := pose * pin.center_of_mass
			var station := here - deck._lift.pin_center(0.0)
			if absf(station.z) < 0.32 and absf(station.x) < 0.78 and here.y > deck._band_y - 0.10:
				# At a CCD impact the pin can move at its incoming speed
				# for part of the tick and rebound for the remainder. Check
				# against that segment, including its post-solve endpoint.
				var step_m := here - t.cog[pin]
				var expected := pin.linear_velocity / HZ
				if t.impacts.has(pin):
					expected = Geometry3D.get_closest_point_to_segment(step_m, t.velocity[pin] / HZ, expected)
				var residual := (step_m - expected).length()
				if residual > t.correction:
					t.correction = residual
					t.worst = "%s at tick %d" % [pin.name, tick]
			var height := here.y - deck._band_y
			if absf(station.x) < 0.24 and absf(station.z) < 0.135 and height >= 0.18 and height < 1.40:
				var rise := here.y - t.cog[pin].y
				t.max_rise = maxf(t.max_rise, rise)
				# An independent beam catches a stacked passenger even if
				# only the bottom pin is registered by the machine.
				if height >= WEIGH_HEIGHT and height - rise < WEIGH_HEIGHT:
					var spacing := deck._lift.advance - t.last_crossing
					t.clearance = minf(t.clearance, spacing)
					t.last_crossing = deck._lift.advance
					if spacing < 0.75 * deck._lift._pitch:
						t.doubles += 1
						_check(false, "lane %d overlapping loads at tick %d" % [n, tick])
					t.passed[pin] = true
			t.velocity[pin] = pin.linear_velocity
			t.cog[pin] = here
			t.previous[pin] = midpoint
			var step := midpoint.distance_to(old * MID)
			var ends := maxf(pose.origin.distance_to(old.origin), (pose * TIP).distance_to(old * TIP))
			t.max_step = maxf(t.max_step, step)
			t.max_end = maxf(t.max_end, ends)
			if not pose.is_finite() or not pose.is_equal_approx(old) or step > POSE_EPSILON or ends > POSE_EPSILON:
				t.jumps += 1
				if t.jumps == 1:
					_check(false, "lane %d tick %d %s moved %.1f mm at centre, %.1f mm at ends" % [n, tick, pin.name, step * 1000, ends * 1000])
			if deck._on_path.has(pin):
				var entry: Dictionary = deck._on_path[pin]
				if not t.entered.has(pin):
					t.entered[pin] = true
					t.handoff = maxf(t.handoff, step)
					t.last_entry = tick
				if entry.tray == 0:
					queue += 1
				elif entry.tray > 0 and entry.has("lift_s") and here.y >= deck._band_y + WEIGH_HEIGHT and not t.lifted.has(pin):
					if not t.passed.has(pin) or deck.intake._support(pin) != entry.tray:
						continue
					var prior: float = t.tray_loads.get(entry.tray, -INF)
					if deck._lift.advance - prior < deck._lift._pitch:
						t.doubles += 1
						_check(false, "lane %d two pins on shovel %d" % [n, entry.tray])
					t.tray_loads[entry.tray] = deck._lift.advance
					if t.first_pick < 0:
						t.first_pick = tick
					t.lifted[pin] = true
					t.last_lift = tick
		t.peak = maxi(t.peak, queue)
		if deck.loaded_count() == 10 and deck.standing_mask() == 1023 and t.entered.size() == 10 and not floor_scene.cycles[n - 1].running:
			if t.first_full < 0:
				t.first_full = tick
		else:
			full = false
		if t.lifted.size() != 10 or t.discharged.size() != 10 or t.landed.size() != 10:
			full = false
		if floor_scene.controller.displayed_code(n) != "":
			_check(false, "lane %d fault %s" % [n, floor_scene.controller.displayed_code(n)])
	if full or tick >= deadline:
		_report()


func _report() -> void:
	ready_to_measure = false
	var results := []
	for t: Trial in trials:
		var n := t.view.number
		var ready := t.deck.loaded_count() == 10 and t.deck.standing_mask() == 1023 and not floor_scene.cycles[n - 1].running
		_check(ready and t.lifted.size() == 10 and t.discharged.size() == 10 and t.landed.size() == 10 and t.view.shark.pins_passed >= 8 and t.first_full > 0, "lane %d incomplete rack exchange" % n)
		_check(t.max_rise < 0.012, "lane %d pin rose %.1f mm in one step" % [n, 1000 * t.max_rise])
		_check(t.correction <= MAX_CORRECTION, "lane %d %.1f mm contact correction on %s" % [n, 1000 * t.correction, t.worst])
		var waiting := {}
		for pin: Pin in t.rack:
			if is_instance_valid(pin) and not t.lifted.has(pin):
				waiting[pin.name] = {"state": Pin.State.keys()[pin.state], "midpoint": str(pin.global_transform * MID)}
		results.append({"lane": n, "entered": t.entered.size(), "lifted": t.lifted.size(), "discharged": t.discharged.size(), "peak_queue": t.peak,
			"landed": t.landed.size(), "max_rise_mm": 1000.0 * t.max_rise,
			"spacing_mm": t.clearance * 1000.0 if is_finite(t.clearance) else 0.0,
			"double_loads": t.doubles, "first_pick": t.first_pick, "correction_mm": t.correction * 1000, "worst": t.worst,
			"last_entry": t.last_entry, "last_lift": t.last_lift, "first_full": t.first_full,
			"shark": t.view.shark.pins_passed, "holders": t.deck.loaded_count(), "standing": t.deck.standing_mask(),
			"max_tick_mm": t.max_tick * 1000, "awaiting_lift": waiting,
			"max_step_mm": t.max_step * 1000, "max_end_mm": t.max_end * 1000, "handoff_mm": t.handoff * 1000, "jumps": t.jumps})
	print("GS_PIT ", JSON.stringify({"ticks": tick, "settle_ticks": settle_ticks, "lanes": results, "errors": errors}))
	get_tree().quit(0 if errors.is_empty() else 1)
