extends GutTest
## Compatibility run, old app side (v0.2 M11.13, v0.3 M18.15, v0.3.1 M19.39, 0.4.0 R.9
## and M25.9; docs/compatibility.md).
##
## `python tools/build.py compat` copies this file into a checkout of the
## last release (COMPAT_OLD, 0.3.1) and runs it there, against the NEW wsd
## serving the NEW sample spaces (packed, as the hosted servers serve them),
## while new load bots (protocol 4, shared custom avatars, notice-board
## presses that make logic traffic) walk the plaza. So it may only use what
## the 0.3.1 app has (SpaceRuntime, PresenceSync, RemoteAvatar,
## AvatarCatalog, SpaceLogic, SpacePanes, PaneModel), as 0.3.1 has them.
##
##   COMPAT_URL     the new wsd, e.g. http://127.0.0.1:41234
##   COMPAT_SPACES  the spaces it serves, comma-separated
##   COMPAT_SPACES_DIR  the folder it serves them from (pane documents)
##   COMPAT_BOTS    how many bots are in the plaza
##   COMPAT_REPORT  written when every test ran (build.py checks it)

const OTHER_AVATAR := &"bo"
## In reach of Mabel's stall on the farm (samples/farm logic.json: at
## [5.25, 0, 8], range 3), and her carrot seeds' price (logic/crops.json).
const MABEL_STALL := Vector3(3, 0, 8)
const CARROT_SEED := 5
## Seeds bought with the shop's stepper.
const SEEDS := 2
## Where the coin hunt of the space made in the editor (tools/compat/made_space.py,
## the coin_hunt piece's example) has its first coin.
const FIRST_COIN := Vector3(6, 0, 6)
## Spaces that ask for app 0.4.0: the Build Yard (canvases) and Picnic
## Park (its build bench and neon sign pieces).
const NEWER := ["yard", "picnic"]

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
	if path == "" or _results.size() < 5 or _results.values().has(false):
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

	# The admin page's Message everyone (0.4.0 R.9) reaches the old app as
	# a chat line from id 0, which it shows as "#0".
	var said := []
	pb.chat_received.connect(func(id: int, _who: String, text: String) -> void: said.append([id, text]))
	assert_eq(await _admin_post("broadcast", {"text": "Server note", "space": "/plaza"}), 200, "broadcast sent")
	await _until(func() -> bool: return said.has([0, "Server note"]), 5.0)
	assert_has(said, [0, "Server note"], "the server's line reaches the old app")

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


## The farm on a 0.3.1 app: the room lets it in (min_app 0.3.0, its rules
## now on 0.4.0 procs, which only the server reads), Mabel's shop parses
## with its steppers, and the Buy button's {{input.carrot}} fills with the
## stepper's number, which the rules read as that many seeds.
func test_farm_plays_with_new_panes() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var p := _presence("Cy", "builtin:" + String(AvatarCatalog.DEFAULT), MABEL_STALL)
	var problems := []
	p.problem.connect(func(kind: String, message: String) -> void: problems.append([kind, message]))
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var lights := SpaceLights.new()
	add_child_autofree(lights)
	logic.attach(_runtime, p, lights)  # before the space opens: it reads logic.json on loaded
	var r := await _open(_base + "/farm")
	assert_eq(r.kind, "loaded", "the farm opens")
	if r.kind != "loaded":
		return
	await _until(func() -> bool: return logic.def != null, 10.0)
	assert_not_null(logic.def, "the farm's logic.json loads")
	if logic.def == null:
		return
	assert_true(p.join(_runtime.current_manifest))
	await _until(func() -> bool: return logic.my_vars().has("coins") or not problems.is_empty(), 10.0)
	assert_eq(problems, [], "let in: the farm asks for 0.3.0")
	assert_eq(p.state, "joined")
	var coins := int(logic.my_vars().get("coins", 0))
	assert_gt(coins, 0, "a farmer's starting coins")

	# The shop as this app draws it.
	var bytes := FileAccess.get_file_as_bytes(OS.get_environment("COMPAT_SPACES_DIR").path_join(
		"farm").path_join(logic.def.panes["mabel_chat"].document))
	var parsed := SpacePanes.parse_document(bytes)
	assert_true(parsed.get("ok", false), "Mabel's pane parses: %s" % parsed.get("message", ""))
	var shop := PaneModel.make("mabel_chat", logic)
	shop.set_document(parsed.get("document", {}))
	var buy := _block(shop.blocks(), "buy_carrot")
	assert_false(buy.is_empty(), "the shop has a carrot Buy button")
	assert_not_null(_find(shop.blocks(), func(b: Dictionary) -> bool: return b.get("kind", "") == "stepper"),
		"the steppers are drawn")
	shop.set_input("carrot", SEEDS)
	var value := shop.fill(String(buy.get("value", "")))
	assert_eq(value, str(SEEDS), "the stepper's amount")

	assert_true(logic.interact("mabel"), "talk to Mabel")
	await _until(func() -> bool: return logic.personal_panes().has("mabel_chat"), 5.0)
	assert_true(logic.press_pane("mabel_chat", "go", "seeds"))
	# Seeds are private: the shop's data says how many this farmer has.
	var held := func() -> int: return int(logic.pane_state("mabel_chat").data.get("carrot_held", -1))
	await _until(func() -> bool: return held.call() >= 0, 5.0)
	assert_eq(held.call(), 0, "the seed list shows, none held yet")
	assert_true(logic.press_pane("mabel_chat", "buy_carrot", value), "Buy")
	await _until(func() -> bool: return int(logic.my_vars().get("coins", 0)) != coins, 5.0)
	await _until(func() -> bool: return held.call() == SEEDS, 2.0)
	assert_eq(held.call(), SEEDS, "the seeds bought")
	var spent := coins - int(logic.my_vars().get("coins", 0))
	assert_eq(spent, SEEDS * CARROT_SEED, "for their price")
	p.leave()
	_results["farm"] = "%d seeds for %d coins" % [SEEDS, spent] if not is_failing() else false


## The Build Yard (0.4.0 M21-B) and Picnic Park (M25.5) ask for app 0.4.0:
## an older app sees them but is turned away at the door with "Update to
## join" (app_too_old) instead of standing among benches it cannot draw.
func test_newer_spaces_ask_for_an_update() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	for space_name: String in NEWER:
		var p := _presence("Di" + space_name, "builtin:" + String(AvatarCatalog.DEFAULT))
		var problems := []
		p.problem.connect(func(kind: String, message: String) -> void: problems.append([kind, message]))
		var r := await _open("%s/%s" % [_base, space_name])
		assert_eq(r.kind, "loaded", "%s opens to look at" % space_name)
		if r.kind != "loaded":
			continue
		assert_true(p.join(_runtime.current_manifest))
		await _until(func() -> bool: return not problems.is_empty(), 10.0)
		assert_eq(problems.size(), 1, "%s: one problem: %s" % [space_name, problems])
		if problems.size() == 1:
			assert_eq(problems[0][0], "app_too_old", "turned away for its version")
			assert_string_contains(problems[0][1], "0.4.0")
		p.leave()
	_results["updates"] = not is_failing()


## A space made in the editor with pieces older apps know (0.4.0 M25.9,
## tools/compat/made_space.py): the room lets this app in (min_app 0.3.0
## from its pieces) and its coin hunt counts a coin, though the rules came
## from pieces this app has never heard of.
func test_made_space_plays() -> void:
	if _base == "":
		pending("run through `python tools/build.py compat`")
		return
	var p := _presence("Eve", "builtin:" + String(AvatarCatalog.DEFAULT), FIRST_COIN)
	var problems := []
	p.problem.connect(func(kind: String, message: String) -> void: problems.append([kind, message]))
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var lights := SpaceLights.new()
	add_child_autofree(lights)
	logic.attach(_runtime, p, lights)
	var r := await _open(_base + "/made")
	assert_eq(r.kind, "loaded", "the made space opens")
	if r.kind != "loaded":
		return
	await _until(func() -> bool: return logic.def != null, 10.0)
	assert_not_null(logic.def, "its logic.json loads")
	if logic.def == null:
		return
	assert_true(p.join(_runtime.current_manifest))
	await _until(func() -> bool: return logic.my_vars().has("hunt_score") or not problems.is_empty(), 10.0)
	assert_eq(problems, [], "let in: its pieces ask for 0.3.0")
	assert_eq(int(logic.my_vars().get("hunt_score", -1)), 0, "no coins yet")
	assert_true(logic.interact("hunt#0"), "pick up the first coin")
	await _until(func() -> bool: return int(logic.my_vars().get("hunt_score", 0)) == 1, 5.0)
	assert_eq(int(logic.my_vars().get("hunt_score", 0)), 1, "a coin counted")
	p.leave()
	_results["made"] = not is_failing()


# --- helpers ----------------------------------------------------------------


func _presence(who: String, avatar_url: String, at := Vector3.ZERO) -> PresenceSync:
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED  # posed by the test, not physics
	add_child_autofree(avatar)
	avatar.position = at
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_store.path_join("%s.cfg" % who))
	p.display_name = who
	p.avatar_url = avatar_url
	add_child_autofree(p)
	p.track(avatar)
	return p


## The first parsed button (nested in rows and columns) named `button_name`.
func _block(blocks: Array, button_name: String) -> Dictionary:
	var found: Variant = _find(blocks, func(b: Dictionary) -> bool:
		return b.get("kind", "") == "button" and String(b.get("name", "")) == button_name)
	return found if found != null else {}


## The first parsed block (rows and columns hold theirs in `children`)
## that passes `test`, or null.
func _find(blocks: Array, test: Callable) -> Variant:
	for b: Variant in blocks:
		if not b is Dictionary:
			continue
		if test.call(b):
			return b
		var inner: Variant = _find(b.get("children", []), test)
		if inner != null:
			return inner
	return null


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


## POSTs to the new wsd's admin API (open from this machine) and returns
## the HTTP status.
func _admin_post(what: String, body: Dictionary) -> int:
	var req := HTTPRequest.new()
	add_child_autofree(req)
	var headers := PackedStringArray(["Content-Type: application/json", "X-WSD-Admin: 1"])
	if req.request(_base + "/admin/api/" + what, headers, HTTPClient.METHOD_POST, JSON.stringify(body)) != OK:
		return 0
	var res: Array = await req.request_completed
	return int(res[1])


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
