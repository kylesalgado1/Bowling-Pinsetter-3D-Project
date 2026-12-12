extends Node
## Renders the mechanic's crawl routes (PlayerController crawl) in a window and saves PNGs for a
## human to look at; nothing is asserted (tests/game/test_procedure_reach.gd walks the same routes
## by input). Run from the repo root:
##
##   "$(godot/tools/setup.sh | tail -n1)" --path godot --resolution 1280x720 \
##     res://tools/capture_reach_routes.tscn -- <output dir>
##
## Views: down the lane at the masking unit; lying under it (crawl); in front of the machine with
## the Nexgen box's front cover on, then off (taken off with E), the CPU PCB under the dot and
## selected; from the rear ladder's platform toward the ball
## accelerator between the pair's machines (OM 47-902005-GBR p.31, Work Area 2); lying on the
## accelerator with the table height adjustment selected; lying on the distributor (p.34, Work Area
## 5) with the shark solenoid linkage selected. The mechanic is put at each view's start (physics on,
## crouched or lying down with the crouch and crawl inputs), as tools/capture_views.gd does.

const MAIN: String = "res://scenes/bowling_center/main.tscn"

var _out: String = ""
var _center: BowlingCenter = null
var _shots: int = 0


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else OS.get_user_data_dir().path_join("captures_reach")
	DirAccess.make_dir_recursive_absolute(_out)
	_run.call_deferred()


func _run() -> void:
	await _frames(2)
	ComponentRegistry.clear()
	_center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child(_center)
	await _frames(20)
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	var player: PlayerController = _center.services["player"] as PlayerController
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	_center.controls.operate(OperatorControls.STOP_RUN)
	player.set_role(PlayerController.ROLE_MECHANIC)
	var masking: AABB = ComponentRegistry.world_aabb(&"lane.masking_unit")
	var pcb: Vector3 = ComponentRegistry.world_aabb(&"nexgen.cpu_pcb").get_center()
	# 1. Down the lane at the masking unit (standing: it stops the body).
	await _pose(player, Vector3(0.3, 0.0, masking.end.z + 0.5), Vector3(0.3, 0.3, masking.position.z), &"stand")
	await _shot("r01_lane_at_masking")
	# 2. Lying under the masking unit, looking ahead at the front of the machine.
	await _pose(player, Vector3(0.3, 0.0, masking.end.z + 0.32), Vector3(0.3, 0.9, -17.3), &"prone")
	await _shot("r02_crawl_under_masking")
	await _pose(player, Vector3(0.3, 0.0, masking.position.z - 0.15), Vector3(0.3, 1.0, -17.3), &"prone")
	await _shot("r03_crawled_past_masking")
	# 3. In front of the machine (the reach test's spot: 0.38 m in front of the Nexgen box, x 0.05 m
	# right of its middle): the cover on, then taken off by hand (E, HandGrab) and laid on the lane,
	# the CPU PCB under the dot and selected.
	var cover: NexgenCover = NexgenCover.find(get_tree())
	var box: AABB = cover.mount_aabb()
	var front: Vector3 = Vector3(box.get_center().x + 0.05, 0.0, box.end.z + 0.38)
	await _pose(player, front, box.get_center(), &"crouch")
	await _shot("r04_front_of_machine_cover_on")
	await _press(&"interact")
	if not cover.carry_is_held():
		push_error("capture_reach_routes: the Nexgen cover was not taken off (%s)" % interaction.last_blocked_reason)
	player.set_look(PI / 2.0, -0.6)
	await _frames(5)
	await _press(&"interact")
	if cover.place != NexgenCover.Place.LOOSE:
		push_error("capture_reach_routes: the Nexgen cover was not laid down")
	await _pose(player, front, pcb, &"crouch")
	await _shot("r05_front_of_machine_cover_off")
	await _look_at_visible(player, interaction, &"nexgen.cpu_pcb")
	await _shot("r06_cpu_pcb_under_dot")
	interaction.select(&"nexgen.cpu_pcb")
	await _frames(5)
	await _shot("r06b_cpu_pcb_selected")
	interaction.select(&"")
	# 4. The rear ladder's platform, looking forward between the machines over the accelerator.
	var ladder: RearLadder = get_tree().get_first_node_in_group(RearLadder.GROUP) as RearLadder
	var top: Vector3 = ladder.top_center()
	var adjust: Vector3 = ComponentRegistry.world_aabb(&"table.height_adjustment").get_center()
	await _pose(player, Vector3(1.0, top.y, top.z + 0.08), Vector3(1.0, 0.6, -19.0), &"crouch")
	await _shot("r07_platform_toward_accelerator")
	# Lying down at the reach test's first slot spot, then crawled forward (move input) along the
	# accelerator's top to its second one.
	await _pose(player, Vector3(1.0, 0.52, -19.43), Vector3(1.0, 0.52, -10.0), &"prone")
	Input.action_press(&"move_forward")
	for i: int in 600:
		if player.global_position.z >= -19.1:
			break
		await get_tree().physics_frame
	Input.action_release(&"move_forward")
	await _seconds(0.3)
	var to_adjust: Vector3 = adjust - player.eye.global_position
	player.set_look(atan2(-to_adjust.x, -to_adjust.z), atan2(to_adjust.y, Vector2(to_adjust.x, to_adjust.z).length()))
	await _frames(8)
	await _shot("r08_prone_on_accelerator")
	await _look_at_visible(player, interaction, &"table.height_adjustment")
	interaction.select(&"table.height_adjustment")
	await _frames(5)
	await _shot("r09_height_adjustment_selected")
	interaction.select(&"")
	# 5. Lying on the distributor inside the stopped machine: the shark's solenoid linkage.
	var linkage: Vector3 = ComponentRegistry.world_aabb(&"shark.solenoid_linkage").get_center()
	await _pose(player, Vector3(0.25, 1.0, -19.38), linkage, &"prone")
	await _shot("r10_prone_on_distributor")
	await _look_at_visible(player, interaction, &"shark.solenoid_linkage")
	interaction.select(&"shark.solenoid_linkage")
	await _frames(5)
	await _shot("r11_linkage_selected")
	print("capture_reach_routes: %d images in %s" % [_shots, _out])
	get_tree().quit(0)


## Puts the mechanic at `feet` (physics on), in `posture` (stand, crouch with the crouch input, or
## prone: crouch, then the crawl toggle), and turns the view onto `target`.
func _pose(player: PlayerController, feet: Vector3, target: Vector3, posture: StringName) -> void:
	if posture == &"stand":
		Input.action_release(&"crouch")
	else:
		Input.action_press(&"crouch")
	player.global_position = feet + Vector3.UP * 0.03
	player.velocity = Vector3.ZERO
	await _seconds(0.5)
	if player.is_prone() != (posture == &"prone"):
		var refusal: String = player.toggle_crawl()
		if not refusal.is_empty():
			push_error("capture_reach_routes: cannot %s at %s: %s" % ["lie down" if posture == &"prone" else "get up", feet, refusal])
		await _seconds(0.6)
	var to: Vector3 = target - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await _frames(8)


func _look_at_visible(player: PlayerController, interaction: InteractionSystem, id: StringName) -> void:
	var point: Vector3 = MechanicAim.aim_point(interaction, player.eye.global_position, id)
	if point == Vector3.INF:
		push_error("capture_reach_routes: %s is not in view" % id)
		return
	var to: Vector3 = point - player.eye.global_position
	player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
	await _frames(8)
	print("capture_reach_routes: %s pick %.3f m from %s" % [id, MechanicAim.pick_distance(interaction, player.eye.global_position, id), player.global_position])


## The action pressed and released as an input event (as the player's key).
func _press(action: StringName) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await _frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(2)


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = _out.path_join("%s.png" % label)
	if image.save_png(path) == OK:
		_shots += 1
	else:
		push_error("capture_reach_routes: cannot write " + path)


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
