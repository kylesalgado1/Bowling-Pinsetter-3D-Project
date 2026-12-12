class_name PinDeck
extends Node3D
## The pins of one lane and their whole path (SPEC section 6: pins physically travel deck -> pit
## -> elevator -> distributor -> setting table -> deck).
##
## - 22 pins: a GS machine holds 22 pins (GS-TS p.6-19). At start ten stand on the deck, ten lie
##   loaded in the table's pin holders and two wait in the distributor.
## - The deck (free rigid bodies) reports pins_settled(standing_mask) once per delivery, when the
##   ball has left the deck and every pin is still. Bit i = pin i+1 standing (docs/EVENTS.md).
## - Pins swept into the pit are carried on a path (Track 2: these transfers cannot be done by
##   rigid bodies in this layout, assets/README.md "Open issues"): pit -> elevator -> shark
##   (pin_passed_shark: SharkDrive sends pin_count_pulsed and flips the fin) -> distributor -> an
##   empty pin holder (pin_loaded(position)). Holders load only while the table is home. The EC
##   switch is pulsed by the elevator's shovels, not by pins (ElevatorDrive, 2026-12-11).
## - On the set stroke the holders swing the loaded pins down to the deck and release them on
##   their spots; standing pins gripped by the closed spotting tongs ride the table up during the
##   sweep and are set back the same way.
##
## gameplay_assumption: the waypoints of the pin path (the parts' origins from the build record),
## the travel speed, the holder filling order (lowest empty position first) and the release
## timing on the strokes. The operating cycle itself is TODO(UNVERIFIED) (docs/MACHINE_STATES.md).

signal pins_settled_local(standing_mask: int)
## A pin holder was loaded (the same moment as EventBus.pin_loaded).
signal holder_loaded(position: int)
## A pin on the path passed the shark's pin count switch (SharkDrive).
signal pin_passed_shark()

const PIN_COUNT: int = 22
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
const PIT_BAND_DROP_M: float = 0.15
## Slack around the pit's footprint for pins entering it (gameplay_assumption; less than the gap to
## the service aisle and to the rear walkway).
const PIT_MARGIN_M: float = 0.08
## Set stroke timing on its 76-frame clock (30 fps): the table is at its lowest from frame 31 to
## 46 and the holders are plumb from 24.93 to 52.07 (assets/README.md "Table"), so loaded pins are
## released at 1.25 s. Detect stroke: lowest from frame 25 to 35; tongs grip at 0.85 s.
const SET_RELEASE_TIME: float = 1.25
const DETECT_GRIP_TIME: float = 0.85
const TABLE: StringName = &"table.assembly"
const ELEVATOR: StringName = &"elevator.assembly"
const DISTRIBUTOR_MOTOR: StringName = &"distributor.motor"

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
var _elevator_top_index: int = 0
var _shark_index: int = 0
var _station_points: Array[Vector3] = []
var _pit_box: AABB = AABB()

var _watching: bool = false
var _watch_time: float = 0.0
var _still_time: float = 0.0
## Pins on the path: Pin -> {"distance": float, "pulsed_elevator": bool, "pulsed_shark": bool}
var _on_path: Dictionary = {}
## Set-stroke pins waiting for release: Pin -> {"kind": "holder"|"grip", "spot": int, "grip_y": float}
var _setting: Dictionary = {}


## Builds the spots, the pin path and the 22 pins. Needs the lane and the pinsetter registered.
func setup(motion_driver: MotionDriver, bowling_ball: BowlingBall) -> void:
	driver = motion_driver
	ball = bowling_ball
	_build_spots()
	_build_holders()
	_build_path()
	for i: int in PIN_COUNT:
		var pin: Pin = Pin.create(i + 1)
		add_child(pin)
		pins.append(pin)
	reset_all()
	EventBus.ball_released.connect(func(_ball_id: StringName, _weight: float) -> void: begin_delivery())


## Every pin to a start place: the spots of `standing` stand on the deck, ten pins load the
## holders, and the rest are in the machine (on the pin path, then the distributor). A loaded save
## made mid-frame passes the expected standing mask.
func reset_all(standing: int = 1023) -> void:
	_on_path.clear()
	_setting.clear()
	_watching = false
	var in_machine: Array[Pin] = []
	for i: int in PIN_COUNT:
		var pin: Pin = pins[i]
		if i < 10:
			if (standing & (1 << i)) != 0:
				pin.spot = i + 1
				pin.release_at(spots[i + 1])
			else:
				in_machine.append(pin)
		elif i < 20:
			_load_holder(pin, i - 9, false)
		else:
			in_machine.append(pin)
	# The first pins wait in the distributor; the others are spread along the path behind them.
	var length: float = _path_length(_path_points.size() - 1)
	for n: int in in_machine.size():
		var pin: Pin = in_machine[n]
		if n < 2:
			_park_in_distributor(pin)
			continue
		pin.spot = 0
		pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
		var distance: float = length * (1.0 - float(n - 1) / float(in_machine.size()))
		_on_path[pin] = {"distance": distance, "pulsed_elevator": true, "pulsed_shark": true, "from": _path_points[0], "lead": 0.0}
		pin.place(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), _point_at(distance)))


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
		if pin.state == Pin.State.PIT or pin.state == Pin.State.PATH or pin.state == Pin.State.DISTRIBUTOR:
			coming += 1
		elif pin.is_free() and _over_pit(pin.global_position) and pin.global_position.z < pit_edge_z:
			coming += 1
	return maxi(0, empty - coming)


## Pins the mechanic holds or left outside the machine (free, not on the deck, not in the pit).
func pins_out_of_machine() -> int:
	var count: int = 0
	for pin: Pin in pins:
		if pin.state == Pin.State.HELD:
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


func pins_on_path() -> int:
	return _on_path.size()


# --- Internals ----------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_follow_carried()
	_release_set_pins()
	_collect_pit_pins()
	_advance_path(delta)
	_load_waiting_holders()
	_watch_delivery(delta)


func _follow_carried() -> void:
	for pin: Pin in pins:
		if pin.state == Pin.State.HOLDER or pin.state == Pin.State.GRIPPED:
			pin.follow_carrier()


func _release_set_pins() -> void:
	if _setting.is_empty():
		return
	var time: float = set_stroke_time()
	if time < 0.0:
		return
	for pin: Variant in _setting.keys():
		var entry: Dictionary = _setting[pin]
		var p: Pin = pin
		var release: bool = false
		if str(entry["kind"]) == "holder":
			release = time >= SET_RELEASE_TIME
		else:
			# A gripped pin touches the deck again when the table is back at its grip height.
			release = time >= 0.2 and _carriage.global_position.y <= float(entry["grip_y"]) + 0.001
		if release and (p.state == Pin.State.HOLDER or p.state == Pin.State.GRIPPED):
			p.spot = int(entry["spot"])
			p.release_at(spots[p.spot])
			_setting.erase(pin)


func _any_setting_kind(kind: String) -> bool:
	for pin: Variant in _setting:
		if str(_setting[pin]["kind"]) == kind:
			return true
	return false


func _stands_on_deck(pin: Pin) -> bool:
	var base: Vector3 = pin.global_position
	return pin.is_upright() and absf(base.y - deck_y) <= DECK_TOLERANCE_M \
		and absf(base.x) <= 0.53 and base.z <= spots[1].origin.z + 0.40 and base.z >= pit_edge_z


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


## Free pins that fell behind the pit edge are caught by the pit; once one is down on the moving
## pit band (PIT_BAND_DROP_M below the deck) the band carries it to the elevator, so it starts on
## the path at once (gameplay_assumption: depth and timing). A pin that bounced back onto the deck
## is deadwood again.
func _collect_pit_pins() -> void:
	for pin: Pin in pins:
		if not pin.is_free():
			continue
		var p: Vector3 = pin.global_position
		# The body origin is the base. A head-first pin can already be on the band with
		# that origin still high, or resting at the back of a gutter. Check its mass centre
		# as well. A pin entirely past the deck is in the pit even while it is falling.
		var center: Vector3 = pin.global_transform * pin.center_of_mass
		var base_in: bool = p.z < pit_edge_z and p.y < deck_y - 0.05
		var center_in: bool = center.z < pit_edge_z and center.y < deck_y - 0.05
		var fully_clear: bool = p.z < pit_edge_z - Pin.HEIGHT_M and p.y < deck_y + Pin.HEIGHT_M
		var in_pit: bool = (base_in or center_in or fully_clear) and _over_pit(p)
		if not in_pit:
			if pin.state == Pin.State.PIT and p.z >= pit_edge_z:
				pin.state = Pin.State.DECK
				pin.spot = 0
			continue
		pin.state = Pin.State.PIT
		if (base_in and p.y < deck_y - PIT_BAND_DROP_M) or (center_in and center.y < deck_y - PIT_BAND_DROP_M):
			# The band carries the pin from where it landed to the start of the path.
			pin.spot = 0
			pin.carry(null, Transform3D.IDENTITY, Pin.State.PATH)
			_on_path[pin] = {"distance": 0.0, "pulsed_elevator": false, "pulsed_shark": false, "from": p, "lead": p.distance_to(_path_points[0])}


## True when a point is over the pit's footprint (lane.pit bounds). A pin the mechanic set down
## on the mechanic floor or the walkway (also below the deck and behind the pit edge) is not in the
## pit and is not taken onto the pin path.
func _over_pit(p: Vector3) -> bool:
	if _pit_box.size == Vector3.ZERO:
		return true
	return p.x >= _pit_box.position.x - PIT_MARGIN_M and p.x <= _pit_box.end.x + PIT_MARGIN_M and p.z >= _pit_box.position.z - PIT_MARGIN_M


## The pit band, elevator, shark and distributor run with the machine: they stop with it
## (driver.paused follows the machine state, PinsetterView). Within a running machine the path also
## follows the core's driven parts, as ElevatorDrive does: a pin from the pit up to the elevator's
## top moves only while the core says elevator.assembly turns (operational_status "running"), and a
## pin past the top (the distributor belt, the shark) only while distributor.motor runs. So a jammed
## or undriven elevator (EJ) carries no pin and no pin reaches the shark's pin count switch.
## The rear distributor shaft turns the elevator (p.6-12 EJ item 3). gameplay_assumption: the pin
## path has no motor of its own in this model, and the pit band stops with the elevator
## (TODO(UNVERIFIED): what drives the pit band is not read from the manuals here).
func _advance_path(delta: float) -> void:
	if _on_path.is_empty() or driver.paused:
		return
	var length: float = _path_length(_path_points.size() - 1)
	var top: float = _path_length(_elevator_top_index)
	var elevator_turns: bool = _drive_runs(ELEVATOR)
	var belt_runs: bool = _drive_runs(DISTRIBUTOR_MOTOR)
	var arrivals: Array[Pin] = []
	for pin: Variant in _on_path.keys():
		var entry: Dictionary = _on_path[pin]
		var p: Pin = pin
		var lead: float = float(entry["lead"])
		var before: float = float(entry["distance"]) - lead
		if (before < top and not elevator_turns) or (before >= top and not belt_runs):
			continue
		var travelled: float = minf(float(entry["distance"]) + PATH_SPEED * delta, length + lead)
		if not belt_runs:
			# Up to the top while the elevator turns; the belt beyond it stands.
			travelled = minf(travelled, top + lead)
		entry["distance"] = travelled
		var distance: float = travelled - lead
		var point: Vector3 = _point_at(distance) if distance >= 0.0 else (entry["from"] as Vector3).lerp(_path_points[0], travelled / maxf(lead, 0.0001))
		p.place(Transform3D(Basis(Vector3.RIGHT, PI / 2.0), point))
		if not bool(entry["pulsed_shark"]) and distance >= _path_length(_shark_index):
			entry["pulsed_shark"] = true
			pin_passed_shark.emit()
		if distance >= length:
			arrivals.append(p)
	for pin: Pin in arrivals:
		_on_path.erase(pin)
		_park_in_distributor(pin)


## True while the core says the driven part runs (operational_status "running"). Without a lane
## controller (a bare deck in a test) the path runs with the machine alone.
func _drive_runs(id: StringName) -> bool:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.pair == null:
		return true
	return str(lane.physical_field(id, ComponentStore.FIELD_OPERATIONAL_STATUS)) == "running"


func _load_waiting_holders() -> void:
	if driver.paused or set_stroke_time() >= 0.0 or driver.is_active(TABLE, &"lower_to_detect"):
		return
	# J2: the table held short of home or still rising home (PinsetterView) is not home.
	if driver.is_active(TABLE, PinsetterView.TABLE_HELD) or driver.is_active(TABLE, PinsetterView.TABLE_RISE):
		return
	for pin: Pin in pins:
		if pin.state != Pin.State.DISTRIBUTOR:
			continue
		var free_position: int = _first_empty_holder()
		if free_position == 0:
			return
		_load_holder(pin, free_position, true)


func _first_empty_holder() -> int:
	for position: int in range(1, 11):
		if _pin_in_holder(position) == null and not _spot_being_set(position):
			return position
	return 0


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
	pin.carry(_holders[position], _holder_offsets[position], Pin.State.HOLDER)
	if report:
		EventBus.pin_loaded.emit(position)
		holder_loaded.emit(position)


func _park_in_distributor(pin: Pin) -> void:
	var waiting: int = 0
	for other: Pin in pins:
		if other != pin and other.state == Pin.State.DISTRIBUTOR:
			waiting += 1
	pin.spot = 0
	pin.carry(null, Transform3D.IDENTITY, Pin.State.DISTRIBUTOR)
	var point: Vector3 = _station_points[waiting % _station_points.size()]
	pin.place(Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), point))


func _build_spots() -> void:
	var deck: Node3D = ComponentRegistry.node_of(&"lane.pin_deck")
	var headpin: Vector3 = deck.global_position if deck != null else Vector3(0.0, 0.0, -18.29753)
	deck_y = headpin.y
	spots = [Transform3D.IDENTITY]
	for row: int in 4:
		for i: int in row + 1:
			var x: float = (float(i) - float(row) / 2.0) * SPOT_SPACING_M
			spots.append(Transform3D(Basis.IDENTITY, headpin + Vector3(x, 0.0, -float(row) * ROW_SPACING_M)))
	var pit: Node3D = ComponentRegistry.node_of(&"lane.pit")
	if pit != null:
		pit_edge_z = pit.global_position.z


## Pose the set stroke at its release time once to learn where each holder puts its pin.
func _build_holders() -> void:
	_holders = [null]
	_holder_offsets = [Transform3D.IDENTITY]
	_carriage = ComponentRegistry.pivot_node(TABLE)
	var clips: PackedStringArray = driver.clips_of_motion(TABLE, &"lower_to_set")
	driver.pose(clips, SET_RELEASE_TIME)
	for position: int in range(1, 11):
		var holder: Node3D = ComponentRegistry.node_of(StringName("table.pinholder.%02d" % position))
		_holders.append(holder)
		_holder_offsets.append(holder.global_transform.affine_inverse() * spots[position])
	driver.pose(clips, 0.0)


## Path waypoints from the parts' places (Godot coordinates of the registered nodes).
func _build_path() -> void:
	var pit: AABB = ComponentRegistry.world_aabb(&"lane.pit")
	_pit_box = pit
	var band: Node3D = ComponentRegistry.node_of(&"ball_return.transport_band")
	var elevator_record: Dictionary = (ComponentRegistry.build_record("pinsetter").get("paths", {}) as Dictionary).get("elevator.chain", {})
	var bottom: Vector3 = _from_blender(elevator_record.get("s_origin", [0.0, 20.22252, -0.23207]))
	var upper: Dictionary = elevator_record.get("upper_gear", {})
	var top: Vector3 = _from_blender(upper.get("centre", [0.0, 20.27852, 1.37]))
	var shark: Node3D = ComponentRegistry.node_of(&"shark.assembly")
	var distributor: Node3D = ComponentRegistry.node_of(&"distributor.assembly")
	var start: Vector3 = Vector3(0.0, pit.position.y + 0.15, pit_edge_z - 0.6)
	_path_points = PackedVector3Array([start])
	if band != null:
		_path_points.append(Vector3(0.0, start.y, band.global_position.z))
	_path_points.append(bottom)
	_path_points.append(top)
	_elevator_top_index = _path_points.size() - 1
	if shark != null:
		_path_points.append(shark.global_position)
	_shark_index = _path_points.size() - 1
	if distributor != null:
		_path_points.append(distributor.global_position)
	_station_points = []
	for station: int in range(1, 11):
		var node: Node3D = ComponentRegistry.node_of(StringName("distributor.pin_station.%02d" % station))
		if node != null:
			_station_points.append(node.global_position)
	if _station_points.is_empty():
		_station_points.append(_path_points[_path_points.size() - 1])


func _path_length(index: int) -> float:
	var total: float = 0.0
	for i: int in range(1, mini(index, _path_points.size() - 1) + 1):
		total += _path_points[i - 1].distance_to(_path_points[i])
	return total


func _point_at(distance: float) -> Vector3:
	var remaining: float = distance
	for i: int in range(1, _path_points.size()):
		var segment: float = _path_points[i - 1].distance_to(_path_points[i])
		if remaining <= segment or i == _path_points.size() - 1:
			return _path_points[i - 1].lerp(_path_points[i], clampf(remaining / maxf(segment, 0.0001), 0.0, 1.0))
		remaining -= segment
	return _path_points[_path_points.size() - 1]


static func _from_blender(value: Variant) -> Vector3:
	var a: Array = value
	return Vector3(float(a[0]), float(a[2]), -float(a[1]))
