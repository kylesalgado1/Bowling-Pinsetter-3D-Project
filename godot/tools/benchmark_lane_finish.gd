extends Node
## Windowed check with --resolution 1280x720 res://tools/benchmark_lane_finish.tscn.
## A 1 mm sidestep moves the boards by less than 0.13 pixels here. Sample
## lane 1 between its markings, plus the end of a reflected pin light.

const PATCHES := {
	"far": Rect2i(619, 315, 42, 50),
	"mid": Rect2i(597, 388, 86, 50),
	"reflection": Rect2i(802, 323, 7, 9),
}


func _ready() -> void:
	if DisplayServer.get_name() == "headless" or get_window().size != Vector2i(1280, 720):
		push_error("Run the lane finish check in a 1280x720 window.")
		get_tree().quit(2)
		return
	var hall := preload("res://scenes/bowling_center/main.tscn").instantiate() as BowlingCenter
	add_child(hall)
	UiRoot.find(get_tree()).hide()
	hall.process_mode = Node.PROCESS_MODE_DISABLED
	CenterBuilding.find(get_tree()).set_pin_light(3, false)
	var rig: CameraRig = hall.services.camera
	var camera := rig.camera
	camera.make_current()
	camera.fov = 49.0
	camera.global_position = Vector3(0.0, 1.54, 5.0)
	camera.global_rotation = Vector3(deg_to_rad(-8.0), 0.0, 0.0)
	for i in 10:
		await RenderingServer.frame_post_draw
	var previous := get_viewport().get_texture().get_image()
	var jumps: Dictionary[String, PackedFloat32Array] = {}
	for label: String in PATCHES:
		jumps[label] = PackedFloat32Array()
	for step in 16:
		camera.global_position.x += 0.001
		await RenderingServer.frame_post_draw
		var frame := get_viewport().get_texture().get_image()
		for label: String in PATCHES:
			var patch: Rect2i = PATCHES[label]
			for y in range(patch.position.y, patch.end.y):
				for x in range(patch.position.x, patch.end.x):
					var change := frame.get_pixel(x, y).get_luminance() - previous.get_pixel(x, y).get_luminance()
					jumps[label].append(absf(change) * 255.0)
		previous = frame
	var passed := true
	for label: String in jumps:
		var values := jumps[label]
		values.sort()
		var p99 := values[values.size() * 99 / 100]
		print("Lane finish %s p99 brightness change (8-bit): %.2f" % [label, p99])
		passed = passed and p99 > 0.0 and p99 < 4.0
	get_tree().quit(0 if passed else 1)
