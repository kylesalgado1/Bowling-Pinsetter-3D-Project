extends RefCounted
## Contact reporting and the station interlock. Neither the choice of a side nor a holder request
## can move a pin. The driven belts carry it, a flap pushes it off beside an open slot, and gravity
## takes it from the belts into the slot and from there into the pinholder. A pin that finds every
## slot taken rides on into the overflow chute (OSM 47-902735-000 pp. 1-15 and 1-16).
const Layout := preload("res://scripts/bowling/distributor_layout.gd")
const Frame := preload("res://scripts/bowling/distributor_frame.gd")
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
## Loose states between the shark and the slots.
const FED: Array[Pin.State] = [Pin.State.PATH, Pin.State.SHARK, Pin.State.DISTRIBUTOR]
## The side for which the shark's guide stands.
var next_side := 0
var _deck: PinDeck
var _targets: Dictionary[int, Pin] = {}
var losses := 0
var _stalled: Dictionary[Pin, float] = {}
var _stations := preload("res://scripts/bowling/distributor_stations.gd").new()


func _init(deck: PinDeck) -> void:
	_deck = deck


func mount() -> void:
	Frame.mount(_deck)
	_stations.mount(_deck)


func enabled() -> bool:
	return not _stations._bows.is_empty()


## Where a pin lies that has come to rest in this slot.
func rest_pose(spot: int) -> Transform3D:
	return _stations._bows[spot - 1].rest_pose()


## Where an object of this kind is stuck in the slot (StuckObject.LAYOUT_CENTERED).
func jam_pose(spot: int, kind: String) -> Transform3D:
	return _stations._bows[spot - 1].jam_pose(kind)


## Middle of the opening below this slot, at the lower face of the frame.
func opening(spot: int) -> Vector3:
	return Frame.opening(_deck, spot)


func contains(pin: Pin) -> bool:
	return _targets.find_key(pin) != null


func incoming(spot: int) -> Pin:
	return _targets.get(spot)


## The slots that have let go of a pin that is not in its holder yet.
func falling() -> PackedInt32Array:
	var spots := PackedInt32Array()
	for spot: int in _targets:
		if _stations._bows[spot - 1].opening:
			spots.append(spot)
	return spots


## Open slots on this side (-1 left, 1 right), less the pins already bound for one of them.
func room(side: int) -> int:
	var open := 0
	for spot: int in (Layout.LEFT if side < 0 else Layout.RIGHT):
		if _stations._bows[spot - 1].empty() and not _deck._blocked.has(spot):
			open += 1
	for pin: Pin in _deck.pins:
		if pin.spot == 0 and pin.state in FED and _side_of(pin) == side:
			open -= 1
	return open


## A load deadline runs for a holder on this side whose slot is still open.
func wanted(side: int) -> bool:
	for spot: int in (Layout.LEFT if side < 0 else Layout.RIGHT):
		if _deck._load_requested(spot) and _deck.next_pin(spot) == null and not _deck._blocked.has(spot):
			return true
	return false


## The side of a pin that is past the elevator and has not reached a slot. Zero for any other.
func _side_of(pin: Pin) -> int:
	var entry: Dictionary = _deck._on_path.get(pin, {})
	if int(entry.get("tray", -1)) >= 0:
		return 0
	var mid := pin.to_global(MID)
	var x := mid.x - _deck._center_x
	if mid.y < PinDeck.BELT_TOP - 0.05:
		return 0
	if pin.state == Pin.State.DISTRIBUTOR:
		# Only the last slot of a lane is still ahead of a pin that runs back.
		if x < Layout.LANES[0] + 0.06 and mid.z < _stations._bows[6].center.z - 0.1:
			return 0
		if x > Layout.LANES[3] - 0.06 and mid.z < _stations._bows[9].center.z - 0.1:
			return 0
		return -1 if x < (Layout.LANES[1] + Layout.LANES[2]) * 0.5 else 1
	# The guide turns as a pin strikes the count rod, before that pin falls to its blade.
	return int(entry.get("side", 0)) if entry.get("pulsed_shark", false) else next_side


func stalled_pin() -> Pin:
	for pin: Pin in _stalled:
		if _stalled[pin] > 0.5:
			return pin
	return null


## It has lain still for a moment on belts that should carry it.
func stalls(pin: Pin) -> bool:
	return _stalled.get(pin, 0.0) > 0.25


func blocking_body(pin: Pin) -> String:
	for body: Node in pin.get_colliding_bodies():
		if body is RigidBody3D:
			return String(body.name)
	return ""


func reset() -> void:
	_targets.clear()
	_stalled.clear()
	_stations.reset()
	losses = 0


func cancel(pin: Pin) -> void:
	_stalled.erase(pin)
	var key: Variant = _targets.find_key(pin)
	if key != null:
		_stations._bows[int(key) - 1].opening = false
		_targets.erase(key)


func step(delta: float) -> void:
	_stations.step(delta, _deck._blocked)
	var clutch := _deck.driver.distributor_condition
	var powered := (not _deck.driver.paused and _deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR)
			and clutch.available(false) and not clutch.locked() and not clutch.constrained()
			and not clutch.uncoupled())
	for pin: Pin in _deck.pins:
		if pin.state != Pin.State.DISTRIBUTOR:
			continue
		if pin.spot == 0:
			_settle(pin)
		if powered and (pin.spot == 0 or contains(pin)) and pin.is_still():
			_stalled[pin] = _stalled.get(pin, 0.0) + delta
		else:
			_stalled.erase(pin)
		var center := pin.to_global(MID)
		if pin.spot > 0:
			var bow := _stations._bows[pin.spot - 1]
			if absf(center.x - bow.center.x) > 0.089 or absf(center.z - bow.center.z) > 0.19:
				cancel(pin)
				pin.spot = 0
				bow.opening = false
		if center.y < 0.58:
			if not _in_chute(center):
				losses += 1
			cancel(pin)
			pin.spot = 0
			pin.detach(Pin.State.PIT)


## A pin takes the place of the bow on which it came to rest.
func _settle(pin: Pin) -> void:
	var center := pin.to_global(MID)
	for bow: RefCounted in _stations._bows:
		if absf(center.x - bow.center.x) > 0.04 or absf(center.z - bow.center.z) > 0.06 or center.y > bow.center.y + 0.03:
			continue
		if bow.supported(pin) and pin.linear_velocity.length() < 0.10:
			pin.spot = bow.spot
		return


## The sock at the end of each outer lane takes the pins that found no slot.
func _in_chute(center: Vector3) -> bool:
	return center.z < Layout.REAR_Z


func load_at_home(_delta: float) -> void:
	_deck.expect_loads()
	for pin: Pin in _deck.pins:
		var spot := pin.spot
		if pin.state != Pin.State.DISTRIBUTOR or spot <= 0:
			continue
		var bow := _stations._bows[spot - 1]
		var pair := _deck.jaws.jaw(spot)
		if _targets.get(spot) == pin and _deck.jaws.can_capture(spot, pin):
			if pair != null and not pair.gripped():
				_deck.jaws.close_on(spot, pin)
				continue
			if not _deck._blocked.has(spot):
				bow.opening = false
				cancel(pin)
				_deck._load_holder(pin, spot, true)
			continue
		if not _targets.has(spot) and not _deck.receives(spot):
			continue
		if not _deck._can_load_holder(pin, spot):
			continue
		if not _targets.has(spot):
			if not bow.supported(pin) or not _deck.rack_complete():
				continue
			if _deck._controller != null:
				_deck._controller.opportunity(_deck._number, &"load", {"position": spot})
				if _deck._blocked.has(spot):
					_deck._waiting_on_station[spot] = pin
					continue
			_targets[spot] = pin
			_deck._waiting_on_station.erase(spot)
		if _targets.get(spot) != pin:
			continue
		_deck.jaws.energize(spot)
		if pair == null or pair.clear():
			bow.opening = true
