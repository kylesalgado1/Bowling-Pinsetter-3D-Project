class_name FaultProfiles
extends RefCounted
## Player-owned probabilities are percentages per opportunity. Only the
## configure boundary converts them to fractions. Built-in values are game
## difficulty choices. The simulator never edits Brunswick reference data.
const NAMES := ["Normal operation", "Beginner technician", "Intermediate technician",
	"Advanced technician", "High-fault stress testing", "Custom configuration"]
const SCOPES := ["01", "02", "03", "04", "01/02", "03/04"]
const PAIR_CODES := ["JAM", "BA"]
const VERSION := 1
const MAX_SEED := 2147483647
const CUSTOM := 5
const MODES := [&"center_operations", &"sandbox"]

var selected := -1
var profiles: Array[Dictionary] = []
var warning := ""


func _init() -> void:
	for index: int in NAMES.size():
		profiles.append(factory(index))


static func codes(scope: String) -> PackedStringArray:
	if scope.contains("/"):
		return PackedStringArray(PAIR_CODES)
	var list := PackedStringArray(["EJ", "EL", "J1", "J2", "P0"])
	for code: String in FaultEffects.supported_codes():
		if code.is_valid_int():
			list.append(code)
	return list


static func factory(index: int) -> Dictionary:
	var rows := {}
	for scope: String in SCOPES:
		var entries := {}
		for code: String in codes(scope):
			var rate := preset_percent(index, code)
			entries[code] = {"percent": rate, "enabled": rate > 0.0}
		rows[scope] = entries
	return {"index": index, "fixed_seed": false, "seed": 20261212,
		"cooldown": [30, 90, 60, 30, 10, 30][index], "auto_cycle": index in [1, 2, 3, 4],
		"wear_percent": {}, "rows": rows}


static func preset_percent(index: int, code: String) -> float:
	if index in [0, CUSTOM]:
		return 0.0
	# A station or shovel can see ten pins for one table stroke.
	if code in ["EJ", "EL"]:
		return [0.0, 0.25, 0.50, 1.0, 8.0][index]
	if NexgenCycle.is_load(code):
		return [0.0, 0.25, 0.75, 1.5, 12.0][index]
	if code in ["JAM", "P0", "75", "J1", "J2"]:
		return [0.0, 1.0, 2.0, 4.0, 20.0][index]
	if code == "BA":
		return [0.0, 0.0, 0.5, 2.0, 15.0][index]
	if NexgenCycle.is_interruption(code) or NexgenCycle.is_detector_test(code):
		return [0.0, 0.0, 1.0, 3.0, 15.0][index]
	return [0.0, 0.0, 0.25, 0.75, 7.5][index]


func current() -> Dictionary:
	return profiles[selected].duplicate(true) if selected >= 0 else {}


## Prefer an enabled individual lane. For pair-only practice feed the
## even lane's spare through that accelerator, preserving the player's ball.
func practice_lane() -> int:
	if selected >= 0:
		for scope: String in SCOPES:
			for entry: Dictionary in profiles[selected].rows[scope].values():
				if entry.enabled and entry.percent > 0:
					return int(scope.get_slice("/", 1)) if scope.contains("/") else int(scope)
	return 0


static func valid(profile: Variant) -> bool:
	if not profile is Dictionary or not profile.get("rows") is Dictionary:
		return false
	for key: String in ["auto_cycle", "fixed_seed"]:
		if not profile.get(key) is bool:
			return false
	for key: String in ["seed", "index", "cooldown"]:
		var value: Variant = profile.get(key)
		if not (value is float or value is int) or not is_finite(value) or value < 0 or value > MAX_SEED or value != int(value):
			return false
	if profile.index >= NAMES.size() or profile.cooldown > 3600 or profile.rows.size() != SCOPES.size():
		return false
	var wear: Variant = profile.get("wear_percent", {})
	if not wear is Dictionary:
		return false
	for key: Variant in wear:
		var amount: Variant = wear[key]
		if key not in ["01", "02", "03", "04"] or not (amount is int or amount is float) \
				or not is_finite(amount) or amount < 0.0 or amount > 100.0:
			return false
	for scope: String in SCOPES:
		var entries: Variant = profile.rows.get(scope)
		if not entries is Dictionary or entries.size() != codes(scope).size():
			return false
		for code: String in codes(scope):
			var row: Variant = entries.get(code)
			if not row is Dictionary or not row.get("enabled") is bool:
				return false
			var percent: Variant = row.get("percent")
			if not (percent is float or percent is int) or not is_finite(percent) or percent < 0 or percent > 100:
				return false
	return true


static func rates_for(profile: Dictionary, number: int) -> Dictionary:
	var scopes := ["%02d" % number]
	if number % 2 == 1:
		scopes.append("%02d/%02d" % [number, number + 1])
	var rates := {}
	for scope: String in scopes:
		for code: String in profile.rows[scope]:
			var entry: Dictionary = profile.rows[scope][code]
			if entry.enabled and entry.percent > 0:
				rates[code] = float(entry.percent) / 100.0
	return rates


func read_file(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var contents: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	warning = "Saved fault settings could not be read. Defaults are shown."
	if not contents is Dictionary or contents.get("version") != VERSION or not contents.get("profiles") is Array:
		return
	var choice: Variant = contents.get("selected")
	if not (choice is int or choice is float) or choice != int(choice) or choice < 0 or choice >= NAMES.size() or contents.profiles.size() != NAMES.size():
		return
	for i: int in NAMES.size():
		if not valid(contents.profiles[i]) or int(contents.profiles[i].index) != i:
			return
	for i: int in NAMES.size():
		profiles[i] = contents.profiles[i]
	selected = int(choice)
	warning = ""


## Commit only after a successful write and rename. Failed writes leave the
## active settings and last known good file unchanged.
func persist(path: String, draft: Dictionary) -> String:
	if not valid(draft):
		return "Check the percentages, seed and cooldown."
	var updated := profiles.duplicate(true)
	var index := int(draft.index)
	updated[index] = draft.duplicate(true)
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return "Cannot open the settings file for writing."
	var written := file.store_string(JSON.stringify({"version": VERSION, "selected": index, "profiles": updated}))
	file.flush()
	var error := file.get_error()
	file.close()
	if not written or error != OK or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		return "Could not save fault settings. Previous settings kept."
	selected = index
	profiles = updated
	warning = ""
	return ""
