class_name SharedAvatars
extends RefCounted
## Other people's avatars, shared through their space's own server (v0.2
## M9.10). Someone whose Hello said "sha256:<hex>" has their file at the
## room's avatars address + hex; it comes through the asset cache (checked
## against that hash, so a server can't swap it, and never fetched twice)
## and is built like an imported avatar, on a worker, after the same
## phone-budget check.
##
##     var shared := SharedAvatars.new()
##     shared.fetch = runtime.fetch_asset
##     shared.release = runtime.release_asset
##     var scene := await shared.scene_for(hex, room.get_avatars_url())
##
## A file that is missing, too big or doesn't build is remembered as failed
## for the session, so its owner just keeps their built-in stand-in.

## The prefix of a shared avatar in a Hello's avatar_url.
const REF := "sha256:"
## Files larger than this are refused while downloading (the server's limit).
const MAX_BYTES := 8 * 1024 * 1024
## Behind a space's own chunks.
const PRIORITY := 20

## (url, sha256, bytes, priority, origins, max_bytes) -> await {ok, path, pin, message}:
## SpaceRuntime.fetch_asset.
var fetch: Callable
## (pin): SpaceRuntime.release_asset.
var release: Callable

var _failed := {}  # hex -> why
var _loading := {}  # hex -> AvatarLibrary.Waiter


## The hex SHA-256 of a "sha256:<hex>" ref, else "".
static func id_of(avatar_url: String) -> String:
	if not avatar_url.begins_with(REF):
		return ""
	var id := avatar_url.trim_prefix(REF)
	return id if id.length() == 64 and id == id.to_lower() and id.is_valid_hex_number() else ""


func failed(id: String) -> bool:
	return _failed.has(id)


## Why `id` could not be shown ("" when it did not fail).
func failure(id: String) -> String:
	return _failed.get(id, "")


## The built avatar `id`, fetched from `base_url` (RoomConnection
## .get_avatars_url()) unless it is one of ours or already built; null when
## it can't be shown.
func scene_for(id: String, base_url: String) -> PackedScene:
	if id == "" or _failed.has(id):
		return null
	var ready := AvatarLibrary.cached(id)
	if ready:
		return ready
	if AvatarLibrary.has(id):  # the same file as one we imported
		return _remember(id, await AvatarLibrary.load_scene(id), "unreadable")
	if _loading.has(id):
		return await (_loading[id] as AvatarLibrary.Waiter).done
	if base_url == "" or not fetch.is_valid():
		return null
	var waiter := AvatarLibrary.Waiter.new()
	_loading[id] = waiter
	var got: Dictionary = await fetch.call(base_url + id, id, 0, PRIORITY, [], MAX_BYTES)
	var scene: PackedScene
	var why := String(got.get("message", "download"))
	if got.get("ok", false):
		var report := {}
		scene = await AvatarLibrary.load_scene(id, report, got.path)
		why = String(report.get("error", "unreadable"))
		if release.is_valid():
			release.call(got.pin)  # built: the cache may evict the file
	_loading.erase(id)
	scene = _remember(id, scene, why)
	waiter.done.emit(scene)
	return scene


func _remember(id: String, scene: PackedScene, why: String) -> PackedScene:
	if scene == null:
		_failed[id] = why
	return scene
