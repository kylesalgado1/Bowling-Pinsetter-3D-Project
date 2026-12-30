class_name FakeBackend
extends Node
## Test support: a small web server inside the test that stands in for the backend. It takes the questions
## and answers them with whatever the test sends, and it keeps what else it was asked for: pages of a
## manual, the past stops of a lane, deletions and its state of health.

var server: TCPServer = TCPServer.new()
var asked: Array[Dictionary] = []
var heads: PackedStringArray = PackedStringArray()
var health: Dictionary = {"status": "ok", "chat": {"provider": "ollama", "model": "qwen3:30b"}}
var health_calls: int = 0
## "document/page": what the library has of it. Any other page is answered with 404.
var pages: Dictionary[String, Dictionary] = {}
## False: nobody has put a manual into the library.
var manuals_loaded: bool = true
var pages_asked: PackedStringArray = PackedStringArray()
## The past stops of each lane, as the text it answers with. Any other lane is answered with 503.
var faults: Dictionary[int, String] = {}
var faults_asked: Array[int] = []
## The conversations it was told to delete, and what it answers then.
var deleted: PackedStringArray = PackedStringArray()
var delete_status: int = 204
var _open: Array[StreamPeerTCP] = []
var _texts: Array[PackedByteArray] = []
var _chat: StreamPeerTCP = null


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	server.listen(0, "127.0.0.1")


func url() -> String:
	return "http://127.0.0.1:%d" % server.get_local_port()


func _process(_delta: float) -> void:
	while server.is_connection_available():
		_open.append(server.take_connection())
		_texts.append(PackedByteArray())
	for i: int in range(_open.size() - 1, -1, -1):
		_open[i].poll()
		if _open[i].get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_open.remove_at(i)
			_texts.remove_at(i)
			continue
		var ready: int = _open[i].get_available_bytes()
		if ready > 0:
			_texts[i].append_array(_open[i].get_data(ready)[1])
			_take(i)


func _take(i: int) -> void:
	var text: String = _texts[i].get_string_from_utf8()
	var head: int = text.find("\r\n\r\n")
	if head < 0:
		return
	var length: int = 0
	for line: String in text.left(head).split("\r\n"):
		if line.to_lower().begins_with("content-length:"):
			length = int(line.get_slice(":", 1))
	if _texts[i].size() < text.left(head + 4).to_utf8_buffer().size() + length:
		return
	_texts[i] = PackedByteArray()
	var method: String = text.get_slice(" ", 0)
	var path: String = text.get_slice(" ", 1)
	if path == "/health":
		health_calls += 1
		_reply(_open[i], 200, JSON.stringify(health))
	elif path.begins_with("/api/v1/documents/"):
		var place: String = path.trim_prefix("/api/v1/documents/").replace("/pages/", "/")
		pages_asked.append(place)
		_reply(_open[i], 200 if pages.has(place) else 404, JSON.stringify(pages.get(place, {})), "" if manuals_loaded else "x-missing: manual\r\n")
	elif path.begins_with("/api/v1/lanes/") and path.contains("/faults"):
		var number: int = int(path.trim_prefix("/api/v1/lanes/").get_slice("/", 0))
		faults_asked.append(number)
		_reply(_open[i], 200 if faults.has(number) else 503, faults.get(number, "{}"))
	elif method == "DELETE":
		deleted.append(path.get_file())
		_reply(_open[i], delete_status, "" if delete_status == 204 else "{}")
	elif path == "/api/v1/chat/stream":
		heads.append(text.left(head))
		asked.append(JSON.parse_string(text.substr(head + 4)))
		_chat = _open[i]
	else:
		_reply(_open[i], 404, "{}")


func _reply(peer: StreamPeerTCP, status: int, body: String, more_head: String = "") -> void:
	var content: PackedByteArray = body.to_utf8_buffer()
	peer.put_data(("HTTP/1.1 %d X\r\nContent-Type: application/json\r\n%sContent-Length: %d\r\n\r\n" % [status, more_head, content.size()]).to_utf8_buffer() + content)


func refuse(status: int) -> void:
	_reply(_chat, status, "{}")


## The head of a stream without a length: it ends when the connection closes.
func start() -> void:
	_chat.put_data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n".to_utf8_buffer())


func send(event: String, data: Dictionary) -> void:
	_chat.put_data(("event: %s\ndata: %s\n\n" % [event, JSON.stringify(data)]).to_utf8_buffer())


func send_raw(text: String) -> void:
	_chat.put_data(text.to_utf8_buffer())


func hang_up() -> void:
	_chat.disconnect_from_host()


func is_gone() -> bool:
	_chat.poll()
	return _chat.get_status() != StreamPeerTCP.STATUS_CONNECTED
