extends GutTest
## Compatibility run, new app side (v0.2 M11.13, v0.3 M18.15, v0.3.1
## M19.39, 0.4.0 M25.9; docs/compatibility.md): this app against the last
## release's wsd (0.3.1) serving the new sample spaces. That server speaks
## protocol 4 and runs the plaza's and the quiz's logic, but turns off logic
## whose files it can't read (0.4.0 procs, canvases and pieces: the farm,
## the yard, Picnic Park, a space made in the editor); it shares no avatars without
## [avatars]. The app must open every space, meet people in its rooms, keep
## the built-in avatar, get Pip and the quiz, and say that interactive parts
## are off on the farm instead of offering dead buttons.
##
## Run by `python tools/build.py compat`, which starts the old wsd and sets
## COMPAT_OLD_URL, COMPAT_SPACES and COMPAT_REPORT; skipped otherwise.

const FIXTURES := "res://tests/fixtures/avatars"

var _base := OS.get_environment("COMPAT_OLD_URL")
var _tmp := ""
var _old_library := ""
var _results := {}


func before_each() -> void:
	_tmp = OS.get_cache_dir().path_join("webspace-gut-compat-%d" % Time.get_ticks_usec())
	_old_library = AvatarLibrary.dir
	AvatarLibrary.dir = _tmp.path_join("library")
	AvatarLibrary.clear_cache()


func after_each() -> void:
	AvatarLibrary.dir = _old_library
	AvatarLibrary.clear_cache()
	_remove_dir(_tmp)


func after_all() -> void:
	var path := OS.get_environment("COMPAT_REPORT")
	if path == "" or _results.size() < 4 or _results.values().has(false):
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(_results))
	f.close()


func test_new_spaces_open_from_an_old_server() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var runtime := _runtime()
	var ok := true
	for space_name in OS.get_environment("COMPAT_SPACES").split(",", false):
		var r := await _open(runtime, "%s/%s" % [_base, space_name])
		assert_eq(r.kind, "loaded", "%s opens: %s" % [space_name, r.get("message", "")])
		ok = ok and r.kind == "loaded"
	_results["spaces"] = ok and not is_failing()


func test_room_on_an_old_server() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	# Ada imported an avatar; the old server can't share it.
	var bytes := FileAccess.get_file_as_bytes(FIXTURES.path_join("vrm1.vrm"))
	assert_gt(bytes.size(), 0, "avatar fixture (build.py assets)")
	var id := _sha256(bytes)
	DirAccess.make_dir_recursive_absolute(AvatarLibrary.dir)
	var f := FileAccess.open(AvatarLibrary.path_of(id), FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()

	var runtime := _runtime()
	var pa := _presence("Ada")
	pa.avatar_url = "builtin:bo"
	pa.custom_avatar = id
	var pb := _presence("Bo")
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var lights := SpaceLights.new()
	add_child_autofree(lights)
	logic.attach(runtime, pa, lights)
	var events: Array[Dictionary] = []
	pa.logic_received.connect(func(e: Dictionary) -> void: events.append(e))

	var r := await _open(runtime, _base + "/plaza")
	assert_eq(r.kind, "loaded")
	if r.kind != "loaded":
		return
	await _until(func() -> bool: return logic.def != null, 10.0)
	assert_not_null(logic.def, "the plaza's logic.json still loads (to show the space as it starts)")
	var manifest := runtime.current_manifest
	assert_true(pa.join(manifest) and pb.join(manifest))
	await _until(func() -> bool: return pa.state == "joined" and pb.state == "joined", 10.0)
	assert_eq(pa.state, "joined")
	assert_eq(pb.state, "joined")
	assert_eq(pa.room_protocol, 4, "a v0.3 room")
	assert_eq(pa.avatar_share().state, "unsupported", "no avatar upload without [avatars]")

	await _until(func() -> bool: return pb.people.remote(pa.your_id) != null, 5.0)
	var seen := pb.people.remote(pa.your_id)
	assert_not_null(seen, "Bo sees Ada")
	if seen:
		assert_eq(seen.custom_id, "", "no shared avatar to fetch")
		assert_false(seen.wearing_custom)

	watch_signals(pb)
	pa.send_chat("hello old server")
	await _until(func() -> bool: return get_signal_emit_count(pb, "chat_received") > 0, 5.0)
	assert_signal_emitted_with_parameters(pb, "chat_received", [pa.your_id, "Ada", "hello old server"])

	# The plaza's logic runs there (Pip the greeter, the notice board).
	await _until(func() -> bool: return events.any(func(e: Dictionary) -> bool: return e.get("full", false)), 5.0)
	assert_true(events.any(func(e: Dictionary) -> bool: return e.get("full", false)), "the plaza's state arrives")
	assert_eq(logic.status(), SpaceLogic.Status.ON)
	assert_true(logic.press_pane("board", "switch"), "the notice board hears a press")
	assert_true(logic.interact("greeter"), "Pip can be talked to")
	pa.leave()
	pb.leave()
	_results["room"] = not is_failing()


func test_quiz_runs_on_an_old_server() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var runtime := _runtime()
	var p := _presence("Cy")
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var lights := SpaceLights.new()
	add_child_autofree(lights)
	logic.attach(runtime, p, lights)
	var full := []
	p.logic_received.connect(func(e: Dictionary) -> void:
		if e.get("full", false):
			full.append(e))

	var r := await _open(runtime, _base + "/quiz")
	assert_eq(r.kind, "loaded")
	if r.kind != "loaded":
		return
	assert_true(p.join(runtime.current_manifest))
	await _until(func() -> bool: return not full.is_empty(), 10.0)
	assert_eq(p.room_protocol, 4, "a v0.3 room")
	assert_false(full.is_empty(), "the quiz's state arrives: its logic is all v0.3.0")
	assert_eq(logic.status(), SpaceLogic.Status.ON)
	p.leave()
	_results["quiz"] = not is_failing()


## The farm's rules are built on procs (0.4.0 R.11), which wsd 0.3.1
## refuses, so it serves the farm with its logic off: the app walks about
## with the others and says so instead of offering dead buttons.
func test_farm_logic_off_on_an_old_server() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var runtime := _runtime()
	var p := _presence("Dee")
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var lights := SpaceLights.new()
	add_child_autofree(lights)
	logic.attach(runtime, p, lights)
	var r := await _open(runtime, _base + "/farm")
	assert_eq(r.kind, "loaded")
	if r.kind != "loaded":
		return
	assert_true(p.join(runtime.current_manifest))
	await _until(func() -> bool: return p.state == "joined", 10.0)
	assert_eq(p.state, "joined", "the room lets this app in")
	await _until(func() -> bool: return logic.status() == SpaceLogic.Status.OFF, 5.0)
	assert_eq(logic.status(), SpaceLogic.Status.OFF)
	assert_eq(logic.status_note(), "Interactive parts are off on this server")
	assert_false(logic.interact("mabel"), "no dead conversation")
	p.leave()
	_results["farm"] = not is_failing()


# --- helpers ----------------------------------------------------------------


func _runtime() -> SpaceRuntime:
	var runtime := SpaceRuntime.new()
	runtime.cache_dir = _tmp.path_join("cache")
	add_child_autofree(runtime)
	return runtime


func _presence(who: String) -> PresenceSync:
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED
	add_child_autofree(avatar)
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_tmp.path_join("%s.cfg" % who))
	p.display_name = who
	add_child_autofree(p)
	p.track(avatar)
	return p


func _open(runtime: SpaceRuntime, address: String) -> Dictionary:
	var out := {}
	var on_loaded := func(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void:
		if out.is_empty():
			out.merge({"kind": "loaded"})
	var on_failed := func(kind: String, message: String, _u: String) -> void:
		if out.is_empty():
			out.merge({"kind": kind, "message": message})
	runtime.loaded.connect(on_loaded)
	runtime.failed.connect(on_failed)
	runtime.open(address)
	await _until(func() -> bool: return not out.is_empty(), 60.0)
	runtime.loaded.disconnect(on_loaded)
	runtime.failed.disconnect(on_failed)
	if out.is_empty():
		out.kind = "timeout"
	return out


func _until(cond: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


static func _sha256(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for file in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file))
	DirAccess.remove_absolute(path)
