extends GutTest
## Compatibility run, old app side (v0.2 M11.13, v0.3 M18.15;
## docs/compatibility.md).
##
## `python tools/build.py compat` copies this file into a checkout of the
## last release (COMPAT_OLD, 0.2.1) and runs it there, against the NEW wsd
## serving the NEW sample spaces (packed, as the hosted servers serve them),
## while new load bots (protocol 4, shared custom avatars, notice-board
## presses that make logic traffic) walk the plaza. So it may only use what
## the 0.2.1 app has: SpaceRuntime, PresenceSync, RemoteAvatar,
## AvatarCatalog.
##
##   COMPAT_URL     the new wsd, e.g. http://127.0.0.1:41234
##   COMPAT_SPACES  the spaces it serves, comma-separated
##   COMPAT_BOTS    how many bots are in the plaza
##   COMPAT_REPORT  written when every test ran (build.py checks it)

const OTHER_AVATAR := &"bo"

var _base := OS.get_environment("COMPAT_URL")
var _runtime: SpaceRuntime
var _cache := ""
var _store := ""
var _results := {}


func before_each() -> void:
	var stamp := Time.get_ticks_usec()
	_cache = OS.get_cache_dir().path_join("webspace-compat-cache-%d" % stamp)
	_store = OS.get_cache_dir().path_join("webspace-compat-id-%d" % stamp)
	_runtime = SpaceRuntime.new()
	_runtime.cache_dir = _cache
	add_child_autofree(_runtime)


func after_each() -> void:
	_remove_dir(_cache)
	_remove_dir(_store)


func after_all() -> void:
	var path := OS.get_environment("COMPAT_REPORT")
	if path == "" or _results.size() < 3 or _results.values().has(false):
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(_results))
	f.close()


## Every new space opens in the old app: the manifest parses (new keys such
## as environment.skybox, logic and lights are skipped), the packed scene
## imports with its new glTF extensions ignored, and portals still resolve.
func test_new_spaces_open() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var ok := true
	for space_name in OS.get_environment("COMPAT_SPACES").split(",", false):
		var r := await _open("%s/%s" % [_base, space_name])
		assert_eq(r.kind, "loaded", "%s opens in the old app: %s" % [space_name, r.get("message", "")])
		if r.kind != "loaded":
			ok = false
			continue
		var meshes := _runtime.current_root.find_children("*", "MeshInstance3D", true, false)
		assert_gt(meshes.size(), 0, "%s has something to see" % space_name)
		assert_eq(_runtime.current_manifest.get("realtime_session", ""), _base + "/api/session",
			"%s offers its room to the old app" % space_name)
		ok = ok and meshes.size() > 0
	var portals := {"gallery": ["quiz_gate", "/quiz#entrance"], "quiz": ["gallery_gate", "/gallery#quiz_door"]}
	for space_name: String in portals:
		var r := await _open("%s/%s" % [_base, space_name])
		if r.kind != "loaded":
			ok = false
			continue
		var link: Array = portals[space_name]
		var portal := _portal(link[0])
		assert_not_null(portal, "%s has its %s portal" % [space_name, link[0]])
		if portal:
			assert_eq(portal.target, _base + link[1])
		ok = ok and portal != null and portal.target == _base + link[1]
	# A styled portal (v0.3 M16: frame, swirl, sounds, warp) is a plain
	# portal to this app, and it still walks through.
	var plaza := await _open(_base + "/plaza")
	var gate := _portal("gallery_gate") if plaza.kind == "loaded" else null
	assert_not_null(gate, "the plaza has its styled gallery gate")
	if gate:
		var through := await _open("", func() -> void: _runtime.open_portal(gate))
		assert_eq(through.kind, "loaded", "the old app walks through a styled portal")
		assert_true(String(_runtime.current_url).begins_with(_base + "/gallery"), "into the gallery")
		ok = ok and through.kind == "loaded"
	else:
		ok = false
	_results["spaces"] = ok and not is_failing()


## The old app in a room of the new wsd, with new visitors: two old apps
## see each other and each other's built-in avatar picks, see the bots
## (whose shared avatars they know of), chat, and stay joined while the
## bots press the notice board and Pip the greeter walks about (protocol 3
## apps get the room's logic without the NPCs, sets and portals of 4).
func test_room_with_new_visitors() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var r := await _open(_base + "/plaza")
	assert_eq(r.kind, "loaded")
	if r.kind != "loaded":
		return
	var manifest := _runtime.current_manifest
	var bots := int(OS.get_environment("COMPAT_BOTS"))
	var pa := _presence("Ada", "builtin:" + String(OTHER_AVATAR))
	var pb := _presence("Bo", "builtin:" + String(AvatarCatalog.DEFAULT))
	var problems: Array[String] = []
	for p: PresenceSync in [pa, pb]:
		p.problem.connect(func(kind: String, message: String) -> void: problems.append("%s: %s" % [kind, message]))
	assert_true(pa.join(manifest) and pb.join(manifest), "both join")
	await _until(func() -> bool: return pa.state == "joined" and pb.state == "joined", 10.0)
	assert_eq(pb.state, "joined")
	await _until(func() -> bool: return pb.users().size() == 2 + bots, 10.0)
	assert_eq(pb.users().size(), 2 + bots, "everyone, bots included")

	await _until(func() -> bool: return pb.remote(pa.your_id) != null, 5.0)
	var ada := pb.remote(pa.your_id)
	assert_not_null(ada)
	if ada:
		assert_eq(_model_of(ada), AvatarCatalog.scene(OTHER_AVATAR).resource_path, "Ada's pick reaches Bo")
	var people := [pa.your_id, pb.your_id]
	await _until(func() -> bool: return _bot_models(pb, people).size() == bots, 10.0)
	assert_eq(_bot_models(pb, people).size(), bots, "the bots are drawn")
	for u: Dictionary in pb.users():
		if not people.has(u.id):
			assert_true(String(u.get("avatar_url", "")).begins_with("sha256:"), "a bot's shared avatar is offered")

	watch_signals(pb)
	pa.send_chat("hello from an old app")
	await _until(func() -> bool: return get_signal_emit_count(pb, "chat_received") > 0, 5.0)
	assert_signal_emitted_with_parameters(pb, "chat_received", [pa.your_id, "Ada", "hello from an old app"])

	# Five seconds among the bots' presses.
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
	assert_eq(pa.state, "joined", "still in the room")
	assert_eq(pb.state, "joined", "still in the room")
	assert_eq(problems, [] as Array[String], "no room problems")
	pa.leave()
	pb.leave()
	_results["room"] = not is_failing()


## A space that needs a newer app (logic.json min_app, v0.3 M18.6) still
## opens, but its room turns the old app away with a kick that names both
## versions. The old app knows no such reason, so it reports a plain
## "kicked" problem with the server's message; the report records it for
## docs/compatibility.md.
func test_game_space_asks_for_an_update() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var r := await _open(_base + "/farm")
	assert_eq(r.kind, "loaded", "the farm opens to look around")
	if r.kind != "loaded":
		return
	var p := _presence("Cy", "builtin:" + String(AvatarCatalog.DEFAULT))
	var seen := []
	p.problem.connect(func(kind: String, message: String) -> void: seen.append([kind, message]))
	assert_true(p.join(_runtime.current_manifest))
	await _until(func() -> bool: return not seen.is_empty(), 10.0)
	assert_eq(seen.size(), 1, "one problem: %s" % [seen])
	if seen.is_empty():
		return
	assert_eq(seen[0][0], "kicked")
	assert_string_contains(seen[0][1], "needs app 0.3.0 or newer")
	assert_ne(p.state, "joined", "not in the room")
	p.leave()
	_results["min_app"] = "%s: %s" % seen[0] if not is_failing() else false


# --- helpers ----------------------------------------------------------------


func _presence(who: String, avatar_url: String) -> PresenceSync:
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED  # posed by the test, not physics
	add_child_autofree(avatar)
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_store.path_join("%s.cfg" % who))
	p.display_name = who
	p.avatar_url = avatar_url
	add_child_autofree(p)
	p.track(avatar)
	return p


func _model_of(r: RemoteAvatar) -> String:
	var model := r.visual.get_node_or_null("Model") if r.visual else null
	return model.scene_file_path if model else ""


func _bot_models(p: PresenceSync, skip: Array) -> Array:
	var out := []
	for u: Dictionary in p.users():
		if skip.has(u.id):
			continue
		var r := p.remote(u.id)
		if r and _model_of(r) != "":
			out.append(_model_of(r))
	return out


func _portal(node_name: String) -> Portal:
	for n in _runtime.current_root.find_children("*", "Area3D", true, false):
		if n is Portal and String(n.get_parent().name) == node_name:
			return n
	return null


## Opens an address (or calls `start`) and waits for loaded/failed:
## {kind, message?}.
func _open(address: String, start := Callable()) -> Dictionary:
	var out := {}
	var on_loaded := func(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void:
		if out.is_empty():
			out.merge({"kind": "loaded"})
	var on_failed := func(kind: String, message: String, _u: String) -> void:
		if out.is_empty():
			out.merge({"kind": kind, "message": message})
	_runtime.loaded.connect(on_loaded)
	_runtime.failed.connect(on_failed)
	if start.is_valid():
		start.call()
	else:
		_runtime.open(address)
	await _until(func() -> bool: return not out.is_empty(), 60.0)
	_runtime.loaded.disconnect(on_loaded)
	_runtime.failed.disconnect(on_failed)
	if out.is_empty():
		out.kind = "timeout"
	return out


func _until(cond: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
