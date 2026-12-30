extends GutTest
## Public mechanic view. Exercise the actual HUD and the material owner
## together, including a jam whose displayed code outlives its obstruction.
var hall: BowlingCenter
var lane: LaneController
var hud: MechanicHud
var service: HighlightService
var player: PlayerController


func before_each() -> void:
	ComponentRegistry.clear()
	hall = (load("res://scenes/bowling_center/main.tscn") as PackedScene).instantiate()
	add_child_autofree(hall)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()
	lane = hall.lane.controller
	player = PlayerController.find(get_tree())
	service = HighlightService.find(get_tree())
	hud = UiRoot.find(get_tree()).panel("mechanic_hud")
	assert_eq(hall.session.start(Config.MODE_SANDBOX, &"beginner", 234), "")
	lane.clock_running = false
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")


func after_each() -> void:
	await wait_physics_frames(1)
	ComponentRegistry.clear()
	Config.set_assistance_level(&"beginner")
	Config.set_game_mode(Config.MODE_FREE_BOWLING)


func test_a_physical_cause_is_outlined_only_during_the_fault() -> void:
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	var pins := hall.lane.deck.shark_pins()
	assert_eq(pins.size(), 2)
	var mesh := pins[0].find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var original := StandardMaterial3D.new()
	mesh.material_overlay = original
	await wait_physics_frames(18)
	assert_same(mesh.material_overlay, original, "no hint before detection")
	lane.advance_clock(5.0)
	await wait_physics_frames(18)
	assert_eq(lane.displayed_code(), "EL")
	assert_same(mesh.material_overlay, service.material_for(&"suspected"))
	var marks := hud.get_node_or_null("MachineMarkers")
	assert_not_null(marks)
	if marks == null:
		return
	assert_eq(marks.get("targets").size(), 2)
	assert_true(lane.confirmed_root_cause().is_empty())
	assert_eq(hall.session.set_level(&"expert"), "")
	await wait_physics_frames(16)
	assert_eq(marks.get("targets").size(), 0)
	assert_same(mesh.material_overlay, original)
	assert_eq(hall.session.set_level(&"intermediate"), "")
	await wait_physics_frames(16)
	assert_eq(marks.get("targets").size(), 2)
	assert_eq(player.set_role(PlayerController.ROLE_BOWLER), "")
	await wait_physics_frames(4)
	assert_same(mesh.material_overlay, original)
	assert_true(marks.get("targets").is_empty())
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	await wait_physics_frames(18)
	assert_same(mesh.material_overlay, service.material_for(&"suspected"))
	assert_eq(hall.session.start(Config.MODE_FREE_BOWLING, &"beginner", 93), "")
	await wait_physics_frames(16)
	assert_same(mesh.material_overlay, original)
	assert_true(marks.get("targets").is_empty())


func test_multiple_lane_markers_do_not_confirm_causes_or_replace_selection() -> void:
	assert_true(lane.inject_variant("EL", "pin_jam_at_shark_guides"))
	assert_true(lane.second_pair.inject_incident(1, "EL", "shark_jam", 1))
	lane.advance_clock(5.0)
	await wait_physics_frames(18)
	var marks := hud.get_node_or_null("MachineMarkers")
	assert_not_null(marks)
	if marks == null:
		return
	var locations: Array = marks.get("targets")
	assert_eq(locations.size(), 4)
	for target: Dictionary in locations:
		assert_eq(target.code, "EL")
		assert_true(target.number in [1, 4])
		assert_true(lane.machine_view(target.number).deck.shark_pins().has(target.node))
		assert_false(target.confirmed)
	assert_eq(InteractionSystem.find(get_tree()).selected_id, &"")


func test_interrupted_sweep_restores_the_players_selection_when_markers_hide() -> void:
	assert_eq(hall.session.start(Config.MODE_MECHANIC_TRAINING, &"beginner", 154, "90"), "")
	assert_eq(player.set_role(PlayerController.ROLE_MECHANIC), "")
	lane.machine_input(1, &"ball_detected")
	await wait_physics_frames(16)
	assert_eq(lane.displayed_code(), "90")
	# The board is a moving body (docs/RIGID_MACHINE.md). The link carries the visible
	# steel, and the imported mesh is only its reference. Check what the player sees.
	var board := ComponentRegistry.meshes_of(MachineCodeVisuals.BOARD)
	assert_false(board.is_empty())
	for mesh: MeshInstance3D in board:
		assert_true(mesh.is_visible_in_tree() and mesh.layers != 0, "%s is drawn" % mesh.name)
	_assert_overlay(board, service.material_for(&"suspected"))
	var interaction := InteractionSystem.find(get_tree())
	assert_true(interaction.select(MachineCodeVisuals.BOARD))
	_assert_overlay(board, service.material_for(&"selected"))
	assert_eq(hall.session.set_level(&"expert"), "")
	await wait_physics_frames(16)
	_assert_overlay(board, service.material_for(&"selected"))
	assert_eq(interaction.selected_id, MachineCodeVisuals.BOARD)
	interaction.select(&"")
	for mesh: MeshInstance3D in board:
		assert_null(mesh.material_overlay, String(mesh.name))


func _assert_overlay(meshes: Array[MeshInstance3D], material: Material) -> void:
	for mesh: MeshInstance3D in meshes:
		assert_same(mesh.material_overlay, material, String(mesh.name))


func test_switch_cues_follow_what_the_player_has_measured() -> void:
	assert_true(lane.inject_variant("J1", "ts1_wiring_shorted"))
	await wait_physics_frames(16)
	var marks := hud.get_node("MachineMarkers")
	assert_eq(marks.get("targets").size(), 2)
	assert_eq(service.role_of(&"wiring.switch_ts1"), &"suspected")
	assert_true(lane.interact(&"table.switch_ts1", &"measure", &"ohmmeter").allowed)
	await wait_physics_frames(16)
	assert_eq(marks.get("targets").size(), 1)
	assert_eq(service.role_of(&"table.switch_ts1"), &"")
	assert_true(lane.interact(&"wiring.switch_ts1", &"measure", &"ohmmeter").allowed)
	await wait_physics_frames(16)
	assert_eq(service.role_of(&"wiring.switch_ts1"), &"confirmed")
	assert_eq(hall.session.set_level(&"expert"), "")
	await wait_physics_frames(16)
	var locations: Array = marks.get("targets")
	assert_eq(locations.size(), 1)
	if not locations.is_empty():
		assert_true(locations[0].confirmed)
		assert_eq(locations[0].id, &"wiring.switch_ts1")
