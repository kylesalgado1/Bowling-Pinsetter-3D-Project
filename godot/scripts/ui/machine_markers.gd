extends Control
## Spatial guide for the mechanic. Read evidence at 10 Hz and project the
## actual meshes each frame, so the cue follows a moving pin and camera.
## This layer never receives clicks or changes the selection.

const RECHECK_S := 0.1
const INK := UiTheme.PANEL_COLOR
const SHADOW := Color(UiTheme.PLATE_DOWN, 0.85)
const TYPE_SIZE := 14
const TIP := Vector2(64, 102)
const Coach := preload("res://scripts/ui/repair_coach.gd")
const Steps := preload("res://scripts/ui/repair_steps.gd")
const Shelf := preload("res://scripts/mechanics/spare_shelf.gd")

var targets: Array[Dictionary] = []
var coach := {}
var install_target := &""
var door_lane := 0
var _doors: AcceleratorJam
var _bin: Node3D
var _sock := {}
var _next_check := 0.0
var _service: HighlightService
var _lane: LaneController
var _labels: Array[Rect2] = []


func _ready() -> void:
	name = "MachineMarkers"
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_service = HighlightService.find(get_tree())
	_lane = LaneController.find(get_tree())
	EventBus.lane_reset.connect(clear)
	visibility_changed.connect(_visibility)


func _visibility() -> void:
	if not is_visible_in_tree():
		clear()


func clear() -> void:
	if is_instance_valid(_service):
		_service.clear_locator()
	targets.clear()
	coach = {}
	install_target = &""
	door_lane = 0
	_doors = null
	_bin = null
	_sock = {}
	_next_check = 0.0
	queue_redraw()


func sync(delta: float, force: bool, sock: Dictionary, enabled: bool, focus := 1) -> void:
	if not enabled:
		if not targets.is_empty() or not _sock.is_empty() or not coach.is_empty() or _doors != null:
			clear()
		return
	var had_cues := not targets.is_empty() or not _sock.is_empty() or _doors != null
	_doors = _lane.service_for(door_lane) if door_lane > 0 and is_instance_valid(_lane) else null
	_sock = sock
	_next_check -= delta
	if force or _next_check <= 0.0:
		_next_check = RECHECK_S
		if is_instance_valid(_lane) and is_instance_valid(_service):
			targets = _service.locate_faults(_lane)
			for item: Dictionary in targets:
				if item.node is Pin:
					item.anchor = _in_sight(item.node as Pin, item.anchor)
			var hand := HandGrab.find(get_tree())
			coach = Coach.current(_lane, focus, targets, hand)
			_bin = null
			var part: StringName = coach.get("part", &"")
			if not part.is_empty() and hand != null and hand.spare_id != part:
				var shelf := Shelf.find(get_tree()) as Shelf
				if shelf != null:
					_bin = shelf.part(part)
	if had_cues or not targets.is_empty() or not _sock.is_empty() or _doors != null:
		queue_redraw()


## The head shaft of the elevator can hide the middle of a stuck pin. Put the
## ring on the part beside it, where the dot takes the pin.
func _in_sight(pin: Pin, anchor: Vector3) -> Vector3:
	var camera := get_viewport().get_camera_3d()
	var action := InteractionSystem.find(get_tree())
	if camera == null or action == null:
		return anchor
	var eye := camera.global_position
	for lift: float in [0.0, 0.035, -0.035]:
		var at := pin.to_global(anchor) + camera.global_basis.y * lift
		if action.pick(eye, at - eye).get("collider") == pin:
			return pin.to_local(at)
	return anchor


func _draw() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or size.x < 250.0 or size.y < 200.0:
		return
	_labels.assign([Rect2(size * 0.5 - Vector2.ONE * 26, Vector2.ONE * 52)])
	if is_instance_valid(_doors):
		_mark_doors(camera)
	# Reserve the grip and each incident location before placing text.
	# In particular the two pins at the shark can be just a label apart.
	for item: Dictionary in targets:
		if not is_instance_valid(item.node) or not item.node.is_inside_tree():
			continue
		var anchor: Vector3 = item.node.to_global(item.anchor)
		if not camera.is_position_behind(anchor):
			var point := camera.unproject_position(anchor)
			_labels.append(Rect2(point - Vector2.ONE * 23, Vector2.ONE * 46))
	if not _sock.is_empty():
		var at: Vector3 = _sock.target.origin - Vector3.UP * Pin.HEIGHT_M * 0.5
		_mark(camera, at, MechanicUiText.sock_keys(get_tree()), "Sock chute", UiTheme.ACCENT)
	elif is_instance_valid(_bin):
		var prefix := "NEXT   Bin " if coach.has("target") else "Bin "
		if coach.part == NexgenCycle.G:
			prefix = "Optional   Bin "
		_mark(camera, _bin.global_position, prefix + Shelf.slot_name(coach.part), Shelf.part_name(coach.part), UiTheme.ACCENT)
	var labelled := {}
	var next_id: StringName = coach.get("target", &"")
	for item: Dictionary in targets:
		if not is_instance_valid(item.node) or not item.node.is_inside_tree():
			continue
		var at: Vector3 = item.node.to_global(item.anchor)
		# Wiring can span the whole table. Once the install prompt appears,
		# the crosshair is already on a valid end of that part.
		if not install_target.is_empty() and item.id == install_target:
			continue
		if coach.has("drive") and item.number == coach.number and not item.body and not item.confirmed:
			continue
		var code := "%s   L%02d" % [item.code, item.number]
		if item.has("pair"):
			code += "/%02d" % item.pair
		var color := UiTheme.FAULT_COLOR if item.confirmed else UiTheme.WARN_COLOR
		var caption: String = item.label
		if item.id == next_id:
			caption = Steps.label(next_id)
			if not is_instance_valid(_bin):
				code = "NEXT   " + code
		elif not next_id.is_empty() and item.number == coach.number and not item.body:
			# Other plausible inspection points keep their yellow outlines.
			# Give only the next one a directional label on this lane.
			continue
		elif not item.body and not item.confirmed:
			caption = "Check " + caption
		# Every offending object gets a ring. Two jammed pins at the
		# same guide share a label, as do distant inspection points.
		var key := code + caption
		if labelled.has(key):
			caption = ""
		labelled[key] = true
		_mark(camera, at, code, caption, color)


## Keep each tag outside its own entrance. The target stays on the
## opening while the leaf moves, and the middle stays clear for a grip.
func _mark_doors(camera: Camera3D) -> void:
	var font := get_theme_default_font()
	for side in 2:
		var at := _doors.door_aim(side)
		if camera.is_position_behind(at):
			continue
		var pos := camera.unproject_position(at)
		var outward := signf(camera.global_basis.x.x) * (-1.0 if side == 0 else 1.0)
		var number := _doors.first + side
		var aimed := door_lane == number
		var color := UiTheme.ACCENT if aimed else UiTheme.TEXT_COLOR
		var text := "%02d   %s" % [number, _doors.door_state(side)]
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, TYPE_SIZE).x + 24
		var edge := pos + Vector2(outward * 38, 0)
		var rect := Rect2((edge - Vector2(width if outward < 0 else 0.0, 14)).round(), Vector2(width, 28))
		if not Rect2(Vector2(8, 80), size - Vector2(16, 170)).encloses(rect):
			continue
		_labels.append(rect)
		var start := pos + Vector2(outward * 13, 0)
		draw_line(start, edge, SHADOW, 4.0, true)
		draw_line(start, edge, color, 1.5, true)
		Ink.ring(self, pos, 12.0, SHADOW, 4.0)
		Ink.ring(self, pos, 12.0, color, 2.5 if aimed else 1.5)
		Ink.plate(self, rect, INK, UiTheme.PANEL_BORDER)
		draw_string(font, rect.position + Vector2(12, 19), text, HORIZONTAL_ALIGNMENT_LEFT, -1, TYPE_SIZE, color)


func _mark(camera: Camera3D, at: Vector3, code: String, caption: String, color: Color) -> void:
	var way := _way_to(camera, at)
	if way.direction != Vector2.ZERO and caption.is_empty():
		return
	_sign(way.pos, way.direction, color)
	if not caption.is_empty():
		_tag(way.pos, code, caption, "%.1f m" % camera.global_position.distance_to(at), color)


## Where a place is on the screen. `direction` is zero when it is in sight.
func _way_to(camera: Camera3D, at: Vector3) -> Dictionary:
	var safe := Rect2(TIP, size - TIP * 2.0)
	var behind := camera.is_position_behind(at)
	var pos := camera.unproject_position(at) if not behind else Vector2.ZERO
	if not behind and safe.has_point(pos):
		return {"pos": pos, "direction": Vector2.ZERO}
	# Turn in the indicated direction even when looking away.
	var relative := camera.to_local(at)
	var bearing := Vector2(relative.x, -relative.y)
	if behind:
		bearing.x = maxf(maxf(absf(relative.x), relative.z), absf(relative.y) * 2.8) * (-1 if relative.x < 0.0 else 1)
	if bearing.is_zero_approx():
		bearing = Vector2.RIGHT
	var direction := bearing.normalized()
	var ratio := direction.abs() / (safe.size * 0.5)
	return {"pos": size * 0.5 + direction / maxf(ratio.x, ratio.y), "direction": direction}


## A ring around a place in sight, or an arrow towards one that is not.
func _sign(pos: Vector2, direction: Vector2, color: Color) -> void:
	if direction != Vector2.ZERO:
		var wing := direction.orthogonal() * 6.0
		var arrow := PackedVector2Array([pos - direction * 5.0 + wing, pos + direction * 5.0, pos - direction * 5.0 - wing])
		Ink.ribbon(self, arrow, SHADOW, 6.0)
		Ink.ribbon(self, arrow, color, 3.0)
	else:
		# An open centre keeps the grip and crosshair visible up close.
		Ink.sight(self, pos, 15.0, SHADOW, 5.0)
		Ink.sight(self, pos, 15.0, color, 2.4)


func _tag(pos: Vector2, code: String, caption: String, suffix: String, color: Color) -> void:
	var rect := _free_place(pos, code, caption, suffix, size.x)
	if rect.has_area():
		_lead(pos, rect, color)
		_plate(rect, code, caption, suffix, color)


func _width(words: String) -> float:
	return get_theme_default_font().get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, TYPE_SIZE).x


## Room for the words above or below a place, left of `limit`. It is taken from then on. Without room it is empty.
func _free_place(pos: Vector2, code: String, caption: String, suffix: String, limit: float) -> Rect2:
	var extent := Vector2(_width(code) + minf(214, _width(caption)) + _width(suffix) + 48, 30)
	var left := clampf(pos.x - extent.x * 0.5, 12.0, limit - extent.x - 12.0)
	for offset: float in [-74.0, -110.0, 44.0, 80.0, -146.0, 116.0]:
		var candidate := Rect2(Vector2(left, pos.y + offset).round(), extent)
		if candidate.position.y < 102.0 or candidate.end.y > size.y - 100.0:
			continue
		if _labels.any(func(other: Rect2) -> bool: return other.intersects(candidate.grow(3.0))):
			continue
		_labels.append(candidate)
		return candidate
	return Rect2()


func _lead(pos: Vector2, rect: Rect2, color: Color) -> void:
	var edge := Vector2(clampf(pos.x, rect.position.x + 8.0, rect.end.x - 8.0), rect.end.y if pos.y > rect.end.y else rect.position.y)
	var lead := pos + pos.direction_to(edge) * 16
	draw_line(lead, edge, SHADOW, 3.5, true)
	draw_line(lead, edge, color, 1.4, true)


func _plate(rect: Rect2, code: String, caption: String, suffix: String, color: Color) -> void:
	Ink.plate(self, rect, INK, UiTheme.PANEL_BORDER)
	_words(rect, code, caption, suffix, color)


func _words(rect: Rect2, code: String, caption: String, suffix: String, color: Color) -> void:
	var font := get_theme_default_font()
	var text_width := minf(214, _width(caption))
	var cursor := rect.position + Vector2(11, 20)
	draw_string(font, cursor, code, HORIZONTAL_ALIGNMENT_LEFT, -1, TYPE_SIZE, color)
	cursor.x += _width(code) + 13
	draw_string(font, cursor, caption, HORIZONTAL_ALIGNMENT_LEFT, text_width, TYPE_SIZE, UiTheme.TEXT_COLOR)
	cursor.x += text_width + 13
	draw_string(font, cursor, suffix, HORIZONTAL_ALIGNMENT_LEFT, -1, TYPE_SIZE, UiTheme.DIM_TEXT_COLOR)
