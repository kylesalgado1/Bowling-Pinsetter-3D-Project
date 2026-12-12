class_name SharkDrive
extends Node
## The shark (OSM bb_osm_47_902735_000 p.2-24: "Energizing the solenoid will cause the pin guide to
## flip left"; a return spring pulls it back), its solenoid linkage, the pin count pulses and the
## EL shark jam. Owned by PinsetterView.
##
## - Each pin the pin path brings past the shark (PinDeck.pin_passed_shark) is one momentary
##   pin_count_pulsed (docs/EVENTS.md). A pulse never holds the switch closed: EL comes only from
##   the core's 5 s watchdog on a switch that reads closed.
## - The fin flips left (Track 2's shark.assembly__flip_left, 26 frames) for the pins the
##   distributor sends right. The order and its repetition are printed in OSM bb_osm_47_902735_000
##   p.2-24 (Shark Solenoid, PDF page 84): "The pins are deflected in a (L-R-L-L-R, L-R-L-L-R)
##   pattern", R being the 10-pin (right) side. (Track 2's build record motion_source for the clip
##   cites GS-TS-47-902739-000 p.6-16 problem 10, which prints no pattern: reported to Track 2.)
## - shark.solenoid_linkage (Kyle's white stick) follows the fin: its pivot record's keyed_from rule,
##   travel_m = stroke_m * fin_angle_deg / flip_deg, along its pivot axis (-X), recomputed whenever a
##   pose is applied. No action of its own.
## - EL item 1 (p.6-12: "Pin jam at the Shark assembly pin guides"): while the core holds a pin
##   obstruction on shark.pin_guide (variant pin_jam_at_shark_guides) or shark.solenoid_linkage
##   (variant pins_hold_solenoid_linkage, Kyle field_experience), two pins are shown jammed crosswise
##   at the pin guides (StuckObject.LAYOUT_SHARK; their place is gameplay_assumption: Track 2 notes no
##   pin can reach the link itself, VERIFICATION_LOG conflict 5). They belong to the component the
##   core named; grabbing them is clear_obstruction on it (HandGrab), and the core decides.
## - The held linkage: linkage_held() is the one rule. It holds while those jammed pins are there,
##   which is exactly while the core's shark_jam conditions make shark.pin_count_switch read closed
##   (SensorModel rules pin_count_shark_jam_*). It is keyed on the pins, not on the switch reading:
##   the wiring short, the CPU and the stuck switch also make the switch read closed with nothing
##   touching the stick. Held, the travel is clamped at held_by_pins.hold_travel_m (0.0 in the
##   record: the solenoid cannot pull it). Kyle's open question (VERIFICATION_LOG conflict 5: the
##   stick may be the pin count switch's actuator rod, OSM p.5-18 Figure 5-19 item 3) can move the
##   rule to another part by changing linkage_held() and LINKAGE.

const SHARK: StringName = &"shark.assembly"
const LINKAGE: StringName = &"shark.solenoid_linkage"
const PIN_GUIDE: StringName = &"shark.pin_guide"
const FLIP: StringName = &"flip_left"
const FALLBACK_STROKE_M: float = 0.012
const FALLBACK_FLIP_DEG: float = 24.0
## The clip's printed pattern: R = the fin flips left (the pin goes right).
const FALLBACK_PATTERN: String = "L-R-L-L-R"
## The jammed pins sit this far above the pin guides' top (metres, gameplay_assumption).
const JAM_ABOVE_GUIDE_M: float = 0.05

var pins_passed: int = 0
var flips: int = 0

var _view: PinsetterView = null
var _deck: PinDeck = null
var _fin: Node3D = null
var _fin_rest: Basis = Basis.IDENTITY
var _linkage: Node3D = null
var _linkage_rest: Transform3D = Transform3D.IDENTITY
var _axis: Vector3 = Vector3(-1.0, 0.0, 0.0)
var _stroke_m: float = FALLBACK_STROKE_M
var _flip_deg: float = FALLBACK_FLIP_DEG
var _hold_travel_m: float = 0.0
var _pattern: PackedStringArray = PackedStringArray()


func setup(view: PinsetterView) -> void:
	_view = view
	_fin = ComponentRegistry.pivot_node(SHARK)
	if _fin != null:
		_fin_rest = view.driver.rest_transform(_fin).basis
	_linkage = ComponentRegistry.node_of(LINKAGE)
	if _linkage != null:
		_linkage_rest = _linkage.transform
	var pivot: Dictionary = ComponentRegistry.pivot_of(LINKAGE)
	var axis: Array = pivot.get("axis_vector", [-1.0, 0.0, 0.0])
	# Blender (x, y, z) arrives in Godot as (x, z, -y) (ASSET_CONTRACT section 2).
	_axis = Vector3(float(axis[0]), float(axis[2]), -float(axis[1])).normalized()
	# The travel is along the world axis, written in the linkage's parent frame.
	var parent: Node3D = _linkage.get_parent() as Node3D if _linkage != null else null
	if parent != null:
		_axis = (parent.global_basis.inverse() * _axis).normalized()
	var keyed: Dictionary = pivot.get("keyed_from", {})
	_stroke_m = float(keyed.get("stroke_m", FALLBACK_STROKE_M))
	_flip_deg = float(keyed.get("flip_deg", FALLBACK_FLIP_DEG))
	_hold_travel_m = float((pivot.get("held_by_pins", {}) as Dictionary).get("hold_travel_m", 0.0))
	var description: String = str(((ComponentRegistry.build_record(PinsetterView.ASSET).get("animations", {}) as Dictionary).get("shark.assembly__flip_left", {}) as Dictionary).get("description", ""))
	var pattern_text: String = FALLBACK_PATTERN
	var at: int = description.find("(")
	if at >= 0 and description.find(" pattern", at) > at:
		pattern_text = description.substr(at + 1, description.find(" pattern", at) - at - 1)
	_pattern = pattern_text.split("-")
	view.driver.pose_applied.connect(_apply_linkage)


func reset() -> void:
	pins_passed = 0
	_view.driver.release(SHARK, FLIP)
	sync_from_core()


func sync_from_core() -> void:
	_show_jam()
	_apply_linkage()


func on_component_state(id: StringName, field: StringName, _value: Variant) -> void:
	if (id == PIN_GUIDE or id == LINKAGE) and field == ComponentStore.FIELD_OBSTRUCTION:
		_show_jam()
		_apply_linkage()


## The one rule for the held linkage (see the header).
func linkage_held() -> bool:
	return not _jam_owner().is_empty()


## The fin's swing from rest now (degrees).
func fin_angle_deg() -> float:
	if _fin == null:
		return 0.0
	return rad_to_deg((_fin_rest.inverse() * _fin.basis).get_rotation_quaternion().get_angle())


## The linkage's travel from rest now (metres, along its axis).
func linkage_travel_m() -> float:
	if _linkage == null:
		return 0.0
	return (_linkage.transform.origin - _linkage_rest.origin).dot(_axis)


## A pin passed the shark (PinDeck): the pin count pulse, and the fin flips for a right-hand pin.
func on_pin_passed() -> void:
	var slot: String = _pattern[pins_passed % _pattern.size()] if not _pattern.is_empty() else "L"
	pins_passed += 1
	EventBus.pin_count_pulsed.emit()
	if slot.strip_edges() == "R" and not _view.driver.is_active(SHARK, FLIP):
		flips += 1
		_view.driver.play(SHARK, FLIP)


func _physics_process(_delta: float) -> void:
	if _view == null:
		return
	if _deck != _view.deck and _view.deck != null:
		if _deck != null and _deck.pin_passed_shark.is_connected(on_pin_passed):
			_deck.pin_passed_shark.disconnect(on_pin_passed)
		_deck = _view.deck
		_deck.pin_passed_shark.connect(on_pin_passed)


func _apply_linkage() -> void:
	if _linkage == null:
		return
	var travel: float = _stroke_m * clampf(fin_angle_deg() / _flip_deg, 0.0, 1.0)
	if linkage_held():
		travel = _hold_travel_m
	_linkage.transform = Transform3D(_linkage_rest.basis, _linkage_rest.origin + _axis * travel)


## The component whose pin obstruction the core holds at the shark (&"" for none).
func _jam_owner() -> StringName:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null:
		return &""
	for id: StringName in [PIN_GUIDE, LINKAGE]:
		var value: Variant = lane.physical_field(id, ComponentStore.FIELD_OBSTRUCTION)
		if value != null and str(value) != "none":
			return id
	return &""


func _show_jam() -> void:
	var owner_id: StringName = _jam_owner()
	for id: StringName in [PIN_GUIDE, LINKAGE]:
		if id != owner_id and _view.stuck_object(id) != null:
			_view.remove_stuck_object(id)
	if owner_id.is_empty() or _view.stuck_object(owner_id) != null:
		return
	var guide: AABB = ComponentRegistry.world_aabb(PIN_GUIDE)
	var node: Node3D = ComponentRegistry.node_of(owner_id)
	if node == null or guide.size == Vector3.ZERO:
		return
	var spot: Transform3D = Transform3D(Basis.IDENTITY, Vector3(guide.get_center().x, guide.end.y + JAM_ABOVE_GUIDE_M, guide.get_center().z))
	_view.show_stuck_object(owner_id, "pin", &"clear_obstruction", node.global_transform.affine_inverse() * spot, null, StuckObject.LAYOUT_SHARK)
