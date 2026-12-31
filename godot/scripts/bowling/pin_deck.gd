class_name PinDeck
extends Node3D
## The pins of one lane and their whole path (SPEC section 6: pins physically travel deck -> pit
## -> elevator -> distributor -> setting table -> deck).
##
## - 22 pins: a GS machine holds 22 pins (GS-TS p.6-19). At start ten stand on the deck, ten wait
##   in the slots of the distributor and two are on their way through the machine (loads_early:
##   ten in the table's holders).
## - The deck (free rigid bodies) reports pins_settled(standing_mask) once per delivery, when the
##   ball has left the deck and every pin is still. Bit i = pin i+1 standing (docs/EVENTS.md).
## - Free pins ride the pit belt and rising shovel as rigid bodies. The
##   same bodies contact the turn wedges, shark, belts, flaps and bows
##   (pin_passed_shark: SharkDrive checks the count contact and requests a guide position). A flap
##   pushes a pin off the belts beside an open slot, and it falls in. From there it falls into the
##   empty pin holder below (pin_loaded(position)). Without an open slot it rides on into the
##   overflow chute, back to the pit. Holders load only while the table is home, and only when its
##   next stroke sets that rack (receive_rack). Until then the rack stays up. The EC
##   switch is pulsed by the elevator's shovels, not by pins (ElevatorDrive, 2026-12-11).
## - On the set stroke the holders swing the loaded pins down to the deck and release them on
##   their spots. The closed spotting tongs retain the pickup position of
##   a standing pin through the sweep and respot.
##
## Belt speeds, guide clearances and grip stiffness are estimates.
## See docs/RIGID_MACHINE.md for limits and physical regression tests.

signal pins_settled_local(standing_mask: int)
## A pin holder was loaded (the same moment as EventBus.pin_loaded).
signal holder_loaded(position: int)
## Wake a waiting set stroke on both arrivals and manual removals.
signal supply_changed()
## No pin falls from the slots to the table any more (rack_falls).
signal rack_landed()
## A pin on the path passed the shark's pin count switch (SharkDrive).
signal pin_passed_shark()
## The rack was rebuilt. SharkDrive can now restore a saved obstruction.
signal shark_pins_reset()

## gameplay_assumption (Kyle, 2026-12-23): the next rack stays up on the bows while the table
## detects, lifts and respots the pins still in play, and drops once the next stroke is its own.
## The manual loads the holders as soon as the table is home, so that a loaded rack rides along
## on the detection stroke (OSM 47-902735-000 pp. 1-15, 1-19, 2-10). True restores that order.
static var loads_early := false
const FULL_RACK := 1023
const PIN_COUNT: int = 22
## pin.max_diameter (USBC, assets/dimensions.json).
const PIN_RADIUS_M: float = 0.1210564 * 0.5
## lane.pin_spot_spacing (USBC, assets/dimensions.json).
const SPOT_SPACING_M: float = 0.3048
const ROW_SPACING_M: float = SPOT_SPACING_M * 0.8660254
## A free pin whose base is within this height of the deck and inside the deck area stands there.
const DECK_TOLERANCE_M: float = 0.03
## Settle detection (gameplay_assumption).
const SETTLE_STILL_S: float = 0.6
const SETTLE_TIMEOUT_S: float = 12.0
## Pin path travel speed, m/s (gameplay_assumption).
const PATH_SPEED: float = 1.4
## Sample the whole turning pin in substeps smaller than its neck radius.
const FEED_STEP_M := 0.01
const ElevatorExit := preload("res://scripts/bowling/elevator_exit.gd")
const ShovelLoad := preload("res://scripts/bowling/shovel_load.gd")
const OverflowReturn := preload("res://scripts/bowling/overflow_return.gd")
const BandRoll := preload("res://scripts/bowling/band_roll.gd")
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const FEED_MASK := PhysicsLayers.PINS | PhysicsLayers.CARRIED_PIN | PhysicsLayers.HELD_PIN | PhysicsLayers.BALL | PhysicsLayers.LOOSE
## Physical obstacles included in service clearance tests.
const BAND_MASK := FEED_MASK | PhysicsLayers.WORLD | PhysicsLayers.PIN_CONTACT
const GUIDE := &"shark.pin_guide"
## Half the opening between the side plates at the shark guide.
const INLET_HALF_M := 0.140
const BELT_TOP := 1.013
## Gameplay assumption. Reject a brief bounce before latching an actual
## wedge. Only the controller times the resulting held switch.
const WEDGE_SETTLE_S := 0.2
## Allow one pin diameter for intake and restored inventory. Once on
## the sheet, the native contact solver sets the actual spacing.
const BAND_PITCH_M := 0.123
const FRAME_CLEARANCE_M := 0.116
# Opposite corners of the right feed plate relative to the headpin.
# Mirror X for the left plate (tools/blender/pinsetter/elevator.py).
const DEFLECTOR_INNER := Vector3(0.34, -0.314, -1.830)
const DEFLECTOR_OUTER := Vector3(0.62, -0.120, -1.750)
const KICK_RECOVERY_S := 0.45
const KICK_RECOVERING := -1
const KICK_UNAVAILABLE := -2
const PIT_BAND_DROP_M: float = 0.15
## Slack around the pit's footprint for pins entering it (gameplay_assumption; less than the gap to
## the service aisle and to the rear walkway).
const PIT_MARGIN_M: float = 0.08
## Cam switch positions in nominal shaft seconds. The shaft may stall,
## coast or reverse. Opening a switch does not guarantee release.
const SET_RELEASE_TIME: float = 1.25
const Circuit := LaneSimulation.ServiceCircuit
## Hold the last winding demand on the meter through the end of the
## transfer, timed from the existing controller clock.
const HOLDER_PULSE_MS := 120
var _holder_until := PackedInt64Array()
const DETECT_GRIP_TIME: float = 0.52 * (59.0 / 30.0)
const TABLE: StringName = &"table.assembly"
const ELEVATOR: StringName = &"elevator.assembly"
const DISTRIBUTOR_MOTOR: StringName = &"distributor.motor"

var count_rod: SharkDrive.Actuator
var driver: MotionDriver = null
var ball: BowlingBall = null
var pins: Array[Pin] = []
## Spot index 1..10 -> world transform of a pin standing on it (base on the deck).
var spots: Array[Transform3D] = []
var deck_y: float = 0.0
var pit_edge_z: float = -19.1563625
## Holder position 1..10 -> offset of a loaded pin in its holder's frame, so that at the set
## stroke's release time the pin stands exactly on its spot.
var _holder_offsets: Array[Transform3D] = []
var _holders: Array[Node3D] = []
var _carriage: Node3D = null
var _path_points: PackedVector3Array = PackedVector3Array()
var elevator_contact := preload("res://scripts/sensors/elevator_contact.gd").new()
var _lift: ElevatorDrive
var _chute: Node3D
var _tip_at: float
var _shark_index: int = 0
var _gravity := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
var _station_points: Array[Vector3] = []
var _pit_box: AABB = AABB()
var _band_y: float
var belts := preload("res://scripts/bowling/pin_belts.gd").new(self)
var _pickup := GsPhysics.create(&"GsPickup")
var intake := preload("res://scripts/bowling/elevator_intake.gd").new()
var _kick_cooldown := 0.0
var rigid_shark: RefCounted
var _pin_profile := PackedVector2Array(Pin.PROFILE)
var _band_lip_z: float
var _curtain_hem_y := INF

var _watching: bool = false
var _watch_time: float = 0.0
var _still_time: float = 0.0
## Pins on the path. Tray 0 is the pit band, positive is a numbered shovel,
## negative the upper belts. Hand returns also carry their landing pose.
var _on_path: Dictionary = {}
var _loose_strikes: Dictionary[Pin, bool] = {}
## The exact pin that triggered the guide event, during synchronous core callbacks.
var _incoming_guide: Pin
## The two actual loads in a sustained pinch, only while reporting that contact.
var _guide_pair: Array[Pin] = []
## Actual arriving load -> loose obstacle encountered on this sweep.
var _pressed_at_guide: Dictionary[Pin, Pin] = {}
var _guide_contact: Dictionary[Pin, Dictionary] = {}
## Keep ownership until clear so repeated state notifications never replenish a
## half-cleared jam with a third pin.
var _shark_pool: Array[Pin] = []
## Set-stroke pins waiting for release: Pin -> {"kind": "holder"|"grip", "spot": int, "grip_y": float}
var _setting: Dictionary = {}


## Estimated radius of the plate's usable detection area. This is a gameplay
## tolerance, not an adjustment spec. The struck pin remains the work target.
const CAPTURE_RADIUS_M: float = 0.105
var out_of_range: Pin
var _work_handle: StaticBody3D
var _number: int = 1
var _controller: LaneController
var _parts: Dictionary[StringName, Node3D] = {}
var _center_x: float = 0.0
var _blocked: Dictionary[int, bool] = {}
## Retain a refused transfer upstream of its own blocked station. Another
## empty holder must not receive that same pin during the next physics tick.
var _waiting_on_station: Dictionary[int, Pin] = {}
## Holder positions that may take a pin now (bit i = position i+1).
var _receiving := FULL_RACK
var _awaited := 0 # positions the next stroke cannot start without, the same way
var _table_waits := false # a stroke is held up by a falling pin (rack_falls)
var transfers := preload("res://scripts/bowling/pin_transfer.gd").new(self)
var jaws := preload("res://scripts/bowling/holder_jaws.gd").new(self)


## Builds the spots, the pin path and the 22 pins. Needs the lane and the pinsetter registered.
func setup(motion_driver: MotionDriver, bowling_ball: BowlingBall, lift: ElevatorDrive, number: int = 1, parts: Dictionary[StringName, Node3D] = {}) -> void:
	_lift = lift
	elevator_contact.setup(self)
	_number = number
	_parts = parts
	_center_x = MachinePairAssembly.center(number - 1)
	driver = motion_driver
	ball = bowling_ball
	_build_spots()
	_build_holders()
	jaws.setup()
	_build_path()
	transfers.mount()
	belts.mount()
	intake.mount(self)
	rigid_shark = preload("res://scripts/bowling/rigid_shark.gd").new(self)
	if not _lift._shovels.is_empty():
		var guides := preload("res://scripts/bowling/elevator_guides.gd").new()
		add_child(guides)
		guides.mount(_lift)
	for i: int in PIN_COUNT:
		var pin: Pin = Pin.create(i + 1)
		add_child(pin)
		pins.append(pin)
	_controller = LaneController.find(get_tree())
	if _controller != null:
		_controller.machine_component_changed.connect(_machine_component)
	reset_all()
	if _number != 1:
		return
	EventBus.ball_released.connect(func(_ball_id: StringName, _weight: float) -> void: begin_delivery())


## Every pin to a start place: the spots of `standing` stand on the deck, the next ten wait in
## the slots of the pin table, and the rest are in the machine, on the pin path.
## `loaded` starts with those ten in the table's holders, as after a respot. A lane with fewer
## than ten pins standing is always in that state: its next stroke is a set.
func reset_all(standing: int = FULL_RACK, loaded: bool = false) -> void:
	_rebuild(standing, FULL_RACK if loads_early or loaded or standing != FULL_RACK else _restored_load())


## A new session or a loaded save. The table holds exactly the pins its switches report. In a game
## saved before the respot, the next rack drops into it as it would have then.
func restore_rack(standing: int) -> void:
	_rebuild(standing, FULL_RACK if loads_early else _restored_load())


func _rebuild(standing: int, table: int) -> void:
	belts.reset()
	rigid_shark.reset()
	_kick_cooldown = 0.0
	_holder_until.resize(10)
	_holder_until.fill(0)
	elevator_contact.forget()
	clear_out_of_range()
	_blocked.clear()
	transfers.reset()
	jaws.reset()
	_waiting_on_station.clear()
	_awaited = 0
	_on_path.clear()
	_loose_strikes.clear()
	_pressed_at_guide.clear()
	_guide_contact.clear()
	_shark_pool.clear()
	_setting.clear()
	_watching = false
	_receiving = FULL_RACK if table != 0 or standing != FULL_RACK else 0
	var in_machine: Array[Pin] = []
	for i: int in PIN_COUNT:
		var pin: Pin = pins[i]
		pin.shark_return = false
		if i < 10:
			if (standing & (1 << i)) != 0:
				pin.spot = i + 1
				pin.release_at(spots[i + 1])
			else:
				in_machine.append(pin)
		elif i < 20 and (table & (1 << (i - 10))) != 0:
			_load_holder(pin, i - 9, false)
		else:
			in_machine.append(pin)
	# A restored rack is at rest. The spares lie on the band and come up from there.
	# Vacate the previous rack's parking spots before assigning the first one.
	for pin: Pin in in_machine:
		pin.spot = 0
	# A table saved with an open holder still waits for that pin. A slot feeds only
	# the holder below it (OSM 1-15), so the slots above those fill first.
	var wanted: Array[int] = []
	for spot: int in range(1, 11):
		if table != 0 and (table & (1 << (spot - 1))) == 0:
			wanted.append(spot)
	for n: int in in_machine.size():
		var pin := in_machine[n]
		if n < _station_points.size():
			_park_in_distributor(pin, wanted[n] if n < wanted.size() else 0)
		else:
			pin.spot = 0
			pin.release_at(_band_pose(n - _station_points.size()), Pin.State.PIT)

	var controller := LaneController.find(get_tree())
	if controller != null and controller.sim != null:
		var machine := controller.machine(_number)
		var unsampled := PackedInt32Array()
		var sensed := machine.sensors.positions()
		for spot: int in range(1, 11):
			if machine.cycle.jammed(spot):
				_block_station(spot)
			elif _pin_in_holder(spot) == null:
				continue
			elif (machine.monitors.load_requested(spot) or sensed.has(String(NexgenCycle.holder(spot)))) and not machine.sensors.position_closed(NexgenCycle.holder(spot)):
				# Replay restores an empty switch. Return its pin to the
				# queue so the next real load closes that switch.
				_park_in_distributor(_pin_in_holder(spot))
			elif not machine.sensors.position_closed(NexgenCycle.holder(spot)):
				unsampled.append(spot)
		if unsampled.size() == 10:
			# One replayable physical observation for the initial inventory.
			controller.machine_input(_number, &"motion_completed", {"component_id": TABLE, "action": &"holders_loaded"})
		else:
			for spot: int in unsampled:
				controller.machine_input(_number, &"pin_loaded", {"position": spot})
	elevator_contact.restore()
	shark_pins_reset.emit()


## Holders whose switch a restored lane remembers as closed. A new lane has none. In a table that
## was being loaded, a jammed station counts too: _block_station then takes that pin back out and
## keeps it for the station.
func _restored_load() -> int:
	var lane := LaneController.find(get_tree())
	if lane == null or lane.sim == null:
		return 0
	var machine := lane.machine(_number)
	var mask := 0
	var jammed := 0
	for spot: int in range(1, 11):
		if machine.sensors.position_closed(NexgenCycle.holder(spot)):
			mask |= 1 << (spot - 1)
		elif machine.cycle.jammed(spot):
			jammed |= 1 << (spot - 1)
	return mask | jammed if mask != 0 else 0


## The table's next stroke sets these positions. Their pins may drop as soon as it is home.
## The manual's load deadline starts here, when the CPU waits for the rack (OSM p. 2-25).
func receive_rack(mask: int = FULL_RACK) -> void:
	if loads_early:
		return
	var asked := mask & ~_receiving
	_receiving |= mask
	if _controller == null or not _controller.machine(_number).monitors.manual_timing:
		return
	for spot: int in range(1, 11):
		if (asked & (1 << (spot - 1))) != 0 and _pin_in_holder(spot) == null:
			_awaited |= 1 << (spot - 1)


## The table leaves for the lane. The rack after this one waits in its slots.
func hold_rack() -> void:
	_awaited = 0
	if not loads_early:
		_receiving = 0


## The next stroke waits for these holders.
func await_loads(missing: PackedInt32Array) -> void:
	for spot: int in missing:
		_awaited |= 1 << (spot - 1)
	expect_loads()


## The table cannot leave from under a falling pin. One that never arrives runs into the load
## deadline of its holder.
func rack_falls() -> bool:
	var falling := transfers.falling()
	for spot: int in falling:
		_expect_load(spot)
	_table_waits = not falling.is_empty()
	return _table_waits


## The rack drops together. A slot that gave its pin away early would catch the next one again,
## and the last slots of the lane would wait for pins that lie in the first ones. A stroke that
## sets fewer pins waits for those only. A holder emptied by hand has its own deadline and holds
## up no other.
func rack_complete() -> bool:
	if loads_early:
		return true
	for spot: int in range(1, 11):
		var bit := 1 << (spot - 1)
		if (_receiving & bit) == 0 or _blocked.has(spot):
			continue
		if (_awaited & bit) == 0 and (_awaited != 0 or _load_requested(spot)):
			continue
		if next_pin(spot) == null:
			return false
	return true


## Starts the load deadlines that are due. Until the rack is complete that is the one of the slot
## that fills last on each side. So a code names a holder that really has no pin, not one whose
## pin only waits for the others.
func expect_loads() -> void:
	if _awaited == 0:
		return
	var complete := rack_complete()
	for side: Array in [Layout.LEFT, Layout.RIGHT]:
		var last := 0
		for spot: int in side:
			var bit := 1 << (spot - 1)
			if (_awaited & bit) == 0:
				continue
			if _pin_in_holder(spot) != null:
				_awaited &= ~bit
			elif complete or _blocked.has(spot):
				_expect_load(spot)
			elif next_pin(spot) == null:
				last = spot
		if last > 0:
			_expect_load(last)


func _expect_load(spot: int) -> void:
	if not _load_requested(spot):
		request_load(spot)


func _load_requested(spot: int) -> bool:
	return _controller != null and _controller.machine(_number).monitors.load_requested(spot)


## A holder the controller is already waiting for (a service retest, a pin taken out by hand)
## takes its pin at once, like every holder named by receive_rack.
func receives(position: int) -> bool:
	return (_receiving & (1 << (position - 1))) != 0 or _load_requested(position)


## True when every position has its next pin, in the holder or in the slot above it.
func rack_ready() -> bool:
	for position: int in range(1, 11):
		if next_pin(position) == null:
			return false
	return true


## The pin that the next set puts on this spot: in the table already, or still in its slot.
func next_pin(position: int) -> Pin:
	var held := _pin_in_holder(position)
	if held != null or loads_early:
		return held
	for pin: Pin in pins:
		if pin.state == Pin.State.DISTRIBUTOR and pin.spot == position:
			return pin
	return null


## A body for a staged or saved jam. The pins in the pit come before the rack that waits in the
## slots, so that rack stays complete. The one nearest to the lift would go up next.
func spare_pin() -> Pin:
	var nearest: Pin = null
	if not loads_early:
		for pin: Pin in pins:
			if pin.state != Pin.State.PIT or pin.shark_return or pin == _incoming_guide:
				continue
			if nearest == null or pin.global_position.z < nearest.global_position.z:
				nearest = pin
	return free_distributor_pin() if nearest == null else nearest


func free_distributor_pin() -> Pin:
	var free := _free_distributor_pins()
	return null if free.is_empty() else free[0]


## A pin waiting for its blocked station already belongs to that transfer. Pins still riding the
## belts come before the rack that waits in the slots, so that rack stays complete.
func _free_distributor_pins() -> Array[Pin]:
	var queued: Array[Pin] = []
	var others: Array[Pin] = []
	for pin: Pin in pins:
		if pin.state != Pin.State.DISTRIBUTOR or _waiting_on_station.find_key(pin) != null or transfers.contains(pin):
			continue
		if pin.spot == 0 and not loads_early:
			queued.append(pin)
		else:
			others.append(pin)
	queued.append_array(others)
	return queued


## Transfer this exact body out of circulation. A blocked transfer may be
## parked upstream, so find the reservation by pin rather than by spot.
func take_carried_pin(pin: Pin, in_hand := false) -> void:
	var holder := pin.spot if pin.state == Pin.State.HOLDER else 0
	transfers.cancel(pin)
	var assigned := _setting.erase(pin)
	_on_path.erase(pin)
	var waiting: Variant = _waiting_on_station.find_key(pin)
	if waiting != null:
		_waiting_on_station.erase(waiting)
	_guide_contact.erase(pin)
	_loose_strikes.erase(pin)
	if in_hand:
		pin.grasp()
	else:
		# Fixtures can reserve an inventory pin outside the machine.
		pin.hold()
	pin.shark_return = true
	if holder > 0:
		request_load(holder)
	if assigned:
		supply_changed.emit()


## A lost grip leaves this same body in Jolt. A pin falling from
## tongs never opens the loaded pin's switch at the same position.
func on_pin_slipped(pin: Pin, former_state: int, former_spot: int) -> void:
	_setting.erase(pin)
	if former_state == Pin.State.HOLDER and former_spot > 0:
		request_load(former_spot)
	supply_changed.emit()


func request_load(spot: int) -> void:
	if _controller != null:
		_controller.machine_input(_number, &"motion_completed", {
			"component_id": StringName("table.pinholder.%02d" % spot), "action": &"request_load",
		})


## Only the approach side of the blade can plug the feed. Query the real
## pin sections across the last radius of cord before the nose. Leave one
## sweep step of clearance so a tangent or a pin on the roof cannot latch.
func _blocks_inlet(leader: Pin, follower: Pin) -> bool:
	var gate := _path_points[_shark_index]
	var rear := follower.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	var front := leader.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
	if rear.z >= gate.z or rear.z >= front.z or absf(rear.x - gate.x) > INLET_HALF_M:
		return false
	var opening := BoxShape3D.new()
	opening.size = Vector3(2.0 * INLET_HALF_M, 2.0 * PIN_RADIUS_M, PIN_RADIUS_M)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = opening
	query.transform.origin = gate + Vector3.FORWARD * (FEED_STEP_M + PIN_RADIUS_M * 0.5)
	query.collision_mask = PhysicsLayers.PINS
	for hit: Dictionary in leader.get_world_3d().direct_space_state.intersect_shape(query):
		if hit.collider == leader:
			return follower.contacts_at(follower.global_transform, FEED_MASK, FEED_STEP_M).any(
				func(contact: Dictionary) -> bool: return contact.collider == leader)
	return false


func _on_upper_feed(pin: Pin) -> bool:
	var entry: Dictionary = _on_path.get(pin, {})
	return pin.state == Pin.State.PATH and entry.get("tray", 0) < 0 and not transfers.contains(pin)


## A persistent pinch and an actual obstruction at the inlet are both
## required. Keep the exact pair in feed order through the core callback.
func jam_at_guide(leader: Pin, follower: Pin) -> void:
	if _controller == null or driver.paused or _shark_blocked() or leader == follower:
		return
	if not pins.has(leader) or not pins.has(follower) or not _on_upper_feed(follower):
		return
	if not _on_upper_feed(leader) and not (leader.is_free() and leader.is_still()):
		return
	if not _blocks_inlet(leader, follower):
		return
	_guide_pair.assign([leader, follower])
	_controller.machine_input(_number, &"motion_blocked", {
		"component_id": GUIDE, "blocker_id": &"", "shark_occupied": 2,
	})
	_guide_pair.clear()


## Borrow from this machine's circulation only. Never pull a standing pin, a
## loaded holder, a mechanic's loose pin or a refused station transfer.
func reserve_shark_pins(count: int = 2) -> Array[Pin]:
	if not _shark_pool.is_empty() or count <= 0:
		return shark_pins()
	var available := _guide_pair if not _guide_pair.is_empty() else _guide_candidates()
	for pin: Pin in available:
		if _shark_pool.size() >= mini(count, 2):
			break
		transfers.cancel(pin)
		_on_path.erase(pin)
		pin.spot = 0
		pin.carry(null, Transform3D.IDENTITY, Pin.State.SHARK)
		_shark_pool.append(pin)
	return shark_pins()


## A staged incident or a replay needs to borrow the missing bodies.
func _guide_candidates() -> Array[Pin]:
	var available: Array[Pin] = []
	if _incoming_guide != null:
		available.append(_incoming_guide)
	for pin: Pin in _on_path:
		if pin != _incoming_guide and _on_path[pin].tray < 0:
			available.append(pin)
	# The pins in the slots come last, so that the next rack stays complete.
	var racked: Array[Pin] = []
	for pin: Pin in _free_distributor_pins():
		if pin.spot > 0 and not loads_early:
			racked.append(pin)
		else:
			available.append(pin)
	for pin: Pin in _on_path:
		if _on_path[pin].tray >= 0:
			available.append(pin)
	for pin: Pin in pins:
		if pin != _incoming_guide and pin.state == Pin.State.PIT and not pin.shark_return:
			available.append(pin)
	available.append_array(racked)
	return available


func shark_pins() -> Array[Pin]:
	var mounted: Array[Pin] = []
	for pin: Pin in _shark_pool:
		if pin.state == Pin.State.SHARK:
			mounted.append(pin)
	return mounted


## Programmatic clear releases only the pins still at the guide. Handled pins
## stay with the player or continue from wherever they were put down.
func release_shark_pins() -> void:
	for pin: Pin in shark_pins():
		pin.spot = 0
		pin.detach(Pin.State.PIT)
		pin.shark_return = true
	_shark_pool.clear()


func _machine_component(number: int, id: StringName, field: StringName, value: Variant) -> void:
	if number == _number:
		if field == ComponentStore.FIELD_OBSTRUCTION:
			elevator_contact.observe(id, str(value))
		_station_condition(id, field, value)


func _station_condition(id: StringName, field: StringName, value: Variant) -> void:
	if field != ComponentStore.FIELD_OBSTRUCTION or not String(id).begins_with("distributor.pin_station."):
		return
	var index := int(String(id).get_slice(".", 2))
	if str(value) == "none":
		_blocked.erase(index)
	else:
		_block_station(index)


func _block_station(index: int) -> void:
	_blocked[index] = true
	# Make room for the lodged pin. A distributor pin already waiting on
	# this station backs up to the first unoccupied upstream position.
	for parked: Pin in pins:
		if parked.state == Pin.State.DISTRIBUTOR and parked.spot == index and not transfers.contains(parked):
			_park_in_distributor(parked)
	# A staged load request starts with an empty holder. Preserve the inventory
	# and never pull a pin out of a table already on its setting stroke.
	var pin := _pin_in_holder(index)
	if pin != null and not _spot_being_set(index):
		_park_in_distributor(pin)
		_waiting_on_station[index] = pin


func detect_out_of_range(mask: int) -> bool:
	for pin: Pin in pins:
		if pin.state != Pin.State.DECK or pin.spot < 1 or (mask & (1 << (pin.spot - 1))) == 0 or not _stands_on_deck(pin):
			continue
		var offset := pin.global_position - spots[pin.spot].origin
		if Vector2(offset.x, offset.z).length() <= CAPTURE_RADIUS_M:
			continue
		out_of_range = pin
		_work_handle = StuckObject.work_handle(NexgenCycle.SURFACE, &"clear_obstruction",
			AABB(Vector3(-0.07, 0, -0.07), Vector3(0.14, 0.39, 0.14)))
		pin.add_child(_work_handle)
		EventBus.motion_blocked.emit(TABLE, NexgenCycle.SURFACE)
		return true
	return false


func clear_out_of_range() -> void:
	if is_instance_valid(_work_handle):
		_work_handle.collision_layer = 0
		_work_handle.queue_free()
		_work_handle = null
	if is_instance_valid(out_of_range):
		if out_of_range.spot > 0:
			out_of_range.release_at(spots[out_of_range.spot])
		out_of_range = null


# --- Deck ---------------------------------------------------------------------------------------

## The standing mask now: bit i set = a pin assigned to spot i+1 stands on the deck.
func standing_mask() -> int:
	var mask: int = 0
	for pin: Pin in pins:
		if pin.state == Pin.State.DECK and pin.spot > 0 and _stands_on_deck(pin):
			mask |= 1 << (pin.spot - 1)
	return mask


## Start watching a delivery; pins_settled is emitted once when everything is still.
func begin_delivery() -> void:
	_watching = true
	_watch_time = 0.0
	_still_time = 0.0


func is_watching() -> bool:
	return _watching


# --- Pinsetter operations (called by PinsetterCycle) --------------------------------------------

## Detection stroke: the tongs of standing pins close and the pins ride the table up.
func grip_standing(mask: int) -> void:
	for pin: Pin in pins:
		if pin.state == Pin.State.DECK and pin.spot > 0 and (mask & (1 << (pin.spot - 1))) != 0 and _stands_on_deck(pin):
			var offset: Transform3D = _carriage.global_transform.affine_inverse() * pin.global_transform
			_setting[pin] = {"kind": "grip", "spot": pin.spot, "grip_y": _carriage.global_position.y}
			pin.carry(_carriage, offset, Pin.State.GRIPPED)


## Prepares the set stroke for `mask`: gripped pins go back to their spots, loaded holders fill
## the other spots of the mask. Returns the spots that have no pin (holder empty).
func prepare_set(mask: int) -> PackedInt32Array:
	var missing: PackedInt32Array = PackedInt32Array()
	for spot: int in range(1, 11):
		if (mask & (1 << (spot - 1))) == 0:
			continue
		var covered: bool = false
		for pin: Variant in _setting:
			if int(_setting[pin]["spot"]) == spot:
				covered = true
		if covered:
			continue
		var loaded: Pin = _pin_in_holder(spot)
		if loaded == null:
			missing.append(spot)
			continue
		_setting[loaded] = {"kind": "holder", "spot": spot, "grip_y": 0.0}
	return missing


## How many pins the machine is short of to fill `needed` holders (default: every empty holder):
## the empty holders less the pins on their way to them (in the pit, on the path, waiting in the
## distributor). More than 0 only when pins are out of the machine (in the mechanic's hand or left
## outside the pit): the cycle then waits for pins that never come (MechanicHud shows it).
func pins_short(needed: int = -1) -> int:
	var empty: int = needed if needed >= 0 else 10 - loaded_count()
	var coming: int = 0
	for pin: Pin in pins:
		if pin.shark_return:
			continue
		if pin.state == Pin.State.PIT or pin.state == Pin.State.PATH or pin.state == Pin.State.DISTRIBUTOR:
			coming += 1
		elif pin.is_free() and _over_pit(pin.global_position):
			# A pin can already be rolling off the gutter while its base
			# is still just ahead of the lip. Count it without taking it
			# away from physics before it actually reaches the band.
			var p := pin.global_position
			var entering := p.z < pit_edge_z + PIN_RADIUS_M and p.y < deck_y and pin.linear_velocity.z < 0.0
			if p.z < pit_edge_z or entering:
				coming += 1
	return maxi(0, empty - coming)


## Pins the mechanic holds or left outside the machine (free, not on the deck, not in the pit).
func pins_out_of_machine() -> int:
	var count: int = 0
	for pin: Pin in pins:
		if pin.state == Pin.State.HELD or pin.shark_return:
			count += 1
		elif pin.is_free():
			var p: Vector3 = pin.global_position
			var on_deck: bool = p.z >= pit_edge_z and absf(p.y - deck_y) < 0.4 and _over_pit(p)
			var in_pit: bool = p.z < pit_edge_z and _over_pit(p)
			if not on_deck and not in_pit:
				count += 1
	return count


## Pins gripped during detection that were not set (none on a full rack) go back to the deck.
func has_gripped() -> bool:
	for pin: Pin in pins:
		if pin.state == Pin.State.GRIPPED:
			return true
	return false


## Number of pins at rest on the distributor's bows, above the table.
func waiting_count() -> int:
	return pins.filter(func(pin: Pin) -> bool: return pin.state == Pin.State.DISTRIBUTOR and pin.spot > 0).size()


## Number of pins loaded in the holders.
func loaded_count() -> int:
	var count: int = 0
	for pin: Pin in pins:
		if pin.state == Pin.State.HOLDER:
			count += 1
	return count


## Spots whose holder has a pin (bit i = position i+1).
func loaded_mask() -> int:
	var mask: int = 0
	for pin: Pin in pins:
		if pin.state == Pin.State.HOLDER:
			mask |= 1 << (pin.spot - 1)
	return mask


## True while pins wait to be released by a set stroke.
func is_setting() -> bool:
	return not _setting.is_empty()


## Time into the running set stroke (a new rack or a respot), -1.0 when none runs.
func set_stroke_time() -> float:
	var time: float = driver.motion_time(TABLE, &"lower_to_set")
	return time if time >= 0.0 else driver.motion_time(TABLE, &"respot")


## The pin lying in holder `position` (1..10), or null.
func holder_pin(position: int) -> Pin:
	return _pin_in_holder(position)


func holder_demand(position: int) -> bool:
	return _controller != null and _holder_until[position - 1] > _controller.machine(_number).clock_ms


## The red solenoid opens the same grippers on entry and exit (OSM 2-23).
## Only record an additional controller input if a short can trip protection.
func _open_gripper(position: int) -> bool:
	if _controller == null:
		return true
	var sim := _controller.machine(_number)
	if driver.paused or not sim.power.contactors_on or not sim.state_machine.drive_command():
		return false
	var id: StringName = Circuit.HOLDER_COILS[position - 1]
	_holder_until[position - 1] = sim.clock_ms + HOLDER_PULSE_MS
	if not sim.service.modified:
		return true
	if sim.service.has_defect(id, "short_coil") and not sim.service.fuse_open(id) and sim.service.connected(id) and not sim.service.terminal_open(id):
		_controller.machine_input(_number, &"motion_completed", {"component_id": id, "action": &"holder_drive"})
	return sim.service.conducts(id)


func carried_mass() -> float:
	var total := 0.0
	for pin: Pin in pins:
		if _on_path.has(pin) or (pin.state == Pin.State.DISTRIBUTOR and pin.spot == 0):
			total += pin.mass
	return total


func pins_on_path() -> int:
	return _on_path.size()


## The pit board and both feed plates share the mechanic's recovery time.
func kick_pit_board(at: Vector3) -> int:
	var service := _controller.service_for(_number) if _controller != null else null
	if service == null or service._channel == null:
		return KICK_UNAVAILABLE
	if _kick_cooldown > 0.0:
		return KICK_RECOVERING
	_kick_cooldown = KICK_RECOVERY_S
	service._channel.kick_pit_board(_number - service.first, at)
	return 0


## Strike one plate. Only a loose body or a pin still in the queue can
## leave the guides. Return the number touched or the reason it failed.
func kick_deflector(side: int) -> int:
	if _pickup == null:
		return KICK_UNAVAILABLE
	if _kick_cooldown > 0.0:
		return KICK_RECOVERING
	if absi(side) != 1:
		return 0
	_kick_cooldown = KICK_RECOVERY_S
	var mirror := Vector3(side, 1, 1)
	var inner := spots[1].origin + mirror * DEFLECTOR_INNER
	var outer := spots[1].origin + mirror * DEFLECTOR_OUTER
	var slot := _band_slot(0 if side < 0 else 1)
	var affected := 0
	for pin: Pin in pins:
		var entry: Dictionary = _on_path.get(pin, {})
		# A shovel can be reserved while the pin is still on the plate.
		var queued: bool = pin.state == Pin.State.PATH and entry.get("tray", -1) >= 0 and not entry.has("lift_s")
		if pin.freeze or (not queued and pin.state not in [Pin.State.PIT, Pin.State.DECK]):
			continue
		var center := pin.to_global(Vector3.UP * (Pin.HEIGHT_M * 0.5))
		if (center.x - _center_x) * side <= 0.0:
			continue
		if not _touches_deflector(pin, 0.006):
			continue
		var impulse: PackedVector3Array = _pickup.deflector_impulse(pin.global_transform,
			pin.linear_velocity, pin.angular_velocity, inner, outer, slot, _pin_profile, pin.center_of_mass.y, pin.mass, pin.inertia)
		if impulse.is_empty():
			continue
		if queued:
			_release_band_pin(pin, entry)
		elif pin.shark_return:
			# A pin placed by hand can balance above the sheet. Once
			# knocked off this lane's plate it is loose in this pit.
			pin.state = Pin.State.PIT
		pin.sleeping = false
		pin.apply_central_impulse(impulse[0])
		pin.apply_torque_impulse(impulse[1])
		affected += 1
	return affected


# --- Internals ----------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_kick_cooldown = maxf(0.0, _kick_cooldown - delta)
	belts.step(delta)
	jaws.step(delta)
	_follow_carried()
	_release_set_pins()
	_sample_count_rod()
	elevator_contact.step()
	intake.observe()
	_collect_pit_pins(delta)
	_pressed_at_guide.clear()
	_advance_path(delta)
	rigid_shark.advance(delta)
	_watch_guide(delta)
	_update_count_contact()
	transfers.step(delta)
	_load_waiting_holders(delta)
	if _table_waits and transfers.falling().is_empty():
		_table_waits = false
		rack_landed.emit()
	_watch_delivery(delta)


func _follow_carried() -> void:
	for pin: Pin in pins:
		if pin.state in [Pin.State.HOLDER, Pin.State.GRIPPED, Pin.State.SHARK]:
			pin.follow_carrier()


func _release_set_pins() -> void:
	if _setting.is_empty():
		return
	var time: float = set_stroke_time()
	if time < 0.0:
		return
	if time >= SET_RELEASE_TIME and driver.short_stroke():
		# Horizontal holders return with their original pins. The next
		# SET can use them without requesting replacement inventory.
		_setting.clear()
		return
	# The set command drives all assigned solenoids together. Resolve
	# tripped group fuses before releasing the first member of the group.
	if time >= SET_RELEASE_TIME and time < SET_RELEASE_TIME + 0.2 and not driver.paused:
		for pin: Pin in _setting:
			if pin.state == Pin.State.HOLDER and _open_gripper(pin.spot):
				jaws.energize(pin.spot)
	for pin: Variant in _setting.keys():
		var entry: Dictionary = _setting[pin]
		var p: Pin = pin
		var release: bool = false
		if str(entry["kind"]) == "holder":
			release = time >= SET_RELEASE_TIME and not driver.paused
			if release and _controller != null:
				var sim := _controller.machine(_number)
				if not sim.power.contactors_on or not sim.state_machine.drive_command():
					continue
				if sim.service.modified and not sim.service.conducts(Circuit.HOLDER_COILS[p.spot - 1]):
					# The failed gripper takes this pin back up with the table.
					_setting.erase(pin)
					continue
			if release and p.holder_jaws != null:
				# A pad held back by an obstruction keeps the physical load.
				# Never drop it on the rising part of the stroke.
				if time >= SET_RELEASE_TIME + 0.2:
					_setting.erase(pin)
					continue
				release = p.holder_jaws.clear()
		else:
			# A gripped pin touches the deck again when the table is back at its grip height.
			release = time >= 0.2 and _carriage.global_position.y <= float(entry["grip_y"]) + 0.001
		if release and (p.state == Pin.State.HOLDER or p.state == Pin.State.GRIPPED):
			p.spot = int(entry["spot"])
			# Opening the grip only removes its constraint. Keep any offset,
			# tilt, slip and momentum acquired during the stroke.
			p.detach(Pin.State.DECK)
			_setting.erase(pin)
			if entry.kind == "holder" and _controller != null:
				_controller.machine_input(_number, &"motion_completed", {
					"component_id": StringName("table.pinholder.%02d" % p.spot),
					"action": &"holder_released" if loads_early else &"holder_emptied",
				})


func _any_setting_kind(kind: String) -> bool:
	for pin: Variant in _setting:
		if str(_setting[pin]["kind"]) == kind:
			return true
	return false


func _stands_on_deck(pin: Pin) -> bool:
	var base: Vector3 = pin.global_position
	return pin.is_upright() and absf(base.y - deck_y) <= DECK_TOLERANCE_M \
		and absf(base.x - _center_x) <= 0.53 and base.z <= spots[1].origin.z + 0.40 and base.z >= pit_edge_z


func _watch_delivery(delta: float) -> void:
	if not _watching:
		return
	_watch_time += delta
	var ball_done: bool = ball == null or ball.freeze or ball.global_position.z < pit_edge_z \
		or ball.global_position.y < deck_y - 0.05 or ball.linear_velocity.length() < 0.05
	var all_still: bool = true
	for pin: Pin in pins:
		if pin.is_free() and not pin.is_still():
			all_still = false
			break
	if ball_done and all_still:
		_still_time += delta
	else:
		_still_time = 0.0
	if _still_time >= SETTLE_STILL_S or _watch_time >= SETTLE_TIMEOUT_S:
		_watching = false
		var mask: int = standing_mask()
		pins_settled_local.emit(mask)
		EventBus.pins_settled.emit(mask)


## A swept body can fall, rebound or settle on the moving belt. Crossing
## the pit lip makes it eligible for belt forces. Jolt still owns its pose.
func _collect_pit_pins(_delta := 0.0) -> void:
	var service := _controller.service_for(_number) if _controller != null else null
	var feeding := not driver.paused and _drive_runs(DISTRIBUTOR_MOTOR)
	for pin: Pin in pins:
		if not pin.is_free():
			continue
		# A second pin may ride on the first without ever touching
		# steel. Observe its landing even when it had no assigned flight.
		# A pin out of a jam stays loose on a stopped belt until it runs.
		var p_mid := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if (feeding or not pin.shark_return) and absf(p_mid.x - _center_x) < 0.59 and p_mid.y > BELT_TOP - 0.06 and p_mid.y < BELT_TOP + 0.19 \
				and p_mid.z > _path_points[0].z and p_mid.z < _station_points[0].z + 0.8:
			for support: Node3D in pin.get_colliding_bodies():
				var id := ComponentRegistry.base_id(ComponentRegistry.component_of(support))
				# The fixed rails never take back a pin returned by hand.
				if pin.shark_return and id == &"shark.assembly" and support.name != MachinePairAssembly.SHARK_BELTS:
					continue
				if id == &"distributor.belt" or id == &"shark.assembly" or String(id).begins_with("distributor.retaining_bow"):
					_queue_upper_return(pin, p_mid, p_mid.z > _path_points[_shark_index].z)
					break
			if _on_path.has(pin):
				continue
		if pin.shark_return and pin.state != Pin.State.PIT:
			_collect_service_pin(pin)
			continue
		var p: Vector3 = pin.global_position
		if service != null and service._channel != null and p_mid.y < deck_y and absf(p_mid.x - _center_x) > 0.42:
			service._channel.on_door_lip(pin, (_number - 1) % 2)
		if service != null and service.in_pin_channel(p_mid):
			pin.spot = 0
			pin.state = Pin.State.OUT_OF_PLAY
			pin.shark_return = true
			continue
		# The body origin is the base. A head-first pin can already be on the band with
		# that origin still high, or resting at the back of a gutter. Check its mass centre
		# as well. A pin entirely past the deck is in the pit even while it is falling.
		var center: Vector3 = pin.global_transform * pin.center_of_mass
		# A rack pin that dropped past the divider can keep spinning in a
		# neighbour's hardware. Leave the free body where it landed.
		if pin.spot > 0 and not _over_pit(p) and not _over_pit(center) \
				and (center.y < deck_y - PIT_BAND_DROP_M or pin.is_still()):
			pin.spot = 0
			pin.state = Pin.State.OUT_OF_PLAY
			continue
		var base_in: bool = p.z < pit_edge_z and p.y < deck_y - 0.05
		var center_in: bool = center.z < pit_edge_z and center.y < deck_y - 0.05
		var fully_clear: bool = p.z < pit_edge_z - Pin.HEIGHT_M and p.y < deck_y + Pin.HEIGHT_M
		# A fallen pin can roll off with its sole still at deck height.
		# Both the base and centre of mass must have crossed the edge.
		# Jolt keeps it free until it reaches the band or rebounds.
		var rolling_off := p.z < pit_edge_z and center.z < pit_edge_z \
			and p.y >= deck_y and p.y <= deck_y + 2.0 * PIN_RADIUS_M and not pin.is_upright()
		# A fallen pin can bridge the end of a side gutter. Its base is
		# already over the moving band, but too high for the drop threshold.
		# Feed only settled deadwood behind the lip, outside the playing surface.
		var gutter_tail := absf(p.x - _center_x) > 0.53 and p.z < pit_edge_z - 0.05 \
			and p.y < deck_y and not pin.is_upright() and not driver.paused \
			and (pin.is_still() or (_pickup != null and pin.state == Pin.State.PIT and p.y > _band_y + PIN_RADIUS_M))
		var in_pit: bool = (base_in or center_in or fully_clear or rolling_off or gutter_tail) and _over_pit(p)
		if not in_pit:
			if pin.state == Pin.State.PIT and p.z >= pit_edge_z:
				pin.state = Pin.State.DECK
				pin.spot = 0
			continue
		pin.state = Pin.State.PIT
		pin.spot = 0


## Loose service pins keep colliding with the housing, guards and other lanes.
## Only their own machine's running belt can take custody from the mechanic.
func _collect_service_pin(pin: Pin) -> void:
	if driver.paused or not _drive_runs(DISTRIBUTOR_MOTOR):
		return
	var center := pin.global_transform * (Vector3.UP * (Pin.HEIGHT_M * 0.5))
	for body: Node3D in pin.get_colliding_bodies():
		var id := ComponentRegistry.component_of(body)
		if id == ComponentRegistry.mounted_id(&"ball_return.transport_band", _number):
			var belt := ComponentRegistry.world_aabb(id)
			var over_band := center.x >= belt.position.x and center.x <= belt.end.x \
				and center.z >= belt.position.z and center.z <= belt.end.z
			if over_band and center.y >= belt.end.y and _drive_runs(ELEVATOR):
				pin.state = Pin.State.PIT
				return
		elif body.name == MachinePairAssembly.SHARK_BELTS and id == ComponentRegistry.mounted_id(&"shark.assembly", _number):
			var surface := body.get_parent() as MeshInstance3D
			var belt := surface.global_transform * surface.get_aabb()
			if center.y < belt.end.y or not _shark_pool.is_empty():
				continue
			var fork := ComponentRegistry.world_aabb(ComponentRegistry.mounted_id(&"shark.pin_guide", _number))
			_queue_upper_return(pin, center, center.z >= fork.position.z)
			return
		elif id == ComponentRegistry.mounted_id(&"distributor.belt", _number):
			# The same component includes the slack side below. Accept only
			# the top runs or a pin bridging the rear wheels from the shark.
			var x := center.x - _center_x
			var bridging := center.z < Layout.REAR_Z - Layout.INNER_R and center.y >= Layout.INNER_TOP - Layout.INNER_R
			if x >= Layout.LANES[0] - Layout.SLOT and x <= Layout.LANES[3] + Layout.SLOT and (center.y >= Layout.OUTER_TOP or bridging):
				_queue_upper_return(pin, center, true)
				return


## Preserve the landing velocity and rotation at the upper belt. Only a
## pin upstream of the guide should still trip its count switch.
func _queue_upper_return(pin: Pin, center: Vector3, downstream: bool) -> void:
	pin.state = Pin.State.PATH
	pin.spot = 0
	pin.shark_return = false # back in circulation, no longer missing
	_queue_pin(pin, 0, pin.angular_velocity.dot(pin.global_basis.y))
	var entry: Dictionary = _on_path[pin]
	entry.downstream = downstream
	if downstream:
		entry.landed = true
	entry.pulsed_shark = downstream or _loose_strikes.has(pin)
	if entry.pulsed_shark:
		entry.side = (1 if center.x > _center_x else -1) if downstream else transfers.next_side
	_leave_shovel(pin, entry)


## True when a point is over the pit's footprint (lane.pit bounds). A pin the mechanic set down
## on the mechanic floor or the walkway (also below the deck and behind the pit edge) is not in the
## pit and is not taken onto the pin path.
func _over_pit(p: Vector3) -> bool:
	if _pit_box.size == Vector3.ZERO:
		return true
	return p.x >= _pit_box.position.x - PIT_MARGIN_M and p.x <= _pit_box.end.x + PIT_MARGIN_M and p.z >= _pit_box.position.z - PIT_MARGIN_M


## The guides keep the queue ordered, but each pin has its own angular
## momentum until a particular shovel takes its weight.
func _queue_pin(pin: Pin, column: int = 0, incoming_spin: float = 0.0) -> void:
	# Telemetry only. A contact can change support without a velocity reset.
	_on_path[pin] = {"tray": 0, "column": column, "distance": 0.0, "pulsed_shark": false,
			"roll": BandRoll.new(incoming_spin), "band_speed": -pin.linear_velocity.z}


func _touches_deflector(pin: Pin, margin := 0.002) -> bool:
	var elevator := ComponentRegistry.mounted_id(ELEVATOR, _number)
	for hit: Dictionary in pin.contacts_at(pin.global_transform, PhysicsLayers.WORLD, margin):
		if ComponentRegistry.component_of(hit.collider) == elevator:
			return true
	return false


func _band_slot(index: int) -> Vector3:
	# Approximate centering wedges. Leave room for a pin on the bottom shovel.
	var offset := 0.22 if index % 2 else -0.22
	var row := floori(index * 0.5)
	var slot := _lift.pin_center(0.0) + Vector3(offset, 0.0, FRAME_CLEARANCE_M + BAND_PITCH_M * (1 + row))
	# OSM 1-6. The band carries pins under the cushion board.
	slot.y = _band_support(Vector3.LEFT, slot)
	return slot


## Raise a tilted pin just enough to keep its lowest contour ring above
## the belt while it levels out. The belly is off centre along the axis.
func _band_support(axis: Vector3, center := Vector3.INF) -> float:
	if center.is_finite() and belts.solver != null:
		return _band_y + belts.solver.band_support(_pin_profile, center, axis) + 0.001
	if _pickup != null:
		return _band_y + _pickup.support(_pin_profile, axis.y) + 0.001
	var radial := sqrt(maxf(0.0, 1.0 - axis.y * axis.y))
	var height := 0.0
	for ring: Vector2 in Pin.PROFILE:
		height = maxf(height, radial * ring.y - (ring.x - Pin.HEIGHT_M * 0.5) * axis.y)
	return _band_y + height + 0.001


## A loose pin must actually arrest the same powered arrival. A touch
## against the blade alone says nothing about whether the feed is blocked.
func _watch_guide(delta: float) -> void:
	if _pressed_at_guide.is_empty() or driver.paused or not _shark_pool.is_empty() or not _drive_runs(DISTRIBUTOR_MOTOR):
		_guide_contact.clear()
		return
	for rear: Pin in _guide_contact.keys():
		if _pressed_at_guide.get(rear) != _guide_contact[rear].front:
			_guide_contact.erase(rear)
	for rear: Pin in _pressed_at_guide:
		var front := _pressed_at_guide[rear]
		if not (front.is_free() or _on_upper_feed(front)) or not front.is_still() or not _on_upper_feed(rear) or not _blocks_inlet(front, rear):
			_guide_contact.erase(rear)
			continue
		var contact: Dictionary = _guide_contact.get_or_add(rear, {"front": front, "time": 0.0})
		contact.time += delta
		if contact.time >= WEDGE_SETTLE_S:
			jam_at_guide(front, rear)
			_guide_contact.clear()
			return


## Jolt reports both loose impacts and pins carried past the switch. Keep
## one strike per pin through sustained contact, bounces and belt handoff.
func _sample_count_rod() -> void:
	if count_rod == null:
		return
	for pin: Pin in _loose_strikes.keys():
		if not pin.is_free() or pin.global_position.distance_to(count_rod.global_position) > 2.0 * Pin.HEIGHT_M:
			_loose_strikes.erase(pin)
	if driver.paused:
		return
	var contacts := count_rod.get_colliding_bodies()
	if contacts.is_empty() or not _drive_runs(DISTRIBUTOR_MOTOR):
		return
	for body: Node3D in contacts:
		var pin := body as Pin
		if pin == null or not pins.has(pin):
			continue
		if _on_path.has(pin):
			continue
		elif not count_rod.pressed and not count_rod.held_up and pin.is_free() and not pin.freeze and not _loose_strikes.has(pin):
			if not _shark_blocked() and _accept_strike(pin):
				_loose_strikes[pin] = true
				pin_passed_shark.emit()


## Let the initiating strike reach the fin and the lane's fault draw
## before closing the contact. Keep watching for release even at STOP.
func _update_count_contact() -> void:
	if count_rod == null or _controller == null:
		return
	var closed := count_rod.sample_contact()
	if closed != _controller.machine(_number).sensors.position_closed(SharkDrive.SWITCH):
		_controller.machine_input(_number, &"switch_changed", {
			"component_id": SharkDrive.SWITCH, "closed": closed, "rod_contact": true,
		})


func _shark_blocked() -> bool:
	return not _shark_pool.is_empty() or (_controller != null and _guide_blocked(_controller.machine(_number).store))


func _accept_strike(pin: Pin) -> bool:
	if _controller != null:
		_incoming_guide = pin
		_controller.opportunity(_number, &"shark")
		_incoming_guide = null
	return not _shark_blocked()


## A contact sensor can report a change of support. It never drives
## the body or supplies a pose at either end of the elevator.
func _leave_shovel(pin: Pin, entry: Dictionary) -> void:
	entry.tray = -1
	entry.erase("lift_s")
	rigid_shark.handoff(pin, entry)


func _lift_pin(pin: Pin, entry: Dictionary, delta: float) -> bool:
	if not entry.has("lift_s"):
		return false
	var travel := _lift.pickup_travel(entry.tray) if entry.lift_s < 0.0 else _lift.shovel_s(entry.tray)
	ShovelLoad.ride(self, pin, entry, travel, delta)
	return entry.tray < 0


func _pit_speed(center: Vector3) -> float:
	return belts.speed(center, true, BallReturn.BAND_M_S * (_lift.drive_ratio() if _lift != null else 1.0))


func _distributor_speed(pin: Pin) -> float:
	return belts.speed(pin.to_global(pin.center_of_mass), false, PATH_SPEED * _lift.drive_ratio())


func _distributor_friction(pin: Pin) -> float:
	return pin.physics_material_override.friction * belts.grip(pin.to_global(pin.center_of_mass), false)


## A hand can feed either of this lane's open sleeves even at a standstill.
## The transfer starts only after the hand reaches the upright base pose.
func sock_entry(side: float) -> Transform3D:
	if not is_instance_valid(_chute) or absf(side) != 1.0:
		return Transform3D.IDENTITY
	return OverflowReturn.sock_entry(_chute.global_position, side)


func sock_available(pin: Pin, side: float) -> bool:
	if not is_instance_valid(pin) or pin.state != Pin.State.HELD or not pins.has(pin):
		return false
	var entry := sock_entry(side)
	return entry != Transform3D.IDENTITY and pin.contacts_at(entry, Pin.SERVICE_MASK).is_empty()


func feed_sock(pin: Pin, side: float) -> bool:
	if not sock_available(pin, side) or not Pin.at_sock(pin.global_transform, sock_entry(side)):
		return false
	pin.detach(Pin.State.PIT)
	pin.spot = 0
	return true


func _release_band_pin(pin: Pin, _entry: Dictionary) -> void:
	_on_path.erase(pin)
	pin.fall_from_shovel()


func _advance_path(delta: float) -> void:
	for pin: Pin in _on_path.keys():
		var entry: Dictionary = _on_path[pin]
		if entry.tray > 0:
			_lift_pin(pin, entry, delta)
			continue
		# A spill can rejoin the pit, at any speed or orientation.
		var p := pin.to_global(Vector3.UP * Pin.HEIGHT_M * 0.5)
		if entry.tray == 0 or p.y < BELT_TOP - 0.22:
			_release_band_pin(pin, entry)
			continue
		if entry.get("landed", false) and p.z > _path_points[_shark_index].z + 0.14:
			pin.state = Pin.State.DISTRIBUTOR
			pin.spot = 0
			_on_path.erase(pin)


static func _guide_blocked(store: ComponentStore) -> bool:
	return store.get_field(&"shark.pin_guide", ComponentStore.FIELD_OBSTRUCTION) != "none" \
		or store.get_field(&"shark.solenoid_linkage", ComponentStore.FIELD_OBSTRUCTION) != "none"


## True while the core says the driven part runs (operational_status "running"). Without a lane
## controller (a bare deck in a test) the path runs with the machine alone.
func _drive_runs(id: StringName) -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.pair == null:
		return true
	return str(lane.machine(_number).store.get_field(id, ComponentStore.FIELD_OPERATIONAL_STATUS)) == "running"


func _load_waiting_holders(delta: float) -> void:
	if driver.paused or set_stroke_time() >= 0.0 or driver.is_active(TABLE, &"lower_to_detect"):
		return
	# J2: the table held short of home or still rising home (PinsetterView) is not home.
	if driver.is_active(TABLE, PinsetterView.TABLE_HELD) or driver.is_active(TABLE, PinsetterView.TABLE_RISE):
		return
	transfers.load_at_home(delta)


func _can_load_holder(pin: Pin, position: int) -> bool:
	if _blocked.has(position) or _pin_in_holder(position) != null or _spot_being_set(position):
		return false
	# The switch opens at pickup, but the departing body still needs
	# room to clear the holder before the distributor can refill it.
	var pose := _holders[position].global_transform * _holder_offsets[position]
	if not pin.contacts_at(pose, PhysicsLayers.HELD_PIN).is_empty():
		return false
	if _controller != null:
		var sim := _controller.machine(_number)
		var contact: StringName = Circuit.HOLDER_SWITCHES[position - 1]
		if sim.service.modified and sim.sensors.reading_for(contact) == "closed" and not sim.sensors.bare_contact(contact):
			return false
	if _open_gripper(position):
		return true
	if _controller != null and not _controller.machine(_number).monitors.load_requested(position):
		request_load(position)
	return false


func _spot_being_set(position: int) -> bool:
	for pin: Variant in _setting:
		if str(_setting[pin]["kind"]) == "holder" and int(_setting[pin]["spot"]) == position:
			return true
	return false


func _pin_in_holder(position: int) -> Pin:
	for pin: Pin in pins:
		if pin.state == Pin.State.HOLDER and pin.spot == position:
			return pin
	return null


func _load_holder(pin: Pin, position: int, report: bool) -> void:
	pin.spot = position
	var holder := _holders[position]
	var offset := _holder_offsets[position]
	if report:
		# Capture the actual body where the jaws closed, including the
		# rotation of its print. Only rack initialization uses a fixture.
		offset = holder.global_transform.affine_inverse() * pin.global_transform
	else:
		pin.release_at(holder.global_transform * offset)
	pin.carry(holder, offset, Pin.State.HOLDER)
	jaws.loaded(position, pin, not report)
	if report:
		if _number == 1:
			EventBus.pin_loaded.emit(position)
		else:
			LaneController.find(get_tree()).machine_input(_number, &"pin_loaded", {"position": position})
		holder_loaded.emit(position)
		supply_changed.emit()


func _park_in_distributor(pin: Pin, station: int = 0) -> void:
	transfers.cancel(pin)
	# Initial inventory, restored saves and staged service exercises only.
	if station == 0:
		var occupied: Dictionary[int, bool] = _blocked.duplicate()
		for other: Pin in pins:
			if other != pin and other.state == Pin.State.DISTRIBUTOR:
				occupied[other.spot] = true
		station = 1
		while occupied.has(station):
			station += 1
	if station > _station_points.size():
		# Replay may restore more stock than there are free slots. The spares already lie on the band.
		var place := 0
		while _band_taken(_band_pose(place), pin):
			place += 1
		pin.spot = 0
		pin.release_at(_band_pose(place), Pin.State.PIT)
		return
	pin.spot = station
	pin.release_at(transfers.rest_pose(station), Pin.State.DISTRIBUTOR)


## A pin that lies across the band in this place.
func _band_pose(place: int) -> Transform3D:
	var across := Basis(Vector3.BACK, PI * 0.5)
	return Transform3D(across, _band_slot(place) - across.y * Pin.HEIGHT_M * 0.5)


func _band_taken(pose: Transform3D, except: Pin) -> bool:
	var tip := Vector3.UP * Pin.HEIGHT_M
	for pin: Pin in pins:
		if pin == except or pin.state != Pin.State.PIT:
			continue
		var near := Geometry3D.get_closest_points_between_segments(pose.origin, pose * tip, pin.global_position, pin.to_global(tip))
		if near[0].distance_to(near[1]) < 2.0 * PIN_RADIUS_M:
			return true
	return false


func _part(id: StringName) -> Node3D:
	return ComponentRegistry.node_of(id) if _number == 1 else _parts[id]


func _build_spots() -> void:
	var deck: Node3D = ComponentRegistry.node_of(&"lane.pin_deck")
	var headpin: Vector3 = deck.global_position if deck != null else Vector3(0.0, 0.0, -18.29753)
	headpin.x = _center_x
	deck_y = headpin.y
	spots = [Transform3D.IDENTITY]
	for row: int in 4:
		for i: int in row + 1:
			var x: float = (float(i) - float(row) / 2.0) * SPOT_SPACING_M
			spots.append(Transform3D(Basis.IDENTITY, headpin + Vector3(x, 0.0, -float(row) * ROW_SPACING_M)))
	var pit: Node3D = ComponentRegistry.node_of(&"lane.pit")
	if pit != null:
		pit_edge_z = pit.global_position.z
		var curtain := pit.get_node_or_null("lane_pit__mesh_01") as MeshInstance3D
		if curtain != null:
			_curtain_hem_y = (curtain.global_transform * curtain.get_aabb()).position.y


## Calibrate the unloaded holders against the deck stops at assembly time.
func _build_holders() -> void:
	_holders = [null]
	_holder_offsets = [Transform3D.IDENTITY]
	_carriage = ComponentRegistry.pivot_node(TABLE) if _number == 1 else _parts[TABLE].get_node("table_assembly__pivot")
	var clips: PackedStringArray = driver.clips_of_motion(TABLE, &"lower_to_set")
	driver.pose(clips, SET_RELEASE_TIME)
	for position: int in range(1, 11):
		var holder: Node3D = _part(StringName("table.pinholder.%02d" % position))
		_holders.append(holder)
		_holder_offsets.append(holder.global_transform.affine_inverse() * spots[position])
	driver.pose(clips, 0.0)


## Path waypoints from the parts' places (Godot coordinates of the registered nodes).
func _build_path() -> void:
	_band_y = _part(&"ball_return.transport_band").global_position.y
	_band_lip_z = ComponentRegistry.world_aabb(&"ball_return.transport_band").end.z
	_chute = _part(&"distributor.overflow_chute")
	if _chute != null:
		OverflowReturn.install(_chute)
	var pit: AABB = ComponentRegistry.world_aabb(&"lane.pit")
	pit.position.x = _center_x - pit.size.x * 0.5
	_pit_box = pit
	var record: Dictionary = ComponentRegistry.build_record("pinsetter").paths["elevator.chain"]
	_tip_at = float(record.shovel_cam.s_centre_line_m) + ElevatorDrive.DROP_M
	var distributor := _part(&"distributor.assembly")
	# Both fork and receiver use the shared top tangent. The machine
	# origins describe their frames and sit at different elevations.
	var fork := _part(&"shark.assembly").global_position
	fork.y = BELT_TOP + PIN_RADIUS_M
	_path_points = PackedVector3Array([_lift.pin_center(_tip_at), fork])
	_shark_index = _path_points.size() - 1
	if distributor != null:
		var receiver := distributor.global_position
		receiver.y = fork.y
		_path_points.append(receiver)
	# The stations take their places beside the belts when the transfers are mounted.
	_station_points = []
	for station: int in range(1, 11):
		var node: Node3D = _part(StringName("distributor.pin_station.%02d" % station))
		if node != null:
			_station_points.append(node.global_position)
	if _station_points.is_empty():
		_station_points.append(_path_points[_path_points.size() - 1])


func _path_length(index: int) -> float:
	var total: float = 0.0
	for i: int in range(1, mini(index, _path_points.size() - 1) + 1):
		total += _path_points[i - 1].distance_to(_path_points[i])
	return total
