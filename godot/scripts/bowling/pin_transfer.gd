extends RefCounted
## Contact reporting and the station interlock. Neither the choice of
## station nor a holder request can move a pin. Only the driven rubber,
## hinged bows and fixed guides transmit the load.
const Branch := preload("res://scripts/bowling/distributor_lane.gd")
var branches: Array[Branch] = []
var belt := preload("res://scripts/bowling/belt_traction.gd").new()
var rubber := StandardMaterial3D.new()
const MID := Vector3.UP * Pin.HEIGHT_M * 0.5
const FEED_HOLD_S := 4.0 # a longer hold is a jam, which the EL and EJ watchdogs must be free to show
var _held_s := 0.0
## The side the shark's guide has ready for the next pin, and where it sent the last one.
var next_side := 0
var sent_side := 0
var _deck: PinDeck
var _targets: Dictionary[int, Pin] = {}
var losses := 0
var _stalled: Dictionary[Pin, float] = {}
var _stations := preload("res://scripts/bowling/distributor_stations.gd").new()


func _init(deck: PinDeck) -> void:
	_deck = deck


func mount() -> void:
	preload("res://scripts/bowling/distributor_frame.gd").mount(_deck)
	rubber.albedo_color = Color("238352")
	rubber.roughness = 0.68
	_stations.mount(_deck)
	if _deck._station_points.size() == 10:
		for side: int in [-1, 1]:
			branches.append(Branch.new(_deck, side))


func enabled() -> bool:
	return not branches.is_empty()


func contains(pin: Pin) -> bool:
	if _targets.find_key(pin) != null:
		return true
	for branch: Branch in branches:
		if branch.load == pin:
			return true
	return false


## A spare stands by for this position. The way to its bow opens when the head bow empties.
func spare_waits(position: int) -> bool:
	for branch: Branch in branches:
		if branch.serves(position) and _deck.pins.any(branch.waits):
			return true
	return false


func waits(pin: Pin) -> bool:
	for branch: Branch in branches:
		if branch.waits(pin):
			return true
	return false


## The lift and the feed cords rest while a load clears the head of its branch with another pin
## on its tail, and while the place behind the waiting rack is taken.
func feed_held() -> bool:
	return _held_s > 0.0 and _held_s < FEED_HOLD_S


## Ten pins wait on the bows and one behind each gate. The next one has no place to go to until
## the table asks for the rack.
func full() -> bool:
	return not PinDeck.loads_early and not branches.is_empty() and branches.all(func(branch: Branch) -> bool: return branch.full())


func incoming(spot: int) -> Pin:
	return _targets.get(spot)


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
	belt.reset()
	_stations.reset()
	for branch: Branch in branches:
		branch.reset()
	losses = 0
	_held_s = 0.0


func cancel(pin: Pin) -> void:
	_stalled.erase(pin)
	for branch: Branch in branches:
		if branch.load == pin:
			branch.release()
	var key: Variant = _targets.find_key(pin)
	if key != null:
		_stations._bows[int(key) - 1].opening = false
		_targets.erase(key)


func step(delta: float) -> void:
	_stations.step(delta)
	var clutch := _deck.driver.distributor_condition
	var powered := (not _deck.driver.paused and _deck._drive_runs(PinDeck.DISTRIBUTOR_MOTOR)
			and clutch.available(false) and not clutch.locked() and not clutch.constrained()
			and not clutch.uncoupled())
	for run: RefCounted in belt.runs.values():
		run.demand = 0.0
		run.cross_demand = 0.0
	var crowded := false
	for branch: Branch in branches:
		branch.step(delta, powered)
		crowded = crowded or (not PinDeck.loads_early and (branch.crowded() or branch.backed_up()))
	_held_s = _held_s + delta if crowded and powered else 0.0
	belt.step(delta)
	for body: RigidBody3D in _deck.belts.upper_contacts:
		belt.contact(body, delta)
	for pin: Pin in _deck.pins:
		if pin.state != Pin.State.DISTRIBUTOR:
			continue
		if powered and (pin.spot == 0 or contains(pin)) and pin.is_still() and not waits(pin):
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
			losses += 1
			cancel(pin)
			pin.spot = 0
			pin.detach(Pin.State.PIT)


func load_at_home(_delta: float) -> void:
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
			if not bow.supported(pin):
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


func resisting_mass() -> float:
	var kg := 0.0
	for branch: Branch in branches:
		if is_instance_valid(branch.load):
			kg += branch.load.mass
	return kg
