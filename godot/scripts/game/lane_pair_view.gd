class_name LanePairView
extends Node3D
## What the lane pair's indicators and operator controls show in the world (Track 3), read back
## from the core every frame (LaneController's visible getters; nothing is kept or decided here):
##
## - Left and right indications occupy separate halves of the single Nexgen
##   LCD on the odd lane (OSM 3-12, Fig 6-1 of the troubleshooting supplement).
##   The unpowered display is dark (bb_om_47_902005_gbr p.16 item 8: the main power switch disconnects the Nexgen box).
##   Track 2 gives the screen its own material (nexgen_lcd) so Godot can light it; the text is a
##   Label3D lying on the screen (two lines in the manual's figure; the code is on the first).
## - The flashing red trouble light on top of each lane's elevator (elevator.trouble_light, GS-TS
##   p.6-3) flashes while the core's trouble light is on. The flash period is a gameplay_assumption.
## - The GS-X Safety Power Controller's three LEDs (red Power On, yellow Ready For Restart, green
##   Restart Photosensors; OM p.15 items 4-6) light with an emissive material override exactly as
##   the core's SafetyPowerController.leds() say (EventBus.safety_controller_changed carries the same).
## - The controller's switch and buttons show their positions (Track 2: no pivots, "Godot shows
##   presses"): the main power switch's handle turns 90 degrees about the face normal when off
##   (gameplay_assumption for the angle), the e-stop stays pushed in while pressed, the blue restart
##   and photosensor restart buttons push in briefly when operated. The lockout device is drawn as
##   a red tag on the switch while locked out.
## - The rear SET and RESET caps (OSM Fig. 2-5) push into the box facing the passage.
##   A second Nexgen STOP/RUN toggle on the back (gameplay_assumption) follows the catwalk
##   toggle. The mechanic's own RUN/STOP below RESET is still an independent switch.
## - The two red lamps on the masking unit tell the bowlers what the lane waits for (BallLights).
##
## Every material change is a per-instance material_override on that lane's own mesh: the
## neighbouring lanes' copies share Track 2's materials and stay as they are. Highlights use
## material_overlay (HighlightService), so the two never clash.

const GROUP: StringName = &"lane_pair_view"
const DISPLAY: StringName = &"nexgen.diagnostic_display"
const TROUBLE_LIGHT: StringName = &"elevator.trouble_light"
const LEDS: Dictionary = {
	"power_on": &"safety_controller.power_on_led",
	"ready_for_restart": &"safety_controller.ready_for_restart_led",
	"restart_photosensors": &"safety_controller.restart_photosensors_led",
}
const LED_COLORS: Dictionary = {
	"power_on": Color(1.0, 0.08, 0.05),
	"ready_for_restart": Color(1.0, 0.8, 0.05),
	"restart_photosensors": Color(0.1, 1.0, 0.2),
}
## gameplay_assumption: the trouble light flashes at 1 Hz (GS-TS p.6-3 says flashing, no rate).
const FLASH_PERIOD_S: float = 1.0
## gameplay_assumption: how far a pushed button travels into the face, and how long a press shows.
const PUSH_DEPTH_M: float = 0.006
const KEY_DEPTH_M: float = 0.0025
const PRESS_SHOW_S: float = 0.25
## gameplay_assumption: the main power switch handle turns a quarter turn to off.
const SWITCH_OFF_TURN_RAD: float = PI / 2.0
const LCD_ON: Color = Color(0.06, 0.16, 0.08)
const LCD_TEXT: Color = Color(0.55, 1.0, 0.55)
const LIGHT_OFF: Color = Color(0.3, 0.04, 0.04)

## Per lane index: {"screen": MeshInstance3D, "label": Label3D, "light": Array[MeshInstance3D]}.
var lanes: Array[Dictionary] = []
## LED key -> its MeshInstance3D list.
var led_meshes: Dictionary = {}
var lockout_tag: MeshInstance3D = null

var first: int = 1
var _building: CenterBuilding
var _time: float = 0.0
var _actuators: Dictionary[StringName, Node3D] = {}
var _rear: Dictionary[StringName, MeshInstance3D] = {}
var _rest: Dictionary[Node3D, Transform3D] = {}
var _pressed_until: Dictionary = {}
var _materials: Dictionary = {}


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	bind()
	EventBus.lane_reset.connect(_on_lane_reset)
	# OperatorControls is added after the lane (BowlingCenter): connect once the tree is built.
	_connect_controls.call_deferred()


func _connect_controls() -> void:
	var controls: OperatorControls = OperatorControls.find(get_tree()) if is_inside_tree() else null
	if controls != null and not controls.operated.is_connected(_on_operated):
		controls.operated.connect(_on_operated)


static func find(tree: SceneTree) -> LanePairView:
	return tree.get_first_node_in_group(GROUP) as LanePairView


## Finds the indicator meshes of both lanes and the controller (call again after a re-registration).
func bind() -> void:
	_building = CenterBuilding.find(get_tree())
	for entry: Dictionary in lanes:
		var old: Label3D = entry.get("label") as Label3D
		if old != null and is_instance_valid(old):
			old.queue_free()
	lanes.clear()
	for lane_index: int in LanePair.LANE_COUNT:
		var display: Node3D = ComponentRegistry.node_of(lane_id(0, DISPLAY))
		var light: Array[MeshInstance3D] = ComponentRegistry.meshes_of(lane_id(lane_index, TROUBLE_LIGHT))
		var entry: Dictionary = {"screen": display as MeshInstance3D, "label": null, "light": light}
		if display != null:
			entry["label"] = _make_label(display, lane_index)
		lanes.append(entry)
	led_meshes.clear()
	for key: String in LEDS:
		led_meshes[key] = ComponentRegistry.meshes_of(lane_id(0, LEDS[key]))
	for id: StringName in OperatorControls.operable():
		var number := maxi(1, ComponentRegistry.instance_lane(id))
		if number < first or number > first + 1:
			continue
		var node: Node3D = ComponentRegistry.node_of(id)
		if node == null:
			_actuators.erase(id)
			continue
		# Track 2's photosensor node includes its mounting bracket and the box. Only the
		# pushbutton cap moves (tools/blender/pinsetter/safety_controller.py).
		if ComponentRegistry.base_id(id) == OperatorControls.PHOTOSENSOR_RESTART:
			for mesh: MeshInstance3D in ComponentRegistry.meshes_of(id):
				if String(mesh.name).ends_with("__mesh_01"):
					node = mesh
					break
		if node != _actuators.get(id):
			_actuators[id] = node
			_rest[node] = node.transform
			_add_aim_target(id, node)
	for lane_index: int in LanePair.LANE_COUNT:
		_mount_rear_controls(lane_index)
	_make_lockout_tag()
	refresh()


func _process(delta: float) -> void:
	_time += delta
	refresh()


## Shows the core's state now (see the header).
func refresh() -> void:
	var lane: LaneController = LaneController.find(get_tree())
	if lane == null or lane.pair == null:
		return
	var flash_on: bool = fposmod(_time, FLASH_PERIOD_S) < FLASH_PERIOD_S * 0.5
	for lane_index: int in lanes.size():
		var view: Dictionary = lane.lane_view(lane_index, first)
		_pose(lane_id(lane_index, OperatorControls.STOP_RUN), 0.0, PI if bool(view["stop_run_at_stop"]) else 0.0, Vector3.UP)
		for key: StringName in [OperatorControls.RESET, OperatorControls.SET_PINS]:
			var button := lane_id(lane_index, key)
			_pose(button, KEY_DEPTH_M if float(_pressed_until.get(button, -1.0)) > _time else 0.0, 0.0, Vector3.UP)
		var rear_set := lane_id(lane_index, OperatorControls.REAR_SET)
		_pose(rear_set, PUSH_DEPTH_M if float(_pressed_until.get(rear_set, -1.0)) > _time else 0.0, 0.0, Vector3.RIGHT)
		var entry: Dictionary = lanes[lane_index]
		var powered: bool = bool(view["nexgen_powered"])
		var code := str(view["displayed_code"]) if powered else ""
		# gameplay_assumption: RESET blanks the display but the pins stay
		# dark through the repair and PF until the machine restarts.
		if is_instance_valid(_building):
			var number := first + lane_index
			var active: bool = view["machine_state"] in [&"running", &"machine_cycling_diagnostics"]
			var lit_pins: bool = active and powered and code.is_empty() and not lane.is_case_open(number)
			_building.set_pin_light(number, lit_pins)
			if _building.ball_lights != null:
				_building.ball_lights.show_on(number, BallLights.due(lane, number))
		var label: Label3D = entry["label"] as Label3D
		if label != null:
			label.text = code
		var screen: MeshInstance3D = entry["screen"] as MeshInstance3D
		if screen != null:
			screen.material_override = _emissive("lcd_on" if powered else "lcd_off", LCD_ON if powered else Color(0.01, 0.01, 0.01), powered)
		var lit: bool = bool(view["trouble_light"]) and flash_on
		if is_instance_valid(_building) and _building.lighting != null:
			_building.lighting.set_beacon(first + lane_index - 1, lit)
		for mesh: MeshInstance3D in entry["light"]:
			if is_instance_valid(mesh):
				mesh.material_override = _emissive("light_on" if lit else "light_off", Color(1.0, 0.1, 0.05) if lit else LIGHT_OFF, lit)
	var controller: Dictionary = lane.safety_controller_state(first)
	for key: String in LEDS:
		var on: bool = bool(controller.get(key + "_led", false))
		for mesh: MeshInstance3D in led_meshes[key]:
			if is_instance_valid(mesh):
				mesh.material_override = _emissive("%s_%s" % [key, "on" if on else "off"], LED_COLORS[key] if on else (LED_COLORS[key] as Color).darkened(0.8), on)
	for i: int in 2:
		_pose(lane_id(i, OperatorControls.MECHANIC_STOP), 0.0, PI if lane.machine(first + i).safety.mechanic_stop_switch_off else 0.0, Vector3.RIGHT)
	_pose(lane_id(0, OperatorControls.MAIN_POWER), 0.0, 0.0 if bool(controller.get("main_power_on", true)) else SWITCH_OFF_TURN_RAD)
	_pose(lane_id(0, OperatorControls.EMERGENCY_STOP), PUSH_DEPTH_M if bool(controller.get("estop_pressed", false)) else 0.0, 0.0)
	for id: StringName in [OperatorControls.SAFETY_RESTART, OperatorControls.PHOTOSENSOR_RESTART]:
		_pose(lane_id(0, id), PUSH_DEPTH_M if float(_pressed_until.get(lane_id(0, id), -1.0)) > _time else 0.0, 0.0, Vector3.RIGHT if id == OperatorControls.PHOTOSENSOR_RESTART else Vector3.FORWARD)
	if lockout_tag != null:
		lockout_tag.visible = bool(controller.get("locked_out", false))


## The registry id of a part of a lane of the pair: the plain id for the playable lane, the scene
## instance id for the partner (ComponentRegistry.instance_id).
func lane_id(lane_index: int, component_id: StringName) -> StringName:
	if first + lane_index == 1:
		return component_id
	return ComponentRegistry.instance_id(component_id, first + lane_index)


## The text a lane's display shows now ("" blank or unpowered).
func display_text(lane_index: int) -> String:
	var label: Label3D = lanes[lane_index]["label"] as Label3D if lane_index < lanes.size() else null
	return label.text if label != null else ""


## True while a lane's trouble light is lit with the emissive override (it flashes).
func trouble_light_lit(lane_index: int) -> bool:
	for mesh: MeshInstance3D in lanes[lane_index]["light"]:
		var material: StandardMaterial3D = mesh.material_override as StandardMaterial3D
		if material != null and material.emission_enabled:
			return true
	return false


## True while the LED ("power_on", "ready_for_restart", "restart_photosensors") is lit.
func led_lit(key: String) -> bool:
	for mesh: Variant in led_meshes.get(key, []):
		var material: StandardMaterial3D = (mesh as MeshInstance3D).material_override as StandardMaterial3D if is_instance_valid(mesh) else null
		if material != null and material.emission_enabled:
			return true
	return false


## How far a controller part is pushed in / turned from its rest pose: {"depth_m", "turn_rad"}.
func control_pose(component_id: StringName) -> Dictionary:
	if not is_instance_valid(_actuators.get(component_id)):
		return {}
	var node := _actuators[component_id]
	var rest: Transform3D = _rest[node]
	return {"depth_m": (node.transform.origin - rest.origin).length(), "turn_rad": rest.basis.get_rotation_quaternion().angle_to(node.transform.basis.get_rotation_quaternion())}


## The toggle bases are symmetric about the face normal. Half a turn mirrors the lever
## from RUN to STOP without moving the mounting plate (see nexgen.py and controls_power.py).
func _pose(component_id: StringName, depth: float, turn: float, normal: Vector3 = Vector3.FORWARD) -> void:
	if not is_instance_valid(_actuators.get(component_id)):
		return
	_pose_node(_actuators[component_id], depth, turn, normal)
	if is_instance_valid(_rear.get(component_id)):
		_pose_node(_rear[component_id], PUSH_DEPTH_M if depth > 0.0 else 0.0, turn, Vector3.RIGHT)


func _pose_node(node: Node3D, depth: float, turn: float, normal: Vector3) -> void:
	var rest: Transform3D = _rest[node]
	var t: Transform3D = rest
	t.basis = rest.basis * Basis(normal, turn)
	t.origin = rest.origin - rest.basis * normal * depth
	if not node.transform.is_equal_approx(t):
		node.transform = t


## The model has a separate SET switch but the RESET cap is mesh_01 of
## the rear control box. Give that cap and the extra STOP/RUN toggle the
## exact IDs of this lane's Nexgen controls, including the lane suffix.
func _mount_rear_controls(index: int) -> void:
	var box := ComponentRegistry.node_of(lane_id(index, &"controls.rear_control_box"))
	var source := _actuators.get(lane_id(index, OperatorControls.MECHANIC_STOP)) as MeshInstance3D
	var toggle_id := lane_id(index, OperatorControls.STOP_RUN)
	var reset_id := lane_id(index, OperatorControls.RESET)
	if is_instance_valid(_rear.get(toggle_id)) and _rear[toggle_id].get_parent() == box:
		return
	_rear.erase(toggle_id)
	_rear.erase(reset_id)
	if box == null or source == null:
		return
	var cap := box.get_node("controls_rear_control_box__mesh_01") as MeshInstance3D
	_rear[reset_id] = cap
	_rest[cap] = cap.transform
	# The mirrored boxes both have a 90 mm deep case. Face the additional
	# toggle towards the rear aisle on both, with the lever pointing up.
	var face := box.global_position + Vector3.FORWARD * 0.045
	var toggle := MeshInstance3D.new()
	toggle.name = "RearNexgenToggle"
	toggle.mesh = source.mesh
	box.add_child(toggle)
	toggle.global_transform = Transform3D(Basis(Vector3.UP, PI / 2.0), face)
	_rear[toggle_id] = toggle
	_rest[toggle] = toggle.transform
	_add_aim_target(toggle_id, toggle)
	_add_aim_target(reset_id, cap)
	_legends(box, Transform3D(Basis(Vector3.UP, PI), face),
		{"NEXGEN\n%02d" % (first + index): 0.057, "RUN": 0.021, "STOP": -0.021})
	# The imported 4 mm legends disappear behind the caps from the aisle.
	# Reprint above each cap and identify the independent mechanic's stop.
	box.get_node("controls_rear_control_box__mesh_03").hide()
	var side := Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3.RIGHT * 0.025)
	_legends(box, box.global_transform * side,
		{"SET": 0.071, "RESET": 0.024, "REAR RUN": -0.030, "STOP": -0.073})


static func _legends(box: Node3D, face: Transform3D, heights: Dictionary) -> void:
	for text: String in heights:
		var label := Label3D.new()
		label.text = text
		label.font_size = 40
		label.pixel_size = 0.00030
		label.outline_size = 2
		box.add_child(label)
		label.global_transform = face.translated_local(Vector3(0.0, heights[text], 0.0006))


## Menu operations measure reach to either actuator. Merging the two
## bounds would put the intervening body of the machine within reach.
static func rear_copy(tree: SceneTree, id: StringName) -> MeshInstance3D:
	for view: LanePairView in tree.get_nodes_in_group(GROUP):
		if is_instance_valid(view._rear.get(id)):
			return view._rear[id]
	return null


## The imported switch colliders stop at the base on the Nexgen and move with the lever
## at the rear. Cover both lever positions and slightly pad the 16 mm keys so a second
## click still hits. These volumes only see the pointer (gameplay_assumption).
func _add_aim_target(id: StringName, node: Node3D) -> void:
	var size_m: Vector3
	var key := ComponentRegistry.base_id(id)
	var rear: bool = _rear.get(id) == node
	match key:
		OperatorControls.STOP_RUN:
			size_m = Vector3(0.028, 0.054, 0.04) if rear else Vector3(0.034, 0.034, 0.044)
		OperatorControls.MECHANIC_STOP:
			size_m = Vector3(0.028, 0.032, 0.032)
		OperatorControls.RESET, OperatorControls.SET_PINS, OperatorControls.REAR_SET:
			size_m = Vector3(0.015, 0.042, 0.042) if rear or key == OperatorControls.REAR_SET else Vector3(0.026, 0.008, 0.026)
		_:
			return
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "SwitchTarget"
	body.set_meta(ComponentRegistry.META_COMPONENT, id)
	body.collision_layer = PhysicsLayers.PICKABLE
	body.collision_mask = 0
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size_m
	shape.shape = box
	if rear or key in [OperatorControls.MECHANIC_STOP, OperatorControls.REAR_SET]:
		shape.position = Vector3.RIGHT * size_m.x * 0.5
		if key == OperatorControls.RESET:
			shape.position.x += (node as MeshInstance3D).get_aabb().position.x
	else:
		shape.position = Vector3.UP * size_m.y * 0.5
	body.add_child(shape)
	node.add_child(body)


func _on_operated(component_id: StringName, _event: StringName) -> void:
	if ComponentRegistry.base_id(component_id) in [OperatorControls.SAFETY_RESTART, OperatorControls.PHOTOSENSOR_RESTART, OperatorControls.RESET, OperatorControls.SET_PINS, OperatorControls.REAR_SET]:
		_pressed_until[component_id] = _time + PRESS_SHOW_S


func _on_lane_reset() -> void:
	_pressed_until.clear()
	refresh()


## The display's text label, lying on the screen's top face, reading the same way as the panel's
## printed STOP/RUN, MODE and ENTER legends (from the front of the box, +Z).
func _make_label(display: Node3D, lane_index: int) -> Label3D:
	var label: Label3D = Label3D.new()
	label.name = "DisplayText%d" % (lane_index + 1)
	label.font_size = 48
	label.pixel_size = 0.0004
	label.modulate = LCD_TEXT
	label.outline_size = 0
	label.double_sided = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(label)
	var box: AABB = _aabb_of(display)
	var top: Vector3 = Vector3(box.get_center().x + box.size.x * (-0.24 if lane_index == 0 else 0.24), box.end.y + 0.0015, box.get_center().z)
	# Facing up (+Y), text up toward -Z, text right along +X: the panel legends' orientation
	# (checked in the 34_/35_ captures).
	label.global_transform = Transform3D(Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0)), top)
	return label


## A red lockout tag hanging from the main power switch (drawn only while locked out).
func _make_lockout_tag() -> void:
	if lockout_tag != null:
		lockout_tag.queue_free()
		lockout_tag = null
	var switch: Node3D = ComponentRegistry.node_of(lane_id(0, OperatorControls.MAIN_POWER))
	if switch == null:
		return
	var box: AABB = _aabb_of(switch)
	lockout_tag = MeshInstance3D.new()
	lockout_tag.name = "LockoutTag"
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(0.04, 0.07, 0.003)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.85, 0.1, 0.08)
	mesh.material = material
	lockout_tag.mesh = mesh
	add_child(lockout_tag)
	lockout_tag.global_position = Vector3(box.get_center().x, box.position.y - 0.04, box.position.z - 0.004)
	lockout_tag.visible = false


func _emissive(key: String, color: Color, lit: bool) -> StandardMaterial3D:
	if _materials.has(key):
		return _materials[key]
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.4
	if lit:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 2.5
	_materials[key] = material
	return material


static func _own_meshes(node: Node3D) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	if node == null:
		return result
	if node is MeshInstance3D:
		result.append(node as MeshInstance3D)
	for child: Node in node.find_children("*", "MeshInstance3D", true, false):
		result.append(child as MeshInstance3D)
	return result


static func _aabb_of(node: Node3D) -> AABB:
	var meshes: Array[MeshInstance3D] = _own_meshes(node)
	var have: bool = false
	var box: AABB = AABB(node.global_position, Vector3.ZERO)
	for mesh: MeshInstance3D in meshes:
		if mesh.mesh == null or not mesh.is_inside_tree():
			continue
		var world: AABB = mesh.global_transform * mesh.get_aabb()
		box = world if not have else box.merge(world)
		have = true
	return box
