class_name Handover
extends Node
## Being the same person in a browser as in the app on one server (docs/identity.md,
## "In a browser"). Both sides are here:
##
## - A browser asks the server for a code (ask()) and shows `link` as a QR code.
##   Codes last two minutes; a new one replaces it while somebody may still be
##   looking (RENEWALS times).
## - The app opens such a link (link_of()), asks its owner, and answers with
##   give(): the key for that server only, sealed so that only that browser can
##   open it.

## The code changed: asked for, shown, or over (`state`).
signal changed
## The app answered: {seed, name, avatar}.
signal received(who: Dictionary)

enum State { OFF, ASKING, SHOWN, OVER, FAILED }

const API := "/api/handover"
const LINK_PATH := "/_link/"
const POLL_S := 2.0
const TIMEOUT_S := 15.0
const RENEWALS := 5
const KEY_BYTES := 32
const ID_CHARS := 22  # 16 bytes in base64url
const FORMAT := "webspace-handover/1"

var state := State.OFF
## The address the QR code holds ("https://host/_link/<code>") while SHOWN.
var link := ""
## Tests answer here instead of the network: func(method, url, body, word) ->
## Dictionary like PeopleApi's.
static var fake: Callable
var poll_s := POLL_S

var _origin := ""
var _secret := PackedByteArray()
var _id := ""
var _word := ""
var _until_ms := 0
var _renewals := 0
var _round := 0  # which ask() an answer from the network belongs to


# --- the browser ---------------------------------------------------------------

## Shows a code for the person's app to answer, for `origin`.
func ask(origin: String) -> void:
	_origin = origin
	_renewals = RENEWALS
	_renew()


## Nobody needs a code any more.
func stop() -> void:
	_round += 1
	_secret = PackedByteArray()
	_set_state(State.OFF)


func _renew() -> void:
	_round += 1
	var mine := _round
	_set_state(State.ASKING)
	_secret = Crypto.new().generate_random_bytes(KEY_BYTES)
	var r := await _call(HTTPClient.METHOD_POST, _origin + API)
	if mine != _round:
		return
	if not r.ok or not r.body is Dictionary or str(r.body.get("id", "")).length() != ID_CHARS:
		_set_state(State.FAILED)
		return
	_id = str(r.body.id)
	_word = str(r.body.get("read", ""))
	_until_ms = Time.get_ticks_msec() + int(float(r.body.get("expires_in", 0)) * 1000.0)
	var public: PackedByteArray = ClassDB.class_call_static("WebspaceIdentity", "handover_key", _secret)
	link = _origin + LINK_PATH + _id + to_url64(public)
	_set_state(State.SHOWN)
	_wait(mine)


func _wait(mine: int) -> void:
	while mine == _round:
		await get_tree().create_timer(poll_s).timeout
		if mine != _round:
			return
		var r := await _call(HTTPClient.METHOD_GET, _origin + API + "/" + _id, "", _word)
		if mine != _round:
			return
		if r.status == 200 and r.body is Dictionary:
			_open(str(r.body.get("message", "")))
			return
		if r.error == "gone" or Time.get_ticks_msec() >= _until_ms:
			_renewals -= 1
			if _renewals > 0:
				_renew()
			else:
				_round += 1
				_set_state(State.OVER)
			return


func _open(message: String) -> void:
	var bytes: PackedByteArray = ClassDB.class_call_static("WebspaceIdentity", "open_handover", from_url64(message),
		_secret, _origin)
	var who := read(bytes)
	stop()
	if who.is_empty():
		_set_state(State.FAILED)
	else:
		received.emit(who)


func _set_state(s: State) -> void:
	state = s
	if s != State.SHOWN:
		link = ""
	changed.emit()


## {seed, name, avatar} from an opened message, or {}.
static func read(bytes: PackedByteArray) -> Dictionary:
	var json := JSON.new()
	if bytes.is_empty() or json.parse(bytes.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {}
	var d: Dictionary = json.data
	var key := Marshalls.base64_to_raw(str(d.get("seed", "")))
	if d.get("format") != FORMAT or key.size() != IdentityStore.SEED_BYTES:
		return {}
	return {seed = key, name = str(d.get("name", "")), avatar = str(d.get("avatar", ""))}


# --- the app ---------------------------------------------------------------------

## {origin, id, key} of a code's link (webspace://host/_link/<code>, or its https
## form), or {}.
static func link_of(address: String) -> Dictionary:
	var a := address.strip_edges()
	var at := a.find(LINK_PATH)
	if at < 0 or not a.contains("://") or a.left(at).get_slice("://", 1).contains("/"):
		return {}  # only at the server's root
	var origin := IdentityStore.origin_of(a.left(at) + "/")
	var code := a.substr(at + LINK_PATH.length()).get_slice("?", 0).get_slice("#", 0)
	var key := from_url64(code.substr(ID_CHARS))
	if origin == "" or key.size() != KEY_BYTES or from_url64(code.left(ID_CHARS)).size() != 16:
		return {}
	return {origin = origin, id = code.left(ID_CHARS), key = key}


## Answers a code with who to be there: "" when the browser can have it, else
## "used", "gone" or "network".
func give(to: Dictionary, key: PackedByteArray, display_name: String, avatar: String) -> String:
	var payload := JSON.stringify({format = FORMAT, seed = Marshalls.raw_to_base64(key), name = display_name,
		avatar = avatar}).to_utf8_buffer()
	var sealed: PackedByteArray = ClassDB.class_call_static("WebspaceIdentity", "seal_handover", payload, to.key,
		to.origin, Crypto.new().generate_random_bytes(KEY_BYTES + 24))
	if sealed.is_empty():
		return "gone"
	var r := await _call(HTTPClient.METHOD_PUT, "%s%s/%s" % [to.origin, API, to.id],
		JSON.stringify({message = to_url64(sealed)}))
	if r.ok:
		return ""
	return r.error if r.error in ["used", "gone"] else "network"


# --- plumbing --------------------------------------------------------------------

func _call(method: HTTPClient.Method, url: String, body := "", word := "") -> Dictionary:
	if fake.is_valid():
		return fake.call(method, url, body, word)
	var headers := PackedStringArray(["Accept: application/json"])
	if body != "":
		headers.append("Content-Type: application/json")
	if word != "":
		headers.append("Authorization: Bearer " + word)
	var req := Platform.http_request(TIMEOUT_S)
	add_child(req)
	if req.request(url, headers, method, body) != OK:
		req.queue_free()
		return PeopleApi.answer(0, "", "network")
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return PeopleApi.answer(0, "", "network")
	return PeopleApi.answer(int(res[1]), (res[3] as PackedByteArray).get_string_from_utf8())


static func to_url64(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes).replace("+", "-").replace("/", "_").trim_suffix("=").trim_suffix("=")


## Empty when `text` isn't base64url.
static func from_url64(text: String) -> PackedByteArray:
	for c in text:
		if not (c == "-" or c == "_" or (c >= "0" and c <= "9") or (c >= "A" and c <= "Z") or (c >= "a" and c <= "z")):
			return PackedByteArray()
	if text.length() % 4 == 1:
		return PackedByteArray()
	var padded := text.replace("-", "+").replace("_", "/") + "=".repeat((4 - text.length() % 4) % 4)
	return Marshalls.base64_to_raw(padded) if text != "" else PackedByteArray()
