class_name LogicProbe
extends Node
## Asks the room's server for its logic as the server sees it (v0.2
## M10.15): private variables, every state and timer, and the latest
## events, from wsd's admin API (GET /admin/api/logic). wsd answers only
## on the server itself (a space on localhost) or with the [admin] token,
## so a visitor of someone else's space never sees the hidden parts.
##
## The token is typed into the debug menu and kept for this run only.

signal answered

const TIMEOUT_S := 3.0

## The admin token ("" for none). Never saved.
var token := ""
## The last answer: {status, running, state: {vars, players, states,
## timers}, events: [...]}; {} before one came.
var result := {}
## Why the last ask failed ("" when it worked).
var error := ""

var _http: HTTPRequest
var _busy := false


func _ready() -> void:
	_http = HTTPRequest.new()
	_http.name = "Http"
	_http.use_threads = true
	_http.timeout = TIMEOUT_S
	_http.body_size_limit = 512 * 1024
	add_child(_http)
	_http.request_completed.connect(_on_done)


## True when wsd would answer without a token: the space is on this machine.
static func is_local(origin: String) -> bool:
	if origin == "" or not ClassDB.class_exists("WebspaceUrl"):
		return false
	var u: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", origin)
	return String(u.get("host", "")) in ["localhost", "127.0.0.1", "::1", "[::1]"]


## Whether asking can work for a room at `origin`.
func can_ask(origin: String) -> bool:
	return origin != "" and (token != "" or is_local(origin))


## Asks for the logic of room `space` (path) instance `instance` at
## `origin` ("http://127.0.0.1:8080"). One question at a time.
func ask(origin: String, space: String, instance: int) -> void:
	if _busy or not can_ask(origin) or space == "" or instance <= 0:
		return
	var url := "%s/admin/api/logic?space=%s&instance=%d" % [origin, space.uri_encode(), instance]
	var headers := PackedStringArray()
	if token != "":
		headers.append("Authorization: Bearer " + token)
	if _http.request(url, headers) == OK:
		_busy = true


func forget() -> void:
	result = {}
	error = ""


func _on_done(status: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	if status != HTTPRequest.RESULT_SUCCESS:
		error = "no answer"
	elif code == 403:
		error = "the server wants its admin token"
	elif code != 200:
		error = "the server said %d" % code
	else:
		var data: Variant = JSON.parse_string(body.get_string_from_utf8())
		if data is Dictionary:
			result = data
			error = ""
		else:
			error = "not JSON"
	answered.emit()
