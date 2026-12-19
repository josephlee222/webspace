class_name SpacePortals
extends Node
## Styled portals in the open space (v0.3 M16): dresses each Portal of the
## space's scene and its streamed chunks with a PortalLook, keeps the looks
## in step with the quality tier and Reduce motion, fills "preview"
## surfaces with the target's picture and plays the style's arrive effect
## where you come out. SpaceEffects owns it.
##
## Pictures are read on a worker thread; textures from the space folder
## come through the asset cache like any other file.

## Most pictures kept between spaces (target address or file URL -> texture).
const PICTURES_MAX := 24
const TEXTURE_PRIORITY := 2
## Largest texture file a style may name (bytes).
const TEXTURE_MAX_BYTES := 4 << 20

## Where a visited place's own picture is (Places.thumbnail_path); set by
## the app. Empty = only pictures the portal card fetches.
var thumbnail_lookup := Callable()
## Looks in the open space, for tests and the debug menu.
var looks: Array[PortalLook] = []
## Every portal in the open space (styled or not), for set_active.
var portals: Array[Portal] = []
var tier := QualityManager.Tier.MID
var still := false

## The styles' loops and enter sounds.
var sounds: PortalSounds

var _runtime: SpaceRuntime
var _pictures := {}  # key -> Texture2D
var _arrive: PortalStyle  # set while travelling through a styled portal
## Scene node names space logic keeps closed; chunks loaded later honour it.
var _closed := {}


func _init() -> void:
	sounds = PortalSounds.new()
	sounds.name = "Sounds"
	add_child(sounds)


func attach(runtime: SpaceRuntime, quality: QualityManager) -> void:
	_runtime = runtime
	sounds.fetch = runtime.fetch_asset
	sounds.release = runtime.release_asset
	sounds.origins = func() -> Array: return runtime.current_manifest.get("allowed_origins", [])
	tier = quality.tier
	quality.tier_changed.connect(set_tier)
	still = Motion.reduce_motion
	Motion.reduce_motion_changed.connect(set_still)
	runtime.portal_used.connect(_on_portal_used)
	runtime.teleport_requested.connect(_on_teleport)
	runtime.loaded.connect(_on_loaded)
	runtime.failed.connect(func(_k: String, _m: String, _u: String) -> void: _arrive = null)
	runtime.preview_thumbnail.connect(_on_preview_picture)
	runtime.closed.connect(clear)


## Dresses the portals in a loaded scene (the space's root or a chunk).
func add(root: Node) -> void:
	for node in root.find_children("*", "Area3D", true, false):
		var p := node as Portal
		if p == null or p.has_node("Look") or portals.has(p):
			continue
		portals.append(p)
		p.tree_exiting.connect(func() -> void: portals.erase(p), CONNECT_ONE_SHOT)
		sounds.add(p)
		var look := PortalLook.dress(p, tier, still)
		p.active = not _closed.has(_node_of(p))
		if look == null:
			continue
		look.set_active(p.active)
		looks.append(look)
		look.tree_exiting.connect(func() -> void: looks.erase(look), CONNECT_ONE_SHOT)
		if p.style.texture != "":
			_load_texture(look, p)
		elif look.wants_preview():
			_show_preview(look, p.target)


## The space closed.
func clear() -> void:
	looks.clear()
	portals.clear()
	_closed.clear()
	sounds.clear()


## Space logic opened or closed the portal on scene node `node`
## (SpaceLogic.portal_changed): a closed one is dimmed and takes nobody
## through until it opens again.
func set_active(node: String, active: bool) -> void:
	if active:
		_closed.erase(node)
	else:
		_closed[node] = true
	for p in portals:
		if _node_of(p) != node or p.active == active:
			continue
		p.active = active
		var look := p.get_node_or_null("Look") as PortalLook
		if look:
			look.set_active(active)


## The scene node a portal belongs to (OmiLinkExtension adds it as a child).
static func _node_of(p: Portal) -> String:
	var parent := p.get_parent()
	return String(parent.name) if parent else ""


func set_tier(t: QualityManager.Tier) -> void:
	tier = t
	for look in looks:
		look.set_tier(t)


func set_still(on: bool) -> void:
	still = on
	for look in looks:
		look.set_still(on)


func _on_portal_used(portal: Portal) -> void:
	sounds.entered(portal)
	var s := portal.style
	_arrive = s if s and s.arrive in ["ring", "sparkle"] else null


func _on_teleport(xf: Transform3D) -> void:
	_play_arrive(xf.origin)


func _on_loaded(_url: String, _m: Dictionary, root: Node3D, spawn: Transform3D, _info: SpaceInfo) -> void:
	add(root)
	_play_arrive(root.global_transform * spawn.origin if root.is_inside_tree() else spawn.origin)


func _play_arrive(at: Vector3) -> void:
	if _arrive == null:
		return
	var s := _arrive
	_arrive = null
	ArriveEffect.play(self, s.arrive, at, s.color, still)


func _show_preview(look: PortalLook, target: String) -> void:
	if target == "":
		return
	look.picture_key = target
	if _pictures.has(target):
		look.set_picture(_pictures[target])
		return
	if thumbnail_lookup.is_valid():
		_read_picture(target, String(thumbnail_lookup.call(target)))


func _on_preview_picture(address: String, path: String) -> void:
	_read_picture(address, path)


func _load_texture(look: PortalLook, portal: Portal) -> void:
	if portal.asset_base == "" or not ClassDB.class_exists("WebspaceUrl"):
		return
	var r: Dictionary = ClassDB.class_call_static("WebspaceUrl", "resolve", portal.asset_base, portal.style.texture)
	if not r.get("ok", false):
		return
	var url: String = r.url
	look.picture_key = url
	if _pictures.has(url):
		look.set_picture(_pictures[url])
		return
	var origins: Array = _runtime.current_manifest.get("allowed_origins", [])
	var got := await _runtime.fetch_asset(url, "", 0, TEXTURE_PRIORITY, origins, TEXTURE_MAX_BYTES)
	if got.ok:
		_read_picture(url, got.path)
		_runtime.release_asset(got.pin)


## Decodes a picture file on a worker and hands it to every look that
## wants it (by target address, or by texture URL).
func _read_picture(key: String, path: String) -> void:
	if path == "" or not _wants(key):
		return
	WorkerThreadPool.add_task(_decode.bind(key, path), false, "portal picture")


func _decode(key: String, path: String) -> void:
	var img := ImageKind.load_file(path)
	if img and not img.is_compressed():
		img.generate_mipmaps()
		_got_picture.call_deferred(key, img)


func _got_picture(key: String, img: Image) -> void:
	var tex := ImageTexture.create_from_image(img)
	if _pictures.size() >= PICTURES_MAX:
		_pictures.erase(_pictures.keys()[0])
	_pictures[key] = tex
	for look in looks:
		if look.picture_key == key:
			look.set_picture(tex)


func _wants(key: String) -> bool:
	for look in looks:
		if look.picture_key == key:
			return true
	return false
