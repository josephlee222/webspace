class_name SpaceRuntime
extends Node
## Opens spaces by address and swaps them in (plan M2.9).
##
##   address -> SpaceNavigator (manifest) -> AssetDownloader (scene into the
##   cache, pinned) -> SpaceLoader (parse on a worker) -> swap on one frame
##
## The previous space stays visible until the new one is ready; then it is
## freed and its cache pin released. Only the newest open() counts: an
## older one that finishes late is dropped.

signal state_changed(state: State)
## fraction is 0..1, or -1 when the total is unknown.
signal progress(fraction: float)
## The manifest is known: title and thumbnail can be shown.
signal resolved(url: String, manifest: Dictionary)
## The thumbnail is in the cache (path on disk).
signal thumbnail_ready(path: String)
## The new space is in the tree. spawn is where the avatar should stand.
signal loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo)
## kind: bad_address, not_secure, not_found, network, http_error, too_large,
## update_needed, invalid_manifest, too_many_redirects, download, load.
signal failed(kind: String, message: String, url: String)

enum State { IDLE, RESOLVING, DOWNLOADING, LOADING, READY, ERROR }

const SCENE_PRIORITY := 100
const THUMBNAIL_PRIORITY := 200  # tiny, and the loading screen wants it first

## Parent for space roots; defaults to this node.
var space_parent: Node
## Asset cache folder; empty = Platform.asset_cache_dir(). Set before _ready.
var cache_dir := ""
var state: State = State.IDLE
var current_url := ""
var current_manifest: Dictionary = {}
var current_root: Node3D
var history: RefCounted  # NavigationHistory

var _navigator: RefCounted  # SpaceNavigator
var _downloader: RefCounted  # AssetDownloader
var _generation := 0
var _nav_id := 0
var _scene_ticket := 0
var _thumb_ticket := 0
var _pending_url := ""
var _pending_manifest: Dictionary = {}
var _pending_fragment := ""
var _current_pin := ""
var _push_history := true


func _ready() -> void:
	if space_parent == null:
		space_parent = self
	# Local files (open_file) still work without the extension.
	if not ClassDB.class_exists("SpaceNavigator"):
		push_error("SpaceRuntime: the webspace GDExtension is not loaded; only local files open")
		return
	_navigator = ClassDB.instantiate("SpaceNavigator")
	_downloader = ClassDB.instantiate("AssetDownloader")
	history = ClassDB.instantiate("NavigationHistory")
	var dir := cache_dir if cache_dir != "" else Platform.asset_cache_dir()
	if not _downloader.open(dir, Platform.asset_cache_cap_mb()):
		push_error("SpaceRuntime: cannot open the asset cache at %s" % dir)
	_navigator.resolved.connect(_on_resolved)
	_downloader.finished.connect(_on_download_finished)
	_downloader.progress.connect(_on_download_progress)


func _exit_tree() -> void:
	if _downloader:
		_downloader.close()  # joins download workers before the engine goes away
	if _navigator:
		_navigator.cancel()


## Opens an address as typed in the address bar (or a webspace:// link).
func open(address: String) -> void:
	_start(address, true)


func reload() -> void:
	if current_url != "":
		_start(current_url, false)


func back() -> void:
	if history and history.can_back():
		_start(history.back(), false)


func forward() -> void:
	if history and history.can_forward():
		_start(history.forward(), false)


## Opens a scene file directly (the bundled home space, --space=path).
func open_file(path: String, title := "") -> void:
	_cancel_pending()
	_generation += 1
	_pending_url = ""
	_pending_manifest = {"title": title if title != "" else path.get_file(), "spawn": ""}
	_pending_fragment = ""
	_load_scene(path, "", _generation)


## Downloads in flight and the cache, for the debug overlay and tests.
func cache_bytes() -> int:
	return _downloader.cache_bytes() if _downloader else 0


func _start(address: String, push_history: bool) -> void:
	if _navigator == null:
		failed.emit("load", "the webspace GDExtension is not loaded", address)
		return
	_cancel_pending()
	_generation += 1
	_push_history = push_history
	_set_state(State.RESOLVING)
	progress.emit(-1.0)
	_nav_id = _navigator.navigate(address)


func _cancel_pending() -> void:
	if _navigator:
		_navigator.cancel()
	if _downloader:
		if _scene_ticket != 0:
			_downloader.cancel(_scene_ticket)
		if _thumb_ticket != 0:
			_downloader.cancel(_thumb_ticket)
	_scene_ticket = 0
	_thumb_ticket = 0


func _on_resolved(id: int, r: Dictionary) -> void:
	if id != _nav_id:
		return
	if not r.ok:
		_fail(r.error, r.message, r.url)
		return
	var m: Dictionary = r.manifest
	_pending_url = r.url
	_pending_manifest = m
	_pending_fragment = r.fragment
	if _push_history:
		history.visit(r.url)
	resolved.emit(r.url, m)
	var scene: Dictionary = m.scene_desktop if (not Platform.is_mobile() and not m.scene_desktop.is_empty()) else m.scene
	if m.thumbnail != "":
		_thumb_ticket = _downloader.request(m.thumbnail, "", 0, THUMBNAIL_PRIORITY, m.allowed_origins)
	_set_state(State.DOWNLOADING)
	_scene_ticket = _downloader.request(scene.url, scene.sha256, scene.bytes, SCENE_PRIORITY, m.allowed_origins, true)


func _on_download_progress(ticket: int, received: int, total: int) -> void:
	if ticket == _scene_ticket:
		progress.emit(float(received) / total if total > 0 else -1.0)


func _on_download_finished(ticket: int, r: Dictionary) -> void:
	if ticket == _thumb_ticket:
		_thumb_ticket = 0
		if r.ok:
			thumbnail_ready.emit(r.path)
		return
	if ticket != _scene_ticket:
		if r.ok and r.sha256 != _current_pin:
			_downloader.unpin(r.sha256)  # a superseded download pinned it
		return
	_scene_ticket = 0
	if not r.ok:
		var kind := "too_large" if r.status == "too large" else ("network" if r.status == "network error" else "download")
		_fail(kind, "%s (%s)" % [r.status, r.message] if r.message != "" else r.status, _pending_url)
		return
	_load_scene(r.path, r.sha256, _generation)


func _load_scene(path: String, pin: String, generation: int) -> void:
	_set_state(State.LOADING)
	progress.emit(1.0)
	var result: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	if generation != _generation or not is_inside_tree():
		if result.root:
			result.root.free()
		if pin != "" and _downloader:
			_downloader.unpin(pin)
		return
	if not result.ok():
		if pin != "":
			_downloader.unpin(pin)
		_fail("load", result.message, _pending_url)
		return
	_swap(result.root, pin)


func _swap(root: Node3D, pin: String) -> void:
	var old := current_root
	var old_pin := _current_pin
	current_root = root
	_current_pin = pin
	current_url = _pending_url
	current_manifest = _pending_manifest
	root.name = "Space"
	if old:
		old.name = "OldSpace"
		space_parent.remove_child(old)
		old.queue_free()
	space_parent.add_child(root)
	if old_pin != "" and old_pin != pin and _downloader:
		_downloader.unpin(old_pin)
	_apply_environment(current_manifest)
	var info := SpaceInfo.from_scene(root)
	var spawn := info.pick_spawn(_pending_fragment, current_manifest.get("spawn", ""))
	_set_state(State.READY)
	loaded.emit(current_url, current_manifest, root, spawn, info)


func _apply_environment(m: Dictionary) -> void:
	var g := absf(float(m.get("gravity", -9.81)))
	var world := space_parent.get_viewport().world_3d if space_parent.is_inside_tree() else null
	if world:
		PhysicsServer3D.area_set_param(world.space, PhysicsServer3D.AREA_PARAM_GRAVITY, g)


func _fail(kind: String, message: String, url: String) -> void:
	_set_state(State.ERROR)
	failed.emit(kind, message, url)


func _set_state(s: State) -> void:
	if state != s:
		state = s
		state_changed.emit(s)
