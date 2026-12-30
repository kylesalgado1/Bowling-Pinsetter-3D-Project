class_name PlayerController
extends CharacterBody3D
## The player (SPEC sections 4, 10 and 11). Group "player". Collision layer PLAYER, mask
## WORLD | TABLE | WALK_DETAIL for floors, machinery and the detailed moving sweep.
##
## Two roles on the same lane (toggle_role, EventBus.player_role_changed):
## - &"bowler": the player stands on the approach behind the bowler's stance and the lane's Bowler
##   node gets the input (stance, aim, spin, throw). The player only looks around.
## - &"mechanic": the player walks freely in first person (keyboard, mouse, controller) and goes
##   to the rear of the same lane on foot, through the service aisle (ServiceAisle). Manual
##   recovery from a stuck pose returns the player to the aisle on their side of the machine.
## Back to bowler only from the bowlers' area (in front of the foul line): the player walks back,
## and not while the Nexgen front cover lies off the box (NexgenCover).
##
## The mechanic's body (role mechanic only; every value below is gameplay_assumption, chosen for a
## 1.66 m adult in a metric scene):
## - Toggle Sideways Movement turns the mechanic at a narrow route entrance.
##   Connected footways share one activation. In open space walking resumes.
##   The world-aligned profile is tested before it replaces the regular capsule.
## - Jump (action "jump"): a standing jump with a JUMP_APEX_M apex.
## - Cross sweep (or jump when facing a lowered guard): pull over the
##   stationary plank, then crawl on the opposite side. The same button
##   lowers the mechanic into a crawl at the front catwalk edge.
## - Crouch (tap C or the left shoulder button, or hold for a temporary crouch): the capsule drops to
##   CROUCH_HEIGHT at once (shrinking never collides) and the eye follows smoothly to
##   CROUCH_EYE_HEIGHT. Standing up waits until a standing capsule fits where the player is (a
##   shape query): no standing up into the table. While the interface has the input (ui_captured:
##   the action menu, a text field) the body keeps the posture it had: a crouched mechanic who
##   opens the action menu stays crouched, so reach is measured from the crouched eye.
## - Climb (mantle): "jump" facing a ledge whose top is MANTLE_MIN_M to MANTLE_MAX_M above the feet
##   and up to MANTLE_REACH_M in front of the body, or holding forward against such a ledge while
##   in the air, climbs onto it when a standing (or a crouched) capsule fits on top and the path
##   (straight up, then over the edge) is free for a crouched capsule. The climb is a smooth
##   MANTLE_TIME_S move along that checked path, never a teleport.
## - Crawl (tap C or the left shoulder again, or D-pad down): from a crouch the mechanic lies down
##   on the floor (prone, on elbows and knees): the capsule drops to CRAWL_HEIGHT with CRAWL_RADIUS
##   (shrinking never collides), the eye follows to CRAWL_EYE_HEIGHT and the body moves at
##   CRAWL_SPEED; no jump, climb or sprint, and only low steps (CRAWL_STEP_M). The capsule stands for
##   the head and shoulders; the rest of the body lies behind them, so a crawler stops at an edge
##   instead of dropping more than CRAWL_STEP_M or sinking over it with nothing under its chest
##   (a gap narrower than the body is crossed when the hands find a floor CRAWL_REACH_M ahead), and
##   lies down only with a floor under it. A third tap stands up through a crouch, only where a
##   crouched capsule fits (up to CRAWL_STEP_M higher, onto
##   what the body bridged): no getting up under the masking unit or the table. Not while carrying.
##   The whole crawl is gameplay_assumption. What it opens: under the masking unit (its bottom
##   0.5588 m above the lane, Brunswick 10-095400-041 p.27) to the front of the machine (OM
##   47-902005-GBR p.36 step 1 describes approaching the pinsetter from the front, with the masking
##   unit lifted; this game has no liftable masking unit, so the mechanic crawls under it), and the
##   work areas of OM p.29 where a crouch does not fit here (the ball accelerator platform between
##   the pair's machines, the distributor).
## - Sprint (action "sprint", held): SPRINT_SPEED, a jog, only standing and moving forward (not
##   crouched, not backwards or sideways only); in the air the speed carried from the floor stays.
## - Crouch-walk: CROUCH_SPEED, slow enough to work under the table.
## - Steps: walking into a step up to STEP_UP_M high steps onto it with a
##   short STEP_TIME_S move, checked the same way (CharacterBody3D.test_move).
## The view: Config.fov_deg (vertical, keep_height), so the scene reads life-size.
## Safety awareness: in_pinsetter_envelope() tells the HUD when the body is inside the pinsetter's
## frame bounds plus an arm's length; it never blocks movement (the core decides interactions).
##
## Movement and look speeds are gameplay_assumption.

const Mantle = preload("res://scripts/player/catwalk_mantle.gd")
const Inspection = preload("res://scripts/player/machine_inspection.gd")
const ReturnInspection = preload("res://scripts/player/accelerator_inspection.gd")
const PitInspection = preload("res://scripts/player/pit_inspection.gd")
const SweepCrossing = preload("res://scripts/player/sweep_crossing.gd")
const Stance = preload("res://scripts/player/sideways_stance.gd")
const GROUP: StringName = &"player"
const ROLE_BOWLER: StringName = &"bowler"
const ROLE_MECHANIC: StringName = &"mechanic"
const WALK_SPEED: float = 2.5
const ACCELERATION: float = 14.0
const CAPSULE_RADIUS: float = 0.3
const CAPSULE_HEIGHT: float = 1.66
const EYE_HEIGHT: float = 1.54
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
const CROUCH_HEIGHT: float = 1.1
const CROUCH_EYE_HEIGHT: float = 0.95
const CROUCH_SPEED: float = 1.4
## From standing, a longer press keeps the existing momentary crouch shortcut.
const CROUCH_HOLD_S: float = 0.22
## Prone (crawl): a body lying on its elbows and knees, about shoulder wide (gameplay_assumption,
## like every body value here). The capsule stays upright: its length along the floor (the legs
## behind the head) is not modelled, so a crawl turns on the spot.
## The elbows-down profile clears the 440 mm underside of the home
## setting table. Keep the full 400 mm shoulder diameter under the rack.
const CRAWL_HEIGHT: float = 0.41
const CRAWL_RADIUS: float = 0.2
const CRAWL_EYE_HEIGHT: float = 0.29
const CRAWL_SPEED: float = 0.5
## The highest ledge a crawling body gets over (the step-up's limit while prone).
const CRAWL_STEP_M: float = 0.12
## How far ahead of the chest the hands find a floor across a gap the body bridges.
const CRAWL_REACH_M: float = 0.35
## A jog (an adult runs about 3-6 m/s): gameplay_assumption.
const SPRINT_SPEED: float = 4.6
## Eye height smoothing (1/s): about 0.3 s from standing to crouched.
const EYE_RATE: float = 12.0
## Ease to rest over the final 5 cm of a posture change.
const EYE_SETTLE_M := 0.05
## A standing jump: about 0.45 m for the body's centre (gameplay_assumption).
const JUMP_APEX_M: float = 0.45
## Horizontal control in the air, as a share of ACCELERATION.
const AIR_CONTROL: float = 0.25
const MANTLE_MIN_M: float = 0.25
const MANTLE_MAX_M: float = 1.7
## How far in front of the body (its surface, not its axis) a ledge may be.
const MANTLE_REACH_M: float = 0.75
const MANTLE_TIME_S: float = 0.45
const STEP_UP_M: float = 0.3
const STEP_TIME_S: float = 0.15
## Steps lower than this are left to the capsule's round bottom (a walkway's edge).
const STEP_MIN_M: float = 0.05
## The pinsetter's working envelope: its frame bounds grown by an arm's length (gameplay_assumption).
const ENVELOPE_MARGIN_M: float = 0.25
const ENVELOPE_IDS: Array[StringName] = [
	&"pinsetter.assembly", &"table.assembly", &"elevator.assembly", &"distributor.assembly",
	&"sweep.assembly", &"shark.assembly", &"ball_return.assembly",
]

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
## First-person gloved hands (FirstPersonHands), children of the eye.
var hands: FirstPersonHands = null

var _gravity: float = 9.8
var _body: CollisionShape3D = null
## Current capsule height and eye height (the eye trails the capsule smoothly).
var _height: float = CAPSULE_HEIGHT
var _eye_height: float = EYE_HEIGHT
## Vertical eye offset left by a step or a climb, decaying to 0 (keeps the view smooth).
var _eye_offset: float = 0.0
## A running climb or step: the checked path's points and its progress (-1 when none).
var _climb_points: PackedVector3Array = PackedVector3Array()
var _climb_t: float = -1.0
var _climb_time: float = 0.0
var _climb_crouched: bool = false
## The crouch wanted by the input, kept while the interface captures it (see the header).
var _want_crouch: bool = false
var _crouch_press_s: float = 0.0
## Lying down to crawl (toggle_crawl); kept while the interface captures the input.
var _prone: bool = false
## Why the last crawl toggle was refused ("" when it was done), for the HUD and tests, and when
## (Time.get_ticks_msec()).
var crawl_refusal: String = ""
## The feet's height the last time a floor lay under the crawling body's chest (see _physics_process).
var _prone_floor_y: float = 0.0
var crawl_refusal_ms: int = 0
var _envelope: AABB = AABB()
var _last_stance: Vector3 = Vector3.ZERO
var _catwalk: ServiceAisle.Catwalk = null
var _stance: Stance = Stance.new()
var _tucked_for_climb: bool = false
var _sideways_notice_until: int = 0
var _using_ladder: bool = false
var _mantling_deck: bool = false
var _descending: bool = false
var _sweep := SweepCrossing.new()
var _grip: Vector3
var _walk_exclude: Array[RID] = []
var inspection: Inspection
var _wait_for_release := false


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	collision_layer = PhysicsLayers.PLAYER
	collision_mask = PhysicsLayers.WORLD | PhysicsLayers.TABLE
	floor_max_angle = deg_to_rad(45.0)
	floor_snap_length = 0.2
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.name = "Body"
	shape.shape = _stance.shape_for(Stance.Mode.NORMAL, CAPSULE_HEIGHT)
	shape.position = Vector3(0.0, CAPSULE_HEIGHT * 0.5, 0.0)
	add_child(shape)
	_body = shape
	eye = Camera3D.new()
	eye.name = "Eye"
	eye.position = Vector3(0.0, EYE_HEIGHT, 0.0)
	eye.near = 0.03
	eye.fov = Config.fov_deg
	add_child(eye)
	eye.current = CameraRig.find(get_tree()) == null
	hands = FirstPersonHands.new()
	hands.name = "Hands"
	eye.add_child(hands)
	Config.settings_changed.connect(_on_settings_changed)
	EventBus.lane_reset.connect(leave_inspection)
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	if lane == null:
		lane = _find_lane()
	if lane != null and lane.bowler != null:
		lane.bowler.parameters_changed.connect(_lean_to_stance)
	_walk_exclude = [get_rid()]
	collision_mask |= PhysicsLayers.WALK_DETAIL
	if get_parent() != null:
		_catwalk = ServiceAisle.ensure(get_parent()).catwalk
		RearLadder.ensure(get_parent())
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
	var hand: HandGrab = HandGrab.find(get_tree()) if is_inside_tree() else null
	if new_role == ROLE_BOWLER and hand != null and hand.held is RearLadder:
		return "Install the ladder or set it down in the rear aisle first"
	if new_role == ROLE_BOWLER and is_inside_tree():
		for cover: NexgenCover in get_tree().get_nodes_in_group(NexgenCover.GROUP):
			if cover.place == NexgenCover.Place.LOOSE:
				return "the Nexgen front cover is off: put it back on the box first"
	_apply_role(new_role, false)
	return ""


func toggle_role() -> String:
	return set_role(ROLE_MECHANIC if role == ROLE_BOWLER else ROLE_BOWLER)


## Escape a wedged inspection pose without changing the role or resetting the lane.
func unstuck() -> String:
	if role != ROLE_MECHANIC:
		return "Switch to mechanic to use Unstuck."
	var aisle := get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	var feet := Vector3.INF
	if aisle == null or global_position.z <= aisle.ramp_start_z:
		feet = _rear_unstuck_spot()
	var face_machine := feet.is_finite()
	if not face_machine and aisle != null:
		feet = _aisle_unstuck_spot(aisle)
	if not feet.is_finite():
		return "No clear standing space in the service aisle."
	# Held parts follow the mechanic. A ball being pulled through the
	# accelerator stays in the machine when the player moves away.
	var hand := HandGrab.find(get_tree())
	if hand != null:
		hand.cancel_pull()
	_reset_posture()
	global_position = feet
	velocity = Vector3.ZERO
	set_look(PI if face_machine else 0.0, deg_to_rad(-8.0))
	_update_eye(0.0)
	reset_physics_interpolation()
	var rig := CameraRig.find(get_tree())
	if rig != null:
		rig.release_focus()
		rig.camera.global_transform = eye.global_transform
		rig.camera.reset_physics_interpolation()
	return ""


func _aisle_unstuck_spot(aisle: ServiceAisle) -> Vector3:
	# Keep a player on the approach or alongside the lanes near their starting
	# depth, away from the ramp, instead of skipping the walk to the machine.
	var x := (aisle.inner_x + aisle.outer_x) * 0.5
	var near_z := aisle.front_z - CAPSULE_RADIUS * 2.0
	var far_z := aisle.ramp_start_z + CAPSULE_RADIUS * 2.0
	var start_z := clampf(global_position.z, far_z, near_z)
	for step: float in [0.0, 1.0, -1.0, 2.0, -2.0]:
		var z := start_z + step
		if z < far_z or z > near_z:
			continue
		var feet := _unstuck_floor(Vector3(x, aisle.floor_top_y, z))
		if feet.is_finite():
			return feet
	return Vector3.INF


func _rear_unstuck_spot() -> Vector3:
	# Each pair shares one grating, registered on its odd-numbered machine.
	var index := nearest_machine_number() - 1
	var walkway := ComponentRegistry.mounted_id(&"lane.mechanic_walkway", index - index % 2 + 1)
	var grate := ComponentRegistry.world_aabb(walkway)
	if grate.size == Vector3.ZERO:
		return Vector3.INF
	var center := Vector3(CenterBuilding.center_for_index(index), grate.end.y, grate.get_center().z)
	# Try the grating first, then step back onto the level service floor.
	for row in 4:
		for offset: float in [0.0, -0.45, 0.45]:
			var feet := _unstuck_floor(center + Vector3(offset, 0.0, -row * grate.size.z))
			if feet.is_finite():
				return feet
	return Vector3.INF


func _unstuck_floor(probe: Vector3) -> Vector3:
	# Check the actual floor and full standing body even when crawling sideways.
	# The service floor sits 4 cm below the rear grating.
	var ray := PhysicsRayQueryParameters3D.create(
		probe + Vector3.UP * 0.05, probe - Vector3.UP * 0.08, PhysicsLayers.WORLD)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty() or (hit.normal as Vector3).y < 0.99:
		return Vector3.INF
	var feet: Vector3 = hit.position
	if feet.distance_to(global_position) < CAPSULE_RADIUS or not _clear_profile(Stance.Mode.NORMAL, feet, CAPSULE_HEIGHT):
		return Vector3.INF
	return feet


## True while the player stands in the bowlers' area (behind the foul line, at floor level).
func in_front_area() -> bool:
	return global_position.z > _foul_line_z() - FRONT_AREA_MARGIN_M and global_position.y > -0.2


## Sets the view direction (radians; yaw 0 looks down the lane toward -z).
func set_look(new_yaw: float, new_pitch: float) -> void:
	yaw = wrapf(new_yaw, -PI, PI)
	pitch = clampf(new_pitch, -PITCH_LIMIT, PITCH_LIMIT)
	rotation = Vector3(0.0, yaw, 0.0)
	# is_sideways() describes walking speed and prompts. A mechanic lying
	# on one side still has a non-round, world-aligned shoulder profile.
	if _body != null and (_stance.mode != Stance.Mode.NORMAL or _height == SweepCrossing.HEIGHT):
		_body.rotation.y = -yaw
	if eye != null:
		eye.rotation = Vector3(pitch, 0.0, 0.0)


## Where the bowler role puts the player: behind the Bowler's stance, facing the pins.
func bowler_spot() -> Vector3:
	if lane != null and lane.bowler != null:
		var stance: Vector3 = lane.bowler.stance_position()
		return Vector3(stance.x, 0.0, stance.z + BEHIND_STANCE_M)
	return Vector3(0.0, 0.0, 5.0)


func _reset_posture() -> void:
	leave_inspection()
	_climb_t = -1.0
	_climb_points.clear()
	_climb_crouched = false
	_using_ladder = false
	_mantling_deck = false
	_sweep.rig = null
	_want_crouch = false
	_crouch_press_s = 0.0
	_prone = false
	crawl_refusal = ""
	crawl_refusal_ms = 0
	_stance.mode = Stance.Mode.NORMAL
	_stance.turn = 0.0
	_stance.entered = false
	_tucked_for_climb = false
	_sideways_notice_until = 0
	_set_height(CAPSULE_HEIGHT)
	_eye_height = EYE_HEIGHT
	_eye_offset = 0.0


func _apply_role(new_role: StringName, initial: bool) -> void:
	role = new_role
	if lane != null and lane.bowler != null:
		lane.bowler.input_enabled = role == ROLE_BOWLER
	if role == ROLE_BOWLER:
		_reset_posture()
		_last_stance = bowler_spot()
		global_position = _last_stance
		velocity = Vector3.ZERO
		set_look(0.0, deg_to_rad(-8.0))
	elif DisplayServer.get_name() != "headless":
		var ui: UiRoot = UiRoot.find(get_tree())
		if ui == null or not ui.has_modal():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if not initial or role == ROLE_MECHANIC:
		EventBus.player_role_changed.emit(role)


func can_inspect_return(service: AcceleratorJam) -> bool:
	# Hovering the HUD button captures walking input, but must not hide it.
	if not _can_traverse(true) or not service.inspection_ready() or not service.in_service_reach():
		return false
	var rim := service.inspection_rim()
	return eye.global_position.z < rim.z and absf(eye.global_position.x - rim.x) <= 0.6


func inspect_return(service: AcceleratorJam) -> void:
	inspection = ReturnInspection.new(service, eye)
	velocity = Vector3.ZERO


func can_inspect_pit(board: Node3D, hit: Vector3) -> bool:
	if not _can_traverse(true) or is_prone():
		return false
	var at := global_position - board.global_position
	# Keep both feet on the rear grating beside the elevator guard.
	return at.z >= -1.12 and at.z <= -0.48 and absf(at.x) >= 0.37 and absf(at.x) <= 0.80 \
			and at.x * (hit.x - board.global_position.x) > 0.0


func inspect_pit(board: Node3D, number: int) -> void:
	inspection = PitInspection.new(board, number, eye)
	velocity = Vector3.ZERO


func leave_inspection() -> void:
	if inspection == null:
		return
	eye.transform = inspection.home
	inspection = null
	# Holding back through the end of the lean must not also start a walk.
	_wait_for_release = not Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back").is_zero_approx()


func _inspect(delta: float) -> void:
	if not inspection.available():
		leave_inspection()
		return
	if ui_captured or not input_enabled:
		return
	var stick := Input.get_vector(&"look_left", &"look_right", &"look_up", &"look_down", STICK_DEADZONE)
	inspection.look(stick * STICK_LOOK_SPEED * delta)
	inspection.advance(eye, delta, Input.get_axis(&"move_back", &"move_forward"))
	if is_zero_approx(inspection.depth):
		leave_inspection()


func _physics_process(delta: float) -> void:
	if inspection != null:
		_inspect(delta)
		return
	# The approach controls move the bowler's point of view along with their stance.
	if role == ROLE_BOWLER:
		var stance: Vector3 = bowler_spot()
		if stance != _last_stance:
			global_position = Vector3(stance.x, global_position.y, stance.z)
			_last_stance = stance
	var walking: bool = role == ROLE_MECHANIC and input_enabled and not ui_captured
	if input_enabled and not ui_captured:
		_stick_look(delta)
	if _climb_t >= 0.0:
		_advance_climb(delta)
		_update_eye(delta)
		return
	if walking and (Input.is_action_just_pressed(&"cross_sweep") or Input.is_action_just_pressed(&"jump")):
		# J is explicit. Space / right shoulder stays a jump unless facing
		# the opening, just as it doubles as a climb at a ladder.
		if (Input.is_action_just_pressed(&"cross_sweep") or -global_basis.z.z > 0.5) and _try_descend():
			return
		if _try_cross_sweep():
			return
	if walking:
		_read_posture(delta)
	elif role != ROLE_MECHANIC or not input_enabled:
		_want_crouch = false
		_crouch_press_s = 0.0
		if role != ROLE_MECHANIC:
			_prone = false
	_update_height(_want_crouch)
	if walking and Input.is_action_just_pressed(&"crawl"):
		toggle_crawl()
	var move: Vector2 = Vector2.ZERO
	var wish: Vector3 = Vector3.ZERO
	if walking:
		move = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
		if _wait_for_release:
			_wait_for_release = not move.is_zero_approx()
			move = Vector2.ZERO
		wish = global_basis * Vector3(move.x, 0.0, move.y)
		if is_instance_valid(_catwalk):
			if Input.is_action_just_pressed(Config.TOGGLE_SIDEWAYS):
				toggle_sideways()
			_follow_tread(wish, delta)
		wish *= move_speed(move, Input.is_action_pressed(&"sprint"))
	var on_floor: bool = is_on_floor()
	if walking and not _prone and Input.is_action_just_pressed(&"jump"):
		if on_floor and _climb_ladder():
			return
		# Only the checked E interaction can initiate a climb in the slot.
		var in_slot: bool = is_instance_valid(_catwalk) and Mantle.in_opening(_catwalk, global_position)
		if not in_slot and not try_climb() and on_floor:
			velocity.y = jump_speed()
			on_floor = false
	elif walking and not _prone and not is_sideways() and not on_floor and move.y < -0.5 and is_on_wall() and try_climb():
		_update_eye(delta)
		return
	var weight: float = clampf(ACCELERATION * delta * (1.0 if on_floor else AIR_CONTROL), 0.0, 1.0)
	velocity.x = lerpf(velocity.x, wish.x, weight)
	velocity.z = lerpf(velocity.z, wish.z, weight)
	if on_floor and velocity.y <= 0.0:
		velocity.y = 0.0
	elif not on_floor:
		velocity.y -= _gravity * delta
	var before_move: Vector3 = global_position
	move_and_slide()
	var chest_on_floor: bool = _prone and _floor_under_chest(Vector3.ZERO, global_position.y)
	if chest_on_floor and _height != SweepCrossing.HEIGHT:
		_prone_floor_y = global_position.y
	var crawled: Vector3 = Vector3(global_position.x - before_move.x, 0.0, global_position.z - before_move.z)
	var sinking: bool = _prone and not chest_on_floor and global_position.y < _prone_floor_y - 0.01
	if sinking and crawled.length() > 0.0001 and _floor_under_chest(crawled.normalized() * CRAWL_REACH_M, _prone_floor_y):
		# Over a gap narrower than the body with a floor ahead within reach of the hands, at most
		# CRAWL_STEP_M lower: crossed (the ladder's platform onto the ball accelerator's top).
		sinking = false
	if _prone and _height != SweepCrossing.HEIGHT and ((not is_on_floor() and not _crawl_supported()) or sinking):
		# A crawler stops at an edge: the body behind the head and shoulders still lies on the floor
		# it came from, so it never drops into a hole its shoulders would fit (the capsule stands for
		# the head and shoulders only), and it never sinks with nothing under its chest (the
		# capsule's axis): the round end of the capsule does not slide it down over a ledge. A
		# narrow gap it bridges level (narrower than the body) is crossed.
		global_position = before_move
		velocity = Vector3.ZERO
	if walking and not is_sideways() and is_on_floor() and is_on_wall() and Vector2(wish.x, wish.z).length() > 0.1:
		_try_step(Vector3(wish.x, 0.0, wish.z).normalized())
	if global_position.y < FALL_RESET_Y:
		push_warning("PlayerController: fell below the floors at %s; back to the approach" % global_position)
		global_position = bowler_spot()
		velocity = Vector3.ZERO
	_update_eye(delta)


## Ground speed for a move input: crouch-walk, walk, or a sprint while standing and moving forward.
func move_speed(move: Vector2, sprinting: bool) -> float:
	if _prone:
		return CRAWL_SPEED
	if is_sideways():
		return Stance.CROUCHED_SPEED if is_crouched() else Stance.SPEED
	var standing: float = standing_share()
	var speed: float = lerpf(CROUCH_SPEED, WALK_SPEED, standing)
	if sprinting and standing >= 0.99 and move.y < -0.3:
		speed = SPRINT_SPEED
	return speed


func is_sprinting() -> bool:
	return role == ROLE_MECHANIC and not _prone and not is_sideways() and Input.is_action_pressed(&"sprint") and standing_share() >= 0.99 \
		and Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back").y < -0.3


## Upward speed of a jump that rises JUMP_APEX_M.
func jump_speed() -> float:
	return sqrt(2.0 * _gravity * JUMP_APEX_M)


## 0 crouched .. 1 standing (from the capsule height).
func standing_share() -> float:
	return clampf((_height - CROUCH_HEIGHT) / (CAPSULE_HEIGHT - CROUCH_HEIGHT), 0.0, 1.0)


func is_crouched() -> bool:
	return _height < CAPSULE_HEIGHT - 0.01


func is_climbing() -> bool:
	return _climb_t >= 0.0


func _rear_access() -> RearLadder:
	if not is_on_floor():
		return null
	for ladder: RearLadder in get_tree().get_nodes_in_group(RearLadder.GROUP):
		if ladder.can_climb_from(global_position, -global_basis.z):
			return ladder
	return null


func _hands_busy(on_ladder := false) -> bool:
	var hand: HandGrab = HandGrab.find(get_tree())
	return hand != null and hand.is_holding() and (not on_ladder or hand.held_kind != HandGrab.KIND_SPARE)


func _can_traverse(from_hud: bool = false) -> bool:
	if inspection != null or role != ROLE_MECHANIC or not input_enabled or (ui_captured and not from_hud) or is_climbing() or not is_on_floor():
		return false
	var rig := CameraRig.find(get_tree())
	return rig == null or not rig.is_focusing()


func _sweep_offer() -> Dictionary:
	return _sweep.offer(self) if _can_traverse() else {}


func sweep_prompt() -> String:
	if _sweep.rig != null:
		return "Crossing sweep"
	var offer := _sweep_offer()
	if offer.is_empty():
		return ""
	return offer.get("blocked", "[%s] Cross sweep" % _first_key(&"cross_sweep"))


func _try_cross_sweep() -> bool:
	var offer := _sweep_offer()
	if offer.is_empty():
		return false
	if offer.has("blocked"):
		return true
	_sweep.rig = offer.view
	_sweep.pose = _sweep.rig.sweep_contact.global_transform
	_prone = true
	_prone_floor_y = global_position.y
	_want_crouch = false
	crawl_refusal = ""
	_set_height(SweepCrossing.HEIGHT)
	_start_climb(offer.path, SweepCrossing.DURATION, false, false)
	return true


func catwalk_prompt() -> String:
	if role != ROLE_MECHANIC or not is_instance_valid(_catwalk):
		return ""
	if is_on_floor() and Mantle.in_opening(_catwalk, global_position):
		if _hands_busy():
			return "Free both hands to climb onto the catwalk"
		if _prone:
			return "Crawl under the red edge or look up at it and press [%s] to climb up" % _first_key(&"interact")
		var taps: String = "Tap [%s] to crawl" if crawl_on_next_tap() else "Tap [%s] twice to crawl"
		return "Look down at the red edge to climb up · " + taps % _first_key(&"crouch")
	if _prone:
		return ""
	if _using_ladder:
		return "Climbing ladder"
	if _rear_access() != null:
		if _hands_busy(true):
			return "Free both hands to climb the ladder"
		return "[%s] Climb Ladder" % _first_key(&"jump")
	if is_on_floor() and _catwalk.at_ladder(global_position, -global_basis.z):
		if _hands_busy(true):
			return "Free both hands to climb the ladder"
		return "[%s] Climb to the catwalk" % _first_key(&"jump")
	return _catwalk.route_hint(global_position, -global_basis.z)


func _descent_offer() -> Dictionary:
	if not is_instance_valid(_catwalk) or not _catwalk.at_front_edge(global_position) or not _can_traverse():
		return {}
	return Mantle.descent(self, _catwalk)


func descent_prompt(show_blocked := true) -> String:
	var plan := _descent_offer()
	if plan.is_empty() or (not show_blocked and plan.has("blocked")):
		return ""
	return plan.get("blocked", "[%s] Climb Down" % _first_key(&"cross_sweep"))


func _try_descend() -> bool:
	var plan := _descent_offer()
	if plan.is_empty():
		return false
	if not plan.has("blocked"):
		_start_mantle(plan, true)
	return true


func descending_catwalk() -> bool:
	return _mantling_deck and _descending


## Check the actual standing profile along every ladder segment and landing.
func _climb_ladder() -> bool:
	if not is_instance_valid(_catwalk):
		return false
	var rear: RearLadder = _rear_access()
	var path: PackedVector3Array
	var duration: float
	if rear != null:
		path = rear.climb_path(global_position)
		duration = 1.12
	elif _catwalk.at_ladder(global_position, -global_basis.z):
		path = _catwalk.ladder_path(global_position)
		duration = _catwalk.LADDER_DURATION_S
	else:
		return false
	# The upper landing accepts the regular body. Coming down from the
	# passage, remain turned until the aisle can take the full capsule.
	if _hands_busy(true) or not _access_clear(path, _stance.mode):
		return true
	_using_ladder = true
	_set_height(CAPSULE_HEIGHT)
	_start_climb(path, duration, false, false)
	return true


func _access_clear(path: PackedVector3Array, mode: Stance.Mode, height: float = CAPSULE_HEIGHT, extra_mask: int = 0) -> bool:
	if path.size() < 2:
		return false
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = _stance.shape_for(mode, height)
	query.collision_mask = collision_mask | extra_mask
	query.margin = safe_margin
	query.exclude = _walk_exclude
	for i: int in range(1, path.size()):
		query.transform.origin = path[i - 1] + Vector3.UP * (height * 0.5 + 0.004)
		if i == 1:
			# The current body can be resting against the panel within the
			# motion margin. Reject actual overlap at rest, then sweep
			# away from that contact with the full margin restored.
			query.margin = 0.0
			if not space.intersect_shape(query, 1).is_empty():
				return false
			query.margin = safe_margin
		query.motion = path[i] - path[i - 1]
		if space.cast_motion(query)[0] < 1.0:
			return false
		query.transform.origin += query.motion
		query.motion = Vector3.ZERO
		if not space.intersect_shape(query, 1).is_empty():
			return false
	return true


func mantle_offer(hit: Dictionary) -> Dictionary:
	if not is_instance_valid(_catwalk) or hit.get("collider") != _catwalk or not _can_traverse() or _hands_busy():
		return {}
	return Mantle.offer(self, _catwalk, hit)


## Called by the same E dispatch as object pickup. Recheck at keypress,
## including when the player crawled back into the opening from the lane.
func try_catwalk_mantle(hit: Dictionary) -> bool:
	var plan: Dictionary = mantle_offer(hit)
	if plan.is_empty():
		return false
	if not plan.has("blocked"):
		_start_mantle(plan, false)
	return true


func _start_mantle(plan: Dictionary, down: bool) -> void:
	_grip = plan["grip"]
	crawl_refusal = ""
	_prone = plan["brace_low"]
	_descending = down
	# The climb itself tucks the shoulders to fit the narrow tread.
	# Steering and camera direction stay with the player.
	if _stance.mode == Stance.Mode.NORMAL:
		_tucked_for_climb = true
	_stance.mode = Stance.Mode.CATWALK
	_stance.turn = Stance.end_step(_stance.mode)
	_stance.entered = true
	_sideways_notice_until = 0
	_mantling_deck = true
	_start_climb(plan["path"], Mantle.DURATION, not _prone, false)


func mantle_progress() -> float:
	if not _mantling_deck:
		return -1.0
	# Reverse the glove contacts together with the body.
	return 1.0 - _climb_t if _descending else _climb_t


func mantle_grip() -> Vector3:
	return _grip


func ladder_progress() -> float:
	return _climb_t if _using_ladder else -1.0


## True while lying down to crawl.
func is_prone() -> bool:
	return _prone


## Low headroom can keep the body crouched after a hold ends. The next
## press then starts a fresh crouch, just as it would out in the open.
func crawl_on_next_tap() -> bool:
	return _want_crouch and not _prone


## Only the first press from standing can be a temporary crouch. Once crouched,
## each press advances a single step, even if held. Use the same clearance and
## carrying checks as the controller's dedicated crawl button.
func _read_posture(delta: float) -> void:
	if Input.is_action_just_pressed(&"crouch"):
		_crouch_press_s = 0.0
		if _prone or crawl_on_next_tap():
			if toggle_crawl().is_empty():
				_want_crouch = false
			return
		_want_crouch = true
		crawl_refusal = ""
	if _want_crouch and Input.is_action_pressed(&"crouch"):
		_crouch_press_s += delta
	elif _crouch_press_s > 0.0:
		if _crouch_press_s >= CROUCH_HOLD_S:
			_want_crouch = false
		_crouch_press_s = 0.0
	if Input.is_action_just_pressed(&"sprint") and not _prone:
		_want_crouch = false
		crawl_refusal = ""


## Lies down to crawl (only from a crouch, on a floor, hands free of the ladder) or gets up
## from it to a crouch (only where a crouched capsule fits; the crouch input then decides whether
## the body stands). Returns "" when done, else why not (also kept in crawl_refusal).
func toggle_crawl() -> String:
	crawl_refusal = _crawl_toggle_refusal()
	crawl_refusal_ms = Time.get_ticks_msec()
	if not crawl_refusal.is_empty():
		return crawl_refusal
	if _prone:
		# Up to a crouch, pushing up onto what the body bridged when it lies in a shallow groove.
		var lift: float = _get_up_lift()
		_prone = false
		_set_height(CROUCH_HEIGHT)
		if lift > 0.0:
			_start_climb(PackedVector3Array([global_position, global_position + Vector3.UP * lift]), STEP_TIME_S, false, false)
		return ""
	_prone = true
	_prone_floor_y = global_position.y
	_set_height(CRAWL_HEIGHT)
	if not _crawl_supported():
		_prone = false
		_set_height(CROUCH_HEIGHT)
		crawl_refusal = "nothing to lie on here"
	return crawl_refusal


## True when a floor is within CRAWL_STEP_M under the crawling body.
func _crawl_supported() -> bool:
	return test_move(global_transform, Vector3.DOWN * (CRAWL_STEP_M + 0.01))


## True when a floor (WORLD | TABLE) lies under the body's axis (moved by `ahead`) within
## CRAWL_STEP_M below `level`.
func _floor_under_chest(ahead: Vector3, level: float) -> bool:
	var world: World3D = get_world_3d()
	if world == null:
		return true
	var at: Vector3 = Vector3(global_position.x + ahead.x, level, global_position.z + ahead.z)
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.1, at + Vector3.DOWN * (CRAWL_STEP_M + 0.02), collision_mask)
	query.exclude = _walk_exclude
	return not world.direct_space_state.intersect_ray(query).is_empty()


## How far up (0 to CRAWL_STEP_M) a crouched capsule fits over the crawling body; -1 when nowhere.
func _get_up_lift() -> float:
	var lift: float = 0.0
	while lift <= CRAWL_STEP_M + 0.001:
		if fits_at(global_position + Vector3.UP * lift, CROUCH_HEIGHT):
			return lift
		lift += 0.02
	return -1.0


func _crawl_toggle_refusal() -> String:
	if role != ROLE_MECHANIC:
		return "only the mechanic crawls"
	if _climb_t >= 0.0:
		return "not while climbing"
	if _prone:
		return "" if _get_up_lift() >= 0.0 else "no room to get up here: crawl out first"
	if not is_crouched():
		return "crouch first (%s), then lie down to crawl" % _first_key(&"crouch")
	if not is_on_floor():
		return "not in the air"
	if is_sideways() and not _clear_profile(_stance.mode, global_position, CRAWL_HEIGHT, roundi(_stance.turn)):
		return "move clear of the frame before lying down"
	var hand: HandGrab = HandGrab.find(get_tree())
	if hand != null and hand.held_kind == HandGrab.KIND_CARRY:
		return "put down what you carry first"
	return ""


static func _first_key(action: StringName) -> String:
	for event: InputEvent in InputMap.action_get_events(action) if InputMap.has_action(action) else []:
		if event is InputEventKey:
			return OS.get_keycode_string((event as InputEventKey).physical_keycode)
	return String(action)


## Current capsule height (metres).
func body_height() -> float:
	return _height


## The eye's height above the feet now (metres; smoothing included).
func eye_height() -> float:
	return _eye_height + _eye_offset


## Crouches at once; stands up only when a standing capsule fits here. After a climb onto a ledge
## with crouched room only, the body stays crouched until it can stand.
func _update_height(want_crouch: bool) -> void:
	if _prone:
		if _height == SweepCrossing.HEIGHT:
			# After an interruption the shoulders can be resting on the
			# blade. Allow the player to slide down to the original floor
			# before resuming the normal crawl and its ledge limits.
			if not is_on_floor() or global_position.y > _prone_floor_y + 0.01:
				return
			if not _clear_profile(_stance.mode, global_position, CRAWL_HEIGHT, -1, SweepCrossing.ITEMS):
				return
		_set_height(CRAWL_HEIGHT)
		return
	if _climb_crouched and fits_at(global_position, CAPSULE_HEIGHT):
		_climb_crouched = false
	if want_crouch or _climb_crouched:
		_set_height(CROUCH_HEIGHT)
	elif _height < CAPSULE_HEIGHT and fits_at(global_position, CAPSULE_HEIGHT):
		_set_height(CAPSULE_HEIGHT)


func is_sideways() -> bool:
	return _stance.mode != Stance.Mode.NORMAL and not _prone


## The key still works on the rear landing, side steps and at the lip.
## The climb from underneath needs no toggle.
func toggle_sideways() -> bool:
	if role != ROLE_MECHANIC or not input_enabled or ui_captured or is_climbing() or not is_on_floor() or not is_instance_valid(_catwalk):
		return false
	var route: Stance.Mode = _stance.desired(_catwalk, global_position, Vector3.ZERO)
	if _stance.mode == Stance.Mode.NORMAL:
		if route == Stance.Mode.NORMAL or not _change_stance(route):
			return false
		_stance.entered = not Stance.on_landing(_catwalk, global_position)
		_sideways_notice_until = 0
		return true
	if (route == Stance.Mode.NORMAL or Stance.on_landing(_catwalk, global_position)) and _restore_walk():
		return true
	_sideways_notice_until = Time.get_ticks_msec() + 1600
	return false


func sideways_hint() -> String:
	if role != ROLE_MECHANIC or not is_instance_valid(_catwalk) or is_climbing() or Mantle.in_opening(_catwalk, global_position):
		return ""
	if _stance.mode != Stance.Mode.NORMAL:
		if Time.get_ticks_msec() < _sideways_notice_until:
			return "Sideways Movement  ·  No room to turn"
		# Only show the active toggle for a player who chose it.
		return "" if _prone or _tucked_for_climb else "Sideways Movement"
	if is_on_floor() and _stance.desired(_catwalk, global_position, Vector3.ZERO) != Stance.Mode.NORMAL:
		return "[%s] Toggle Sideways Movement to Enter" % _first_key(Config.TOGGLE_SIDEWAYS)
	return ""


func _restore_walk() -> bool:
	# A prone player is still under a machine until the normal standing
	# profile actually fits. Keep the selected stance for the return climb.
	if _prone and not _clear_profile(Stance.Mode.NORMAL, global_position, CAPSULE_HEIGHT):
		return false
	if not _change_stance(Stance.Mode.NORMAL):
		return false
	_stance.entered = false
	_tucked_for_climb = false
	_sideways_notice_until = 0
	return true


## The manual toggle or a climb from the lane starts a route. Check each
## shoulder orientation through corners independently of the camera.
func _follow_tread(wish: Vector3, delta: float) -> void:
	if _stance.mode == Stance.Mode.NORMAL:
		return
	var mode: Stance.Mode = _stance.desired(_catwalk, global_position, wish)
	if mode == Stance.Mode.NORMAL:
		if is_on_floor():
			_restore_walk()
		return
	if not Stance.on_landing(_catwalk, global_position):
		_stance.entered = true
	elif _stance.entered and is_on_floor() and _restore_walk():
		return
	if _prone:
		_change_stance(mode)
		return
	var target: int = Stance.end_step(mode)
	if _stance.turn == target:
		_change_stance(mode)
		return
	var next: float = move_toward(_stance.turn, target, Stance.TURN_STEPS * delta / Stance.TURN_TIME)
	var step: int = roundi(_stance.turn)
	while step != roundi(next):
		step += signi(target - step)
		if not _clear_profile(mode, global_position, _height, step):
			return
	_stance.turn = next
	_stance.mode = mode
	_set_height(_height)


func _clear_profile(mode: Stance.Mode, feet: Vector3, height: float, step: int = -1, extra_mask: int = 0) -> bool:
	var check: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	check.shape = _stance.shape_for(mode, height, step)
	check.collision_mask = collision_mask | extra_mask
	check.exclude = _walk_exclude
	# A height change with the same shoulder orientation can start flush
	# against the panel. Check the full shape at rest without padding that
	# contact a second time. Turns and any expansion still use safe_margin.
	if mode != _stance.mode or (step >= 0 and step != roundi(_stance.turn)):
		check.margin = safe_margin
	check.transform.origin = feet + Vector3.UP * (height * 0.5 + 0.003)
	return get_world_3d().direct_space_state.intersect_shape(check, 1).is_empty()


func _change_stance(mode: Stance.Mode) -> bool:
	if mode == _stance.mode:
		return true
	if not _clear_profile(mode, global_position, _height):
		return false
	_stance.mode = mode
	_stance.turn = Stance.end_step(mode)
	_set_height(_height)
	return true


func _set_height(height: float) -> void:
	_height = height
	if _body != null:
		var profile: Shape3D = _stance.shape_for(_stance.mode, height, roundi(_stance.turn))
		if _body.shape != profile:
			_body.shape = profile
			_body.rotation.y = -yaw if _stance.mode != Stance.Mode.NORMAL or height == SweepCrossing.HEIGHT else 0.0
			_body.position = Vector3.UP * (height * 0.5)


func _update_eye(delta: float) -> void:
	var target: float = CRAWL_EYE_HEIGHT if _prone else lerpf(CROUCH_EYE_HEIGHT, EYE_HEIGHT, standing_share())
	if _height == SweepCrossing.HEIGHT:
		target = SweepCrossing.EYE
	# Exponential easing alone drifts for several millimetres after the
	# mechanic lies down. Finish with a braking speed proportional to the
	# square root of remaining travel so the aim comes to a complete stop.
	var weight := 1.0 - exp(-EYE_RATE * delta)
	var gap := absf(target - _eye_height)
	_eye_height = move_toward(_eye_height, target, weight * maxf(gap, sqrt(gap * EYE_SETTLE_M)))
	_eye_offset = lerpf(_eye_offset, 0.0, weight)
	if eye != null:
		eye.position = Vector3(0.0, _eye_height + _eye_offset, 0.0)
		_lean_to_stance()


## The guide follows stance input each render. Lean the eye on that same
## frame while the capsule catches up in physics or is offset by the rack.
func _lean_to_stance() -> void:
	if role != ROLE_BOWLER:
		return
	var spot := bowler_spot()
	var lean := Vector2(spot.x - global_position.x, spot.z - global_position.z)
	if lean.length() < CAPSULE_RADIUS:
		eye.global_position = Vector3(spot.x, eye.global_position.y, spot.z)


## Check the current posture for a candidate standing, crouching or crawling height.
func fits_at(feet: Vector3, height: float) -> bool:
	var world: World3D = get_world_3d()
	if world == null:
		return true
	if _stance.mode != Stance.Mode.NORMAL:
		return _clear_profile(_stance.mode, feet, height, roundi(_stance.turn))
	var shape: CapsuleShape3D = CapsuleShape3D.new()
	shape.radius = (CRAWL_RADIUS if height < CROUCH_HEIGHT - 0.01 else CAPSULE_RADIUS) - 0.01
	shape.height = height
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = collision_mask
	query.exclude = _walk_exclude
	query.transform = Transform3D(Basis.IDENTITY, feet + Vector3.UP * (height * 0.5 + 0.02))
	return world.direct_space_state.intersect_shape(query, 1).is_empty()


## The ledge the player could climb now: {"target": feet on top, "crouch": bool, "path": points};
## {} when none. Looks straight ahead (yaw only) up to MANTLE_REACH_M in front of the body.
func find_ledge() -> Dictionary:
	var world: World3D = get_world_3d()
	if world == null:
		return {}
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var forward: Vector3 = -global_basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		return {}
	forward = forward.normalized()
	var feet: Vector3 = global_position
	var distance: float = CAPSULE_RADIUS + 0.02
	while distance <= CAPSULE_RADIUS + MANTLE_REACH_M + 0.001:
		var column: Vector3 = feet + forward * distance
		var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(column + Vector3.UP * (MANTLE_MAX_M + 0.05), column + Vector3.UP * (MANTLE_MIN_M - 0.03), collision_mask, _walk_exclude)
		var hit: Dictionary = space.intersect_ray(query)
		distance += 0.03
		if hit.is_empty() or (hit["normal"] as Vector3).y < cos(floor_max_angle):
			continue
		var top: Vector3 = hit["position"]
		var rise: float = top.y - feet.y
		if rise < MANTLE_MIN_M or rise > MANTLE_MAX_M:
			continue
		var found: Dictionary = _ledge_landing(feet, forward, top)
		if not found.is_empty():
			return found
	return {}


## Where the body ends on a ledge top found at `top`, and the free path there; {} when it does not
## fit (no room on top, or something in the way).
func _ledge_landing(feet: Vector3, forward: Vector3, top: Vector3) -> Dictionary:
	for extra: float in [0.12, 0.0, 0.25]:
		var target: Vector3 = Vector3(top.x, top.y + 0.005, top.z) + forward * extra
		var crouch: bool = false
		if not fits_at(target, CAPSULE_HEIGHT):
			if not fits_at(target, CROUCH_HEIGHT):
				continue
			crouch = true
		var lift: Vector3 = Vector3(feet.x, target.y + 0.02, feet.z)
		var path: PackedVector3Array = PackedVector3Array([feet, lift, target])
		if _path_free(path, CROUCH_HEIGHT):
			return {"target": target, "crouch": crouch, "path": path}
	return {}


## True when a capsule of `height` fits at every 5 cm along the path (the start point excluded).
func _path_free(path: PackedVector3Array, height: float) -> bool:
	for i: int in range(1, path.size()):
		var from: Vector3 = path[i - 1]
		var to: Vector3 = path[i]
		var steps: int = maxi(1, ceili(from.distance_to(to) / 0.05))
		for k: int in range(1, steps + 1):
			if not fits_at(from.lerp(to, float(k) / float(steps)), height):
				return false
	return true


## Climbs onto the ledge in front, if there is one. Returns true when the climb started.
func try_climb() -> bool:
	var ledge: Dictionary = find_ledge()
	if ledge.is_empty():
		return false
	_start_climb(ledge["path"] as PackedVector3Array, MANTLE_TIME_S, true, bool(ledge["crouch"]))
	return true


func _start_climb(path: PackedVector3Array, duration: float, tuck: bool, stay_crouched: bool) -> void:
	_climb_points = path
	_climb_t = 0.0
	_climb_time = duration
	velocity = Vector3.ZERO
	if tuck:
		# A climbing body is tucked: the crouched capsule is the one the path was checked for.
		_set_height(CROUCH_HEIGHT)
	_climb_crouched = stay_crouched


func _advance_climb(delta: float) -> void:
	_climb_t = minf(_climb_t + delta / maxf(_climb_time, 0.001), 1.0)
	if _mantling_deck:
		var rising := _prone and _climb_t >= Mantle.BRACE_END
		var next: Vector3 = _climb_points[1] if rising else Mantle.point_at(_climb_points, mantle_progress())
		# Sweep again during the pull. A solid entering the path after
		# activation stops the climb and normal gravity resumes here.
		var blocked := _descending and not _access_clear(PackedVector3Array([global_position, next]), Stance.Mode.CATWALK, CROUCH_HEIGHT, SweepCrossing.ITEMS)
		if not blocked:
			blocked = move_and_collide(next - global_position) != null
		# An object may have moved above the crawler since the first check.
		if rising and not blocked:
			blocked = not _clear_profile(Stance.Mode.CATWALK, global_position, CROUCH_HEIGHT)
			if not blocked:
				_prone = false
				_set_height(CROUCH_HEIGHT)
		if blocked or _climb_t >= 1.0:
			_mantling_deck = false
			_climb_t = -1.0
			apply_floor_snap()
			if _descending and not blocked and _clear_profile(Stance.Mode.NORMAL, global_position, CRAWL_HEIGHT, -1, SweepCrossing.ITEMS):
				_want_crouch = false
				_prone = true
				_prone_floor_y = global_position.y
				_set_height(CRAWL_HEIGHT)
		return
	var total: float = 0.0
	for i: int in range(1, _climb_points.size()):
		total += _climb_points[i - 1].distance_to(_climb_points[i])
	var along: float = total * smoothstep(0.0, 1.0, _climb_t)
	var point: Vector3 = _climb_points[_climb_points.size() - 1]
	for i: int in range(1, _climb_points.size()):
		var segment: float = _climb_points[i - 1].distance_to(_climb_points[i])
		if along <= segment:
			point = _climb_points[i - 1].lerp(_climb_points[i], along / maxf(segment, 0.0001))
			break
		along -= segment
	# Recheck these routes because moving machinery or another solid can
	# enter the preflighted path while climbing.
	if _using_ladder or _sweep.rig != null:
		var blocked := false
		if _sweep.rig != null:
			var step := PackedVector3Array([global_position, point])
			blocked = not _sweep.stationary() or not _access_clear(step, Stance.Mode.NORMAL, SweepCrossing.HEIGHT, SweepCrossing.ITEMS)
		if blocked or move_and_collide(point - global_position) != null:
			_climb_t = 1.0
	else:
		global_position = point
	velocity = Vector3.ZERO
	if _climb_t >= 1.0:
		_climb_t = -1.0
		_using_ladder = false
		_sweep.rig = null
		apply_floor_snap()


## A step up to STEP_UP_M in `direction` (the walk is blocked by its riser): a short climb onto
## it when the raised move is free and lands on a floor. CharacterBody3D.test_move checks it. The
## forward distance is the shortest (from about a body radius) that lands on the step's top: a
## capsule only rests on a tread where the next riser leaves it room.
func _try_step(direction: Vector3) -> void:
	var start: Transform3D = global_transform
	var step_up: float = CRAWL_STEP_M if _prone else STEP_UP_M
	if test_move(start, Vector3.UP * step_up):
		return
	var raised: Transform3D = start.translated(Vector3.UP * step_up)
	var reach: float = CAPSULE_RADIUS - 0.06
	while reach <= CAPSULE_RADIUS + 0.12:
		var probe: Vector3 = direction * reach
		reach += 0.02
		if test_move(raised, probe):
			return
		var moved: Transform3D = raised.translated(probe)
		var down: KinematicCollision3D = KinematicCollision3D.new()
		if not test_move(moved, Vector3.DOWN * (step_up + 0.02), down):
			continue
		if down.get_normal().y < cos(floor_max_angle):
			continue
		var landing: Vector3 = moved.origin + down.get_travel()
		var rise: float = landing.y - start.origin.y
		if rise < STEP_MIN_M or rise > step_up + 0.001:
			return
		var lift: Vector3 = Vector3(start.origin.x, landing.y + 0.01, start.origin.z)
		_start_climb(PackedVector3Array([start.origin, lift, landing + Vector3.UP * 0.01]), STEP_TIME_S, false, false)
		return


func nearest_machine_number() -> int:
	return CenterBuilding.nearest_index(global_position.x) + 1


## The nearest working envelope follows the machine's own lane datum and
## the hand of its pit. Reuse the measured bounds for each matching GLB.
func pinsetter_envelope() -> AABB:
	var envelope: AABB = _measure_envelope()
	var number: int = nearest_machine_number()
	if number % 2 == 0:
		envelope.position.x = -envelope.end.x
	envelope.position.x += CenterBuilding.center_for_index(number - 1)
	return envelope


func _measure_envelope() -> AABB:
	if _envelope.size != Vector3.ZERO:
		return _envelope
	var have: bool = false
	for id: StringName in ENVELOPE_IDS:
		if not ComponentRegistry.has_component(id) or ComponentRegistry.resolve(id).is_empty():
			continue
		var box: AABB = ComponentRegistry.world_aabb(id)
		if box.size == Vector3.ZERO:
			continue
		_envelope = box if not have else _envelope.merge(box)
		have = true
	if have:
		_envelope = _envelope.grow(ENVELOPE_MARGIN_M)
		_envelope.position.y += ENVELOPE_MARGIN_M
		_envelope.size.y -= 2.0 * ENVELOPE_MARGIN_M
	return _envelope


## True while the mechanic's body is inside pinsetter_envelope() (display only: nothing is
## blocked; the HUD warns while the machine is not isolated, GS-TS-47-902739-000 p.6-3).
func in_pinsetter_envelope() -> bool:
	if role != ROLE_MECHANIC:
		return false
	var envelope: AABB = pinsetter_envelope()
	if envelope.size == Vector3.ZERO:
		return false
	var body: AABB = AABB(global_position - Vector3(CAPSULE_RADIUS, 0.0, CAPSULE_RADIUS), Vector3(CAPSULE_RADIUS * 2.0, _height, CAPSULE_RADIUS * 2.0))
	return envelope.intersects(body)


func _on_settings_changed() -> void:
	if eye != null:
		eye.fov = Config.fov_deg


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
		if inspection != null:
			inspection.look(motion.relative * Config.mouse_sensitivity)
			return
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
