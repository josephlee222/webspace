class_name AvatarLibrary
extends RefCounted
## The avatars a person imported (v0.2 M9.3), kept in user://avatars:
##
##   <id>.glb   the file as picked (id = its SHA-256, so the same file is
##              stored once and M9-B can share it by hash)
##   <id>.json  what the import found: title, author, format, measures...
##   <id>.png   its portrait for the avatar grid (ModelPreview capture)
##
## Settings > Avatar stores "custom:<id>" for an imported avatar.
## load_scene() builds the avatar (parse, retarget, springs) on a worker
## and keeps the PackedScene for later instances.

## Where they are kept (tests point it elsewhere).
static var dir := "user://avatars"
const PREFIX := "custom:"
## Built avatars kept in memory (PackedScenes share their meshes): your
## own few plus the 12 nearest people's (PresenceSync.MAX_CUSTOM).
const MAX_CACHED := 16

static var _scenes := {}  # id -> PackedScene
static var _loading := {}  # id -> Signal-carrying Waiter


## A loader that several callers can await.
class Waiter:
	signal done(scene: PackedScene)


static func path_of(id: String) -> String:
	return "%s/%s.glb" % [dir, id]


static func is_custom(setting: String) -> bool:
	return setting.begins_with(PREFIX)


static func id_of(setting: String) -> String:
	return setting.trim_prefix(PREFIX) if is_custom(setting) else ""


static func setting_of(id: String) -> String:
	return PREFIX + id


static func has(id: String) -> bool:
	return _valid_id(id) and FileAccess.file_exists(path_of(id))


## Imported avatar ids, newest first.
static func ids() -> PackedStringArray:
	var found := []
	if not DirAccess.dir_exists_absolute(dir):
		return PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == "glb" and _valid_id(f.get_basename()):
			var id := f.get_basename()
			found.append([int(meta(id).get("added", 0)), id])
	found.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] or (a[0] == b[0] and a[1] < b[1]))
	var out := PackedStringArray()
	for e: Array in found:
		out.append(e[1])
	return out


## What the import found ({} when unknown).
static func meta(id: String) -> Dictionary:
	if not _valid_id(id):
		return {}
	var text := FileAccess.get_file_as_string("%s/%s.json" % [dir, id])
	var d: Variant = JSON.parse_string(text) if text != "" else null
	return d if d is Dictionary else {}


static func save_meta(id: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open("%s/%s.json" % [dir, id], FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data, "\t"))


## The name to show: the file's own title, else the picked file's name.
static func title(id: String) -> String:
	var m := meta(id)
	var t := String(m.get("title", ""))
	return t if t != "" else String(m.get("file_name", "Avatar")).get_basename()


static func portrait(id: String) -> Texture2D:
	var path := "%s/%s.png" % [dir, id]
	if not _valid_id(id) or not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	return ImageTexture.create_from_image(img) if img else null


static func save_portrait(id: String, image: Image) -> void:
	if _valid_id(id) and image:
		DirAccess.make_dir_recursive_absolute(dir)
		image.save_png("%s/%s.png" % [dir, id])


static func remove(id: String) -> void:
	if not _valid_id(id):
		return
	for ext in ["glb", "json", "png"]:
		DirAccess.remove_absolute("%s/%s.%s" % [dir, id, ext])
	_scenes.erase(id)


## The built avatar if it is in memory, else null (see load_scene).
static func cached(id: String) -> PackedScene:
	return _scenes.get(id)


## Builds the avatar `id` (once; later calls get the same scene). Returns
## null when it is missing or no longer builds. `report` (optional) gets the
## builder's outcome: {ok, error, missing, unplaced}. `file` is where the
## file is when it is not one of ours (someone else's shared avatar in the
## asset cache): it is checked against the phone budget first, on the
## worker, like an import.
static func load_scene(id: String, report := {}, file := "") -> PackedScene:
	if _scenes.has(id):
		report.merge({ok = true}, true)
		return _scenes[id]
	var path := file if file != "" else path_of(id)
	if not _valid_id(id) or not FileAccess.file_exists(path):
		report.merge({ok = false, error = "missing"}, true)
		return null
	if _loading.has(id):
		var same: PackedScene = await (_loading[id] as Waiter).done
		report.merge({ok = same != null}, true)
		return same
	var waiter := Waiter.new()
	_loading[id] = waiter
	var motion := AvatarMotion.shared()  # main thread, before the worker reads it
	var outcome := {}
	var loader := SpaceLoader.new()
	loader.process = func(r: SpaceLoader.Result) -> void:
		var info := WebspaceAvatar.inspect(FileAccess.get_file_as_bytes(path))
		var refused := refusal(info)
		if refused != "":
			outcome.merge({ok = false, error = refused}, true)
			r.error = ERR_INVALID_DATA  # the loader frees the file's scene
			return
		var built := AvatarBuilder.build(r.root, r.state, info, motion)
		outcome.merge(built, true)
		if built.ok:
			r.root = built.root
		else:
			r.error = ERR_INVALID_DATA
	var result := await loader.load_glb(path)
	var scene: PackedScene
	if result.ok():
		scene = PackedScene.new()
		if scene.pack(result.root) != OK:
			scene = null
		result.root.free()
	else:
		outcome.merge({ok = false, error = outcome.get("error", "unreadable")}, false)
	if scene:
		if _scenes.size() >= MAX_CACHED:
			_scenes.erase(_scenes.keys()[0])
		_scenes[id] = scene
	outcome.erase("root")
	report.merge(outcome, true)
	_loading.erase(id)
	waiter.done.emit(scene)
	return scene


## Why WebspaceAvatar.inspect()'s answer can't be an avatar ("" when it
## can): not_avatar, no_rig or over_budget (ErrorCatalog avatar_* kinds).
static func refusal(info: Dictionary) -> String:
	if not info.get("ok", false):
		return "not_avatar"
	if not info.get("skinned", false):
		return "no_rig"
	if not info.get("fits", false):
		return "over_budget"
	return ""


## Forgets the built avatars (tests, and when memory runs low).
static func clear_cache() -> void:
	_scenes.clear()


static func _valid_id(id: String) -> bool:
	return id.length() == 64 and id.is_valid_hex_number()
