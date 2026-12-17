extends Node
## History and bookmarks for the whole app (plan M6.1), registered as the
## `Places` autoload. Wraps the native PlacesStore (core/places.cpp), which
## keeps one JSON file per device and saves it on a worker thread.
##
## Thumbnails are copied out of the asset cache into user://places/thumbs/
## (at most 320x180) so cache eviction cannot take them away; copying and
## decoding run on WorkerThreadPool, never on the main thread.
##
## Where places are stored is the native PlacesStorage interface: a synced
## store can replace the local file later without changing this API.

signal changed

const FILE := "user://places/places.json"
const THUMBS := "user://places/thumbs"
const THUMB_SIZE := Vector2i(320, 180)
const TEXTURE_CACHE := 48

## Null when the GDExtension is missing (then nothing is remembered).
var store: RefCounted  # PlacesStore
## "fresh", "ok", "corrupt", "too_new" or "" (no extension).
var load_result := ""

var _textures := {}  # path -> Texture2D, most recent last
var _decoding := {}  # path -> Array[Callable] waiting for it


func _ready() -> void:
	open(ProjectSettings.globalize_path(FILE))


func _exit_tree() -> void:
	if store:
		store.flush()


## (Re)opens the places file at an OS path; tests use their own file.
func open(path: String) -> void:
	if not ClassDB.class_exists("PlacesStore"):
		push_warning("Places: the webspace GDExtension is not loaded; history and bookmarks are off")
		return
	store = ClassDB.instantiate("PlacesStore")
	store.changed.connect(_on_changed)
	load_result = store.open(path)
	if load_result == "corrupt":
		push_warning("Places: %s was unreadable; kept a .bak and started empty" % path)
	_textures.clear()


func flush() -> bool:
	return store.flush() if store else true


## Records a visit when a space has opened. `thumbnail_source` is the
## space's thumbnail in the asset cache, if it has one; it is copied (and
## shrunk) into places on a worker thread. `keep_view`: the space has no
## picture of its own, so the entry keeps the one save_view() writes when
## the person leaves (v0.2 M7.20).
func record_visit(address: String, title: String, thumbnail_source := "", keep_view := false) -> void:
	if store == null or address == "":
		return
	var thumb := ""
	if thumbnail_source != "":
		thumb = thumbnail_path(address)
		_invalidate(thumb)
		WorkerThreadPool.add_task(_copy_thumbnail.bind(thumbnail_source, thumb), false, "places thumbnail")
	elif keep_view:
		thumb = thumbnail_path(address)
	store.visit(address, title, thumb)


## Saves a picture of the view as `address`'s thumbnail: cropped to 16:9,
## shrunk to THUMB_SIZE and encoded on a worker thread; `changed` follows
## once it is written. `done` (optional) gets the file's path.
func save_view(address: String, image: Image, done := Callable()) -> void:
	if image == null or image.is_empty() or address == "":
		return
	var path := thumbnail_path(address)
	WorkerThreadPool.add_task(_save_view.bind(image, path, done), false, "places view thumbnail")


func _save_view(image: Image, path: String, done: Callable) -> void:
	var img := fit_thumbnail(image)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var ok := img.save_png(path) == OK
	_view_saved.call_deferred(path, ok, done)


## `image` cropped to THUMB_SIZE's shape around its centre and shrunk to
## at most THUMB_SIZE (a copy).
static func fit_thumbnail(image: Image) -> Image:
	var img := image.duplicate() as Image
	var s := img.get_size()
	var want := float(THUMB_SIZE.x) / THUMB_SIZE.y
	var crop := Vector2i(s.x, roundi(s.x / want)) if float(s.x) / s.y < want else Vector2i(roundi(s.y * want), s.y)
	crop = crop.clamp(Vector2i.ONE, s)
	if crop != s:
		img = img.get_region(Rect2i((s - crop) / 2, crop))
	if crop.x > THUMB_SIZE.x:
		img.resize(THUMB_SIZE.x, THUMB_SIZE.y, Image.INTERPOLATE_BILINEAR)
	return img


func _view_saved(path: String, ok: bool, done: Callable) -> void:
	_invalidate(path)
	if ok:
		changed.emit()
	if done.is_valid():
		done.call(path if ok else "")


## Where an address's thumbnail is kept (one file per history entry).
func thumbnail_path(address: String) -> String:
	var key: String = ClassDB.class_call_static("PlacesStore", "history_key", address)
	return "%s/%s.png" % [THUMBS, key.sha256_text().substr(0, 24)]


func history(limit := 500) -> Array:
	return store.history(limit) if store else []


func search_history(query: String, limit := 200) -> Array:
	return store.search_history(query, limit) if store else []


func bookmarks() -> Array:
	return store.bookmarks() if store else []


func suggest(query: String, limit := 8) -> Array:
	return store.suggest(query, limit) if store else []


func is_bookmarked(address: String) -> bool:
	return store != null and address != "" and store.is_bookmarked(address)


## Adds or removes a bookmark for `address`. Returns true when it is now
## bookmarked.
func toggle_bookmark(address: String, title: String) -> bool:
	if store == null or address == "":
		return false
	if store.is_bookmarked(address):
		store.remove_bookmark(address)
		return false
	store.add_bookmark(address, title)
	return true


func remove_bookmark(address: String) -> void:
	if store:
		store.remove_bookmark(address)


func rename_bookmark(address: String, title: String) -> void:
	if store:
		store.rename_bookmark(address, title)


func remove_history(address: String) -> void:
	if store:
		store.remove_history(address)


func history_count() -> int:
	return store.history_size() if store else 0


func clear_history() -> void:
	if store:
		store.clear_history()


## Calls `done(texture)` with the thumbnail at `path` (null if missing),
## decoding it on a worker thread the first time.
func load_thumbnail(path: String, done: Callable) -> void:
	if path == "":
		done.call(null)
		return
	if _textures.has(path):
		var tex: Texture2D = _textures[path]
		_textures.erase(path)
		_textures[path] = tex  # most recent last
		done.call(tex)
		return
	if _decoding.has(path):
		_decoding[path].append(done)
		return
	_decoding[path] = [done]
	WorkerThreadPool.add_task(_decode.bind(path), false, "places thumbnail decode")


func _decode(path: String) -> void:
	var img := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	_decoded.call_deferred(path, img)


func _decoded(path: String, img: Image) -> void:
	var tex: Texture2D = ImageTexture.create_from_image(img) if img and not img.is_empty() else null
	if tex:
		_textures[path] = tex
		while _textures.size() > TEXTURE_CACHE:
			_textures.erase(_textures.keys()[0])
	for done: Callable in _decoding.get(path, []):
		if done.is_valid():
			done.call(tex)
	_decoding.erase(path)


static func _copy_thumbnail(source: String, dest: String) -> void:
	var img := Image.load_from_file(source)
	if img == null or img.is_empty():
		return
	var s := img.get_size()
	var f := minf(1.0, minf(float(THUMB_SIZE.x) / s.x, float(THUMB_SIZE.y) / s.y))
	if f < 1.0:
		img.resize(maxi(1, roundi(s.x * f)), maxi(1, roundi(s.y * f)), Image.INTERPOLATE_BILINEAR)
	DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
	img.save_png(dest)


func _invalidate(path: String) -> void:
	_textures.erase(path)


func _on_changed() -> void:
	for path: String in store.take_orphan_thumbnails():
		_invalidate(path)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	changed.emit()


## "Just now", "5 min ago", "2 h ago", "Yesterday", "Monday", "Dec 12".
static func when(unix: int, now := -1) -> String:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var ago := now - unix
	if ago < 60:
		return TranslationServer.translate("Just now")
	if ago < 3600:
		return TranslationServer.translate("%d min ago") % (ago / 60)
	var local_bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var today := (now + local_bias) / 86400
	var day := (unix + local_bias) / 86400
	if day == today:
		return TranslationServer.translate("%d h ago") % (ago / 3600)
	if day == today - 1:
		return TranslationServer.translate("Yesterday")
	var d := Time.get_datetime_dict_from_unix_time(unix + local_bias)
	if today - day < 7:
		const DAYS := ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
		return TranslationServer.translate(DAYS[d.weekday])
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	# Named parts: languages put the day first ("3 Mar") or last ("Mar 3").
	return TranslationServer.translate("{month} {day}").format(
		{month = TranslationServer.translate(MONTHS[d.month - 1]), day = d.day})


## Which day group a visit falls in, for History's headers (v0.2 M7.19):
## 0 today, 1 yesterday, 2 earlier (local days).
static func day_index(unix: int, now := -1) -> int:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var local_bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	return clampi((now + local_bias) / 86400 - (unix + local_bias) / 86400, 0, 2)


## A short form of when() for narrow cards (review M5): "Now", "5 min",
## "3 h", "Yesterday", "Mon", "Mar 3".
static func when_short(unix: int, now := -1) -> String:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	var ago := now - unix
	if ago < 60:
		return TranslationServer.translate("Now")
	if ago < 3600:
		return TranslationServer.translate("%d min") % (ago / 60)
	var local_bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var today := (now + local_bias) / 86400
	var day := (unix + local_bias) / 86400
	if day == today:
		return TranslationServer.translate("%d h") % (ago / 3600)
	if day == today - 1:
		return TranslationServer.translate("Yesterday")
	var d := Time.get_datetime_dict_from_unix_time(unix + local_bias)
	if today - day < 7:
		const DAYS := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
		return TranslationServer.translate(DAYS[d.weekday])
	return when(unix, now)


## The host (and port) of an address, for a card's second line.
static func host_of(address: String) -> String:
	var rest := address.get_slice("://", 1) if "://" in address else address
	return rest.get_slice("/", 0)


## A steady colour for an address without a thumbnail.
static func tint(address: String) -> Color:
	const TINTS := ["#5A7FB8", "#B98A6A", "#6C6F9E", "#5E9C86", "#3B6FD8", "#B8673A", "#3F8F6B"]
	return Color.html(TINTS[absi(host_of(address).hash()) % TINTS.size()])
