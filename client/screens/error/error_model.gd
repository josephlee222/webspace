class_name ErrorModel
extends ScreenModel
## Why a space can't open and what the error page offers (plan M6.16; a
## Screen since S4). Texts come from ErrorCatalog. Kinds marked retry
## (network, download) try again by themselves: a cheap probe of the server
## (default: an HTTP HEAD on a worker thread) runs with back-off, and the
## space re-opens once the server answers. The screen calls tick() each
## frame while it shows.

## Buttons the page can't run itself (AppNavigation answers them).
signal home_requested
signal settings_requested(section: String)
signal edit_address_requested(address: String)
## The page should go (the old space is still there, or Edit address).
signal dismissed
## A line to show for a moment ("Details copied").
signal note(text: String)

## Seconds between automatic retries; the last one repeats.
const BACKOFF: PackedFloat32Array = [2.0, 4.0, 8.0, 15.0, 30.0]

## func(address: String, done: Callable) -> void; calls done(reachable: bool).
var probe: Callable
## func() -> PackedStringArray: addresses a mistyped one may have meant.
var candidates: Callable = _known_addresses
## ErrorCatalog.describe() of the shown problem ({} for none).
var info: Dictionary = {}
var address := ""
## Waiting to try again (the countdown shows).
var retrying := false
## Seconds until the next try.
var wait := 0.0
## A probe is out ("Checking…").
var probing := false

var _attempt := 0
var _runtime_override: Object


## Shows `kind` for `url` (SpaceRuntime.failed).
func show_problem(kind: String, message: String, url: String) -> void:
	address = url
	var context := {}
	if kind == "not_found":
		context.suggestion = ErrorCatalog.closest(url, candidates.call())
	info = ErrorCatalog.describe(kind, url, message, context)
	_attempt = 0
	probing = false
	_schedule_retry()
	notify_changed()
	flush()


## The page closed: no more retries.
func stop() -> void:
	retrying = false
	probing = false


## The runtime the buttons act on (Services, or a test's).
func runtime() -> Object:
	if _runtime_override:
		return _runtime_override
	return Services.find(Services.RUNTIME)


func use_runtime(rt: Object) -> void:
	_runtime_override = rt


## Runs a button's action (ErrorCatalog.ACTIONS ids).
func run(id: String) -> void:
	var rt := runtime()
	match id:
		"retry", "resume":
			_reopen(address)
		"try_https":
			var rest := address.get_slice("://", 1) if "://" in address else address
			_reopen("https://" + rest)
		"open_suggestion":
			if info.get("suggestion", "") != "":
				_reopen(info.suggestion)
		"back":
			if rt and rt.history and rt.history.can_back():
				rt.back()
			elif rt and rt.current_root:
				dismissed.emit()  # the old space is still there
			else:
				home_requested.emit()
		"start_page":
			dismissed.emit()
			home_requested.emit()
		"storage_settings":
			settings_requested.emit("storage")
		"edit_address":
			dismissed.emit()
			edit_address_requested.emit(address)
		"update":
			OS.shell_open(ErrorCatalog.UPDATE_URL)
		"copy_details":
			DisplayServer.clipboard_set(info.get("details", ""))
			note.emit("Details copied")


## Counts down to the next try; probes when it reaches zero.
func tick(delta: float) -> void:
	if not retrying or probing:
		return
	wait -= delta
	if wait > 0.0:
		notify_changed()
		return
	probing = true
	notify_changed()
	var asked := address
	(probe if probe.is_valid() else _http_probe).call(address, func(ok: bool) -> void:
		if asked != address or not probing:
			return
		probing = false
		if ok:
			_reopen(address)
		else:
			_attempt += 1
			_schedule_retry()
		notify_changed())


## "Trying again in 4 s", "Checking…" or "" (no retry).
func retry_text() -> String:
	if not retrying:
		return ""
	return tr("Checking…") if probing else tr("Trying again in %d s") % ceili(maxf(wait, 0.0))


func _schedule_retry() -> void:
	retrying = info.get("retry", false) and address != ""
	if retrying:
		wait = BACKOFF[mini(_attempt, BACKOFF.size() - 1)]


func _reopen(to: String) -> void:
	var rt := runtime()
	if rt and to != "":
		rt.open(to)


## Asks the server's origin for anything at all: any HTTP answer means it's
## reachable again. HTTPRequest runs the request on its own thread.
func _http_probe(to: String, done: Callable) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		done.call(false)
		return
	var a := to if "://" in to else "https://" + to
	var origin := a.get_slice("://", 0) + "://" + ErrorCatalog.host_of(a) + "/"
	var req := HTTPRequest.new()
	req.use_threads = true
	req.timeout = 5.0
	tree.root.add_child(req)
	req.request_completed.connect(func(result: int, _code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
		req.queue_free()
		done.call(result == HTTPRequest.RESULT_SUCCESS))
	if req.request(origin, PackedStringArray(), HTTPClient.METHOD_HEAD) != OK:
		req.queue_free()
		done.call(false)


func _known_addresses() -> PackedStringArray:
	var out := PackedStringArray()
	var places := Services.places
	if places == null:
		return out
	for e: Dictionary in places.bookmarks():
		out.append(e.address)
	for e: Dictionary in places.history(200):
		out.append(e.address)
	return out
