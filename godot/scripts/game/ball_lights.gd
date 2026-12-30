class_name BallLights
extends Node3D
## Two small red lamps in the bottom right corner of every masking unit, close above the pins. A bowler reads from the approach what the lane
## waits for:
##
##   left lamp      the first throw
##   both lamps     the second throw
##   right lamp     the mechanic: the machine has stopped, is being repaired or is under test
##   no lamp        nothing, the lane is off
##
## The meaning is the owner's choice (2026-12-24) and the lamps are art direction, so all of it is
## gameplay_assumption. They only repeat what the machine and the score sheet already say
## (LanePairView asks due() every frame). No lamp has a collider or changes a machine.

enum Shown { OFF, FIRST_THROW, SECOND_THROW, MECHANIC }

const Surfaces = preload("res://scripts/game/surface_library.gd")
const RenderBudget = preload("res://scripts/game/render_budget.gd")
const GLASS: Shader = preload("res://shaders/ball_light.gdshader")
## The meshes are turned four times as large and hung at this scale, so a glass is 9 cm wide.
const SCALE: float = 0.26
## Half the distance between the lamps, the glass and its ring, and the plate that carries both.
const REACH_M: float = 0.30
const GLASS_M: float = 0.17
const RING_M: float = 0.205
const PLATE_M: float = 0.25
const PLATE_DEPTH_M: float = 0.03
const TURNS: int = 48
## The whole plate as it hangs on the panel.
const HUNG_M := Vector2((REACH_M + PLATE_M) * 2.0, PLATE_M * 2.0) * SCALE
## A bulb needs a moment to warm up and to go dark.
const FADE_S: float = 0.16

var _shown: Array[Shown] = []
## Left and right glass of each lane, one lane after the other, and how brightly each one burns.
var _glass: Array[MeshInstance3D] = []
var _level: PackedFloat32Array = PackedFloat32Array()


## What lane `number` shows now. A lane under repair stays the mechanic's while its power is cut for
## the work. The other lane of the pair loses the same power without a repair, so it is simply off.
## A padlock on the main switch with no repair on either lane means that somebody works on both.
static func due(lane: LaneController, number: int) -> Shown:
	var safety: SafetyState = lane.machine(number).safety
	var other: int = number + 1 if number % 2 == 1 else number - 1
	if lane.is_case_open(number) or safety.main_power_locked_out and not lane.is_case_open(other):
		return Shown.MECHANIC
	if safety.nexgen_power_off:
		return Shown.OFF
	var state: StringName = lane.machine_state(number)
	if safety.stopped_for_service() or MachineStatus.STOPPED.has(state) or state == MachineStatus.DIAGNOSTIC_STATE:
		return Shown.MECHANIC
	return Shown.SECOND_THROW if lane.throw_due(number) > 1 else Shown.FIRST_THROW


## Hangs a pair of lamps at each of these places, on a surface that faces the bowlers.
func build(places: Array[Vector3]) -> void:
	name = "BallLights"
	var housing: ArrayMesh = _housing()
	var glass: ArrayMesh = _lens()
	for place: Vector3 in places:
		var number: int = _shown.size() + 1
		_shown.append(Shown.OFF)
		_hang("Housing%02d" % number, housing, place)
		for side: float in [-1.0, 1.0]:
			_glass.append(_hang("%s%02d" % ["Left" if side < 0.0 else "Right", number], glass, place + Vector3(side * REACH_M, 0.0, PLATE_DEPTH_M) * SCALE))
			_level.append(0.0)
	set_process(false)


func show_on(number: int, what: Shown) -> void:
	if _shown[number - 1] == what:
		return
	_shown[number - 1] = what
	set_process(true)


func shown(number: int) -> Shown:
	return _shown[number - 1]


func left_lit(number: int) -> bool:
	return shown(number) in [Shown.FIRST_THROW, Shown.SECOND_THROW]


func right_lit(number: int) -> bool:
	return shown(number) in [Shown.SECOND_THROW, Shown.MECHANIC]


func _process(delta: float) -> void:
	var settled: bool = true
	for i: int in _glass.size():
		var number: int = i / 2 + 1
		var wanted: float = 1.0 if (left_lit(number) if i % 2 == 0 else right_lit(number)) else 0.0
		if _level[i] == wanted:
			continue
		_level[i] = move_toward(_level[i], wanted, delta / FADE_S)
		_glass[i].set_instance_shader_parameter(&"lit", _level[i])
		settled = settled and _level[i] == wanted
	set_process(not settled)


func _hang(part: String, mesh: Mesh, at: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = part
	node.mesh = mesh
	node.set_meta(RenderBudget.SIGNAL, true)
	add_child(node)
	node.position = at
	node.scale = Vector3.ONE * SCALE
	return node


## The plate with round ends and a turned ring for each lamp.
static func _housing() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var plate := SurfaceTool.new()
	plate.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rim: PackedVector2Array = [Vector2(PLATE_M - 0.012, PLATE_DEPTH_M), Vector2(PLATE_M, PLATE_DEPTH_M - 0.012), Vector2(PLATE_M, 0.0)]
	_sweep(plate, [Vector2(0.0, PLATE_DEPTH_M), rim[0]], REACH_M)
	_sweep(plate, [rim[0], rim[1]], REACH_M)
	_sweep(plate, [rim[1], rim[2]], REACH_M)
	plate.set_material(Surfaces.finish("enamel", Color("26282a"), 0.02, 0.0, 0.16, 0.35, true))
	plate.commit(mesh)
	var rings := SurfaceTool.new()
	rings.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		var middle := Vector3(side * REACH_M, 0.0, PLATE_DEPTH_M)
		_sweep(rings, [Vector2(GLASS_M - 0.006, 0.0), Vector2(GLASS_M, 0.026)], 0.0, middle)
		_sweep(rings, [Vector2(GLASS_M, 0.026), Vector2(GLASS_M + 0.012, 0.034), Vector2(RING_M - 0.010, 0.030), Vector2(RING_M, 0.018)], 0.0, middle)
		_sweep(rings, [Vector2(RING_M, 0.018), Vector2(RING_M, 0.0)], 0.0, middle)
	rings.set_material(Surfaces.finish("zinc", Color("c9c6bb"), 0.0, 0.0, 0.18, 0.25, true))
	rings.commit(mesh)
	return mesh


## A low dome in the middle and four moulded rings around it.
static func _lens() -> ArrayMesh:
	var made := SurfaceTool.new()
	made.begin(Mesh.PRIMITIVE_TRIANGLES)
	var eye: PackedVector2Array = PackedVector2Array()
	for i: int in 9:
		var r: float = 0.062 * float(i) / 8.0
		eye.append(Vector2(r, 0.026 - 2.6 * r * r))
	_sweep(made, eye)
	var step: float = (GLASS_M - 0.062) / 4.0
	for i: int in 4:
		var from: float = 0.062 + step * float(i)
		_sweep(made, [Vector2(from, 0.016), Vector2(from + step * 0.18, 0.022)])
		_sweep(made, [Vector2(from + step * 0.18, 0.022), Vector2(from + step * 0.6, 0.0205), Vector2(from + step, 0.016)])
	var glass := ShaderMaterial.new()
	glass.shader = GLASS
	glass.set_shader_parameter(&"radius", GLASS_M)
	made.set_material(glass)
	return made.commit()


## Sweeps a profile of (distance from the middle, height above the panel), listed from the inside out,
## around a circle, or around a slot whose two ends lie `reach` from its middle.
static func _sweep(tool: SurfaceTool, profile: PackedVector2Array, reach: float = 0.0, middle: Vector3 = Vector3.ZERO) -> void:
	var points: Array[Vector3] = []
	var normals: Array[Vector3] = []
	for turn: int in TURNS + 1:
		var angle: float = TAU * (float(turn) + 0.5) / float(TURNS)
		var out := Vector3(cos(angle), sin(angle), 0.0)
		for i: int in profile.size():
			var along: Vector2 = profile[mini(i + 1, profile.size() - 1)] - profile[maxi(i - 1, 0)]
			var end: float = signf(out.x) * reach if profile[i].x > 0.0 else 0.0
			points.append(middle + out * profile[i].x + Vector3(end, 0.0, profile[i].y))
			normals.append((out * -along.y + Vector3.BACK * along.x).normalized())
	for turn: int in TURNS:
		for i: int in profile.size() - 1:
			var a: int = turn * profile.size() + i
			var c: int = a + profile.size()
			for corner: int in [a, c + 1, a + 1, a, c, c + 1]:
				tool.set_normal(normals[corner])
				tool.add_vertex(points[corner])
