extends GutTest
## The same shovel and elevator housing can support a loose pin or trap it.
const LIFT := &"elevator.assembly"
const FIRST := &"elevator.shovel.01"
var hall: BowlingCenter
var lanes: LaneController
var before: Array


func before_each() -> void:
	before = [Config.game_mode, Config.assistance_level, Config.rng_seed]
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 779), "")
	lanes = hall.lane.controller
	lanes.clock_running = false
	lanes.configure_probabilities(FaultProfiles.factory(FaultProfiles.CUSTOM), 779)


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_game_mode(before[0])
	Config.set_assistance_level(before[1])
	Config.rng_seed = before[2]


func _drop(view: PinsetterView, at: Vector3, speed: float) -> Pin:
	var pin := view.deck.free_distributor_pin()
	pin.hold()
	pin.shark_return = true
	at.x += view.elevator.pin_center(0.0).x
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var pose := Transform3D(axis, at - axis.y * Pin.HEIGHT_M * 0.5)
	assert_true(pin.contacts_at(pose, Pin.FREE_MASK).is_empty(), "the pin starts clear of the steel")
	pin.release_at(pose)
	pin.linear_velocity = Vector3.RIGHT * speed
	return pin


func _contacts(pin: Pin) -> Array[StringName]:
	var ids: Array[StringName] = []
	for body: Node3D in pin.get_colliding_bodies():
		ids.append(ComponentRegistry.base_id(ComponentRegistry.component_of(body)))
	return ids


func test_a_side_brush_is_clear_until_the_head_catches_under_the_frame(remove: Variant = use_parameters([true, false])) -> void:
	var pins: Array[Pin] = []
	# The centering shoes and the return guides keep a head clear of the
	# lower frame. Above them it can still hang over the edge, so start
	# with the first shovel below the middle tie. Found by trial.
	for view: PinsetterView in hall.lane.views:
		view.elevator.advance = 0.879
		view.elevator._pose_chain()
	await wait_physics_frames(2)
	# Brush the post gently enough that the head stays over the edge
	# of the shovel after the rebound.
	for view: PinsetterView in hall.lane.views:
		pins.append(_drop(view, Vector3(-0.110, 0.652, -20.175), -0.25))
	# A side brush can rebound onto the chain before the pin comes to rest.
	# Check for simultaneous frame and shovel contact during the drop, then
	# independently check that the stopped shovel still supports each pin.
	var brushed: Dictionary[Pin, bool] = {}
	for step in 65:
		await get_tree().physics_frame
		for pin: Pin in pins:
			if brushed.has(pin):
				continue
			var contacts := _contacts(pin)
			if LIFT in contacts and FIRST in contacts:
				brushed[pin] = true
	var resting := PackedFloat32Array()
	for pin: Pin in pins:
		assert_true(brushed.has(pin), "pin brushed the frame while on the first shovel")
		assert_has(_contacts(pin), FIRST)
		assert_true(pin.is_free())
		resting.append(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y)
	lanes.clock_running = true
	# Lean the heads against the post again while the shovels rise. The
	# sensor samples only a moving chain, so the drop alone cannot test it.
	var rubbed: Dictionary[Pin, bool] = {}
	for step in 100:
		for pin: Pin in pins:
			if not rubbed.has(pin):
				pin.linear_velocity.x = -0.30
		await get_tree().physics_frame
		for pin: Pin in pins:
			var contacts := _contacts(pin)
			if LIFT in contacts and FIRST in contacts:
				rubbed[pin] = true
	for i: int in pins.size():
		var pin := pins[i]
		var view := hall.lane.views[i] as PinsetterView
		assert_true(rubbed.has(pin), "pin rubs along the frame while its shovel rises")
		assert_gt(pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5).y, resting[i] + 0.02)
		assert_true(pin.is_free())
		assert_null(view.stuck_object(LIFT))
		assert_true(view.elevator.is_turning())
		assert_eq(lanes.displayed_code(view.number), "")
		if remove:
			pin.hold()
			pin.release_at(view.deck.spots[2].translated(Vector3.UP * 0.8))
	# Leave physics running throughout the watchdog interval. If left
	# aboard, the overhanging head later strikes the underside of the
	# middle tie.
	await wait_physics_frames(740 if remove else 1580)
	for view: PinsetterView in hall.lane.views:
		if remove:
			assert_null(view.stuck_object(LIFT))
			assert_true(view.elevator.is_turning())
			assert_gt(view.elevator.pulses_sent, 0)
			assert_eq(lanes.displayed_code(view.number), "")
		else:
			var pin := pins[view.number - 1]
			assert_same(view.stuck_object(LIFT), pin)
			# Check the actual contact pair. The pin can catch at different
			# heights depending on how far its head slips under the frame.
			var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
			var under_frame := false
			var on_shovel := false
			for i: int in state.get_contact_count():
				var body := state.get_contact_collider_object(i) as Node3D
				var id := ComponentRegistry.base_id(ComponentRegistry.component_of(body))
				var normal := state.get_contact_local_normal(i)
				if id == LIFT and normal.y < -0.5:
					under_frame = true
				if id == FIRST and normal.y > 0.5:
					on_shovel = true
			assert_true(under_frame, "downward contact from the steel above the pin")
			assert_true(on_shovel, "upward contact from the first shovel")
			assert_false(view.elevator.is_turning())
			assert_eq(lanes.displayed_code(view.number), "EJ")


func test_a_pin_trapped_under_the_entry_deflector_still_stops_the_shovel() -> void:
	var view := hall.lane.view
	var lift := view.elevator
	# The low shoe and its cover (ElevatorGuides.ENTRY) now fill this place
	# under the entry deflector. A pin can no longer lie there.
	var axis := Basis(Vector3.BACK, PI * 0.5)
	var under := Vector3(lift.pin_center(0.0).x + 0.090, -0.160, -20.170)
	var shoe := view.deck.free_distributor_pin().contacts_at(
		Transform3D(axis, under - axis.y * Pin.HEIGHT_M * 0.5), PhysicsLayers.PIN_CONTACT)
	assert_true(shoe.any(func(hit: Dictionary) -> bool: return ComponentRegistry.component_of(hit.collider) == &"elevator.guides"),
		"the guides keep a pin from under the entry deflector")
	# The next steel above it is the middle tie. The shovel retains the
	# loose pin, with clearance below the tie until the drive raises the
	# tray. Both positions were found by trial.
	lift.advance = 0.894
	lift._pose_chain()
	await wait_physics_frames(3)
	var pin := _drop(view, Vector3(0.090, 0.667, -20.170), 0.0)
	var limit := pin.max_contacts_reported
	await wait_physics_frames(15)
	assert_null(view.stuck_object(LIFT), "nothing holds the pin before the shovel rises")
	lanes.clock_running = true
	await wait_physics_frames(185)
	lanes.clock_running = false
	assert_same(view.stuck_object(LIFT), pin)
	assert_false(lift.is_turning())
	lanes.advance_clock(6.0)
	assert_eq(lanes.displayed_code(), "EJ")
	# Let go above the table, at the waiting rack. The machine has stopped,
	# so a pin out of a jam stays loose and keeps the limit of a free pin.
	pin.release_at(view.deck.spots[2].translated(Vector3.UP * 0.8))
	await wait_physics_frames(3)
	assert_null(view.stuck_object(LIFT))
	assert_eq(pin.max_contacts_reported, limit)
