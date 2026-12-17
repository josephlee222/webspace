class_name SpaceModel
extends ScreenModel
## The open space as the in-space chrome shows it (UI structure plan, S4):
## its address and title, how far it has loaded, its picture, what Back,
## Forward and Reload can do and whether it is bookmarked. It wraps a
## SpaceRuntime so the views (SpaceToolbar, TitlePill, LoadingCard) never
## touch the runtime; BrowserShell makes one per runtime.
##
## Changes are sent at once (flush), not once a frame: the loading card
## must show in the frame the address is submitted.

enum Phase { IDLE, FINDING, DOWNLOADING, BUILDING, READY, FAILED }

var runtime: SpaceRuntime
## The address shown: what was opened (with its #spawn), or what the
## person is fixing after an error.
var url := ""
## The manifest's title, "" until known.
var title := ""
var phase := Phase.IDLE
## Download progress 0 to 1, or below 0 while the size is unknown.
var progress := -1.0
## The space's picture once its thumbnail arrives, else null (show `tint`).
var picture: Texture2D
var tint := Color(0, 0, 0, 0)


func attach(rt: SpaceRuntime) -> void:
	runtime = rt
	rt.state_changed.connect(_on_state)
	rt.progress.connect(_on_progress)
	rt.resolved.connect(_on_resolved)
	rt.thumbnail_ready.connect(_on_thumbnail)
	rt.loaded.connect(_on_loaded)
	rt.failed.connect(_on_failed)
	var places := _places()
	if places and places.has_signal(&"changed"):
		places.changed.connect(_update)
	_update()


## Whether `address` is sent unencrypted (a LAN or test server over http://).
static func is_insecure(address: String) -> bool:
	return address.begins_with("http://")


func insecure() -> bool:
	return is_insecure(url)


## The host of the shown address ("" for none).
func host() -> String:
	if "://" in url:
		return url.get_slice("://", 1).get_slice("/", 0)
	return url.get_slice("/", 0)


func is_loading() -> bool:
	return phase in [Phase.FINDING, Phase.DOWNLOADING, Phase.BUILDING]


## The loading card's two lines.
func loading_title() -> String:
	if phase == Phase.FINDING:
		return "Finding space…"
	return title if title != "" else Places.host_of(url)


func loading_host() -> String:
	if phase == Phase.FINDING:
		return ""
	var host := Places.host_of(url)
	return tr("%s · building") % host if phase == Phase.BUILDING else host


func can_back() -> bool:
	return runtime != null and runtime.history != null and runtime.history.can_back()


func can_forward() -> bool:
	return runtime != null and runtime.history != null and runtime.history.can_forward()


## A space is open (Reload, Share and the bookmark work).
func is_open() -> bool:
	return runtime != null and runtime.current_url != ""


func back() -> void:
	runtime.back()


func forward() -> void:
	runtime.forward()


func reload() -> void:
	runtime.reload()


## Shows `address` without opening it (deep link, start-up, an error).
func show_address(address: String) -> void:
	url = address
	_update()


## Opens what was typed: an about: page (the address goes back to the open
## space's), else a space.
func open_typed(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	if Router.open_uri(text):
		show_address(runtime.current_url)
	else:
		runtime.open(text)


## The address to bookmark: `shown` (what the field shows; it keeps a
## #spawn the person typed) when it is the open space, else the open
## space's URL; "" with no space open.
func bookmark_address(shown := url) -> String:
	if not is_open():
		return ""
	shown = shown.strip_edges()
	if shown.get_slice("#", 0) == runtime.current_url.get_slice("#", 0):
		return shown
	return runtime.current_url


func is_bookmarked(shown := url) -> bool:
	return _places().is_bookmarked(bookmark_address(shown))


## Adds or removes the open space's bookmark; returns whether it is now
## bookmarked, or false with no space open.
func toggle_bookmark(shown := url) -> bool:
	var a := bookmark_address(shown)
	if a == "":
		return false
	var on: bool = _places().toggle_bookmark(a, manifest_title())
	_update()
	return on


## The open space's own title (its manifest), "" for none.
func manifest_title() -> String:
	return String(runtime.current_manifest.get("title", "")) if runtime else ""


## Puts a removed bookmark back (the snackbar's Undo).
func restore_bookmark(address: String, space_title: String) -> void:
	if not _places().is_bookmarked(address):
		_places().toggle_bookmark(address, space_title)
	_update()


func _places() -> Object:
	return Services.places


func _update() -> void:
	notify_changed()
	flush()


func _on_state(s: SpaceRuntime.State) -> void:
	match s:
		SpaceRuntime.State.RESOLVING:
			phase = Phase.FINDING
			picture = null
			tint = Color(0, 0, 0, 0)
			progress = -1.0
		SpaceRuntime.State.DOWNLOADING:
			phase = Phase.DOWNLOADING
		SpaceRuntime.State.LOADING:
			phase = Phase.BUILDING
		SpaceRuntime.State.READY:
			phase = Phase.READY
		SpaceRuntime.State.ERROR:
			phase = Phase.FAILED
		_:
			phase = Phase.IDLE
	_update()


func _on_progress(fraction: float) -> void:
	progress = fraction
	_update()


func _on_resolved(address: String, manifest: Dictionary) -> void:
	title = String(manifest.get("title", ""))
	url = address
	if phase == Phase.FINDING:
		phase = Phase.DOWNLOADING
	tint = Places.tint(address)
	_update()


func _on_thumbnail(path: String) -> void:
	var img := Image.load_from_file(path)
	if img and not img.is_empty():
		picture = ImageTexture.create_from_image(img)
		_update()


func _on_loaded(address: String, manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	title = String(manifest.get("title", ""))
	if address != "":
		url = address
	phase = Phase.READY
	_update()


func _on_failed(_kind: String, _message: String, address: String) -> void:
	if address != "":
		url = address
	phase = Phase.FAILED
	_update()
