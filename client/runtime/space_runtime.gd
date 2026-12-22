class_name SpaceRuntime
extends Node
## Opens spaces by address and swaps them in.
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
## The open space's sky image (manifest environment.sky) is in the cache;
## comes after loaded(). url is the manifest's sky address.
signal sky_ready(url: String, path: String)
## The open space's six cubemap faces (environment.skybox.cubemap, +X -X +Y
## -Y +Z -Z) are in the cache; comes after loaded().
signal sky_faces_ready(urls: PackedStringArray, paths: PackedStringArray)
## The new space is in the tree. spawn is where the avatar should stand.
signal loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo)
## The avatar walked into / out of a portal of the current space.
signal portal_entered(portal: Portal)
signal portal_exited(portal: Portal)
## The avatar went right through a portal (out of its back), v0.3.1.
signal portal_crossed(portal: Portal)
## A portal to a spawn point in the same space: move the avatar there.
signal teleport_requested(xf: Transform3D)
## open_portal() is taking someone through `portal` (before the teleport or
## the load starts), for its style's arrive effect and sounds.
signal portal_used(portal: Portal)
## The avatar walked into a portal space logic has closed.
signal portal_refused(portal: Portal)
## preview() results, for the portal card.
signal preview_ready(address: String, ok: bool, manifest: Dictionary, landed: String)
signal preview_thumbnail(address: String, path: String)
## kind: bad_address, not_secure, not_found, network, http_error, too_large,
## update_needed, invalid_manifest, too_many_redirects, download, load.
signal failed(kind: String, message: String, url: String)
## In a browser: the address is on another server, whose own page the tab goes
## to (WebPage).
signal elsewhere(url: String)
## The open space was closed (start page, a suspended tab): its scene, chunks
## and pins are gone and the runtime is idle.
signal closed
## The open space is about to go (another address, Back, Home, a tab
## switch): its scene is still in the tree, so a picture can be taken
## now (ViewThumbnails). `address` is "" for a local file.
signal leaving(address: String, manifest: Dictionary)

## The person said no to a large download (download_gate); the runtime is
## back where it was before the open.
signal download_declined(url: String)

enum State { IDLE, RESOLVING, DOWNLOADING, LOADING, READY, ERROR }

## Spaces that still need more than this many bytes go through download_gate
## first (the packed city is 27 MB).
const LARGE_DOWNLOAD_BYTES := 20 * 1024 * 1024

## "other_site" is no failure: it comes as elsewhere().
const OTHER_SITE := "other_site"

## Every kind failed() can carry; ErrorCatalog has an entry for each.
const ERROR_KINDS: PackedStringArray = [
	"bad_address", "not_secure", "not_found", "network", "http_error", "too_large",
	"update_needed", "invalid_manifest", "too_many_redirects", "download", "load",
]

const SCENE_PRIORITY := 100
const THUMBNAIL_PRIORITY := 200  # tiny, and the loading screen wants it first
const CHUNK_PRIORITY := 50  # behind a new space's scene
const SKY_PRIORITY := 90  # just behind the scene: the sky colours show meanwhile

## Parent for space roots; defaults to this node.
var space_parent: Node
## Asset cache folder; empty = default_cache_dir. Set before _ready.
var cache_dir := ""
## Every runtime's cache folder when its own is empty; empty =
## Platform.asset_cache_dir(). The screen catalog points it at its run's
## own folder, so pictures never show what this machine has downloaded.
static var default_cache_dir := ""
var state: State = State.IDLE
var current_url := ""
## The scene file when the open space came from open_file (no URL).
var current_file := ""
var current_manifest: Dictionary = {}
var current_root: Node3D
## Asked before downloading a space larger than LARGE_DOWNLOAD_BYTES:
## func(url: String, title: String, bytes: int) -> bool, and it may await
## (a dialog). The caller decides when to ask (mobile data, a setting).
var download_gate: Callable
var current_info: SpaceInfo
var history: RefCounted  # NavigationHistory
## Streams the current space's chunks; its viewer defaults to the camera.
var chunks: ChunkStreamer

var _navigator: RefCounted  # SpaceNavigator
var _downloader: RefCounted  # AssetDownloader
var _generation := 0
var _nav_id := 0
var _scene_ticket := 0
var _thumb_ticket := 0
var _sky_ticket := 0
var _sky_url := ""  # the pending or open space's sky image
var _sky_path := ""  # where it is once downloaded
var _face_urls := PackedStringArray()  # the pending or open space's cubemap
var _face_paths := PackedStringArray()  # "" until each face is downloaded
var _face_tickets := {}  # ticket -> face index
var _pending_url := ""
var _pending_manifest: Dictionary = {}
var _pending_fragment := ""
var _pending_file := ""
var _pending_scene_url := ""  # the scene file's URL; "" for local files
var _current_pin := ""
var _push_history := true
# A Transform3D (var_to_str) to spawn at instead of the usual spawn: set by
# back/forward from the history entry's state (where we left through a portal).
var _return_state := ""
var _preview_nav: RefCounted  # SpaceNavigator, separate so previews never cancel a load
var _preview_id := 0
var _preview_address := ""
var _preview_ticket := 0
var _loaders: Array[SpaceLoader] = []  # in flight; see _exit_tree
var _chunk_tickets := {}  # download ticket -> true, for chunks in flight
var _asset_tickets := {}  # download ticket -> true, for every fetch_asset in flight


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
	var dir := cache_dir if cache_dir != "" else default_cache_dir
	if dir == "":
		dir = Platform.asset_cache_dir()
	if not _downloader.open(dir, Platform.asset_cache_cap_mb()):
		push_error("SpaceRuntime: cannot open the asset cache at %s" % dir)
	_preview_nav = ClassDB.instantiate("SpaceNavigator")
	_preview_nav.resolved.connect(_on_preview_resolved)
	_navigator.resolved.connect(_on_resolved)
	_downloader.finished.connect(_on_download_finished)
	_downloader.progress.connect(_on_download_progress)
	chunks = ChunkStreamer.new()
	chunks.name = "Chunks"
	chunks.fetch = _fetch_chunk
	chunks.release = release_asset
	chunks.chunk_loaded.connect(func(id: String, root: Node3D) -> void: _wire_portals(root, _chunk_url(id)))
	add_child(chunks)


func _exit_tree() -> void:
	if _downloader:
		_downloader.close()  # joins download workers before the engine goes away
	if _navigator:
		_navigator.cancel()
	if _preview_nav:
		_preview_nav.cancel()
	# A load still running when the runtime goes away: its coroutine cannot
	# resume on a freed runtime, so free the scene when it arrives.
	for loader in _loaders:
		loader.finished.connect(_discard_result, CONNECT_ONE_SHOT)
	_loaders.clear()


static func _discard_result(r: SpaceLoader.Result) -> void:
	if is_instance_valid(r.root) and not r.root.is_inside_tree():
		r.root.free()


## Opens an address as typed in the address bar (or a webspace:// link).
func open(address: String) -> void:
	_return_state = ""
	_start(address, true)


func reload() -> void:
	if current_url != "":
		_return_state = ""
		_start(current_url, false)


## Back lands where the person left through a portal, when they did.
func back() -> void:
	if history and history.can_back():
		var url: String = history.back()
		_return_state = history.state()
		_start(url, false)


func forward() -> void:
	if history and history.can_forward():
		var url: String = history.forward()
		_return_state = history.state()
		_start(url, false)


## The browser went to the space at `url`, `step` entries on (-1: Back). As
## back() and forward() where the history here says the same, so the avatar
## stands where it left.
func follow(url: String, step: int) -> void:
	if history and step == -1 and history.can_back():
		if history.back() == url:
			_return_state = history.state()
			_start(url, false)
			return
		history.forward()
	elif history and step == 1 and history.can_forward():
		if history.forward() == url:
			_return_state = history.state()
			_start(url, false)
			return
		history.back()
	open(url)


## Goes through a portal: a "#spawn" link in the same space moves the avatar;
## anything else records the way back on the current history entry and
## opens the target.
func open_portal(portal: Portal) -> void:
	if portal.target == "" or not portal.active:
		return
	portal_used.emit(portal)
	if is_same_space(portal.target) and current_info:
		var fragment := portal.target.get_slice("#", 1) if portal.target.contains("#") else ""
		teleport_requested.emit(current_info.pick_spawn(fragment, current_manifest.get("spawn", "")))
		return
	# A portal a space's logic offered is not in the scene: no way back to it.
	if history and current_url != "" and portal.is_inside_tree():
		history.set_state(var_to_str(portal.return_transform()))
	open(portal.target)


## True when `target` points into the open space: the page URL or the
## manifest's own URL (relative "#x" links resolve against the manifest).
func is_same_space(target: String) -> bool:
	var there := target.get_slice("#", 0)
	return there != "" and (
		there == current_url.get_slice("#", 0) or there == String(current_manifest.get("url", ""))
	)


## Resolves an address without opening it (portal preview card). Results
## come as preview_ready and, if the space has one, preview_thumbnail.
func preview(address: String) -> void:
	if _preview_nav == null:
		preview_ready.emit(address, false, {}, "")
		return
	if _preview_ticket != 0:
		_downloader.cancel(_preview_ticket)
		_preview_ticket = 0
	_preview_address = address
	_preview_id = _preview_nav.navigate(address, WebPage.origin())


func cancel_preview() -> void:
	if _preview_nav:
		_preview_nav.cancel()
	if _preview_ticket != 0 and _downloader:
		_downloader.cancel(_preview_ticket)
	_preview_ticket = 0
	_preview_address = ""


## Opens a scene file directly (the bundled home space, --space=path).
func open_file(path: String, title := "") -> void:
	_cancel_pending()
	_generation += 1
	_pending_url = ""
	_pending_file = path
	_pending_scene_url = ""
	_pending_manifest = {"title": title if title != "" else path.get_file(), "spawn": ""}
	_pending_fragment = ""
	_load_scene(path, "", _generation)


## Frees the open space (scene, chunks, pins) and any load in flight, and goes
## idle: the start page and suspended tabs.
func close() -> void:
	if current_root:
		leaving.emit(current_url, current_manifest)
	_cancel_pending()
	cancel_preview()
	_generation += 1
	if chunks:
		chunks.clear()
		_cancel_chunk_downloads()
	if current_root:
		space_parent.remove_child(current_root)
		current_root.queue_free()
		current_root = null
	if _current_pin != "" and _downloader:
		_downloader.unpin(_current_pin)
	_current_pin = ""
	current_url = ""
	current_file = ""
	current_manifest = {}
	current_info = null
	_return_state = ""
	_set_state(State.IDLE)
	closed.emit()


## Reopens a space where the person was: a suspended tab. `address` is a URL,
## or a scene file when `is_file`; no history entry is added (the tab keeps its
## own history).
func restore(address: String, at: Transform3D, is_file := false, title := "") -> void:
	if is_file:
		open_file(address, title)
	else:
		_start(address, false)
	_return_state = var_to_str(at)


## Downloads in flight and the cache, for the debug overlay and tests.
func cache_bytes() -> int:
	return _downloader.cache_bytes() if _downloader else 0


func _start(address: String, push_history: bool) -> void:
	if _navigator == null:
		failed.emit("load", "the webspace GDExtension is not loaded", address)
		return
	if current_root and state == State.READY:
		leaving.emit(current_url, current_manifest)
	_cancel_pending()
	_generation += 1
	_pending_file = ""
	_pending_scene_url = ""
	_push_history = push_history
	_set_state(State.RESOLVING)
	progress.emit(-1.0)
	_nav_id = _navigator.navigate(address, WebPage.origin())


func _cancel_pending() -> void:
	if _navigator:
		_navigator.cancel()
	if _downloader:
		if _scene_ticket != 0:
			_downloader.cancel(_scene_ticket)
		if _thumb_ticket != 0:
			_downloader.cancel(_thumb_ticket)
		if _sky_ticket != 0:
			_downloader.cancel(_sky_ticket)
		for t: int in _face_tickets:
			_downloader.cancel(t)
	_scene_ticket = 0
	_thumb_ticket = 0
	_sky_ticket = 0
	_face_tickets.clear()


func _on_resolved(id: int, r: Dictionary) -> void:
	if id != _nav_id:
		return
	if not r.ok:
		if r.error == OTHER_SITE:
			elsewhere.emit(r.url)
		else:
			_fail(r.error, r.message, r.url)
		return
	var m: Dictionary = r.manifest
	if download_gate.is_valid():
		var need := download_size(m)
		if need > LARGE_DOWNLOAD_BYTES:
			var generation := _generation
			var go: bool = await download_gate.call(r.url, String(m.get("title", "")), need)
			if generation != _generation:
				return  # another open took over while asking
			if not go:
				_set_state(State.READY if current_root else State.IDLE)
				download_declined.emit(r.url)
				return
	_pending_url = r.url
	_pending_manifest = m
	_pending_fragment = r.fragment
	if _push_history:
		history.visit(r.url)
	resolved.emit(r.url, m)
	var scene := _scene_of(m)
	_pending_scene_url = scene.url
	if m.thumbnail != "":
		_thumb_ticket = _downloader.request(m.thumbnail, "", 0, THUMBNAIL_PRIORITY, m.allowed_origins)
	_sky_url = String(m.get("sky", ""))
	_sky_path = ""
	if _sky_url != "":
		_sky_ticket = _downloader.request(_sky_url, "", 0, SKY_PRIORITY, m.allowed_origins)
	_face_urls = m.get("sky_faces", PackedStringArray())
	_face_paths = PackedStringArray()
	_face_paths.resize(_face_urls.size())
	for i in _face_urls.size():
		_face_tickets[_downloader.request(_face_urls[i], "", 0, SKY_PRIORITY, m.allowed_origins)] = i
	_set_state(State.DOWNLOADING)
	_scene_ticket = _downloader.request(scene.url, scene.sha256, scene.bytes, SCENE_PRIORITY, m.allowed_origins, true)


func _scene_of(m: Dictionary) -> Dictionary:
	return m.scene_desktop if (not Platform.is_mobile() and not m.scene_desktop.is_empty()) else m.scene


## Bytes still to download for a space: its scene and every chunk (an upper
## bound: chunks stream in as you walk), minus what the cache holds.
## Assets of unknown size count 0.
func download_size(m: Dictionary) -> int:
	var total := 0
	var assets: Array = [_scene_of(m)]
	assets.append_array(m.get("chunks", []))
	for a: Dictionary in assets:
		var sha := String(a.get("sha256", ""))
		if sha != "" and _downloader and _downloader.cached_path(sha) != "":
			continue
		total += int(a.get("bytes", 0))
	return total


func _on_preview_resolved(id: int, r: Dictionary) -> void:
	if id != _preview_id or _preview_address == "":
		return
	var address := _preview_address
	# On another server than a browser's page: it may well be there, which its
	# own page will show.
	var there: bool = r.ok or r.error == OTHER_SITE
	preview_ready.emit(address, there, r.manifest if r.ok else {}, r.url if there else "")
	if r.ok and r.manifest.thumbnail != "":
		_preview_ticket = _downloader.request(
			r.manifest.thumbnail, "", 0, THUMBNAIL_PRIORITY, r.manifest.allowed_origins
		)


func _on_download_progress(ticket: int, received: int, total: int) -> void:
	if ticket == _scene_ticket:
		progress.emit(float(received) / total if total > 0 else -1.0)


func _on_download_finished(ticket: int, r: Dictionary) -> void:
	if _asset_tickets.has(ticket):
		return  # fetch_asset waits for it
	if ticket == _preview_ticket:
		_preview_ticket = 0
		if r.ok and _preview_address != "":
			preview_thumbnail.emit(_preview_address, r.path)
		return
	if ticket == _thumb_ticket:
		_thumb_ticket = 0
		if r.ok:
			thumbnail_ready.emit(r.path)
		return
	if ticket == _sky_ticket:
		_sky_ticket = 0
		if r.ok:
			_sky_path = r.path
			_emit_sky()  # only once the space is in; else _swap does it
		return
	if _face_tickets.has(ticket):
		var i: int = _face_tickets[ticket]
		_face_tickets.erase(ticket)
		if r.ok:
			_face_paths[i] = r.path
			_emit_sky()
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
	var loader := SpaceLoader.new()
	_loaders.append(loader)
	var result: SpaceLoader.Result = await loader.load_glb(path)
	_loaders.erase(loader)
	if generation != _generation or not is_inside_tree():
		_discard_result(result)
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
	current_file = _pending_file
	current_manifest = _pending_manifest
	root.name = "Space"
	if chunks:
		chunks.clear()  # frees the old space's chunks and their pins
		_cancel_chunk_downloads()
	if old:
		old.name = "OldSpace"
		space_parent.remove_child(old)
		old.queue_free()
	space_parent.add_child(root)
	if chunks:
		chunks.parent = root
		chunks.setup(current_manifest.get("chunks", []))
	if old_pin != "" and old_pin != pin and _downloader:
		_downloader.unpin(old_pin)
	_apply_environment(current_manifest)
	var info := SpaceInfo.from_scene(root)
	current_info = info
	_wire_portals(root, _pending_scene_url)
	var spawn := info.pick_spawn(_pending_fragment, current_manifest.get("spawn", ""))
	var back_to = str_to_var(_return_state) if _return_state != "" else null
	if back_to is Transform3D:
		spawn = back_to
	_return_state = ""
	_set_state(State.READY)
	loaded.emit(current_url, current_manifest, root, spawn, info)
	_emit_sky()


func _emit_sky() -> void:
	if state != State.READY:
		return
	if _sky_path != "" and String(current_manifest.get("sky", "")) == _sky_url:
		sky_ready.emit(_sky_url, _sky_path)
	var faces: PackedStringArray = current_manifest.get("sky_faces", PackedStringArray())
	if faces.size() == 6 and faces == _face_urls and not _face_paths.has(""):
		sky_faces_ready.emit(_face_urls, _face_paths)


## ChunkStreamer.fetch: the chunk file from the asset cache, pinned until
## the streamer releases it.
func _fetch_chunk(chunk: Dictionary) -> Dictionary:
	return await fetch_asset(
		chunk.url, chunk.sha256, chunk.bytes, CHUNK_PRIORITY, current_manifest.get("allowed_origins", []), 0, _chunk_tickets
	)


## Any other file through the asset cache (a shared avatar): waits for it and
## returns {ok, path, pin, message}. The file stays pinned until
## release_asset(pin). `max_bytes` caps a file of unknown size. `tickets`
## (optional) tracks the download while it runs, for cancelling.
func fetch_asset(
	url: String, sha256 := "", bytes := 0, priority := 0, origins: Array = [], max_bytes := 0, tickets := {}
) -> Dictionary:
	if _downloader == null:
		return {ok = false, path = "", pin = "", message = "no downloader"}
	var ticket: int = _downloader.request(url, sha256, bytes, priority, PackedStringArray(origins), true, max_bytes)
	tickets[ticket] = true
	_asset_tickets[ticket] = true
	var r: Dictionary
	while true:
		var args: Array = await _downloader.finished
		if args[0] == ticket:
			r = args[1]
			break
	tickets.erase(ticket)
	_asset_tickets.erase(ticket)
	return {
		"ok": r.ok,
		"path": r.get("path", ""),
		"pin": r.get("sha256", "") if r.ok else "",
		"message": r.get("status", ""),
	}


## Lets the cache evict a file fetch_asset pinned.
func release_asset(pin: String) -> void:
	if _downloader and pin != "":
		_downloader.unpin(pin)


func _cancel_chunk_downloads() -> void:
	for ticket in _chunk_tickets:
		_downloader.cancel(ticket)


## Resolves each portal's uri against the manifest URL and forwards its
## signals. Local files have no URL: only absolute links work there.
## `scene_url` is the file the portals came from: their styles' files are next
## to it.
func _wire_portals(root: Node, scene_url := "") -> void:
	var base: String = current_manifest.get("url", "")
	for node in root.find_children("*", "Area3D", true, false):
		var p := node as Portal
		if p == null:
			continue
		var r: Dictionary
		if base != "":
			r = ClassDB.class_call_static("WebspaceUrl", "resolve", base, p.uri)
		elif ClassDB.class_exists("WebspaceUrl"):
			r = ClassDB.class_call_static("WebspaceUrl", "parse", p.uri)
		p.target = r.url if r.get("ok", false) else ""
		p.asset_base = scene_url
		if p.target == "":
			push_warning("portal %s: cannot use link '%s'" % [p.get_parent().name, p.uri])
		p.avatar_entered.connect(func(x: Portal) -> void: portal_entered.emit(x))
		p.avatar_exited.connect(func(x: Portal) -> void: portal_exited.emit(x))
		p.avatar_crossed.connect(func(x: Portal) -> void: portal_crossed.emit(x))
		p.avatar_refused.connect(func(x: Portal) -> void: portal_refused.emit(x))


func _chunk_url(id: String) -> String:
	for c: Dictionary in current_manifest.get("chunks", []):
		if String(c.get("id", "")) == id:
			return String(c.get("url", ""))
	return ""


func _apply_environment(m: Dictionary) -> void:
	var g := absf(float(m.get("gravity", -9.81)))
	var world := space_parent.get_viewport().world_3d if space_parent.is_inside_tree() else null
	if world:
		PhysicsServer3D.area_set_param(world.space, PhysicsServer3D.AREA_PARAM_GRAVITY, g)


## Deletes downloaded files that no open space uses, on a worker thread;
## `done` is called on the main thread afterwards.
func clear_cache(done := Callable()) -> void:
	if _downloader == null:
		if done.is_valid():
			done.call()
		return
	WorkerThreadPool.add_task(_clear_cache_task.bind(_downloader, done), false, "clear asset cache")


static func _clear_cache_task(dl: RefCounted, done: Callable) -> void:
	dl.clear_cache()
	if done.is_valid():
		done.call_deferred()


func _fail(kind: String, message: String, url: String) -> void:
	if kind == "cancelled":
		return  # a newer open() took over; it reports for itself
	_set_state(State.ERROR)
	failed.emit(kind, message, url)


func _set_state(s: State) -> void:
	if state != s:
		state = s
		state_changed.emit(s)
