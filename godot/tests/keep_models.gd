extends GutHookScript
## Keeps the models loaded while all test scripts run in one process.
## The machine stores the solids it cuts from a model for as long as the program runs. Without
## this, every new scene loads its models again and stores them once more. After about 90 scripts
## the engine had no room left for another shape.

var _models: Array[Resource] = []


func run() -> void:
	for file: String in ResourceLoader.list_directory("res://assets/models"):
		if file.ends_with(".glb"):
			_models.append(load("res://assets/models/" + file))
