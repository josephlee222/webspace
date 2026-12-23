extends GutTest
## Debug menu: modes, tabs, tools, log and cost.


class StubRoom:
	extends RefCounted
	var latency := 0
	var stats := {"bytes_in": 0, "bytes_out": 0, "frames_in": 0, "snapshots": 0, "late_snapshots": 0,
		"tick_rate": 20, "protocol": 2}

	func get_stats() -> Dictionary:
		return stats

	func get_rtt_ms() -> int:
		return 42

	func set_simulated_latency_ms(ms: int) -> void:
		latency = ms

	func get_simulated_latency_ms() -> int:
		return latency


class StubPresence:
	extends Node
	var room := StubRoom.new()
	var state := "joined"
	var your_id := 7
	var people := StubPeople.new()


class StubPeople:
	extends RefCounted

	func users() -> Array:
		return [{"id": 7}, {"id": 8}]

	func remote(_id: int) -> Node:
		return null


class StubRuntime:
	extends Node
	signal loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo)
	var current_url := "https://example.com/plaza"
	var current_file := ""
	var current_manifest := {"name": "Plaza", "version": "1.0"}
	var state := SpaceRuntime.State.READY
	var current_info: SpaceInfo
	var current_root: Node3D
	var reloads := 0
	var cleared := 0

	func cache_bytes() -> int:
		return 3 * 1024 * 1024

	func reload() -> void:
		reloads += 1

	func clear_cache(done := Callable()) -> void:
		cleared += 1
		if done.is_valid():
			done.call()


class StubRespawner:
	extends RefCounted
	var count := 0

	func respawn() -> void:
		count += 1


var _menu: DebugMenu
var _host: Control
var _runtime: StubRuntime
var _presence: StubPresence
var _respawner: StubRespawner


func before_each() -> void:
	Router.reset()
	_host = Control.new()
	_host.size = Vector2(1280, 720)
	add_child_autofree(_host)
	Router.mount(_host)
	_menu = DebugMenu.new()
	_menu.dev_tools = true
	add_child_autofree(_menu)
	_runtime = StubRuntime.new()
	_runtime.current_root = Node3D.new()
	_runtime.add_child(_runtime.current_root)
	_runtime.current_info = SpaceInfo.new()
	for spawn: String in ["entrance", "lobby"]:
		var point := Node3D.new()
		point.name = spawn
		point.position = Vector3(4, 0, 2) if spawn == "lobby" else Vector3.ZERO
		_runtime.current_root.add_child(point)
		_runtime.current_info.spawn_points[spawn] = point
	add_child_autofree(_runtime)
	_presence = StubPresence.new()
	add_child_autofree(_presence)
	_respawner = StubRespawner.new()
	_menu.attach(_runtime, _presence, _respawner)


func after_each() -> void:
	get_tree().debug_collisions_hint = false
	get_viewport().debug_draw = Viewport.DEBUG_DRAW_DISABLED
	Router.reset()


func _panel() -> DebugScreen:
	return Router.screen(DebugMenu.ROUTE) as DebugScreen


func _f3() -> InputEventAction:
	var e := InputEventAction.new()
	e.action = InputActions.TOGGLE_DEBUG
	e.pressed = true
	return e


func _touch(index: int, pressed: bool) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.pressed = pressed
	e.position = Vector2(100 * index, 100)
	return e


func test_f3_cycles_card_panel_hidden() -> void:
	assert_eq(_menu.mode, DebugMenu.Mode.HIDDEN)
	assert_false(_menu.card.visible)
	_menu._input(_f3())
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT)
	assert_true(_menu.card.visible and not Router.is_open(DebugMenu.ROUTE))
	_menu._input(_f3())
	assert_eq(_menu.mode, DebugMenu.Mode.FULL)
	assert_true(Router.is_open(DebugMenu.ROUTE) and not _menu.card.visible, "the full panel is a route")
	assert_eq(UiStack.top(), _panel(), "Esc and Back close the full panel")
	_menu._input(_f3())
	assert_eq(_menu.mode, DebugMenu.Mode.HIDDEN)
	assert_false(Router.is_open(DebugMenu.ROUTE))
	assert_false(_menu.is_processing(), "hidden costs nothing")


func test_back_closes_the_panel_to_the_rest_mode() -> void:
	_menu.rest_mode = DebugMenu.Mode.COMPACT  # Show frame rate is on
	_menu.set_mode(DebugMenu.Mode.FULL)
	Router.back()
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT, "Back goes back to the card")
	_menu.set_mode(DebugMenu.Mode.FULL)
	_menu.close()
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT)


func test_release_builds_without_dev_tools_get_the_card_only() -> void:
	_menu.dev_tools = false
	_menu.cycle()
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT)
	_menu.cycle()
	assert_eq(_menu.mode, DebugMenu.Mode.HIDDEN, "no full panel")
	_menu.dev_tools = true
	_menu.set_mode(DebugMenu.Mode.FULL)
	_menu.dev_tools = false
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT, "turning developer tools off closes the panel")


func test_three_finger_tap_cycles() -> void:
	for i in 3:
		_menu._input(_touch(i, true))
	for i in 3:
		_menu._input(_touch(i, false))
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT)
	for i in 2:
		_menu._input(_touch(i, true))
	for i in 2:
		_menu._input(_touch(i, false))
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT, "two fingers is a pinch, not a tap")
	for i in 3:
		_menu._input(_touch(i, true))
	_menu._tap_start_msec -= 1000  # held for a second
	for i in 3:
		_menu._input(_touch(i, false))
	assert_eq(_menu.mode, DebugMenu.Mode.COMPACT, "held too long")


func test_card_shows_values() -> void:
	_menu.set_mode(DebugMenu.Mode.COMPACT)
	await wait_process_frames(5)
	_menu.refresh()
	var text := _menu.card.label.text
	for word in ["fps", "worst", "draws", "memory", "rtt 42 ms"]:
		assert_string_contains(text, word)
	assert_true(RegEx.create_from_string("\\d+ fps").search(text) != null, "fps value: %s" % text)
	assert_gt(_menu.card.graph.samples.size(), 1, "graph has frames")
	await wait_process_frames(2)
	assert_eq(UiAudit.past_corners(_menu), PackedStringArray(), "every line inside the card's corners")


func test_tabs_fill_from_the_app() -> void:
	_menu.set_mode(DebugMenu.Mode.FULL)
	await wait_process_frames(5)
	var panel := _panel()
	panel._show_tab("Performance")
	assert_string_contains(panel.texts["Performance"].text, "1% low")
	_presence.room.stats.snapshots = 20
	_presence.room.stats.late_snapshots = 1
	_presence.room.stats.bytes_in = 4096
	panel._show_tab("Network")
	var net: String = panel.texts["Network"].text
	for part in ["Room joined · you #7", "Server example.com", "Protocol v2 · tick 20 Hz", "Round trip 42 ms",
			"late 5.0%", "People 2 in the room"]:
		assert_string_contains(net, part)
	panel._show_tab("Space")
	var space: String = panel.texts["Space"].text
	for part in ["https://example.com/plaza", "State ready", "Manifest Plaza", "3.00 MiB", "entrance, lobby"]:
		assert_string_contains(space, part)
	Motion.finish_now(panel.pages["Network"])  # the old tab slides out
	assert_true(panel.pages["Space"].visible and not panel.pages["Network"].visible, "one tab at a time")
	var report := _menu.model.report()
	for part in ["[Performance]", "[Network]", "[Space]", "Protocol v2"]:
		assert_string_contains(report, part)


func test_tools_switch_on_and_restore() -> void:
	_menu.set_mode(DebugMenu.Mode.FULL)
	var panel := _panel()
	panel._show_tab("Tools")
	var tools := _menu.tools
	(panel.tool_rows["collisions"] as ToggleRow).check.button_pressed = true
	assert_true(get_tree().debug_collisions_hint)
	assert_eq(_runtime.reloads, 1, "collision shapes need a reload")
	(panel.tool_rows["markers"] as ToggleRow).check.button_pressed = true
	var markers := _runtime.current_root.get_node_or_null(NodePath(DebugTools.MARKERS))
	assert_not_null(markers)
	assert_eq(markers.get_child_count(), 2, "one per spawn point")
	assert_eq((markers.get_child(1) as Node3D).global_position, Vector3(4, 0, 2), "at the spawn point")
	(panel.tool_rows["latency"] as SliderRow).slider.value = 200
	assert_eq(_presence.room.latency, 200, "snapshots held back")
	(panel.tool_rows["wireframe"] as ToggleRow).check.button_pressed = true
	assert_eq(get_viewport().debug_draw, Viewport.DEBUG_DRAW_WIREFRAME)
	(panel.tool_rows["respawn"] as Button).pressed.emit()
	assert_eq(_respawner.count, 1)
	(panel.tool_rows["clear_cache"] as Button).pressed.emit()
	assert_eq(_runtime.cleared, 1)
	(panel.tool_rows["restore"] as Button).pressed.emit()
	assert_false(get_tree().debug_collisions_hint)
	assert_eq(get_viewport().debug_draw, Viewport.DEBUG_DRAW_DISABLED)
	assert_null(_runtime.current_root.get_node_or_null(NodePath(DebugTools.MARKERS)), "markers removed")
	assert_eq(_presence.room.latency, 0)
	assert_false(tools.collisions or tools.wireframe or tools.markers)
	assert_false((panel.tool_rows["markers"] as ToggleRow).check.button_pressed, "switches follow")


func test_markers_come_back_after_a_new_space_loads() -> void:
	_menu.tools.set_markers(true)
	var old_root := _runtime.current_root
	_runtime.current_root = Node3D.new()
	_runtime.add_child(_runtime.current_root)
	_runtime.loaded.emit("https://example.com/b", {}, _runtime.current_root, Transform3D.IDENTITY, _runtime.current_info)
	await wait_process_frames(1)
	assert_not_null(_runtime.current_root.get_node_or_null(NodePath(DebugTools.MARKERS)))
	old_root.free()


func test_log_tab_keeps_recent_lines() -> void:
	var installed := DebugLog.shared == null
	var log := DebugLog.install()
	for i in DebugLog.MAX_LINES + 20:
		log.add("line %d" % i)
	print("debug-log-print-check")
	var lines := log.lines()
	assert_eq(lines.size(), DebugLog.MAX_LINES)
	assert_eq(lines[-1], "debug-log-print-check", "print() reaches the log")
	_menu.set_mode(DebugMenu.Mode.FULL)
	_panel()._show_tab("Log")
	assert_string_contains(_panel().log_label.text, "debug-log-print-check")
	assert_false(_panel().log_label.text.contains("line 0\n"), "oldest lines dropped")
	if installed:
		DebugLog.uninstall()


func test_sample_ring_summaries() -> void:
	var r := SampleRing.new(4)
	for v in [1.0, 2.0, 3.0, 4.0, 5.0]:
		r.push(v)
	assert_eq(r.size(), 4)
	assert_eq(r.values(), PackedFloat32Array([2.0, 3.0, 4.0, 5.0]), "oldest dropped, in order")
	assert_eq(r.values(2), PackedFloat32Array([4.0, 5.0]))
	assert_eq(r.max_of(), 5.0)
	assert_eq(r.mean(), 3.5)
	assert_eq(r.percentile(50.0), 3.0)
	assert_eq(r.percentile(99.0), 5.0)
	assert_eq(r.last(), 5.0)


## The menu costs under 0.3 ms a frame: a refresh runs 4 times a second, so
## at 60 fps one frame in 15 pays for it.
func test_cost_per_frame() -> void:
	_menu.set_mode(DebugMenu.Mode.FULL)
	for i in 1200:
		_menu.model.frames.push(16.0 + (i % 7))
	for tab: String in ["Performance", "Network", "Space", "Log"]:
		_panel()._show_tab(tab)
		var t0 := Time.get_ticks_usec()
		for i in 20:
			_menu.refresh()
		var per_refresh := (Time.get_ticks_usec() - t0) / 20.0
		gut.p("%s refresh %.0f us" % [tab, per_refresh])
		assert_lt(per_refresh / 15.0, 300.0, "%s: %.0f us a refresh" % [tab, per_refresh])
	_menu.set_mode(DebugMenu.Mode.COMPACT)
	var t1 := Time.get_ticks_usec()
	for i in 20:
		_menu.refresh()
	assert_lt((Time.get_ticks_usec() - t1) / 20.0 / 15.0, 300.0, "card")


## The server's view marks values that outlive the room (v0.3 saved data),
## keyed timers by their name before the key.
func test_server_view_marks_saved_values() -> void:
	var model := DebugModel.new()
	model._server_rows({"state": {
		"vars": {"coins": 5, "round": 2},
		"players": {"Ann": {"bag": [1], "ready": true}},
		"states": {"game": "idle"},
		"timers": {"grow[a1]": 12.0, "tick": 1.0},
		"saved": {"vars": ["coins"], "player_vars": ["bag"], "timers": ["grow"]},
	}, "events": []})
	var kinds := {}
	for row: Array in model.logic_rows:
		kinds[row[1]] = row[0]
	assert_eq(kinds["coins"], "saved var")
	assert_eq(kinds["round"], "var")
	assert_eq(kinds["bag"], "saved player Ann")
	assert_eq(kinds["ready"], "player Ann")
	assert_eq(kinds["grow[a1]"], "saved timer")
	assert_eq(kinds["tick"], "timer")
