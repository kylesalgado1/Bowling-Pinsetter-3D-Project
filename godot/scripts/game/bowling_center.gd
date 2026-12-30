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
## - ChatClient (the full assistant's streaming answers) and AssistantActions (what they may show).
## - The interface (UiRoot) when it is part of the build.

signal center_ready()

const START_LEVEL: StringName = &"beginner"

var lane: BowlingLane = null
var services: Dictionary = {}
var session: GameSession = null
var saves: SaveService = null
var assistant: AssistantClient = null
var runner: AssistantCommandRunner = null
var chat: ChatClient = null
var actions: AssistantActions = null
var controls: OperatorControls = null
var graphics: GraphicsSettings = null
var telemetry: TelemetryRecorder = null
var telemetry_client: TelemetryClient = null
var _environment: Environment = null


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
	chat = ChatClient.new()
	chat.name = "ChatClient"
	add_child(chat)
	actions = AssistantActions.new()
	actions.name = "AssistantActions"
	add_child(actions)
	graphics = GraphicsSettings.new()
	graphics.name = "GraphicsSettings"
	add_child(graphics)
	graphics.start(_environment)
	telemetry = TelemetryRecorder.new()
	telemetry.name = "TelemetryRecorder"
	add_child(telemetry)
	telemetry_client = TelemetryClient.new()
	telemetry_client.name = "TelemetryClient"
	add_child(telemetry_client)
	telemetry_client.follow(telemetry, lane)
	telemetry.watch(lane)
	_add_interface()
	# Free Bowling until the player picks a mode in the menu.
	var refused: String = session.start(Config.game_mode, START_LEVEL, Config.rng_seed)
	if not refused.is_empty():
		push_error("BowlingCenter: the start session was refused: " + refused)
	center_ready.emit()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--resume-mechanic="):
			_resume_from_launcher.call_deferred(arg.trim_prefix("--resume-mechanic="))
			break
		if arg.begins_with("--practice-lane="):
			_start_practice.call_deferred(arg.trim_prefix("--practice-lane="))
			break


## Resume a checkpoint at the service aisle after updating the simulator.
## SaveService validates the slot and replays the original lane inputs.
func resume_mechanic(target: String) -> String:
	if not target.is_valid_int() or int(target) < 0 or int(target) >= SaveService.SLOT_COUNT:
		return "Choose a save slot from 0 to 9."
	var ui := UiRoot.find(get_tree())
	var menu := ui.panel("main_menu") as MainMenu if ui != null else null
	if menu == null:
		return "No main menu for mechanic launch."
	var error := saves.load_slot(int(target))
	if not error.is_empty():
		return error
	ui.close_all()
	menu.enter_service_aisle()
	return ""


func _resume_from_launcher(target: String) -> void:
	var error := resume_mechanic(target)
	if not error.is_empty():
		push_warning(error)
	else:
		print("Resumed mechanic slot %d (%s, %s)." % [int(target), session.mode, session.level])


## A launcher can request the same saved-profile session as the title button.
func _start_practice(target: String) -> void:
	var ui := UiRoot.find(get_tree())
	var menu := ui.panel("main_menu") as MainMenu if ui != null else null
	if menu == null or not target.is_valid_int():
		return
	var problem := menu.start_practice(int(target))
	if not problem.is_empty():
		push_warning(problem)


## The interface is added by name so the scene runs without it (headless service tests).
func _add_interface() -> void:
	var path: String = "res://scripts/ui/ui_root.gd"
	if not ResourceLoader.exists(path):
		return
	var script: Script = load(path) as Script
	var ui: Node = script.new() as Node
	ui.name = "UiRoot"
	add_child(ui)


## The picture's exposure. The fittings give the light (CenterLighting) and GraphicsSettings switches the effects.
func _add_lighting() -> void:
	var world: WorldEnvironment = WorldEnvironment.new()
	world.name = "WorldEnvironment"
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_COLOR
	_environment.background_color = Color("17181a")
	_environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	_environment.tonemap_exposure = 1.0
	world.environment = _environment
	add_child(world)
