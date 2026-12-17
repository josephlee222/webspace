class_name AvatarImporter
extends RefCounted
## Imports an avatar file a person picked (v0.2 M9.3): VRM 1.0, VRM 0.x or
## a rigged glTF binary.
##
## On a worker thread: hash the bytes and check them against the phone
## budget with core's reader (WebspaceAvatar.inspect: size, triangles,
## textures, materials, bones, spring chains). A file that fits is stored
## in AvatarLibrary and built once (retarget + springs, also on a worker),
## so a file that can't be animated is refused now rather than later.
##
##     var result := await AvatarImporter.new().import_bytes(bytes, "me.vrm")
##     if result.ok: Settings.set_value(UserSettings.AVATAR, AvatarLibrary.setting_of(result.id))

signal finished(result: Result)

## Files larger than this are refused before they are read any further.
const HARD_LIMIT := 64 * 1024 * 1024


## error: "" when ok, else one of the avatar_* kinds in ErrorCatalog without
## the prefix: too_large, not_avatar, no_rig, over_budget, bones, unreadable.
class Result:
	extends RefCounted
	var ok := false
	var error := ""
	var id := ""
	var file_name := ""
	## WebspaceAvatar.inspect() of the file ({} when too large to read).
	var info := {}
	## Humanoid bones the skeleton lacks (error "bones").
	var missing: Array = []
	## Bones that just follow their parents (hair without springs, fingers...).
	var unplaced := PackedStringArray()


var _task := -1
var _keep: AvatarImporter  # alive while the worker runs, even if the caller lets go


func import_bytes(bytes: PackedByteArray, file_name: String) -> Result:
	var r := Result.new()
	r.file_name = file_name.get_file()
	if bytes.size() > HARD_LIMIT:
		r.error = "too_large"
		return r
	_keep = self
	_task = WorkerThreadPool.add_task(_check.bind(bytes, r), false, "avatar import")
	await finished
	if not r.info.get("ok", false):
		r.error = "not_avatar"
		return r
	if not r.info.get("skinned", false):
		r.error = "no_rig"
		return r
	if not r.info.get("fits", false):
		r.error = "over_budget"
		return r
	var known := not AvatarLibrary.meta(r.id).is_empty()
	var report := {}
	var scene := await AvatarLibrary.load_scene(r.id, report)
	if scene == null:
		if not known:
			AvatarLibrary.remove(r.id)
		r.error = String(report.get("error", "unreadable"))
		r.missing = report.get("missing", [])
		return r
	r.unplaced = report.get("unplaced", PackedStringArray())
	var old := AvatarLibrary.meta(r.id)
	AvatarLibrary.save_meta(r.id, {
		title = r.info.get("title", ""), author = r.info.get("author", ""), format = r.info.get("format", ""),
		file_name = r.file_name, added = old.get("added", int(Time.get_unix_time_from_system())),
		measures = r.info.get("measures", []), unplaced = r.unplaced.size(),
	})
	r.ok = true
	return r


# Worker thread: hash, inspect, store.
func _check(bytes: PackedByteArray, r: Result) -> void:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	r.id = h.finish().hex_encode()
	r.info = WebspaceAvatar.inspect(bytes)
	if r.info.get("ok", false) and r.info.get("skinned", false) and r.info.get("fits", false):
		var path := AvatarLibrary.path_of(r.id)
		if not FileAccess.file_exists(path):
			DirAccess.make_dir_recursive_absolute(AvatarLibrary.dir)
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f:
				f.store_buffer(bytes)
	_done.call_deferred(r)


func _done(r: Result) -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	finished.emit(r)
	_keep = null
