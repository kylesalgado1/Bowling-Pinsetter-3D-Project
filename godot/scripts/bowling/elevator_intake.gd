extends RefCounted
## The chain moves only its steel. A loose body is a passenger once the
## mounted flight actually supports it. Neither a reservation nor a chain
## phase determines which pin makes it out of the pile.
const MID := Vector3.UP * (Pin.HEIGHT_M * 0.5)
const Guides := preload("res://scripts/bowling/elevator_guides.gd")
const Pan := preload("res://scripts/bowling/elevator_pan.gd")
var _deck: PinDeck
var _lift: ElevatorDrive
var _anchor: Vector3
var _pan: Pan
var _flights: Dictionary[StringName, int] = {}


func mount(deck: PinDeck) -> void:
	_deck = deck
	_lift = deck._lift
	_anchor = _lift.pin_center(0.0)
	_anchor.y = deck._band_y
	_pan = Pan.new()
	deck.add_child(_pan)
	_pan.mount(_anchor)
	for i: int in _lift._shovels.size():
		var component := StringName("elevator.shovel.%02d" % (i + 1))
		_flights[ComponentRegistry.mounted_id(component, deck._number)] = i + 1


func on_foot(body: Node3D) -> bool:
	return _pan != null and body == _pan.feet


func supports(body: Node3D) -> bool:
	return _pan != null and body is PhysicsBody3D and (on_foot(body) or _pan.is_surface(body.get_rid()))


## Find a real upward contact with a shovel on this lane. Exclude the
## predicted contacts that Jolt reports across a remaining air gap.
func _support(pin: Pin) -> int:
	var state := PhysicsServer3D.body_get_direct_state(pin.get_rid())
	if state == null:
		return 0
	for i: int in state.get_contact_count():
		var normal := state.get_contact_local_normal(i)
		if normal.y < 0.35:
			continue
		var gap := state.get_contact_local_position(i) - state.get_contact_collider_position(i)
		if gap.dot(normal) > 0.001:
			continue
		var id := ComponentRegistry.component_of(state.get_contact_collider_object(i))
		var tray := _flights.get(id, 0) as int
		if tray != 0 and _lift._shovels[tray - 1].node != _lift.flipped_shovel:
			return tray
	return 0


func observe() -> void:
	# A pin tilted against the centering shoes can lose contact at the
	# comb and settle back onto a passing blade farther up the guide.
	var guide_exit := Guides.EXIT.y - _anchor.y
	for pin: Pin in _deck.pins:
		if not pin.is_free() or pin.freeze:
			continue
		var center := pin.to_global(MID)
		var p := center - _anchor
		if absf(p.z) > 0.30 or absf(p.x) > 0.45 or p.y < -0.10 or p.y > guide_exit:
			continue
		if pin.max_contacts_reported < 16:
			pin.max_contacts_reported = 16
		var tray := _support(pin)
		if tray == 0:
			continue
		var s := _lift.pickup_travel(tray)
		if s < -0.090 or s > guide_exit:
			continue
		# A brushing neck or a second pin balanced across the raised
		# edge does not rest on the blade. Keep watching those bodies
		# as they tumble clear and reach the next flight instead.
		var shaft: Vector3 = _lift._shovels[tray - 1].node.global_position
		var frame: Basis = _lift._flights[tray - 1].global_basis
		var bearing := frame.inverse() * (pin.to_global(pin.center_of_mass) - shaft)
		if bearing.z < 0.0 or bearing.z > PinDeck.ShovelLoad.BEAD or absf(bearing.x) > Pan.WIDTH * 0.5:
			continue
		pin.spot = 0
		pin.ride_shovel()
		_deck._queue_pin(pin, int(p.x > 0.0), pin.angular_velocity.dot(pin.global_basis.y))
		var entry: Dictionary = _deck._on_path[pin]
		entry.tray = tray
		entry.lift_s = s
		if _deck._controller != null:
			_deck.elevator_contact.pickup(pin)
