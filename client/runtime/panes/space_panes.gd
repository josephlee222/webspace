class_name SpacePanes
extends Node
## The open space's 2D panes in the world (v0.2 M11.3, M11.5): finds the
## WS_pane nodes in the scene and its chunks, fetches each pane's document
## (logic.json panes.<name>.document) and the images it shows from the
## space's own server, and puts a PaneSurface on every node. The app makes
## the 2D view for each surface (surface_added) and fills it in. A pane
## with no node is a sheet only: its document comes once it shows.
##
## Budget: four times a second the panes on screen within FREEZE_M metres
## are ranked by distance and the nearest MAX_LIVE are live (they render
## changes and tick countdowns); the rest freeze on their last picture.
## Documents are parsed and images decoded on worker threads.

## A surface for a pane node, ready for its view.
signal surface_added(surface: PaneSurface)
## A pane's document came in (or failed: document {} and why).
signal document_ready(pane: String, document: Dictionary, problem: String)
## An image asked for by image() is ready (or failed: image() returns null).
signal image_loaded(path: String)
## The 4 Hz beat (AppPanes checks walking up to panes on it).
signal ticked
## The space closed: every surface is gone.
signal cleared

const MAX_LIVE := 4
const FREEZE_M := 30.0
const TICK_S := 0.25
const MAX_DOCUMENT_BYTES := 64 * 1024
## Image files: bytes, and pixels a side; shown at most TEXTURE_PX a side.
const MAX_IMAGE_BYTES := 2 * 1024 * 1024
const MAX_IMAGE_PX := 2048
const TEXTURE_PX := 1024
const MAX_IMAGES := 16
const PRIORITY := -8  # after the scene and chunks, before sounds

var runtime: SpaceRuntime
var logic: SpaceLogic
## Where panes are seen from (tests set it).
var camera := func() -> Camera3D: return get_viewport().get_camera_3d()
var surfaces: Array[PaneSurface] = []
## pane -> {document, problem} once fetched.
var documents := {}

var _nodes: Array[Node3D] = []  # WS_pane nodes waiting for logic.json
var _fetching := {}  # pane -> true
var _images := {}  # path -> Texture2D, or null while loading / failed
var _image_order: PackedStringArray = []
var _gen := 0
var _since_tick := 0.0


func _init() -> void:
	name = "Panes"


func attach(rt: SpaceRuntime, l: SpaceLogic) -> void:
	runtime = rt
	logic = l
	rt.loaded.connect(func(_u: String, _m: Dictionary, root: Node3D, _a: Transform3D, _i: SpaceInfo) -> void:
		clear()
		add(root))
	rt.closed.connect(clear)
	if rt.chunks:
		rt.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: add(root))
	follow(l)


## Follows a space's logic: its start (a new logic.json, a full state) and
## each pane that starts showing, which may arrive in any room update.
func follow(l: SpaceLogic) -> void:
	logic = l
	l.changed.connect(_sync)
	l.panes_changed.connect(_fetch_shown)


## Looks for pane nodes in a scene that came in (the space or a chunk).
func add(root: Node3D) -> void:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_meta(WsPaneExtension.META) and n is Node3D:
			_nodes.append(n)
		stack.append_array(n.get_children())
	_sync()


func clear() -> void:
	_gen += 1
	for s in surfaces:
		if is_instance_valid(s):
			s.queue_free()
	surfaces.clear()
	_nodes.clear()
	documents.clear()
	_fetching.clear()
	_images.clear()
	_image_order.clear()
	cleared.emit()


## Panes the open space has surfaces for.
func pane_names() -> PackedStringArray:
	var out := PackedStringArray()
	for s in surfaces:
		if not out.has(s.pane):
			out.append(s.pane)
	return out


## Surfaces showing `pane`.
func surfaces_of(pane: String) -> Array[PaneSurface]:
	var out: Array[PaneSurface] = []
	for s in surfaces:
		if s.pane == pane and is_instance_valid(s):
			out.append(s)
	return out


## The pane a ray hits first (its surface), if nothing solid is in front.
func hit(from: Vector3, dir: Vector3, max_m := FREEZE_M) -> PaneSurface:
	var best: PaneSurface = null
	var best_d := max_m
	for s in surfaces:
		if not is_instance_valid(s) or not s.visible:
			continue
		var p: Variant = s.hit(from, dir)
		if p == null:
			continue
		var d := from.distance_to(s.global_transform * Vector3(p.x, p.y, 0.0))
		if d < best_d:
			best_d = d
			best = s
	if best and _blocked(from, dir, best_d):
		return null
	return best


## A file of the space as a texture, or null while it loads (image_loaded
## follows) or when it can't be shown.
func image(path: String) -> Texture2D:
	if _images.has(path):
		return _images[path]
	_images[path] = null
	_image_order.append(path)
	if _image_order.size() > MAX_IMAGES:
		_images.erase(_image_order[0])
		_image_order.remove_at(0)
	_fetch_image(_gen, path)
	return null


## Gives a pane's document directly (tests and the screen catalog; the
## space's own documents come from its server).
func put_document(pane: String, doc: Dictionary, problem := "") -> void:
	_fetching[pane] = true
	_done(_gen, pane, doc, problem)


## Gives an image directly (tests and the screen catalog).
func put_image(path: String, tex: Texture2D) -> void:
	if not _images.has(path):
		_image_order.append(path)
	_images[path] = tex
	image_loaded.emit(path)


## Counts for the debug menu: {panes, live, renders}.
func stats() -> Dictionary:
	var live := 0
	var renders := 0
	var cam: Camera3D = camera.call()
	for s in surfaces:
		if is_instance_valid(s):
			live += 1 if s.live and s.on_screen(cam) else 0
			renders += s.renders
	return {panes = surfaces.size(), live = live, renders = renders, images = _image_order.size()}


func _process(delta: float) -> void:
	_since_tick += delta
	if _since_tick < TICK_S or surfaces.is_empty():
		return
	_since_tick = 0.0
	update_live()
	for s in surfaces:
		if s.live and s.visible:
			s.tick()
	ticked.emit()


## Picks the live panes now (the 4 Hz beat does this; tests call it).
func update_live() -> void:
	var cam: Camera3D = camera.call()
	var ranked: Array = []
	for s in surfaces:
		if not is_instance_valid(s):
			continue
		var d := cam.global_position.distance_to(s.global_position) if cam else 0.0
		if s.on_screen(cam) and d <= FREEZE_M:
			ranked.append([d, s])
		else:
			s.set_live(false)
	ranked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in ranked.size():
		(ranked[i][1] as PaneSurface).set_live(i < MAX_LIVE)


## Makes surfaces for pane nodes that logic.json names, and fetches the
## documents of sheet-only panes that show.
func _sync() -> void:
	if logic == null or logic.def == null:
		return
	var waiting: Array[Node3D] = []
	for n in _nodes:
		if not is_instance_valid(n):
			continue
		var meta: Dictionary = n.get_meta(WsPaneExtension.META)
		if not logic.def.panes.has(meta.name):
			waiting.append(n)  # maybe a later logic.json (a reload) names it
			continue
		var s := PaneSurface.create(meta.name, meta.size, _texture_size(meta.name, meta.size))
		var doc: Dictionary = documents.get(meta.name, {}).get("document", {})
		if doc.has("width"):
			s.set_design(doc.texture, doc.width)  # a chunk's node for a document already here
		n.add_child(s)
		surfaces.append(s)
		surface_added.emit(s)
		_fetch_document(meta.name)
	_nodes = waiting
	_fetch_shown(PackedStringArray(logic.def.panes.keys()))


## A pane with no node (a sheet only, such as a quiz's personal answer
## sheet) needs its document once it shows.
func _fetch_shown(names: PackedStringArray) -> void:
	if logic == null or logic.def == null:
		return
	for pane in names:
		if logic.def.panes.has(pane) and not _fetching.has(pane) and logic.pane_state(pane).visible:
			_fetch_document(pane)


func _texture_size(pane: String, size_m: Vector2) -> Vector2i:
	var doc: Dictionary = documents.get(pane, {}).get("document", {})
	var t: Vector2i = doc.get("texture", Vector2i.ZERO)
	if t != Vector2i.ZERO:
		return t
	# Until the document says: 256 px a metre, at most 1024 a side.
	var px := size_m * 256.0
	var k := minf(1.0, float(TEXTURE_PX) / maxf(px.x, px.y))
	return Vector2i((px * k).round())


func _fetch_document(pane: String) -> void:
	if _fetching.has(pane):
		if documents.has(pane):  # a new surface for a loaded document
			document_ready.emit(pane, documents[pane].document, documents[pane].problem)
		return
	_fetching[pane] = true
	var gen := _gen
	var file: String = logic.def.panes[pane].document
	if file == "":
		_done(gen, pane, {}, tr("This pane has no document"))
		return
	var url := _resolve(file)
	if url == "":
		_done(gen, pane, {}, tr("This pane's document is not on the space's server"))
		return
	var r: Dictionary = await runtime.fetch_asset(url, "", 0, PRIORITY, [_origin()], MAX_DOCUMENT_BYTES)
	if gen != _gen:
		runtime.release_asset(r.get("pin", ""))
		return
	if not r.ok:
		print("webspace: pane %s: %s" % [pane, r.message])
		_done(gen, pane, {}, tr("This pane's document could not be loaded"))
		return
	WorkerThreadPool.add_task(_parse.bind(gen, pane, String(r.path), String(r.pin)))


## Worker thread: reads and checks a document.
func _parse(gen: int, pane: String, path: String, pin: String) -> void:
	_parsed.call_deferred(gen, pane, parse_document(FileAccess.get_file_as_bytes(path)), pin)


## WebspacePane.parse(), or a failure when the native library is missing.
static func parse_document(bytes: PackedByteArray) -> Dictionary:
	if not ClassDB.class_exists(&"WebspacePane"):
		return {ok = false, message = "no native library"}
	return ClassDB.class_call_static(&"WebspacePane", &"parse", bytes)


func _parsed(gen: int, pane: String, r: Dictionary, pin: String) -> void:
	runtime.release_asset(pin)
	if gen != _gen:
		return
	for p: String in r.get("problems", []):
		print("webspace: pane %s: %s" % [pane, p])
	if not r.get("ok", false):
		print("webspace: pane %s: %s" % [pane, r.get("message", "")])
		_done(gen, pane, {}, tr("This pane's document is not a webspace pane"))
		return
	_done(gen, pane, r.document, "")


func _done(gen: int, pane: String, doc: Dictionary, problem: String) -> void:
	if gen != _gen:
		return
	documents[pane] = {document = doc, problem = problem}
	if doc.has("texture"):
		for s in surfaces_of(pane):
			s.set_design(doc.texture, doc.width)
	document_ready.emit(pane, doc, problem)


func _fetch_image(gen: int, path: String) -> void:
	var url := _resolve(path)
	if url == "" or runtime == null:
		image_loaded.emit.call_deferred(path)
		return
	var r: Dictionary = await runtime.fetch_asset(url, "", 0, PRIORITY, [_origin()], MAX_IMAGE_BYTES)
	if gen != _gen:
		runtime.release_asset(r.get("pin", ""))
		return
	if not r.ok:
		print("webspace: pane image %s: %s" % [path, r.message])
		image_loaded.emit(path)
		return
	WorkerThreadPool.add_task(_decode.bind(gen, path, String(r.path), String(r.pin)))


## Worker thread: decodes an image and makes it at most TEXTURE_PX a side.
func _decode(gen: int, path: String, file: String, pin: String) -> void:
	var img := decode_image(FileAccess.get_file_as_bytes(file))
	_decoded.call_deferred(gen, path, img, pin)


func _decoded(gen: int, path: String, img: Image, pin: String) -> void:
	runtime.release_asset(pin)
	if gen != _gen or not _images.has(path):
		return
	_images[path] = ImageTexture.create_from_image(img) if img else null
	image_loaded.emit(path)


## PNG, JPEG or WebP bytes as an Image no bigger than TEXTURE_PX a side;
## null for anything else, or a picture over MAX_IMAGE_PX a side.
static func decode_image(bytes: PackedByteArray) -> Image:
	if bytes.size() < 12 or bytes.size() > MAX_IMAGE_BYTES:
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if bytes.slice(0, 8) == PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]):
		err = img.load_png_from_buffer(bytes)
	elif bytes[0] == 0xFF and bytes[1] == 0xD8:
		err = img.load_jpg_from_buffer(bytes)
	elif bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		err = img.load_webp_from_buffer(bytes)
	if err != OK or img.is_empty() or maxi(img.get_width(), img.get_height()) > MAX_IMAGE_PX:
		return null
	var longest := maxi(img.get_width(), img.get_height())
	if longest > TEXTURE_PX:
		var k := float(TEXTURE_PX) / longest
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	return img


func _blocked(from: Vector3, dir: Vector3, d: float) -> bool:
	var world := get_viewport().find_world_3d() if is_inside_tree() else null
	if world == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, from + dir.normalized() * maxf(d - BLOCK_SLACK_M, 0.0))
	return not world.direct_space_state.intersect_ray(q).is_empty()


## A wall right behind a pane is not in front of it.
const BLOCK_SLACK_M := 0.15


func _base() -> String:
	return String(runtime.current_manifest.get("url", "")) if runtime else ""


func _origin() -> String:
	var base := _base()
	if base == "" or not ClassDB.class_exists(&"WebspaceUrl"):
		return ""
	var u: Dictionary = ClassDB.class_call_static(&"WebspaceUrl", &"parse", base)
	return String(u.get("origin", ""))


## A path of the space as a URL on its own server ("" when it isn't).
func _resolve(path: String) -> String:
	var base := _base()
	if base == "" or path == "" or not ClassDB.class_exists(&"WebspaceUrl"):
		return ""
	var r: Dictionary = ClassDB.class_call_static(&"WebspaceUrl", &"resolve", base, path)
	if not r.get("ok", false):
		return ""
	var o := _origin()
	var u: Dictionary = ClassDB.class_call_static(&"WebspaceUrl", &"parse", String(r.url))
	return String(r.url) if o != "" and String(u.get("origin", "")) == o else ""
