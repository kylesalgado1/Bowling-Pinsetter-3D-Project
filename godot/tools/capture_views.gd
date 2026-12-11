extends Node
## Renders the real main scene in a window and saves PNGs of the views a player sees, for a human
## (or a reviewer) to look at: nothing here is asserted. Run from the repo root:
##
##   "$(godot/tools/setup.sh | tail -n1)" --path godot --resolution 1280x720 \
##     res://tools/capture_views.tscn -- <output dir>
##
## (A scene, not --script: autoloads are not visible to a --script SceneTree at compile time.)
##
## Views: the bowler on the approach, the ball rolling, the pins after the hit, a J1 stop, the
## mechanic at the machine with the part selected (neutral outline), the confirmed cause (red)
## after the inspect, the close-up, the exploded view, the verified repair (green), and every
## interface panel that exists (assistant, Nexgen, action menu, main menu), and the building.

const MAIN: String = "res://scenes/bowling_center/main.tscn"

var _out: String = ""
var _center: BowlingCenter = null
var _shots: int = 0


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else OS.get_user_data_dir().path_join("captures")
	DirAccess.make_dir_recursive_absolute(_out)
	_run.call_deferred()


func _run() -> void:
	await _frames(2)
	ComponentRegistry.clear()
	_center = (load(MAIN) as PackedScene).instantiate() as BowlingCenter
	add_child(_center)
	await _frames(20)
	await _shot("00_start")
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	await _frames(10)
	await _shot("01_bowler_view")
	var lane: LaneController = _center.lane.controller
	_center.lane.bowler.set_aim(-1.0)
	_center.lane.bowler.throw_ball(0.75)
	await _seconds(1.2)
	await _shot("02_ball_rolling")
	await _seconds(2.0)
	await _shot("03_pins_hit")
	await _wait(func() -> bool: return _center.lane.cycle.is_ready() and _center.lane.ball_return.on_rack, 40.0)
	lane.force_fault("J1", "foreign_object", 0)
	_center.lane.bowler.throw_ball(0.6)
	await _wait(func() -> bool: return lane.machine_state() == &"stopped_fault", 40.0)
	await _seconds(1.0)
	await _shot("04_stopped_J1")
	_toggle_panel("nexgen_panel")
	await _frames(5)
	await _shot("05_nexgen_panel")
	_toggle_panel("nexgen_panel")
	var player: PlayerController = _center.services["player"] as PlayerController
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var rig: CameraRig = _center.services["camera"] as CameraRig
	player.set_role(PlayerController.ROLE_MECHANIC)
	_look_from_walkway(player, &"table.swing_shaft")
	await _frames(10)
	await _shot("06_mechanic_view")
	# The neutral selection outline on a part with nothing in front of it (the Nexgen box).
	_look_from_walkway(player, &"nexgen.assembly", 1.6)
	interaction.select(&"nexgen.assembly")
	await _frames(5)
	await _shot("06b_selected_nexgen")
	_look_from_walkway(player, &"table.swing_shaft")
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	interaction.select(&"table.swing_shaft")
	await _frames(5)
	await _shot("07_selected_outline")
	interaction.perform(&"inspect")
	await _frames(5)
	await _shot("08_confirmed_red")
	rig.focus_on(&"table.swing_shaft")
	await _seconds(1.5)
	await _shot("09_close_up")
	var menu_ev: InputEventAction = InputEventAction.new()
	menu_ev.action = &"action_menu"
	menu_ev.pressed = true
	Input.parse_input_event(menu_ev)
	await _frames(5)
	await _shot("10_action_menu")
	if ui != null:
		ui.close_all()
	rig.release_focus()
	interaction.select(&"table.assembly")
	interaction.toggle_exploded_view()
	await _seconds(1.0)
	await _shot("11_exploded")
	interaction.toggle_exploded_view()
	interaction.select(&"table.swing_shaft")
	var cleared: InteractionResult = interaction.perform(&"clear_obstruction")
	print("capture_views: clear_obstruction allowed=%s validated=%s reason=%s" % [cleared.allowed, cleared.validated, cleared.reason])
	# The TS1 arm drops once the object is out; restart only after TS1 reports open.
	await _wait(func() -> bool: return lane.reported_switch(&"table.switch_ts1") == "open", 5.0)
	_center.controls.operate(OperatorControls.MECHANIC_STOP)
	if _center.controls.stop_run_at_run():
		_center.controls.set_stop_run(false)
	_center.controls.set_stop_run(true)
	await _seconds(0.5)
	await _shot("12_verified")
	_toggle_panel("assistant_panel")
	await _frames(5)
	await _shot("13_assistant_panel")
	var pause: InputEventAction = InputEventAction.new()
	pause.action = &"pause_menu"
	pause.pressed = true
	Input.parse_input_event(pause)
	await _frames(5)
	await _shot("14_main_menu")
	await _building_views()
	print("capture_views: %d images in %s" % [_shots, _out])
	get_tree().quit(0)


## The building (CenterBuilding): the hall from the concourse, from the right side, the service
## aisle and the machine room behind the four machines.
func _building_views() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	if ui != null:
		ui.close_all()
	if ui != null and ui.panel("assistant_panel") != null and bool(ui.panel("assistant_panel").get("expanded")):
		_toggle_panel("assistant_panel")
	var player: PlayerController = _center.services["player"] as PlayerController
	player.set_role(PlayerController.ROLE_MECHANIC)
	player.set_physics_process(false)
	var aisle_x: float = -1.76
	var aisle: ServiceAisle = get_tree().get_first_node_in_group(ServiceAisle.GROUP) as ServiceAisle
	if aisle != null:
		aisle_x = (aisle.outer_x + aisle.inner_x) * 0.5
	var views: Array[Array] = [
		["15_house_concourse", Vector3(3.0, 0.0, 13.3), 0.0, -0.12],
		["16_house_right_side", Vector3(7.5, 0.0, 9.0), deg_to_rad(28.0), -0.1],
		["17_service_aisle", Vector3(aisle_x, 0.0, 4.0), 0.0, -0.05],
		["18_machine_room", Vector3(7.2, -0.4318, -26.1), deg_to_rad(140.0), -0.02],
		["19_lane_end_masking", Vector3(0.0, 0.0, -2.0), 0.0, 0.05],
	]
	for view: Array in views:
		player.global_position = view[1] as Vector3
		player.set_look(float(view[2]), float(view[3]))
		await _frames(6)
		await _shot(str(view[0]))


## Puts the mechanic's view where the centre ray reaches `id` unobstructed (the same search as
## test_main_integration's _select_by_view), so the part's outline is in the picture.
func _look_from_walkway(player: PlayerController, id: StringName, first_distance: float = 1.0) -> void:
	var interaction: InteractionSystem = _center.services["interaction"] as InteractionSystem
	var target: Vector3 = ComponentRegistry.world_aabb(id).get_center()
	player.set_physics_process(false)
	for distance: float in [first_distance, 1.4, 1.0, 0.7]:
		for height: float in [0.4, 0.0, 0.8, -0.4]:
			for step: int in 8:
				var angle: float = TAU * float(step) / 8.0
				var eye: Vector3 = target + Vector3(sin(angle) * distance, height, cos(angle) * distance)
				player.global_position = eye - Vector3(0.0, PlayerController.EYE_HEIGHT, 0.0)
				var to: Vector3 = target - eye
				player.set_look(atan2(-to.x, -to.z), atan2(to.y, Vector2(to.x, to.z).length()))
				if interaction.pick(player.eye.global_position, -player.eye.global_basis.z).get("component_id", &"") == id:
					return


func _toggle_panel(panel_name: String) -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var node: Control = ui.panel(panel_name) if ui != null else null
	if node == null:
		return
	if node.has_method(&"toggle"):
		node.call(&"toggle")
	else:
		node.visible = not node.visible


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var lane: LaneController = _center.lane.controller if _center != null and _center.lane != null else null
	if lane != null:
		var highlight: HighlightService = _center.services.get("highlight") as HighlightService
		print("capture_views: %s state=%s code='%s' isolated=%s verification=%s case_open=%s shaft=%s" % [label, lane.machine_state(), lane.displayed_code(), lane.is_isolated(), lane.verification_status(), lane.is_case_open(), highlight.role_of(&"table.swing_shaft") if highlight != null else &"?"])
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = _out.path_join("%s.png" % label)
	if image.save_png(path) == OK:
		_shots += 1
	else:
		push_error("capture_views: cannot write " + path)


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


func _seconds(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _wait(condition: Callable, timeout_s: float) -> void:
	var waited: float = 0.0
	while not bool(condition.call()) and waited < timeout_s:
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
