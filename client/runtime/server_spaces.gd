class_name ServerSpaces
extends Node
## A server's spaces (v0.4.0 R.29, mockup board 8): wsd's GET /api/spaces
## (each space's path, title, picture and how many people are in it now;
## the server leaves hidden and broken spaces out), kept on this device per
## server so the list still shows offline. Requests run on HTTPRequest's
## own thread and are awaited; parsing is a small JSON body.

const PATH := "/api/spaces"
const TIMEOUT_S := 10.0
## Bodies past these sizes are refused (a list, a picture).
const MAX_LIST_BYTES := 256 * 1024
const MAX_PICTURE_BYTES := 512 * 1024
## At most this many spaces are kept from one answer.
const MAX_SPACES := 48
const MAX_TITLE := 80

## Where lists and pictures are kept; "" = user://server_spaces (tests
## point it at their own folder).
static var cache_dir := ""

## Tests and the screen catalog answer here instead of the network, for
## every instance: func(url) -> PackedByteArray (empty: unreachable).
static var fake: Callable


## The spaces on `origin` ("https://host[:port]"), fresh when the server
## answers, else as last kept: {ok, cached, spaces: [{path, title,
## description, thumbnail, players, min_app, auth}]}.
func list(origin: String) -> Dictionary:
	var body := await _fetch(origin + PATH, MAX_LIST_BYTES)
	var spaces: Variant = parse(body)
	if spaces is Array:
		_write(_list_file(origin), body)
		return {ok = true, cached = false, spaces = spaces}
	var kept := cached(origin)
	return {ok = not kept.is_empty(), cached = true, spaces = kept}


## The list as last kept for `origin` ([] when none): no network.
func cached(origin: String) -> Array:
	var kept: Variant = parse(_read(_list_file(origin)))
	return kept if kept is Array else []


## A file on this device with the picture at `path` on `origin`, fetched
## the first time; "" when there is none or it can't be had.
func picture(origin: String, path: String) -> String:
	if not path.begins_with("/"):
		return ""
	var file := folder().path_join("pic-" + (origin + path).sha256_text().left(32))
	if FileAccess.file_exists(file):
		return file
	var bytes := await _fetch(origin + path, MAX_PICTURE_BYTES)
	if bytes.is_empty() or not _write(file, bytes):
		return ""
	return file


## The scheme, host and port of `address` ("https://host:8080/plaza#x" ->
## "https://host:8080"), or "" for anything that is not http(s).
static func origin_of(address: String) -> String:
	var a := address.strip_edges()
	var scheme := a.get_slice("://", 0).to_lower()
	if not a.contains("://") or scheme not in ["http", "https"]:
		return ""
	var rest := a.get_slice("://", 1)
	for cut in ["/", "?", "#"]:
		rest = rest.get_slice(cut, 0)
	return "" if rest == "" else "%s://%s" % [scheme, rest.to_lower()]


## The path of `address` on its server ("https://host/plaza#lobby" ->
## "/plaza"), "" when it is not an http(s) address.
static func path_of(address: String) -> String:
	if origin_of(address) == "":
		return ""
	var rest := address.strip_edges().get_slice("://", 1)
	rest = rest.get_slice("?", 0).get_slice("#", 0)
	return rest.substr(rest.find("/")) if rest.contains("/") else "/"


## The spaces in a GET /api/spaces body, cleaned (null when it is not one).
static func parse(bytes: PackedByteArray) -> Variant:
	if bytes.is_empty():
		return null
	var json := JSON.new()  # quietly: a proxy may answer with an HTML page
	if json.parse(bytes.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return null
	var raw: Variant = (json.data as Dictionary).get("spaces")
	if not raw is Array:
		return null
	var out: Array[Dictionary] = []
	for e: Variant in raw:
		if out.size() >= MAX_SPACES:
			break
		if not e is Dictionary or not str(e.get("path", "")).begins_with("/"):
			continue
		var path := str(e.path)
		var thumb := str(e.get("thumbnail", ""))
		out.append({
			path = path, title = str(e.get("title", "")).strip_edges().left(MAX_TITLE),
			description = str(e.get("description", "")).left(200),
			thumbnail = thumb if thumb.begins_with("/") and not thumb.begins_with("//") else "",  # this server's only
			players = maxi(int(e.get("players", 0)) if e.get("players") is float or e.get("players") is int else 0, 0),
			min_app = str(e.get("min_app", "")), auth = str(e.get("auth", "open")),
		})
	return out


static func folder() -> String:
	return cache_dir if cache_dir != "" else "user://server_spaces"


func _list_file(origin: String) -> String:
	return folder().path_join("list-" + origin.sha256_text().left(32) + ".json")


func _fetch(url: String, max_bytes: int) -> PackedByteArray:
	if fake.is_valid():
		return fake.call(url)
	var req := HTTPRequest.new()
	req.use_threads = true
	req.timeout = TIMEOUT_S
	req.body_size_limit = max_bytes
	add_child(req)
	if req.request(url, PackedStringArray(["Accept: application/json, image/*"])) != OK:
		req.queue_free()
		return PackedByteArray()
	var res: Array = await req.request_completed
	req.queue_free()
	if res[0] != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return PackedByteArray()
	return res[3]


static func _read(path: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(path) if FileAccess.file_exists(path) else PackedByteArray()


static func _write(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	return true
