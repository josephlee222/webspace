class_name PeopleApi
extends Node
## The room server's people calls (server internal/moderation): roles,
## moderator actions and reports. Requests run on HTTPRequest's own thread;
## each call is awaited and answers a Dictionary:
##
##     {ok, status, error, message, body}
##
## `error` is the server's code ("forbidden", "rate_limited", ...) or
## "network" when the server could not be reached.

const ROLES := "/api/roles"
const MODERATE := "/api/moderate"
const REPORT := "/api/report"
const TIMEOUT_S := 15.0

## The server's origin ("https://host"), set when a room is joined.
var origin := ""
## Gives the room token (RoomConnection.get_session_token).
var token: Callable = func() -> String: return ""
## Tests answer here instead of the network: func(method, path, body) -> Dictionary.
var fake: Callable


## {owner: [keys], moderator: [keys]} as one key -> role map ({} on failure).
func roles() -> Dictionary:
	var r := await _call(HTTPClient.METHOD_GET, ROLES, {})
	var out := {}
	if r.ok and r.body is Dictionary:
		for role: String in ["moderator", "owner"]:  # owner wins
			for k: Variant in r.body.get(role, []):
				out[str(k)] = role
	return out


## action: "kick", "mute" or "unmute".
func moderate(action: String, key: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, MODERATE, {action = action, key = key})


func report(key: String, reason: String, note: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, REPORT, {key = key, reason = reason, note = note})


func _call(method: HTTPClient.Method, path: String, body: Dictionary) -> Dictionary:
	if fake.is_valid():
		return fake.call(method, path, body)
	if origin == "":
		return answer(0, "", "network")
	var req := Platform.http_request(TIMEOUT_S)
	add_child(req)
	var headers := PackedStringArray(["Accept: application/json"])
	var data := ""
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json")
		headers.append("Authorization: Bearer " + str(token.call()))
		data = JSON.stringify(body)
	if req.request(origin + path, headers, method, data) != OK:
		req.queue_free()
		return answer(0, "", "network")
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return answer(0, "", "network")
	var text: String = (res[3] as PackedByteArray).get_string_from_utf8()
	return answer(int(res[1]), text)


## What a call answers for an HTTP status and body.
static func answer(status: int, text: String, error := "") -> Dictionary:
	var json := JSON.new()  # quietly: a proxy may answer with an HTML page
	var body: Variant = json.data if text != "" and json.parse(text) == OK else null
	var ok := status >= 200 and status < 300
	if error == "" and not ok:
		error = str(body.get("error", "http_%d" % status)) if body is Dictionary else "http_%d" % status
	var message: String = str(body.get("message", "")) if body is Dictionary else ""
	return {ok = ok, status = status, error = error, message = message, body = body}
