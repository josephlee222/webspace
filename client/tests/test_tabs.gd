extends GutTest
## Tabs (plan M6.3): one live space, the others suspended.

var _runtime: SpaceRuntime
var _tabs: Tabs
var _cache := ""
var _start := []


func before_each() -> void:
	_cache = OS.get_cache_dir().path_join("webspace-gut-tabs-%d" % Time.get_ticks_usec())
	_runtime = SpaceRuntime.new()
	_runtime.cache_dir = _cache
	add_child_autofree(_runtime)
	_tabs = Tabs.new()
	add_child_autofree(_tabs)
	_tabs.attach(_runtime, null)
	_start = []
	_tabs.start_page_wanted.connect(func(on: bool) -> void: _start.append(on))


func _load_file(path: String) -> void:
	var done := [false]
	var cb := func(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void: done[0] = true
	_runtime.loaded.connect(cb)
	if path != "":
		_runtime.open_file(path, "Plaza")
	var frames := 0
	while not done[0] and frames < 600:
		await wait_process_frames(1)
		frames += 1
	_runtime.loaded.disconnect(cb)
	assert_true(done[0], "loaded")


func _settle() -> void:
	for i in 3:
		await wait_process_frames(1)


func test_memory_returns_to_baseline_after_suspend() -> void:
	# One open and suspend first, so one-off engine caches (shaders,
	# allocator pools) are not counted as the space's memory.
	await _load_file(TestSamples.plaza_glb())
	_tabs.new_tab()
	_tabs.close_tab(0)
	await _settle()
	var nodes0 := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var mem0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	await _load_file(TestSamples.plaza_glb())
	var nodes1 := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	assert_gt(nodes1, nodes0 + 10, "the space added nodes")
	_tabs.new_tab()
	await _settle()
	assert_eq(_tabs.count(), 2)
	assert_eq(_start.back(), true, "a new tab shows the start page")
	assert_eq(_tabs.current, 1)
	assert_null(_runtime.current_root, "the first tab's scene was freed")
	var nodes2 := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var mem2 := Performance.get_monitor(Performance.MEMORY_STATIC)
	assert_lte(nodes2, nodes0 + 2, "nodes back to baseline (%d -> %d -> %d)" % [nodes0, nodes1, nodes2])
	gut.p("static memory: %.1f MB before, %.1f MB after suspend" % [mem0 / 1048576.0, mem2 / 1048576.0])
	assert_lt(mem2 - mem0, 8 * 1048576, "memory back near baseline")
	assert_eq(_tabs.tab(0).address, TestSamples.plaza_glb(), "the suspended tab keeps its place")
	assert_eq(_tabs.tab(0).title, "Plaza")
	var mem1 := Performance.get_monitor(Performance.MEMORY_STATIC)
	gut.p("static memory with the space open: %.1f MB" % (mem1 / 1048576.0))


func test_switching_back_reopens_the_space() -> void:
	await _load_file(TestSamples.plaza_glb())
	var first_history := _runtime.history
	_tabs.new_tab()
	assert_ne(_runtime.history, first_history, "each tab has its own Back/Forward")
	var done := [false]
	_runtime.loaded.connect(func(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void: done[0] = true)
	_tabs.switch_to(0)
	assert_eq(_start.back(), false, "a tab with a space hides the start page")
	assert_eq(_runtime.history, first_history)
	await _load_file("")
	assert_true(done[0])
	assert_eq(_runtime.current_file, TestSamples.plaza_glb())


func test_closing_tabs() -> void:
	_tabs.new_tab()
	_tabs.new_tab()
	assert_eq(_tabs.count(), 3)
	assert_eq(_tabs.current, 2)
	_tabs.close_tab(0)
	assert_eq(_tabs.count(), 2)
	assert_eq(_tabs.current, 1, "closing an earlier tab keeps the current one")
	_tabs.close_tab()
	assert_eq(_tabs.count(), 1)
	_tabs.close_tab()
	assert_eq(_tabs.count(), 1, "the last tab is never closed")
	assert_eq(_start.back(), true, "it goes to the start page")
	_tabs.cycle()
	assert_eq(_tabs.current, 0)


func test_tab_cap() -> void:
	for i in Tabs.MAX_TABS + 3:
		_tabs.new_tab()
	assert_eq(_tabs.count(), Tabs.MAX_TABS)


## Review U7: a failed address names the tab (its host) and stays in it.
func test_failed_address_names_the_tab() -> void:
	_runtime.failed.emit("not_found", "", "https://webspace.cat2.link/plazza")
	assert_eq(_tabs.current_tab().title, "webspace.cat2.link")
	assert_eq(_tabs.current_tab().address, "https://webspace.cat2.link/plazza")
	_runtime.failed.emit("bad_address", "", "not an address")
	assert_eq(_tabs.current_tab().title, "That isn't an address", "no host: the problem")
