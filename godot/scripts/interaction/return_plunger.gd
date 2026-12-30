extends Node3D
## Rack-side tool for the inspection hatch over the underfloor ball track.
const LENGTH := 1.03
const PUSH_PIXELS := 180.0
const METRES_PER_PIXEL := 0.003
const GRIP := Vector3(0.0, -0.18, -0.45)
const STOWED_TIP := Vector3(0.28, -0.14, -0.915)
const RUBBER := Color("252c33")
const SHAFT := Color("ffb32a")
const STEEL := Color("b0c4cc")
const CUP := Color("cd4024")

var _home: Transform3D
var _body: StaticBody3D
var _cup: Node3D
var _sleeve: Node3D
var _shaft: MeshInstance3D
var _carried := false
var _service: Node3D
var _target: Node3D
var _reach := 0.0
var _button := false
var _strokes: Array[float] = []
var _stance: Vector3
var _aim: Vector3


static func install(service: Node3D) -> void:
	var tool := new()
	tool.name = "ReturnPlunger"
	service.add_child(tool)
	var outlet: Vector3 = service.channel.track.lift[-1]
	var base := Vector3(outlet.x - 0.31, LENGTH, outlet.z + 0.48)
	tool._home = Transform3D(Basis(Vector3.UP, PI / 2.0), base)
	tool.global_transform = tool._home
	tool._build()


func carry_name() -> String:
	return "ball return plunger"


func carry_is_held() -> bool:
	return _carried


func carry_span() -> float:
	return 0.25


func carry_grip_point() -> Vector3:
	return global_position


func carry_pick_up(player: PlayerController) -> String:
	if player == null or player.role != PlayerController.ROLE_MECHANIC:
		return "Switch to mechanic to use the plunger."
	if player.is_climbing():
		return "Finish climbing before taking the plunger."
	_carried = true
	_body.collision_layer = 0
	carry_follow(player)
	return ""


func carry_put_down(_player: PlayerController, _hit: Dictionary) -> String:
	if busy():
		return "Let go of the plunger first."
	carry_cancel()
	return ""


func carry_cancel() -> void:
	_carried = false
	disengage()
	_extend(LENGTH)
	global_transform = _home
	_body.collision_layer = PhysicsLayers.PICKABLE


func busy() -> bool:
	return is_instance_valid(_service)


## Aim at the horizontal opening, including the rails below the glass.
## Both pairs are usable, regardless of which tool the player picked up.
func offer(_hit: Dictionary) -> Dictionary:
	if busy():
		return {"reason": instruction()}
	var player := PlayerController.find(get_tree())
	var eye := player.eye.global_transform
	var aim: Variant = Plane(Vector3.UP, 0.0).intersects_ray(eye.origin, -eye.basis.z)
	if aim == null:
		return {}
	for floor_run: Node3D in get_tree().get_nodes_in_group(&"floor_returns"):
		var delta: Vector3 = aim - floor_run.hatch_center
		if absf(delta.x) > 0.20 or absf(delta.z) > 0.53:
			continue
		if player.global_position.distance_to(floor_run.hatch_center) > 1.45:
			return {"reason": "Move closer to the floor hatch by the ball rack."}
		if not floor_run.opened:
			return {"service": floor_run, "open": true, "lane": floor_run.channel.first}
		if not floor_run.channel.track.hatch_open():
			return {"reason": "Opening floor hatch…"}
		if floor_run.target() == null:
			return {"service": floor_run, "open": false, "close": true}
		return {"service": floor_run, "open": false, "ball": floor_run.target() is BowlingBall}
	return {}


func use(_hit: Dictionary, action: Dictionary) -> String:
	if action.has("reason"):
		return action.reason
	if action.open or action.get("close", false):
		action.service.toggle()
	return ""


static func hint(ball: bool) -> String:
	return "Hold left mouse and drag up to push the plunger onto the %s." % ("ball" if ball else "pin")


func instruction() -> String:
	var item := "ball" if _target is BowlingBall else "pin"
	if _reach < 1.0:
		return "Hold left mouse · Drag up to grip the %s   %d%%" % [item, int(_reach * 100)]
	var action := "free the ball" if _target is BowlingBall else "lift the pin out"
	return "Hold left mouse · Drag down to %s   %d%%" % [action, int(_service.progress() * 100)]


func disengage() -> void:
	_button = false
	if busy() and is_instance_valid(_target) and _service.target() == _target:
		_service.put_down_pin()
	_finish_stroke()


func _finish_stroke() -> void:
	_strokes.clear()
	_service = null
	_target = null
	_reach = 0.0


## Mouse-up parks the cup so the player can regrip. Keep the signed
## strokes ordered even when both directions arrive in one physics tick.
func mouse(event: InputEventMouse, interaction: InteractionSystem) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_button = event.pressed
		return true
	if not _button or not event is InputEventMouseMotion:
		return false
	if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		_button = false
		return false
	var delta: Vector2 = event.screen_relative if not event.screen_relative.is_zero_approx() else event.relative
	# After the pin clears, only a fresh push can engage the ball,
	# even if the button stays held.
	if not busy() and delta.y < 0.0:
		var action := offer(interaction.pick_from_camera())
		if action.has("service") and not action.open and not action.get("close", false):
			_service = action.service
			_target = _service.target()
			var player := PlayerController.find(get_tree())
			_stance = player.global_position
			_aim = -player.eye.global_basis.z
			interaction.last_blocked_reason = ""
	if busy() and not is_zero_approx(delta.y):
		_strokes.append(delta.y)
	return true


func _check_grip(player: PlayerController) -> String:
	if player.global_position.distance_to(_stance) > HandGrab.PULL_STEP_M \
			or _aim.dot(-player.eye.global_basis.z) < cos(HandGrab.PULL_TURN_RAD):
		return "Stay at the floor hatch while using the plunger."
	if not is_instance_valid(_target) or _service.target() != _target or not _service.channel.track.hatch_open():
		return "Check the floor return again."
	return ""


func _stroke(pixels: float, player: PlayerController) -> void:
	if _reach < 1.0:
		_reach = clampf(_reach - pixels / PUSH_PIXELS, 0.0, 1.0)
		return
	_service.stroke(pixels * METRES_PER_PIXEL, player)
	if _service.target() != _target:
		_finish_stroke()


func _build() -> void:
	_body = StaticBody3D.new()
	_body.name = "Pickup"
	_body.collision_layer = PhysicsLayers.PICKABLE
	_body.collision_mask = 0
	add_child(_body)
	_box(Vector3(0.35, 0.072, 0.072), -0.01)
	_box(Vector3(0.066, 0.84, 0.066), -0.45)
	_box(Vector3(0.135, 0.16, 0.135), -LENGTH + 0.08)
	# Turned steel T bar with rubber grips and high-contrast end caps.
	_tube(self, STEEL, 0.015, 0.015, 0.33, 0.0, 0.0)
	for side: float in [-1.0, 1.0]:
		_tube(self, RUBBER, 0.022, 0.022, 0.125, 0.0, 0.103 * side)
		_tube(self, SHAFT, 0.023, 0.023, 0.009, 0.0, 0.166 * side)
		_tube(self, SHAFT, 0.023, 0.023, 0.004, 0.0, 0.047 * side)
	_tube(self, SHAFT, 0.020, 0.020, 0.31, -0.155)
	_tube(self, RUBBER, 0.025, 0.025, 0.06, -0.025)
	_tube(self, RUBBER, 0.021, 0.021, 0.013, -0.30)
	_sleeve = Node3D.new()
	add_child(_sleeve)
	_tube(_sleeve, SHAFT, 0.018, 0.018, 0.305, -0.455)
	_tube(_sleeve, RUBBER, 0.022, 0.022, 0.035, -0.60)
	_shaft = _tube(self, STEEL, 0.014, 0.014, 0.42, -0.73)
	_cup = Node3D.new()
	_cup.name = "RubberCup"
	add_child(_cup)
	_tube(_cup, RUBBER, 0.024, 0.024, 0.06, -0.905)
	_tube(_cup, CUP, 0.027, 0.052, 0.033, -0.9515)
	_tube(_cup, CUP, 0.052, 0.067, 0.028, -0.982)
	_tube(_cup, CUP, 0.067, 0.071, 0.024, -1.008)
	_tube(_cup, RUBBER, 0.074, 0.074, 0.010, -1.025)


func _box(size: Vector3, y: float) -> void:
	var box := BoxShape3D.new()
	box.size = size
	var shape := CollisionShape3D.new()
	shape.shape = box
	shape.position.y = y
	_body.add_child(shape)


func _tube(parent: Node3D, tint: Color, top: float, bottom: float, height: float, y: float, x := INF) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.top_radius = top
	shape.bottom_radius = bottom
	shape.height = height
	shape.radial_segments = 24
	shape.rings = 0
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.metallic = 0.8 if tint == STEEL else 0.0
	material.roughness = 0.3 if tint == STEEL else 0.65
	shape.material = material
	var piece := MeshInstance3D.new()
	piece.mesh = shape
	piece.position.y = y
	if is_finite(x):
		piece.position.x = x
		piece.rotation.z = PI * 0.5
	parent.add_child(piece)
	return piece


func carry_follow(player: PlayerController) -> void:
	var grip := player.eye.global_transform * GRIP
	var tip := player.eye.global_transform * STOWED_TIP
	if busy():
		var why := _check_grip(player)
		while busy() and why.is_empty() and not _strokes.is_empty():
			_stroke(_strokes.pop_front(), player)
		if not why.is_empty():
			disengage()
			var interaction := InteractionSystem.find(get_tree())
			interaction.last_blocked_reason = why
			interaction.interaction_blocked.emit(&"lane.ball_rack", &"interact", why)
		if busy():
			var contact: Vector3 = _service.contact()
			var thrust := minf(_reach * 2.0, 1.0)
			var above := contact + Vector3.UP * 0.35
			tip = tip.lerp(above, thrust).lerp(contact, maxf(0.0, _reach * 2.0 - 1.0))
			grip = grip.lerp(tip + Vector3.UP * 0.78, thrust)
	_point(grip, tip, player.eye.global_basis.x)


func _extend(length_m: float) -> void:
	_cup.position.y = LENGTH - length_m
	_sleeve.position.y = maxf(0.0, 0.81 - length_m)
	var end := length_m - 0.12
	var start := 0.60 - _sleeve.position.y
	_shaft.scale.y = (end - start) / 0.42
	_shaft.position.y = -(end + start) * 0.5


func _point(grip: Vector3, tip: Vector3, right: Vector3) -> void:
	var up := tip.direction_to(grip)
	if up.is_zero_approx() or absf(right.dot(up)) > 0.999:
		return
	var back := right.cross(up).normalized()
	# A nearby pin needs a shorter stroke. Draw the hands back once the
	# two telescoping sections are fully nested so the cup stays on it.
	var length_m := maxf(0.53, tip.distance_to(grip))
	global_transform = Transform3D(Basis(up.cross(back), up, back), tip + up * length_m)
	_extend(length_m)
