class_name CreatorServer
extends Node
## One server's creator API (server internal/creator, docs/hosting.md "Letting
## people make spaces"): sign-in with the person's key for that server,
## invites, spaces, upload by hash, draft builds, publish, rollback and
## editors. Requests run on HTTPRequest's own thread; each call is awaited and
## answers a Dictionary, as PeopleApi does:
##
##     {ok, status, error, message, body}
##
## `error` is the server's code ("conflict", "limit", "forbidden"...) or
## "network" when the server could not be reached. A call signs in first
## when it has no token, and once more when the server says the token is
## stale (401).

const PREFIX := "/api/create"
const WRITE_HEADER := "X-WSD-Create: 1"
## The token headers ("Bearer <token>").
const BEARER := "Bearer %s"
const AUTH_HEADER := "Authorization: %s"
const TIMEOUT_S := 20.0
## A draft build may take the server's whole build limit (60 s) and a wait
## for the build before it.
const BUILD_TIMEOUT_S := 150.0
## A token lasts an hour; sign in again a little before.
const TOKEN_MARGIN_S := 120.0

## "https://host" (or "http://127.0.0.1:port" for a local server).
var origin := ""
## The person's keys; tests give their own.
var identity: IdentityStore
## Tests answer here instead of the network: func(method, path, body) ->
## Dictionary (an answer, or {status, body} to build one).
var fake: Callable
var token := ""
var role := ""
var _token_until := 0.0


func _init(server_origin := "", keys: IdentityStore = null) -> void:
	origin = server_origin.trim_suffix("/")
	identity = keys
	name = "CreatorServer"


## The origin of an address ("https://host"), or "".
static func origin_of(address: String) -> String:
	return IdentityStore.origin_of(address)


## The host part of an origin, for people ("make.example.com").
static func host_of(server_origin: String) -> String:
	return server_origin.get_slice("://", 1)


## Signs in with the person's key for this server: a nonce, signed.
func sign_in() -> Dictionary:
	var key := identity.public_key_for(origin) if identity else ""
	var seed := identity.seed_for(origin) if identity else PackedByteArray()
	if key == "" or seed.is_empty() or not ClassDB.class_exists("WebspaceIdentity"):
		return _answer(0, "", "no_key")
	var c := await _send(HTTPClient.METHOD_POST, PREFIX + "/session", {key = key}, false)
	if not c.ok:
		return c
	var nonce := String((c.body as Dictionary).get("nonce", ""))
	var message := "webspace-create-v1\n%s\n%s" % [host_of(origin), nonce]
	var sig: String = ClassDB.class_call_static("WebspaceIdentity", "sign_text", seed, message)
	var v := await _send(HTTPClient.METHOD_POST, PREFIX + "/session/verify", {nonce = nonce, signature = sig}, false)
	if not v.ok:
		return v
	token = String((v.body as Dictionary).get("token", ""))
	role = String((v.body as Dictionary).get("role", ""))
	_token_until = Time.get_unix_time_from_system() + float((v.body as Dictionary).get("expires_in", 3600)) \
		- TOKEN_MARGIN_S
	return v


func signed_in() -> bool:
	return token != "" and Time.get_unix_time_from_system() < _token_until


## The key this server knows the person by.
func key() -> String:
	return identity.public_key_for(origin) if identity else ""


## {key, role, prefix, can_create, quota, spaces: [space]}.
func me() -> Dictionary:
	return await _call(HTTPClient.METHOD_GET, "/me")


func redeem(code: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/invite/redeem", {code = code})


## A new space at `path` ("/my-garden"): the space as the API shows it.
func create_space(path: String, title: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/spaces", {path = path, title = title})


func space(id: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_GET, "/spaces/" + id.uri_encode())


## files: [{path, sha256, size}] -> {missing: [sha256...], source}.
func put_files(id: String, files: Array) -> Dictionary:
	return await _call(HTTPClient.METHOD_PUT, "/spaces/%s/files" % id.uri_encode(), {files = files})


func put_blob(id: String, sha256: String, bytes: PackedByteArray) -> Dictionary:
	return await _call(HTTPClient.METHOD_PUT, "/spaces/%s/blobs/%s" % [id.uri_encode(), sha256], bytes)


## Builds the uploaded source into the draft: the report.
func draft(id: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/spaces/%s/draft" % id.uri_encode(), {}, BUILD_TIMEOUT_S)


## Makes the draft live; `base` is the live revision it was built from (0
## for none). A newer one published since answers "conflict".
func publish(id: String, base: int) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/spaces/%s/publish" % id.uri_encode(), {base = base})


func rollback(id: String, revision: int) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/spaces/%s/rollback" % id.uri_encode(), {revision = revision})


func set_editors(id: String, keys: Array) -> Dictionary:
	return await _call(HTTPClient.METHOD_PUT, "/spaces/%s/editors" % id.uri_encode(), {editors = keys})


## Who may remix the space (Contract.REMIX_WHO), and the name its credits show
## ("": none).
func set_remix(id: String, who: String, by: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_PUT, "/spaces/%s/remix" % id.uri_encode(), {who = who, name = by})


## Lets `who_key` remix the space, or not (Not now, or taking it back).
func answer_remix(id: String, who_key: String, allow: bool) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/spaces/%s/remix/answer" % id.uri_encode(), {key = who_key, allow = allow})


## The published space at `path` for a visitor: {path, title, by, revision, at,
## who}, and signed in also where they stand, {state, again}. "not_found" for
## a space nobody made in the app.
func remix_info(path: String, sign := true) -> Dictionary:
	var at := "/remix?path=" + path.uri_encode()
	return await _call(HTTPClient.METHOD_GET, at) if sign \
		else await _send(HTTPClient.METHOD_GET, PREFIX + at, null, false)


func ask_remix(path: String, by: String, message: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/remix/ask", {path = path, name = by, message = message})


func unask_remix(path: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_DELETE, "/remix/ask?path=" + path.uri_encode())


## The published source with its credits, for someone who may remix it: body
## is the zip's bytes.
func remix_zip(path: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_GET, "/remix/source.zip?path=" + path.uri_encode(), null, TIMEOUT_S, true)


## Puts `count` stand-in players in the draft's rooms (Try a round).
func set_stand_ins(id: String, count: int) -> Dictionary:
	return await _call(HTTPClient.METHOD_PUT, "/spaces/%s/stand_ins" % id.uri_encode(), {count = count})


func delete_space(id: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_DELETE, "/spaces/" + id.uri_encode())


## A source as a zip (the latest upload, or `revision`'s): body is the bytes.
func source_zip(id: String, revision := 0) -> Dictionary:
	var path := "/spaces/%s/source.zip" % id.uri_encode()
	if revision > 0:
		path += "?revision=%d" % revision
	return await _call(HTTPClient.METHOD_GET, path, null, TIMEOUT_S, true)


## Downloads of a draft carry the token (AssetDownloader.set_credential),
## for as long as the draft is open.
func authorization() -> String:
	return BEARER % token


func _call(method: HTTPClient.Method, path: String, body: Variant = null, timeout := TIMEOUT_S,
		raw := false) -> Dictionary:
	if not fake.is_valid() and not signed_in():
		var s := await sign_in()
		if not s.ok:
			return s
	var r := await _send(method, PREFIX + path, body, true, timeout, raw)
	if r.status == 401 and not fake.is_valid():
		token = ""
		var s := await sign_in()
		if not s.ok:
			return s
		r = await _send(method, PREFIX + path, body, true, timeout, raw)
	return r


func _send(method: HTTPClient.Method, path: String, body: Variant, authed: bool, timeout := TIMEOUT_S,
		raw := false) -> Dictionary:
	if fake.is_valid():
		var f: Dictionary = fake.call(method, path, body)
		if f.has("ok"):
			return f
		return _answer(int(f.get("status", 200)), JSON.stringify(f.get("body", {})))
	if origin == "":
		return _answer(0, "", "network")
	var req := Platform.http_request(timeout)
	add_child(req)
	var headers := PackedStringArray(["Accept: application/json"])
	if authed:
		headers.append(AUTH_HEADER % authorization())
	if method != HTTPClient.METHOD_GET:
		headers.append(WRITE_HEADER)
	var data := PackedByteArray()
	if body is PackedByteArray:
		headers.append("Content-Type: application/octet-stream")
		data = body
	elif body != null:
		headers.append("Content-Type: application/json")
		data = JSON.stringify(body).to_utf8_buffer()
	if req.request_raw(origin + path, headers, method, data) != OK:
		req.queue_free()
		return _answer(0, "", "network")
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS:
		return _answer(0, "", "network")
	var bytes: PackedByteArray = res[3]
	if raw and int(res[1]) >= 200 and int(res[1]) < 300:
		return {ok = true, status = int(res[1]), error = "", message = "", body = bytes}
	return _answer(int(res[1]), bytes.get_string_from_utf8())


static func _answer(status: int, text: String, error := "") -> Dictionary:
	return PeopleApi.answer(status, text, error)
