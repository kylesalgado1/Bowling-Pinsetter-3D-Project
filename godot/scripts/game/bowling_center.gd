class_name BowlingCenter
extends Node3D
## The game's main scene (scenes/bowling_center/main.tscn): one lane of the centre with every
## Track 3 service next to it. Services find each other by group, so the order below only matters
## where one reads another in _ready (the player needs its lane; the camera follows the player).
##
## - BowlingLane: lane, pinsetter, pins, ball, sensors, cycle, bowler and the LaneController.
## - InteractionServices: highlights, camera rig, player, interaction system, component state
##   view, exploded view, demonstrations.
## - OperatorControls: STOP/RUN, the rear mechanic's stop switch and RESET as world controls.
## - GameSession (modes and levels), SaveService (slots, F5/F8).
## - AssistantClient (backend or Godot's offline assistant) and AssistantCommandRunner.
## - The interface (UiRoot) when it is part of the build.

signal center_ready()

const START_LEVEL: StringName = &"beginner"

var lane: BowlingLane = null
var services: Dictionary = {}
var session: GameSession = null
var saves: SaveService = null
var assistant: AssistantClient = null
var runner: AssistantCommandRunner = null
var controls: OperatorControls = null


func _ready() -> void:
	_add_lighting()
	lane = BowlingLane.new()
	lane.name = "BowlingLane"
	add_child(lane)
	services = InteractionServices.install(self, lane)
	controls = OperatorControls.new()
	controls.name = "OperatorControls"
	add_child(controls)
	session = GameSession.new()
	session.name = "GameSession"
	add_child(session)
	saves = SaveService.new()
	saves.name = "SaveService"
	add_child(saves)
	assistant = AssistantClient.new()
	assistant.name = "AssistantClient"
	add_child(assistant)
	runner = AssistantCommandRunner.new()
	runner.name = "AssistantCommandRunner"
	add_child(runner)
	_add_interface()
	# Free Bowling until the player picks a mode in the menu.
	var refused: String = session.start(Config.game_mode, START_LEVEL, Config.rng_seed)
	if not refused.is_empty():
		push_error("BowlingCenter: the start session was refused: " + refused)
	center_ready.emit()


## The interface is added by name so the scene runs without it (headless service tests).
func _add_interface() -> void:
	var path: String = "res://scripts/ui/ui_root.gd"
	if not ResourceLoader.exists(path):
		return
	var script: Script = load(path) as Script
	var ui: Node = script.new() as Node
	ui.name = "UiRoot"
	add_child(ui)


## A plain, even light over the lane and the machine (no baked lighting; gameplay look only).
func _add_lighting() -> void:
	var environment: WorldEnvironment = WorldEnvironment.new()
	environment.name = "WorldEnvironment"
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.05, 0.07)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.55, 0.6)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.environment = env
	add_child(environment)
	var sun: DirectionalLight3D = DirectionalLight3D.new()
	sun.name = "KeyLight"
	sun.rotation_degrees = Vector3(-55.0, 20.0, 0.0)
	# A fill light: the building's ceiling would shadow the whole hall (CenterBuilding has the lamps).
	sun.light_energy = 0.35
	sun.shadow_enabled = false
	add_child(sun)
	# Lane lights along the lane and one over the machine for the mechanic.
	for z: float in [2.0, -4.0, -10.0, -14.5, -20.0]:
		var lamp: OmniLight3D = OmniLight3D.new()
		lamp.name = "LaneLight_%d" % int(absf(z))
		lamp.position = Vector3(0.0, 3.0, z)
		lamp.omni_range = 9.0
		lamp.light_energy = 1.2
		add_child(lamp)
