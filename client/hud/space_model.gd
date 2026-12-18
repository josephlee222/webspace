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
## The space file when it was opened from disk (no address), else "".
var file := ""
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


## Opened from a file on this device, not from an address (review D2).
func is_local_file() -> bool:
	return url == "" and file != ""


## What the address field shows when nobody is typing: the address, or
## the path of a space opened from a file.
func shown_address() -> String:
	return file if is_local_file() else url


## What kind of place the address holds, for the site icon and the site
## panel: nothing, https, http, a file on this device, or a failed space.
enum Site { NONE, SECURE, INSECURE, FILE, FAILED }

## Each Site's icon and palette colour (review D2, M3): a magnifier for
## nothing, the lock (open over http://) for an address, a file for a
## local file, a warning when the space failed.
const SITE_LOOK := {
	Site.NONE: {"icon": &"search", "tone": &"muted"},
	Site.SECURE: {"icon": &"lock", "tone": &"muted"},
	Site.INSECURE: {"icon": &"lock-open", "tone": &"warn"},
	Site.FILE: {"icon": &"file-text", "tone": &"muted"},
	Site.FAILED: {"icon": &"triangle-alert", "tone": &"danger"},
}


## The Site of an address or file; `failed` when the space did not open.
static func site_of(address: String, local_file: String, failed: bool) -> Site:
	if failed and address != "":
		return Site.FAILED
	if address == "" and local_file != "":
		return Site.FILE
	if address == "":
		return Site.NONE
	return Site.INSECURE if is_insecure(address) else Site.SECURE


func site() -> Site:
	return site_of(url, file, phase == Phase.FAILED)


## The icon before the address.
func site_icon() -> StringName:
	return SITE_LOOK[site()]["icon"]


## A line for the site button's tooltip and the site panel's title.
func site_summary() -> String:
	return site_title(site())


## The sentence that names a Site ("" for nothing open).
static func site_title(kind: Site) -> String:
	match kind:
		Site.SECURE:
			return TranslationServer.translate("Connection is secure")
		Site.INSECURE:
			return TranslationServer.translate("Connection is not secure")
		Site.FILE:
			return TranslationServer.translate("A file on this device")
		Site.FAILED:
			return TranslationServer.translate("This space could not be opened")
	return ""


## The site icon's palette colour.
func site_tone() -> StringName:
	return SITE_LOOK[site()]["tone"]


## The title pill's name line: the title, else the file's name or the
## address alone.
func pill_title() -> String:
	if title != "":
		return title
	return file.get_file() if is_local_file() else url


## The pill's second line: the host under a title; "" when the name line
## already says it all (an address alone, a local file), so it is hidden.
func pill_subtitle() -> String:
	return host() if title != "" and url != "" else ""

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
	if text == "" or is_local_file() and text == file:
		return  # Enter on the open file's own path: nothing to open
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
	file = ""
	if phase == Phase.FINDING:
		phase = Phase.DOWNLOADING
	tint = Places.tint(address)
	_update()


## The space's thumbnail is in the cache: decoded off the main thread, only
## the texture upload happens here.
func _on_thumbnail(path: String) -> void:
	var want := url
	WorkerThreadPool.add_task(func() -> void:
		var img := ImageKind.load_file(path)
		if img:
			_set_picture.call_deferred(want, img)
	)


func _set_picture(address: String, img: Image) -> void:
	if address == url:  # still the same space
		picture = ImageTexture.create_from_image(img)
		_update()


func _on_loaded(address: String, manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	title = String(manifest.get("title", ""))
	if address != "":
		url = address
		file = ""
	elif runtime:
		url = ""
		file = runtime.current_file
	phase = Phase.READY
	_update()


func _on_failed(_kind: String, _message: String, address: String) -> void:
	if address != "":
		url = address
		file = ""
	phase = Phase.FAILED
	_update()
