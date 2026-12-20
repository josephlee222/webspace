class_name SpacesModel
extends ScreenModel
## A server's spaces as cards (v0.4.0 R.29, mockup board 8): for the start
## page's "Spaces on <host>" row and the page that lists them all (from
## See all, or the site panel inside a space). Rows come from ServerSpaces:
## the list kept on this device shows at once, the server's fresh answer
## replaces it. Opening is the app's (open_requested).

signal open_requested(address: String)

## Fresh enough not to ask the server again (seconds).
const FRESH_S := 60.0

enum State { NONE, LOADING, READY, OFFLINE, FAILED }

## The server's origin ("https://host:port"); "" lists nothing.
var origin := ""
## The open space's path on it ("" when none): its card says so.
var here := ""
var state := State.NONE
## Fetches and keeps lists and pictures (the view's node: it can await).
var api: ServerSpaces

var _spaces: Array = []
var _loaded_at := -INF
var _asking := 0


## Shows `server`'s spaces: kept ones at once, then the server's answer
## (not again within FRESH_S unless `force`). `path` is the open space.
func load_from(server: String, path := "", force := false) -> void:
	server = ServerSpaces.origin_of(server)
	here = path
	if server == origin and not force and Time.get_ticks_msec() / 1000.0 - _loaded_at < FRESH_S:
		notify_changed()
		return
	if server != origin:
		origin = server
		_spaces = api.cached(origin) if api and origin != "" else []
	if origin == "" or api == null:
		state = State.NONE
		notify_changed()
		return
	state = State.LOADING
	notify_changed()
	_asking += 1
	var ask := _asking
	var from := origin
	var r: Dictionary = await api.list(from)
	if ask != _asking or from != origin:
		return  # another server was asked for meanwhile
	_spaces = r.spaces
	_loaded_at = Time.get_ticks_msec() / 1000.0
	state = State.FAILED if not r.ok else (State.OFFLINE if r.cached else State.READY)
	notify_changed()


## [{address, path, title, people, here, tint, thumbnail}] in the server's
## order (home first).
func rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s: Dictionary in _spaces:
		var address := origin + String(s.path)
		out.append({address = address, path = s.path, title = s.title if s.title != "" else String(s.path).trim_prefix("/"),
			people = int(s.players), here = s.path == here, tint = Places.tint(address), thumbnail = s.thumbnail})
	return out


func has_any() -> bool:
	return not _spaces.is_empty()


## The server's host, as the heading shows it.
func host() -> String:
	return Places.host_of(origin)


func title() -> String:
	return tr("Spaces on %s") % host()


## Everyone in the server's spaces now ("" when offline: the counts are old).
func summary() -> String:
	if state == State.OFFLINE:
		return tr("Offline · as last seen")
	var n := 0
	for s: Dictionary in _spaces:
		n += int(s.players)
	return tr_n("%d person here now", "%d people here now", n) % n if n > 0 else ""


## A card's count: "22 here", "nobody yet", or "You're here".
static func people_text(row: Dictionary) -> String:
	if row.get("here", false):
		return TranslationServer.translate("You're here")
	var n := int(row.people)
	return TranslationServer.translate("nobody yet") if n <= 0 else TranslationServer.translate("%d here") % n


## Calls `done(texture)` with a card's picture: fetched once from the
## server, then decoded on a worker thread (Places).
func load_picture(row: Dictionary, done: Callable) -> void:
	var file := ""
	if api and String(row.thumbnail) != "":
		file = await api.picture(origin, row.thumbnail)
	if not done.is_valid():
		return  # the card went meanwhile
	var places := Services.places
	if places and file != "":
		places.load_thumbnail(file, done)
	else:
		done.call(null)


func open(address: String) -> void:
	open_requested.emit(address)
