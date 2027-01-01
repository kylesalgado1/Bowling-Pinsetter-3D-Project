extends RefCounted
## Virtual branch continuity. OSM 47-902735-000 3-6/8, 3-17, 3-41–47.
## Added defects are independent of each other and of the old registry
## conditions. No alarm, fault ID or procedure can set a meter reading.
signal changed

const EVENT := &"field_service"
const AS_LEAD := &"ball_accelerator.as_cable"
const P1 := &"nexgen.connector_p1"
const P23 := &"nexgen.connector_p23"
const RELEASE := &"sweep.release_solenoid"
const TONG := &"table.tong_solenoid"
const EC := &"elevator.switch_ec"
const MOTORS := [&"table.motor", &"sweep.motor", &"distributor.motor"]
const HOLDER_SWITCHES := [
	&"table.pinholder_switch.01", &"table.pinholder_switch.02", &"table.pinholder_switch.03",
	&"table.pinholder_switch.04", &"table.pinholder_switch.05", &"table.pinholder_switch.06",
	&"table.pinholder_switch.07", &"table.pinholder_switch.08", &"table.pinholder_switch.09",
	&"table.pinholder_switch.10",
]
const HOLDER_COILS := [
	&"table.pinholder_solenoid.01", &"table.pinholder_solenoid.02", &"table.pinholder_solenoid.03",
	&"table.pinholder_solenoid.04", &"table.pinholder_solenoid.05", &"table.pinholder_solenoid.06",
	&"table.pinholder_solenoid.07", &"table.pinholder_solenoid.08", &"table.pinholder_solenoid.09",
	&"table.pinholder_solenoid.10",
]
const SHARK := &"shark.solenoid"
const DOOR := &"ball_return.ball_door_solenoid"
const DOOR_CABLE := &"wiring.ball_door_cable"
const LIMITER := &"table.stroke_limiter_solenoid"
const COILS := [RELEASE, TONG, SHARK, LIMITER, DOOR]
const RIGHT := [&"table.switch_a", &"switch_cluster.switch_b", &"switch_cluster.switch_c",
	&"switch_cluster.switch_d", &"sweep.switch_sm", &"tower.switch_ts2", &"tower.switch_oor"]
const OTHER := [&"sweep.switch_g", &"table.switch_st", &"table.switch_ts1", EC, &"shark.pin_count_switch"]
const FAULTS := {"damage":"Cut conductor", "break_terminal":"Fracture terminal",
	"unseat":"Loosen plug", "intermittent":"Intermittent contact"}
const SWITCH_DEFECTS := {"stuck_open":"Contact stuck open", "stuck_closed":"Contact welded", "worn":"Worn contact"}
const BOUNCE_MS := [8,12,18]
const FLEX_MS := 700 # Simulated service loop flex, tied to machine time.
const CONTACT := 0.04
const CABLE := 0.18

var _linkage := GsPhysics.create(&"GsLinkage")
var _edges: Dictionary = {}
var revision := 0
var _store: ComponentStore
var _slot: int
var _state := {}
var _wires := {}
var _clock := 0
var _flexing := false
var _link: AcceleratorLink
var modified := false
var workshop_used := false


func _init(store: ComponentStore, link: AcceleratorLink, slot: int) -> void:
	_store = store
	_slot = slot
	_link = link
	for id: StringName in ids():
		if not store.has_component(id):
			continue
		# The asset registry puts this cable under the fixed part of
		# the door assembly, separate from its locking bolt.
		if id == DOOR and store.has_component(DOOR_CABLE):
			_wires[id] = DOOR_CABLE
			continue
		for child: String in store.children_of(id):
			if store.kind_of(child) == "wiring":
				_wires[id] = StringName(child)
				break
	_store.component_state_changed.connect(_refresh)
	# Both lane stores refer to the same physical AS lead. Only the odd lane has P1.
	_state[AS_LEAD] = link.as_lead


static func ids() -> Array[StringName]:
	var result: Array[StringName] = [AS_LEAD, P1, P23]
	result.append_array(COILS)
	result.append_array(MOTORS)
	result.append_array(RIGHT)
	result.append_array(OTHER)
	result.append_array(HOLDER_SWITCHES)
	result.append_array(HOLDER_COILS)
	return result


static func is_switch(id: StringName) -> bool:
	return id in RIGHT or id in OTHER or id in HOLDER_SWITCHES


static func is_coil(id: StringName) -> bool:
	return id in COILS or id in HOLDER_COILS


static func payload_ok(payload: Dictionary, slot: int) -> bool:
	if payload.size() != 2 or not payload.get("id") is String or not payload.get("action") is String:
		return false
	var id := StringName(payload.id)
	if id not in ids() or (id == P1 and slot != 0) or (id == P23 and slot != 1):
		return false
	return payload.action in ["connect","unplug","new_terminal","new_wire"] or payload.action in FAULTS \
		or (is_switch(id) and payload.action in SWITCH_DEFECTS) \
		or (id in MOTORS and payload.action in ["open_winding","remove","refit","replace"]) \
		or (is_switch(id) and payload.action in ["closer","farther","misalign","loosen","tighten","remove","refit","replace"]) \
		or (is_coil(id) and payload.action in ["blow","new_fuse","open_coil","short_coil","remove","refit","replace"])


static func staging(action: String) -> bool:
	return action in FAULTS or action in SWITCH_DEFECTS or action in ["open_winding","misalign","loosen","blow","open_coil","short_coil"]


func snapshot() -> Dictionary:
	return _state.duplicate(true)


func _refresh(id: StringName, field: StringName, _value: Variant) -> void:
	if field == ComponentStore.FIELD_CONNECTION and _value == "connected" and _state.has(id):
		_state[id].erase("unseat")
	if field not in [ComponentStore.FIELD_ELECTRICAL, ComponentStore.FIELD_CONNECTION]:
		return
	if id in ids():
		_notify()
	elif _wires.find_key(id) in MOTORS + COILS:
		# A cut supply wire stops its motor or coil just as the workshop's cut conductor does.
		changed.emit()


func _notify() -> void:
	modified = true
	revision += 1
	changed.emit()


func next_edge_ms() -> int:
	var next := FLEX_MS - _clock % FLEX_MS if _flexing or _link.as_lead.has("intermittent") else -1
	for id: StringName in _edges:
		var age: int = _clock - _edges[id].at
		for edge: int in BOUNCE_MS:
			if age < edge:
				next = mini(next, edge - age) if next > 0 else edge - age
				break
	return next


func advance(clock_ms: int) -> void:
	var edge := (_flexing or _link.as_lead.has("intermittent")) and _clock / FLEX_MS != clock_ms / FLEX_MS
	for id: StringName in _edges.keys():
		var at: int = _edges[id].at
		for boundary: int in BOUNCE_MS:
			if _clock < at + boundary and clock_ms >= at + boundary:
				edge = true
		if clock_ms >= at + BOUNCE_MS.back():
			_edges.erase(id)
	_clock = clock_ms
	if edge:
		_notify()


func unplugged(id: StringName) -> bool:
	return _store.get_field(id, ComponentStore.FIELD_CONNECTION) == "disconnected"


func visual(id: StringName) -> String:
	var state: Dictionary = _state.get(id, {})
	if state.get("removed",false):
		return "removed"
	if state.has("damage") or (id == AS_LEAD and _open(id)):
		return "damaged"
	if state.has("break_terminal"):
		return "terminal"
	return "loose" if state.has("unseat") else ""


func _open(id: StringName) -> bool:
	return _store.get_field(id, ComponentStore.FIELD_ELECTRICAL) in ["open_circuit","blown"]


func wire_id(id: StringName) -> StringName:
	return _wires.get(id, &"")


func wire_ohms(id: StringName) -> float:
	var state: Dictionary = _state.get(id,{})
	var wire := wire_id(id)
	if state.has("damage") or (id == AS_LEAD and _open(id)) or (wire != &"" and (_open(wire) or unplugged(wire))):
		return INF
	return CABLE


func socket_ohms(id: StringName) -> float:
	var state: Dictionary = _state.get(id,{})
	if unplugged(id) or state.has("break_terminal") or (state.has("intermittent") and _clock / FLEX_MS % 2 == 1):
		return INF
	return 4700.0 if state.has("unseat") else CONTACT


## Nexgen CPU power groups, OSM 3-17 table 2. Address the same fuse from
## any branch in that group. Keep the ambiguous left release independent.
func _fuse_owner(id: StringName) -> StringName:
	if id == DOOR:
		return SHARK # DC-E/F6 or DC-I/F5, shared with holder 10.
	# The left limiter is listed twice in OSM 3-17. Keep that link
	# independent until the correct branch can be established.
	if id == LIMITER and _slot == 1:
		return HOLDER_COILS[6]
	var index := HOLDER_COILS.find(id)
	if index < 0:
		return id
	if index < 3:
		return TONG
	if index < 6:
		return RELEASE if _slot == 1 else HOLDER_COILS[3]
	if index < 9:
		return HOLDER_COILS[6]
	return SHARK


func fuse_open(id: StringName) -> bool:
	return _state.get(_fuse_owner(id),{}).has("blow")


func terminal_open(id: StringName) -> bool:
	var state: Dictionary = _state.get(id,{})
	return state.has("removed") or state.has("open_coil") or state.has("open_winding") or _open(id)


func header() -> StringName:
	return P1 if _slot == 0 else P23


func connected(id: StringName) -> bool:
	# A high-drop joint cannot deliver useful current. Test the local
	# connection independently of the load, including a normally open switch.
	return socket_ohms(id) < 1.0 and wire_ohms(id) < 1.0


func shorted_harness(id: StringName) -> bool:
	var wire := wire_id(id)
	return wire != &"" and _store.get_field(wire, ComponentStore.FIELD_ELECTRICAL) == "shorted"


func conducts(id: StringName) -> bool:
	if id in RIGHT and not connected(header()):
		return false
	if id == AS_LEAD and _slot == 0 and not connected(P1):
		return false
	return connected(id) and not fuse_open(id) and not terminal_open(id) and not has_defect(id,"short_coil")


## A short has no effect on the branch fuse until there is a complete
## powered circuit. Instantaneous protection is a simulation assumption.
func pulse(id: StringName) -> bool:
	if has_defect(id,"short_coil") and not fuse_open(id) and connected(id) and not terminal_open(id):
		_state.get_or_add(_fuse_owner(id), {}).blow = true
		_notify()
	return conducts(id)


func offset(id: StringName) -> int:
	return int(_state.get(id,{}).get("offset",0))


## Only physical motion starts a bounce interval. Polling a probe is passive.
func moved(id: StringName, closed: bool) -> void:
	if has_defect(id,"worn") and offset(id) == 0:
		_edges[id] = {"at":_clock,"closed":closed}


func accepts_pulse(id: StringName) -> bool:
	if not conducts(id) or shorted_harness(id) or offset(id) != 0:
		return false
	# An EC passage needs both a make and a break. Reject a welded or
	# chattering switch even if a single instantaneous level looks good.
	for key: String in SWITCH_DEFECTS:
		if has_defect(id,key):
			return false
	return true


func contact(id: StringName, closed: bool) -> bool:
	# A bracket set too far away misses the cam. Too close preloads it.
	var state: Dictionary = _state.get(id,{})
	if state.has("stuck_open") or state.has("stuck_closed"):
		return state.has("stuck_closed")
	var gap := offset(id)
	if gap != 0:
		return gap < 0
	if _edges.has(id):
		var edge: Dictionary = _edges[id]
		var age: int = _clock - edge.at
		if _linkage != null:
			return _linkage.worn_level(edge.closed, age)
		return not edge.closed if age < 8 or (age >= 12 and age < 18) else edge.closed
	return closed


func inspect(id: StringName) -> String:
	var state: Dictionary = _state.get(id,{})
	var out := PackedStringArray()
	out.append("Plug withdrawn" if unplugged(id) else ("Latch proud" if state.has("unseat") else "Plug seated"))
	if is_inf(wire_ohms(id)):
		out.append("Jacket split")
	if unplugged(id):
		out.append("Terminal fractured" if state.has("break_terminal") else "Contacts in place")
	if state.has("removed"):
		out.append("Empty mount")
	elif is_switch(id):
		out.append("Bracket %+d marks" % offset(id))
		out.append("Clamp loose" if state.has("loosen") else "Clamp secure")
	return "  ·  ".join(out)


func actions(id: StringName) -> Dictionary:
	var result := {}
	var state: Dictionary = _state.get(id,{})
	if unplugged(id):
		if not state.has("removed"):
			result.connect = "Seat plug"
		result.new_wire = "Replace lead"
		result.new_terminal = "Fit terminal"
		if id in MOTORS or is_coil(id) or is_switch(id):
			if state.has("removed"):
				result.refit = "Refit old part"
				result.replace = "Fit new part"
			else:
				result.remove = "Remove part"
	else:
		result.unplug = "Unplug"
	if is_switch(id) and not state.has("removed"):
		result.closer = "Move closer"
		result.farther = "Move away"
		result.tighten = "Secure bracket"
	if is_coil(id):
		result.new_fuse = "Replace branch fuse"
	return result


func faults(id: StringName) -> Dictionary:
	var result := FAULTS.duplicate()
	if is_switch(id):
		result.merge(SWITCH_DEFECTS)
		result.misalign = "Shift bracket"
		result.loosen = "Loose clamp"
	if id in MOTORS:
		result.open_winding = "Open winding"
	if is_coil(id):
		result.blow = "Open branch fuse"
		result.open_coil = "Open coil"
		result.short_coil = "Short coil"
	return result


## The old spare-shelf workflow and the bench replace the same lead.
## A new length of cable leaves the plug and socket alone.
func renew_wire(id: StringName) -> void:
	if _state.has(id):
		_state[id].erase("damage")
	var wire := id if id == AS_LEAD else wire_id(id)
	if wire != &"":
		_store.set_field(wire, ComponentStore.FIELD_ELECTRICAL, "ok")
	if id == AS_LEAD:
		_link.version += 1
	_notify()


func apply(id: StringName, action: String) -> String:
	if not staging(action) and not actions(id).has(action):
		return "Check the plug and mounting first."
	workshop_used = true
	var state: Dictionary = _state.get_or_add(id, {})
	match action:
		"stuck_open", "stuck_closed", "worn":
			for defect: String in SWITCH_DEFECTS:
				state.erase(defect)
			_edges.erase(id)
			state[action] = true
		"short_coil", "open_coil":
			state.erase("open_coil" if action == "short_coil" else "short_coil")
			state[action] = true
		"connect":
			state.erase("unseat")
			_store.set_field(id, ComponentStore.FIELD_CONNECTION, "connected")
		"unplug":
			_store.set_field(id, ComponentStore.FIELD_CONNECTION, "disconnected")
		"new_wire":
			renew_wire(id)
			return ""
		"new_terminal":
			state.erase("break_terminal")
			state.erase("intermittent")
		"blow":
			_state.get_or_add(_fuse_owner(id), {}).blow = true
		"new_fuse":
			_state.get(_fuse_owner(id), {}).erase("blow")
		"remove":
			state.removed = true
		"refit", "replace":
			state.erase("removed")
			if action == "replace":
				_edges.erase(id)
				for defect: String in SWITCH_DEFECTS:
					state.erase(defect)
				state.erase("open_winding")
				state.erase("open_coil")
				state.erase("short_coil")
				# The belt, brake, bearing and linkage of a drive are parts of their own (DriveCondition).
				# A trapped object stays where it is.
				_store.set_field(id, ComponentStore.FIELD_ELECTRICAL, "ok")
				_store.set_field(id, ComponentStore.FIELD_MECHANICAL, "ok")
		"closer", "farther":
			var value := offset(id) + (-1 if action == "closer" else 1)
			if absi(value) > 2:
				return "Bracket at end of slot."
			state.offset = value
			state.loosen = true
		"tighten":
			state.erase("loosen")
		"misalign":
			state.offset = 1
		_:
			state[action] = true
	if id == AS_LEAD:
		_link.version += 1
	_flexing = _state.keys().any(func(key: StringName) -> bool: return key != AS_LEAD and _state[key].has("intermittent"))
	_notify()
	return ""


## Vibration moves an unsecured bracket on a real demand, not on opening
## a panel or polling a meter. A loose clamp and a bad setting are distinct.
func vibrate() -> void:
	for id: StringName in _state:
		var state: Dictionary = _state[id]
		if state.has("loosen"):
			state.offset = mini(2, offset(id) + 1)
			_notify()


func has_defect(id: StringName, key: String) -> bool:
	return _state.get(id,{}).has(key)
