extends GutTest
## The interface is drawn while the machines run, so its drawing must not make vertex buffers: each one
## makes the game wait for the graphics chip (see scripts/ui/ink.gd). These tests keep that rule.

const MAIN: PackedScene = preload("res://scenes/bowling_center/main.tscn")
## The plates a control may draw behind or around itself.
const PLATES: Dictionary[String, Array] = {
	"PanelContainer": [&"panel"], "Panel": [&"panel"], "Label": [&"normal"], "RichTextLabel": [&"normal", &"focus"],
	"ProgressBar": [&"background", &"fill"], "HSlider": [&"slider", &"grabber_area", &"grabber_area_highlight"],
	"Button": [&"normal", &"hover", &"pressed", &"disabled", &"focus"], "OptionButton": [&"normal", &"hover", &"pressed", &"disabled", &"focus"],
	"LineEdit": [&"normal", &"focus", &"read_only"], "TextEdit": [&"normal", &"focus", &"read_only"],
	"VScrollBar": [&"scroll", &"grabber", &"grabber_highlight", &"grabber_pressed"], "HScrollBar": [&"scroll", &"grabber", &"grabber_highlight", &"grabber_pressed"],
	"ScrollContainer": [&"panel", &"focus"],
}

var center: BowlingCenter = null


func before_each() -> void:
	ComponentRegistry.clear()
	Config.set_game_mode(Config.MODE_FREE_BOWLING)
	center = MAIN.instantiate() as BowlingCenter
	add_child_autofree(center)
	await wait_physics_frames(3)
	UiRoot.find(get_tree()).close_all()


func after_each() -> void:
	center = null
	await wait_physics_frames(1)
	ComponentRegistry.clear()


func test_no_script_draws_with_a_costly_call() -> void:
	var looked_at: int = 0
	var found: PackedStringArray = PackedStringArray()
	for path: String in _scripts("res://scripts"):
		if path.ends_with("/ink.gd"):
			continue
		looked_at += 1
		for line: String in FileAccess.get_file_as_string(path).split("\n"):
			for call_name: String in Ink.COSTLY:
				if line.contains(call_name) and (not call_name.begins_with(",") or line.contains("draw_rect(")):
					found.append("%s: %s" % [path.get_file(), line.strip_edges()])
	assert_eq(found, PackedStringArray(), "draw these with Ink instead")
	assert_gt(looked_at, 100)


func test_every_plate_of_the_interface_is_made_of_rectangles() -> void:
	var ui: UiRoot = UiRoot.find(get_tree())
	var checked: int = 0
	var flat: Dictionary[String, bool] = {}
	for node: Node in ui.find_children("*", "Control", true, false):
		var control: Control = node as Control
		for plate: StringName in PLATES.get(control.get_class(), []):
			checked += 1
			if control.get_theme_stylebox(plate) is StyleBoxFlat:
				flat["%s %s at %s" % [control.get_class(), plate, ui.get_path_to(control)]] = true
	assert_eq(flat.keys(), [], "these plates still use the engine's flat style box")
	assert_gt(checked, 500)


func test_the_guide_is_drawn_again_only_when_something_moved() -> void:
	assert_true(await wait_until(func() -> bool: return center.lane.bowler.can_throw(), 20.0, "the lane is ready"))
	var guide: ShotGuide = (UiRoot.find(get_tree()).panel("bowling_hud") as BowlingHud).guide
	await wait_process_frames(20)
	assert_true(guide.is_visible_in_tree())
	var drawn: Array[int] = [0]
	guide.draw.connect(func() -> void: drawn[0] += 1)
	await wait_process_frames(20)
	assert_eq(drawn[0], 0, "nothing moved")
	center.lane.bowler.set_aim(1.0)
	await wait_process_frames(3)
	assert_gt(drawn[0], 0, "the aim changed")


func test_a_sight_is_a_ring_that_is_open_on_four_sides() -> void:
	var picture: Image = Ink._picture(Vector3i(32, 20, 1)).get_image()
	var middle: Vector2 = Vector2.ONE * picture.get_width() * 0.5
	for quarter: int in 4:
		var open: Vector2 = middle + Vector2.from_angle(quarter * PI * 0.5) * 29.5
		var line: Vector2 = middle + Vector2.from_angle(quarter * PI * 0.5 + PI * 0.25) * 29.5
		assert_eq(picture.get_pixelv(Vector2i(open)).a, 0.0, "open at %d degrees" % (quarter * 90))
		assert_eq(picture.get_pixelv(Vector2i(line)).a, 1.0, "a line at %d degrees" % (quarter * 90 + 45))
	assert_eq(picture.get_pixelv(Vector2i(middle)).a, 0.0, "nothing covers the place itself")


func test_a_plate_keeps_words_clear_of_its_border_and_tells_its_owner_once() -> void:
	var box: InkBox = InkBox.new()
	box.border = [4, 0, 0, 1]
	assert_eq(box.get_margin(SIDE_LEFT), 4.0, "words keep clear of the border")
	assert_eq(box.get_margin(SIDE_TOP), 0.0)
	box.set_content_margin_all(9.0)
	box.border = [2, 2, 2, 2]
	assert_eq(box.get_margin(SIDE_LEFT), 9.0, "a margin that was set stays")
	var changes: Array[int] = [0]
	box.changed.connect(func() -> void: changes[0] += 1)
	box.bg_color = Color.RED
	box.bg_color = Color.RED
	assert_eq(changes[0], 1, "the owner is told once")


func _scripts(folder: String) -> PackedStringArray:
	var found: PackedStringArray = PackedStringArray()
	for file: String in DirAccess.get_files_at(folder):
		if file.ends_with(".gd"):
			found.append(folder.path_join(file))
	for inner: String in DirAccess.get_directories_at(folder):
		found.append_array(_scripts(folder.path_join(inner)))
	return found
