extends GutTest
## v0.2 M10.8: space logic through the room (protocol v3). Runs against a
## real wsd (WSD_BIN, as in test_presence.gd); skipped without it.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const WsdProcess := preload("res://tests/helpers/wsd_process.gd")

const LOGIC := {
	"format": "webspace-logic/1",
	"lights": {"lamps": {"nodes": ["Lamp"], "on": false}},
	"interactables": {"button": {"at": [0, 1, 0], "range": 3, "prompt": "Press"}},
	"panes": {"board": {}},
	"canvases": {"bench": {"at": [1, 0, 1], "size": [4, 4, 4], "voxel": 0.25, "palette": ["#c83c28", "#f0c850"],
		"builders": "everyone", "prompt": "Build"}},
}
const RULES := {
	"format": "webspace-rules/1",
	"vars": {"presses": 0},
	"private": {"secret": "b"},
	"rules": [
		{"when": "player.join", "do": [{"show_pane": "board", "data": {"title": "'Hello'", "count": 2}}]},
		{
			"when": "interact",
			"target": "button",
			"do": [{"add": "presses"}, {"light": "lamps", "on": true}, {"toast": "{{player.name}} pressed"}],
		},
	],
}

var _wsd := WsdProcess.new()
var _store := ""


func before_all() -> void:
	_wsd.start({
		"room/scene.glb": GlbBuilder.space({"lobby": [0, 0, 0]}, []),
		"room/space.json": JSON.stringify({
			"format": "webspace/1", "title": "Room", "scene": {"url": "scene.glb"}, "spawn": "lobby", "logic": "logic.json",
		}),
		"room/logic.json": JSON.stringify(LOGIC),
		"room/logic/rules.json": JSON.stringify(RULES),
	})


func after_all() -> void:
	_wsd.stop()


func before_each() -> void:
	_store = OS.get_cache_dir().path_join("webspace-gut-logic-%d" % Time.get_ticks_usec())


func after_each() -> void:
	WsdProcess._remove_dir(_store)


func test_full_state_on_join_then_a_press_lands() -> void:
	if _wsd.pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED
	add_child_autofree(avatar)
	avatar.global_position = Vector3(0.5, 0, 0)
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_store.path_join("seeds.cfg"))
	p.display_name = "Ada"
	add_child_autofree(p)
	p.track(avatar)
	var got: Array[Dictionary] = []
	p.logic_received.connect(func(e: Dictionary) -> void: got.append(e))
	assert_true(p.join(_wsd.manifest("room")))
	await _until(func() -> bool: return not got.is_empty(), 10.0)
	assert_eq(p.room_protocol, 5, "a 0.4.0 wsd speaks protocol 5")
	assert_true(p.room.has_logic())
	assert_false(got.is_empty(), "a full state after the Welcome")
	if got.is_empty():
		return
	var full: Dictionary = got[0]
	assert_eq(full.type, "logic")
	assert_true(full.full)
	assert_eq(full.vars.get("presses"), 0, "whole numbers are ints")
	assert_false(full.vars.has("secret"), "private variables stay on the server")
	assert_false(full.lights.lamps.on)
	assert_eq(full.panes.board.data, {"title": "Hello", "count": 2})
	assert_true(full.panes.board.visible)

	# Let the room see where we stand, then press.
	await _until(func() -> bool: return false, 0.3)
	assert_true(p.room.send_logic_input("interact", "button"))
	assert_false(p.room.send_logic_input("wave", "button"), "unknown kinds never leave the app")
	await _until(func() -> bool: return got.size() >= 3, 5.0)
	var changed := {}
	var toast := ""
	for e in got.slice(1):
		if e.type == "logic":
			changed.merge(e.vars, true)
			if e.lights.has("lamps"):
				changed["lamps"] = e.lights.lamps.on
		elif e.type == "logic_effect" and e.kind == "toast":
			toast = e.text
	assert_eq(changed.get("presses"), 1)
	assert_eq(changed.get("lamps"), true)
	assert_eq(toast, "Ada pressed")
	p.leave()


func test_builds_echo_with_their_sequence_number() -> void:
	if _wsd.pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var avatar := AvatarController.new()
	avatar.process_mode = Node.PROCESS_MODE_DISABLED
	add_child_autofree(avatar)
	avatar.global_position = Vector3(0.5, 0, 0)
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_store.path_join("seeds.cfg"))
	p.display_name = "Bo"
	add_child_autofree(p)
	p.track(avatar)
	var got: Array[Dictionary] = []
	p.logic_received.connect(func(e: Dictionary) -> void: got.append(e))
	assert_true(p.join(_wsd.manifest("room")))
	await _until(func() -> bool: return not got.is_empty(), 10.0)
	assert_true(p.room.has_canvases())
	var bench: Dictionary = got[0].canvases.get("bench", {}) if not got.is_empty() else {}
	assert_eq(bench.get("size"), Vector3i(4, 4, 4))
	assert_eq((bench.get("cells", PackedByteArray()) as PackedByteArray).size(), 64, "whole cells on join")
	assert_true(bench.get("can_build", false))
	await _until(func() -> bool: return false, 0.3)
	var edits := WebspaceCanvas.pack_edits(PackedInt32Array([0, 5]), PackedByteArray([1, 2]))
	assert_true(p.room.send_build("bench", edits, 7))
	assert_false(p.room.send_build("bench", PackedByteArray([1, 2]), 8), "torn edits never leave the app")
	var echo: Array = []
	await _until(func() -> bool:
		for e in got:
			if e.type == "canvas_edits":
				echo.assign(e.batches)  # lambdas capture locals by value: fill the array
		return not echo.is_empty(), 5.0)
	assert_eq(echo.size(), 1)
	if echo.size() == 1:
		assert_eq(echo[0].canvas, "bench")
		assert_eq(echo[0].seq, 7)
		assert_eq(echo[0].by, p.your_id)
		assert_eq(echo[0].edits, edits)
		assert_gt(echo[0].rev, bench.get("rev", 0))
	p.leave()


func _until(cond: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
