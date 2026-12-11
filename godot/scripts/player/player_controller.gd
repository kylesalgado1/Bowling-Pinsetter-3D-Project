class_name PlayerController
extends CharacterBody3D
## The player (SPEC sections 4, 10 and 11). Group "player". Collision layer PLAYER, mask
## WORLD | TABLE: the player walks on the floors and is stopped by walls and machine parts.
##
## Two roles on the same lane (toggle_role, EventBus.player_role_changed):
## - &"bowler": the player stands on the approach behind the bowler's stance and the lane's Bowler
##   node gets the input (stance, aim, spin, throw). The player only looks around.
## - &"mechanic": the player walks freely in first person (keyboard, mouse, controller) and goes
##   to the rear of the same lane on foot, through the service aisle (ServiceAisle). There is no
##   teleport to the machine (SPEC section 11: no separate minigame).
## Back to bowler only from the bowlers' area (in front of the foul line): the player walks back.
##
## Movement and look speeds are gameplay_assumption.

const GROUP: StringName = &"player"
const ROLE_BOWLER: StringName = &"bowler"
const ROLE_MECHANIC: StringName = &"mechanic"
const WALK_SPEED: float = 3.5
const ACCELERATION: float = 14.0
const CAPSULE_RADIUS: float = 0.3
const CAPSULE_HEIGHT: float = 1.75
const EYE_HEIGHT: float = 1.62
const STICK_LOOK_SPEED: float = 2.6
const STICK_DEADZONE: float = 0.2
const PITCH_LIMIT: float = deg_to_rad(85.0)
## The bowler stands this far behind the stance spot (metres).
const BEHIND_STANCE_M: float = 0.6
## The bowlers' area starts this far behind the foul line (role change to bowler allowed there).
const FRONT_AREA_MARGIN_M: float = 0.5
## Below this the player has left every floor (CenterBuilding closes the building, so only a
## physics glitch gets here): it is put back on the approach, keeping its role.
const FALL_RESET_Y: float = -3.0

var role: StringName = ROLE_BOWLER
var eye: Camera3D = null
## The lane this player belongs to (set by the installer; found in the tree otherwise).
var lane: BowlingLane = null
## Movement and look are read only while true (UI panels with focus turn it off).
var input_enabled: bool = true
## Set by the interface while a text field or a modal panel has the keyboard (polled movement and
## stick look are ignored; see Bowler.ui_captured).
var ui_captured: bool = false
var yaw: float = 0.0
var pitch: float = 0.0

var _gravity: float = 9.8


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	collision_layer = PhysicsLayers.PLAYER
	collision_mask = PhysicsLayers.WORLD | PhysicsLayers.TABLE
	floor_max_angle = deg_to_rad(45.0)
	floor_snap_length = 0.2
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.name = "Body"
	var capsule: CapsuleShape3D = CapsuleShape3D.new()
	capsule.radius = CAPSULE_RADIUS
	capsule.height = CAPSULE_HEIGHT
	shape.shape = capsule
	shape.position = Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)
	add_child(shape)
	eye = Camera3D.new()
	eye.name = "Eye"
	eye.position = Vector3(0.0, EYE_HEIGHT, 0.0)
	eye.near = 0.03
	eye.fov = 70.0
	add_child(eye)
	eye.current = CameraRig.find(get_tree()) == null
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	if lane == null:
		lane = _find_lane()
	if get_parent() != null:
		ServiceAisle.ensure(get_parent())
	_apply_role(role, true)


static func find(tree: SceneTree) -> PlayerController:
	return tree.get_first_node_in_group(GROUP) as PlayerController


## Switches role. Returns "" when done, else the reason it was refused.
func set_role(new_role: StringName) -> String:
	if new_role != ROLE_BOWLER and new_role != ROLE_MECHANIC:
		return "unknown role '%s'" % new_role
	if new_role == role:
		return ""
	if new_role == ROLE_BOWLER and not in_front_area():
		return "walk back to the approach to bowl"
	_apply_role(new_role, false)
	return ""


func toggle_role() -> String:
	return set_role(ROLE_MECHANIC if role == ROLE_BOWLER else ROLE_BOWLER)


## True while the player stands in the bowlers' area (behind the foul line, at floor level).
func in_front_area() -> bool:
	return global_position.z > _foul_line_z() - FRONT_AREA_MARGIN_M and global_position.y > -0.2


## Sets the view direction (radians; yaw 0 looks down the lane toward -z).
func set_look(new_yaw: float, new_pitch: float) -> void:
	yaw = wrapf(new_yaw, -PI, PI)
	pitch = clampf(new_pitch, -PITCH_LIMIT, PITCH_LIMIT)
	rotation = Vector3(0.0, yaw, 0.0)
	if eye != null:
		eye.rotation = Vector3(pitch, 0.0, 0.0)


## Where the bowler role puts the player: behind the Bowler's stance, facing the pins.
func bowler_spot() -> Vector3:
	if lane != null and lane.bowler != null:
		var stance: Vector3 = lane.bowler.stance_position()
		return Vector3(stance.x, 0.0, stance.z + BEHIND_STANCE_M)
	return Vector3(0.0, 0.0, 5.0)


func _apply_role(new_role: StringName, initial: bool) -> void:
	role = new_role
	if lane != null and lane.bowler != null:
		lane.bowler.input_enabled = role == ROLE_BOWLER
	if role == ROLE_BOWLER:
		global_position = bowler_spot()
		velocity = Vector3.ZERO
		set_look(0.0, deg_to_rad(-8.0))
	if not initial or role == ROLE_MECHANIC:
		EventBus.player_role_changed.emit(role)


func _physics_process(delta: float) -> void:
	var walking: bool = role == ROLE_MECHANIC and input_enabled and not ui_captured
	var wish: Vector3 = Vector3.ZERO
	if walking:
		var move: Vector2 = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
		wish = (global_basis * Vector3(move.x, 0.0, move.y)) * WALK_SPEED
		wish.y = 0.0
	if input_enabled and not ui_captured:
		_stick_look(delta)
	var weight: float = clampf(ACCELERATION * delta, 0.0, 1.0)
	velocity.x = lerpf(velocity.x, wish.x, weight)
	velocity.z = lerpf(velocity.z, wish.z, weight)
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y -= _gravity * delta
	move_and_slide()
	if global_position.y < FALL_RESET_Y:
		push_warning("PlayerController: fell below the floors at %s; back to the approach" % global_position)
		global_position = bowler_spot()
		velocity = Vector3.ZERO


func _stick_look(delta: float) -> void:
	if Input.is_action_pressed(&"orbit"):
		return
	var stick: Vector2 = Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down", STICK_DEADZONE)
	if stick != Vector2.ZERO:
		set_look(yaw - stick.x * STICK_LOOK_SPEED * delta, pitch - stick.y * STICK_LOOK_SPEED * delta)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	# A modal panel has the player's attention: no role change, mouse look or click-to-capture
	# behind it (its buttons must stay reachable with the cursor; UiRoot owns the mouse mode).
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null and ui.has_modal():
		return
	if event.is_action_pressed(&"toggle_role") and not event.is_echo():
		toggle_role()
		get_viewport().set_input_as_handled()
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not Input.is_action_pressed(&"orbit"):
		set_look(yaw - motion.relative.x * Config.mouse_sensitivity, pitch - motion.relative.y * Config.mouse_sensitivity)
		return
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT and role == ROLE_MECHANIC \
			and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		# Click into the view to look around with the mouse (the mechanic has no throw button).
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func _foul_line_z() -> float:
	var line: Node3D = ComponentRegistry.node_of(&"lane.foul_line")
	return line.global_position.z if line != null else 0.0


func _find_lane() -> BowlingLane:
	var controller: LaneController = LaneController.find(get_tree())
	var node: Node = controller
	while node != null:
		if node is BowlingLane:
			return node as BowlingLane
		node = node.get_parent()
	for candidate: Node in get_tree().root.find_children("*", "Node3D", true, false):
		if candidate is BowlingLane:
			return candidate as BowlingLane
	return null
