extends GutTest
## v0.2 M9.9-M9.11: sharing imported avatars through each space's server.
##
## The room test runs against a real wsd with [avatars] on (WSD_BIN, as in
## test_presence.gd); the rest are unit tests.

const FreePorts := preload("res://tests/helpers/free_ports.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const FIXTURES := "res://tests/fixtures/avatars"

var _wsd_pid := -1
var _port := 0
var _data := ""
var _tmp := ""
var _old_dir := ""


func before_all() -> void:
	var bin := OS.get_environment("WSD_BIN")
	if bin == "" or not FileAccess.file_exists(bin):
		return
	_data = OS.get_cache_dir().path_join("webspace-gut-shared-%d" % Time.get_ticks_usec())
	var dir := _data.path_join("room")
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join("scene.glb"), FileAccess.WRITE)
	f.store_buffer(GlbBuilder.space({"lobby": [0, 0, 0]}, []))
	f.close()
	f = FileAccess.open(dir.path_join("space.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": "webspace/1", "title": "Room", "scene": {"url": "scene.glb"}, "spawn": "lobby"}))
	f.close()
	_port = _free_port()
	var config := _data.path_join("wsd.toml")
	f = FileAccess.open(config, FileAccess.WRITE)
	f.store_string('listen = "127.0.0.1:%d"\ndata_dir = "."\n[avatars]\nenabled = true\ndir = "avatars"\n' % _port)
	f.close()
	_wsd_pid = OS.create_process(bin, ["serve", "--config", config])
	for i in 100:
		var c := StreamPeerTCP.new()
		if c.connect_to_host("127.0.0.1", _port) == OK:
			for j in 10:
				c.poll()
				if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
					c.disconnect_from_host()
					return
				OS.delay_msec(10)
		OS.delay_msec(50)


func after_all() -> void:
	if _wsd_pid > 0:
		OS.kill(_wsd_pid)
	if _data != "":
		_remove_dir(_data)


func before_each() -> void:
	_tmp = OS.get_cache_dir().path_join("webspace-gut-avatars-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_tmp)
	_old_dir = AvatarLibrary.dir
	AvatarLibrary.dir = _tmp.path_join("library")
	AvatarLibrary.clear_cache()


func after_each() -> void:
	AvatarLibrary.dir = _old_dir
	AvatarLibrary.clear_cache()
	_remove_dir(_tmp)


# --- who wears what ----------------------------------------------------------


func test_shared_refs_are_lowercase_sha256_only() -> void:
	var hex := "ab".repeat(32)
	assert_eq(SharedAvatars.id_of("sha256:" + hex), hex)
	assert_eq(SharedAvatars.id_of("sha256:" + hex.to_upper()), "")
	assert_eq(SharedAvatars.id_of("sha256:abc"), "")
	assert_eq(SharedAvatars.id_of("builtin:bo"), "")
	assert_eq(SharedAvatars.id_of("https://x.example/" + hex), "")


func test_stand_in_is_their_pick_or_comes_from_their_key() -> void:
	assert_eq(RemoteAvatar.stand_in_for("builtin:bo", "k"), &"bo")
	assert_eq(RemoteAvatar.stand_in_for("builtin:nobody", "k"), AvatarCatalog.DEFAULT)
	assert_eq(RemoteAvatar.stand_in_for("", "k"), AvatarCatalog.DEFAULT)
	var ref := "sha256:" + "cd".repeat(32)
	var picks := {}
	for i in 24:
		var key := "key-%d" % i
		var pick := RemoteAvatar.stand_in_for(ref, key)
		assert_eq(RemoteAvatar.stand_in_for(ref, key), pick, "the same person gets the same stand-in")
		assert_true(AvatarCatalog.MODELS.has(pick))
		picks[pick] = true
	assert_gt(picks.size(), 1, "different people get different stand-ins")


func test_remote_puts_their_avatar_on_and_takes_it_off() -> void:
	var r := RemoteAvatar.new()
	add_child_autofree(r)
	r.setup(3, "Ada", "sha256:" + "ef".repeat(32), "ada-key")
	assert_eq(r.custom_id, "ef".repeat(32))
	var stand_in := r.model
	assert_not_null(stand_in)
	assert_not_null(r.animator, "the stand-in animates")
	r.wear_custom(true)
	assert_false(r.wearing_custom, "nothing to wear before it is built")
	r.custom_scene = AvatarCatalog.scene(&"dee")
	r.wear_custom(true)
	assert_true(r.wearing_custom)
	assert_ne(r.model, stand_in)
	assert_not_null(r.animator)
	r.set_lod(RemoteAvatar.Lod.FAR)
	r.wear_custom(false)
	assert_false(r.wearing_custom)
	assert_false(r.visual.visible, "a new model keeps the level of detail")


func test_the_nearest_twelve_within_25_m_wear_theirs() -> void:
	var p := _offline_presence()
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	p.people.custom_viewer = viewer
	var dists := []
	for i in 14:
		dists.append(1.0 + i)  # 1 .. 14 m
	dists.append(26.0)
	var rs := []
	for i in dists.size():
		rs.append(_put_remote(p, i + 1, Vector3(dists[i], 0, 0)))
	p.people.update_custom_avatars()
	for i in rs.size():
		assert_eq(rs[i].wearing_custom, i < RoomPeople.MAX_CUSTOM, "person at %.0f m" % dists[i])

	# Someone walking up takes the furthest one's place.
	rs[12].position = Vector3(0.5, 0, 0)
	p.people.update_custom_avatars()
	assert_true(rs[12].wearing_custom, "now among the nearest")
	assert_false(rs[11].wearing_custom, "now the 13th")

	# Walking 1 m past the edge keeps it on (no flicker); 3 m takes it off.
	for i in [12, 13, 14]:
		rs[i].position = Vector3(30, 0, 0)
	p.people.update_custom_avatars()
	rs[0].position = Vector3(26, 0, 0)
	p.people.update_custom_avatars()
	assert_true(rs[0].wearing_custom, "still within the edge's margin")
	rs[0].position = Vector3(28, 0, 0)
	p.people.update_custom_avatars()
	assert_false(rs[0].wearing_custom)


func test_the_setting_and_mutes_decide_whose_show() -> void:
	var p := _offline_presence()
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	p.people.custom_viewer = viewer
	var a := _put_remote(p, 1, Vector3(2, 0, 0))
	var b := _put_remote(p, 2, Vector3(3, 0, 0))
	p.people.show_custom = RoomPeople.SHOW_NOBODY
	p.people.update_custom_avatars()
	assert_false(a.wearing_custom or b.wearing_custom)
	assert_null(a.custom_scene, "built avatars nobody may see are let go")
	a.custom_scene = AvatarCatalog.scene(&"cy")  # (the cache would bring them back)
	b.custom_scene = a.custom_scene
	p.people.show_custom = RoomPeople.SHOW_CHATTED
	p.people.chatted["key-2"] = true
	p.people.update_custom_avatars()
	assert_false(a.wearing_custom)
	assert_true(b.wearing_custom)
	p.people.show_custom = RoomPeople.SHOW_EVERYONE
	a.custom_scene = b.custom_scene
	p.people.mute(2)
	p.people.update_custom_avatars()
	assert_true(a.wearing_custom)
	assert_false(b.wearing_custom, "muted people wear their stand-in")


# --- fetching and building ----------------------------------------------------


func test_fetched_files_are_built_and_failures_remembered() -> void:
	var shared := SharedAvatars.new()
	var asked := []
	var released := []
	var files := {
		"aa".repeat(32): ProjectSettings.globalize_path(FIXTURES.path_join("vrm1.vrm")),
		"bb".repeat(32): ProjectSettings.globalize_path(FIXTURES.path_join("big.glb")),
	}
	shared.fetch = func(url: String, sha: String, _b: int, _p: int, _o: Array, max_bytes: int) -> Dictionary:
		asked.append([url, sha, max_bytes])
		await get_tree().process_frame
		if files.has(sha):
			return {ok = true, path = files[sha], pin = sha, message = ""}
		return {ok = false, path = "", pin = "", message = "not found"}
	shared.release = func(pin: String) -> void: released.append(pin)
	var base := "https://rooms.example/api/avatars/"

	var scene := await shared.scene_for("aa".repeat(32), base)
	assert_not_null(scene, "a VRM someone shared builds")
	assert_eq(asked[0], [base + "aa".repeat(32), "aa".repeat(32), Contract.MAX_AVATAR_BYTES])
	assert_eq(released, ["aa".repeat(32)], "unpinned once built")
	assert_eq(await shared.scene_for("aa".repeat(32), base), scene, "built once")
	assert_eq(asked.size(), 1)

	assert_null(await shared.scene_for("bb".repeat(32), base), "over the phone budget")
	assert_eq(shared.failure("bb".repeat(32)), "over_budget")
	assert_null(await shared.scene_for("cc".repeat(32), base))
	assert_true(shared.failed("cc".repeat(32)))
	assert_null(await shared.scene_for("cc".repeat(32), base))
	assert_eq(asked.size(), 3, "a failure is not fetched again")


# --- a real room ---------------------------------------------------------------


func test_people_see_each_others_shared_avatars() -> void:
	if _wsd_pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	# Ada imported vrm1.vrm.
	var bytes := FileAccess.get_file_as_bytes(FIXTURES.path_join("vrm1.vrm"))
	var id := _sha256(bytes)
	DirAccess.make_dir_recursive_absolute(AvatarLibrary.dir)
	var f := FileAccess.open(AvatarLibrary.path_of(id), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()

	var runtime := SpaceRuntime.new()
	runtime.cache_dir = _tmp.path_join("cache")
	add_child_autofree(runtime)
	var ada := _presence("Ada")
	ada.custom_avatar = id
	var bo := _presence("Bo")
	var fetched := []
	bo.people.shared.fetch = func(url: String, sha: String, b: int, p: int, o: Array, max_bytes: int) -> Dictionary:
		fetched.append(url)
		return await runtime.fetch_asset(url, sha, b, p, o, max_bytes)
	bo.people.shared.release = runtime.release_asset
	var viewer := Node3D.new()
	add_child_autofree(viewer)
	bo.people.custom_viewer = viewer

	assert_true(ada.join(_manifest()))
	await _until(func() -> bool: return ada.state == "joined", 10.0)
	assert_eq(ada.avatar_share().state, "shared", str(ada.avatar_share()))
	# Bo has never seen the file: it comes from the space's server.
	AvatarLibrary.dir = _tmp.path_join("bo-library")
	AvatarLibrary.clear_cache()
	assert_true(bo.join(_manifest()))
	await _until(func() -> bool: return bo.people.remote(ada.your_id) != null, 10.0)
	var seen := bo.people.remote(ada.your_id)
	assert_not_null(seen, "Bo sees Ada")
	if seen == null:
		return
	assert_eq(seen.custom_id, id)
	await _until(func() -> bool: return seen.wearing_custom, 15.0)
	assert_true(seen.wearing_custom, "Ada wears her own avatar for Bo")
	assert_eq(fetched, ["http://127.0.0.1:%d/api/avatars/%s" % [_port, id]])
	ada.leave()
	bo.leave()


# --- helpers -------------------------------------------------------------------


func _offline_presence() -> PresenceSync:
	var p := PresenceSync.new()
	add_child_autofree(p)
	return p


## A remote who shares an avatar that is already built (a built-in model
## stands in for it, to keep the test light).
func _put_remote(p: PresenceSync, id: int, at: Vector3) -> RemoteAvatar:
	var key := "key-%d" % id
	var ref := "sha256:" + ("%02x" % id).repeat(32)
	p.people._users[id] = {id = id, name = "P%d" % id, avatar_url = ref, key = key}
	var r := RemoteAvatar.new()
	r.setup(id, "P%d" % id, ref, key)
	r.custom_scene = AvatarCatalog.scene(&"cy")
	p.people.add_child(r)
	r.position = at
	p.people._remotes[id] = r
	return r


func _presence(who: String) -> PresenceSync:
	var a := AvatarController.new()
	a.process_mode = Node.PROCESS_MODE_DISABLED
	add_child_autofree(a)
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_tmp.path_join("%s.cfg" % who))
	p.display_name = who
	add_child_autofree(p)
	p.track(a)
	return p


func _manifest() -> Dictionary:
	var base := "http://127.0.0.1:%d" % _port
	return {"url": base + "/room/space.json", "realtime_session": base + "/api/session"}


func _until(cond: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


static func _sha256(bytes: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()


static func _free_port() -> int:
	return FreePorts.pick(19100)


static func _remove_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_remove_dir(path.path_join(sub))
	DirAccess.remove_absolute(path)
