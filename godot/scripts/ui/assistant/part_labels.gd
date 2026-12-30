class_name PartLabels
extends "res://scripts/ui/machine_markers.gd"
## What the assistant points at, by name: the lane, the part, what a contact reads and how far away it is.
##
## HighlightService draws the outline on the part itself. This layer says which part it is, and shows the
## way from the edge of the screen while the part is out of sight. It lies under every panel, never takes
## a click, and only reads the marks, the meshes and the contacts.

## The marked parts are looked up again when others are marked, and at every tenth look.
const LOOKS: int = 10
## Room for an arrow beside an open instrument.
const ARROW_GAP: float = 14.0
const ROLES: Dictionary[StringName, Color] = {
	HighlightService.ROLE_SELECTED: UiTheme.ACCENT, HighlightService.ROLE_REPAIR_STEP: UiTheme.INFO_COLOR, HighlightService.ROLE_SUSPECTED: UiTheme.WARN_COLOR,
}


## One label: a part, or several of a kind on one machine.
class Tag:
	var code: String = ""
	var caption: String = ""
	var state: String = ""
	## The contact whose reading `state` is, and its machine.
	var contact: StringName = &""
	var number: int = 1
	var color: Color = UiTheme.ACCENT
	## The meshes' nodes with their middle in the node's own space, so that a label follows a moving part.
	var nodes: Array[Node3D] = []
	var middles: PackedVector3Array = PackedVector3Array()

	func is_there() -> bool:
		return nodes.all(func(node: Node3D) -> bool: return is_instance_valid(node) and node.is_inside_tree())

	func place() -> Vector3:
		var sum: Vector3 = Vector3.ZERO
		for i: int in nodes.size():
			sum += nodes[i].to_global(middles[i])
		return sum / nodes.size()


## A label with its place on the screen, and the spot that its line leads to.
class Plate:
	var rect: Rect2 = Rect2()
	var spot: Vector2 = Vector2.ZERO
	var suffix: String = ""
	var tag: Tag = null


var tags: Array[Tag] = []
## What the last picture shows.
var plates: Array[Plate] = []
## Places on the screen that are taken by the mechanic's own markers.
var _taken: Array[Rect2] = []
## The open instruments, which hide what is behind them.
var _covers: Array[Rect2] = []
var _until_look: float = 0.0
## The marks that `tags` were made of, and how many looks ago.
var _marked: Array[PackedStringArray] = []
var _looks: int = 0
## What the last picture was made of.
var _drawn: Array = []
## The switches and sensors a machine has.
var _contacts: PackedStringArray = PackedStringArray()


func _ready() -> void:
	name = "PartLabels"
	mouse_filter = MOUSE_FILTER_IGNORE
	# What is asked for while the machines are paused is shown too.
	process_mode = PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)


func _process(delta: float) -> void:
	_until_look -= delta / maxf(0.001, Engine.time_scale)
	if _until_look <= 0.0:
		_until_look = RECHECK_S
		_look()
	var now: Array = _seen()
	if now != _drawn:
		_drawn = now
		queue_redraw()


## Everything that the picture depends on. Nothing is drawn again until some of it changes.
func _seen() -> Array:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if tags.is_empty() or camera == null:
		return []
	var seen: Array = [camera.global_transform, camera.fov, size, _taken.duplicate(), _covers.duplicate()]
	for tag: Tag in tags:
		seen.append_array([tag.caption, tag.state, tag.color, tag.place() if tag.is_there() else Vector3.INF])
	return seen


## Reads the assistant's marks.
func _look() -> void:
	if not is_instance_valid(_service):
		_service = HighlightService.find(get_tree())
	if not is_instance_valid(_lane):
		_lane = LaneController.find(get_tree())
	if _service == null or _lane == null:
		tags.clear()
		_marked.clear()
		return
	if _contacts.is_empty():
		_contacts = PackedStringArray(_lane.sensor_readings().keys())
	var marked: Array[PackedStringArray] = []
	for role: StringName in ROLES:
		var ids: PackedStringArray = _service.ids_of(AssistantCommandRunner.SOURCE, role)
		if role == HighlightService.ROLE_SUSPECTED and not ids.is_empty():
			var named: PackedStringArray = _named_by_the_mechanic()
			ids = PackedStringArray(Array(ids).filter(func(id: String) -> bool: return not named.has(id)))
		marked.append(ids)
	_looks += 1
	if marked != _marked or _looks >= LOOKS:
		_marked = marked
		_looks = 0
		tags.clear()
		for i: int in marked.size():
			_add_tags(marked[i], ROLES.values()[i])
	for tag: Tag in tags:
		if tag.contact != &"":
			tag.state = _lane.sensor_reading(tag.contact, tag.number)
	if not tags.is_empty():
		_keep_clear()


func _add_tags(ids: PackedStringArray, color: Color) -> void:
	var kinds: Dictionary[String, PackedStringArray] = {}
	for id: String in ids:
		var family: String = PartNames.family(StringName(id))
		kinds.get_or_add("%s@%d" % [family, ComponentRegistry.instance_lane(StringName(id))] if not family.is_empty() else id, PackedStringArray()).append(id)
	for kind: String in kinds:
		var tag: Tag = Tag.new()
		var parts: PackedStringArray = kinds[kind]
		var first: StringName = StringName(parts[0])
		for part: String in parts:
			var node: Node3D = ComponentRegistry.node_of(StringName(part))
			if node != null and node.is_inside_tree():
				tag.nodes.append(node)
				tag.middles.append(node.to_local(ComponentRegistry.world_aabb(StringName(part)).get_center()))
		if tag.nodes.is_empty():
			continue
		tag.code = PartNames.lane_words(first)
		tag.caption = PartNames.of_all(parts)
		tag.color = color
		if parts.size() == 1:
			tag.number = maxi(1, ComponentRegistry.instance_lane(first))
			if _contacts.has(String(ComponentRegistry.base_id(first))):
				tag.contact = ComponentRegistry.base_id(first)
		tags.append(tag)


## The parts that already carry the mechanic's own yellow marker with a name.
func _named_by_the_mechanic() -> PackedStringArray:
	var named: PackedStringArray = PackedStringArray()
	var markers: Control = _mechanics_markers()
	if markers == null:
		return named
	var coach_now: Dictionary = markers.get(&"coach")
	var next: StringName = coach_now.get("target", &"")
	for item: Dictionary in markers.get(&"targets"):
		if item.body or not (next.is_empty() or item.id == next or item.confirmed or item.number != coach_now.get("number", 0)):
			continue
		var members: PackedStringArray = ComponentRegistry.members_of(item.id)
		named.append_array(members if not members.is_empty() else PackedStringArray([String(item.id)]))
	return named


func _mechanics_markers() -> Control:
	var ui: UiRoot = UiRoot.find(get_tree())
	var hud: Control = ui.panel("mechanic_hud") if ui != null else null
	var markers: Control = hud.get_node_or_null(^"MachineMarkers") as Control if hud != null else null
	return markers if markers != null and markers.is_visible_in_tree() else null


## Labels keep out of the way of the mechanic's markers and of what is open on the right.
func _keep_clear() -> void:
	_taken.clear()
	_covers.clear()
	var markers: Control = _mechanics_markers()
	if markers != null:
		_taken.append_array(markers.get(&"_labels"))
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui == null:
		return
	var right: float = Workstation.CELL + 2.0 * Workstation.EDGE
	var talk: AssistantPanel = ui.panel("assistant_panel") as AssistantPanel
	if talk != null and talk.is_expanded():
		right += talk.body_width + Workstation.EDGE
	offset_right = -right
	var station: Workstation = ui.panel("workstation") as Workstation
	if station != null:
		for panel: StationPanel in station.panels.values():
			if panel.visible and panel.shown != StationPanel.SHEET:
				_covers.append(panel.get_global_rect())


func _draw() -> void:
	plates.clear()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null or size.x < 250.0 or size.y < 200.0:
		return
	_labels.assign(_taken + _covers)
	for tag: Tag in tags:
		if not tag.is_there():
			continue
		var at: Vector3 = tag.place()
		var way: Dictionary = _way_to(camera, at)
		var spot: Vector2 = way["pos"]
		var direction: Vector2 = way["direction"]
		for cover: Rect2 in _covers:
			if cover.grow(ARROW_GAP).has_point(spot):
				# An open instrument hides the place, so an arrow beside it shows the way.
				spot.x = cover.position.x - ARROW_GAP
				direction = Vector2.RIGHT
		# Each of several parts has its outline, and the middle of ten of them is no part.
		if direction != Vector2.ZERO or tag.nodes.size() == 1:
			_sign(spot, direction, tag.color)
		_place(tag, spot, "%s%.1f m" % [tag.state + "    " if not tag.state.is_empty() else "", camera.global_position.distance_to(at)])
	# The names come last, so that no line runs across one.
	for plate: Plate in plates:
		_lead(plate.spot, plate.rect, plate.tag.color)
	for plate: Plate in plates:
		Ink.plate(self, plate.rect, INK, UiTheme.PANEL_BORDER)
	for plate: Plate in plates:
		_words(plate.rect, plate.tag.code, plate.tag.caption, plate.suffix, plate.tag.color)


func _place(tag: Tag, spot: Vector2, suffix: String) -> void:
	var plate: Plate = Plate.new()
	plate.tag = tag
	plate.spot = spot
	plate.suffix = suffix
	plate.rect = _free_place(spot, tag.code, tag.caption, suffix, size.x)
	for cover: Rect2 in _covers:
		if not plate.rect.has_area():
			plate.rect = _free_place(spot, tag.code, tag.caption, suffix, cover.position.x)
	if plate.rect.has_area():
		plates.append(plate)
