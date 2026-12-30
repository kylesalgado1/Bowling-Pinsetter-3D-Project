class_name EventStream
extends RefCounted
## Turns the bytes of a server-sent event stream into events, however the network has cut them up.
##
## Bytes are kept until a whole event has arrived and only then read as text, so a letter that takes
## several bytes is never read in halves.

## An event larger than this is not one of ours.
const LIMIT: int = 1 << 20
const NEWLINE: int = 10

## Why the rest cannot be read, or "".
var problem: String = ""

var _bytes: PackedByteArray = PackedByteArray()
var _searched: int = 0


## The events that became complete with this part: [{"name": StringName, "data": Dictionary}].
func feed(part: PackedByteArray) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if not problem.is_empty():
		return events
	_bytes.append_array(part)
	var start: int = 0
	var at: int = _bytes.find(NEWLINE, _searched)
	while at >= 0:
		# An empty line ends an event. Some proxies end lines with CR LF.
		var after: int = at + 2 if at + 1 < _bytes.size() and _bytes[at + 1] == 13 else at + 1
		if after < _bytes.size() and _bytes[after] == NEWLINE:
			var event: Dictionary = _read(_bytes.slice(start, at).get_string_from_utf8())
			if not event.is_empty():
				events.append(event)
			start = after + 1
			at = _bytes.find(NEWLINE, start) if start < _bytes.size() else -1
		else:
			at = _bytes.find(NEWLINE, at + 1) if at + 1 < _bytes.size() else -1
	_bytes = _bytes.slice(start)
	# The empty line itself may be cut in two, so the last three bytes are looked at again.
	_searched = maxi(0, _bytes.size() - 3)
	if _bytes.size() > LIMIT:
		problem = "an event is too large"
	return events


func _read(block: String) -> Dictionary:
	var name: String = "message"
	var data: PackedStringArray = PackedStringArray()
	for raw: String in block.split("\n"):
		var line: String = raw.trim_suffix("\r")
		if line.begins_with("event:"):
			name = line.trim_prefix("event:").strip_edges()
		elif line.begins_with("data:"):
			data.append(line.trim_prefix("data:").trim_prefix(" "))
	if data.is_empty():
		return {}
	var json: JSON = JSON.new()
	if json.parse("\n".join(data)) != OK or not (json.data is Dictionary):
		problem = "an event is not valid JSON"
		return {}
	return {"name": StringName(name), "data": json.data}
