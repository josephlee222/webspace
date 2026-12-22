extends GutTest
## Open a space by address from a local server, history, error kinds, the
## shell's pages, and repeated swaps without memory growth.

const TinyHttpServer := preload("res://tests/helpers/tiny_http_server.gd")

var _server: TinyHttpServer
var _runtime: SpaceRuntime
var _cache := ""
var _scene := PackedByteArray()


func before_all() -> void:
	_scene = FileAccess.get_file_as_bytes(TestSamples.plaza_glb())


func before_each() -> void:
	_server = TinyHttpServer.new()
	assert_true(_server.start())
	_server.add_space("/plaza", "Plaza", _scene, "lobby")
	_server.add_space("/copy", "Plaza copy", _scene)
	_cache = OS.get_cache_dir().path_join("webspace-gut-rt-%d" % Time.get_ticks_usec())
	_runtime = SpaceRuntime.new()
	_runtime.cache_dir = _cache
	add_child_autofree(_runtime)


func after_each() -> void:
	WebPage.page_origin = ""
	_server.stop()
	_runtime.free()
	_remove_dir(_cache)


func test_open_by_address_then_back_and_forward() -> void:
	assert_false(_scene.is_empty(), "plaza sample should be generated")
	var r := await _open("127.0.0.1:%d/plaza#fountain" % _server.port)
	assert_eq(r.kind, "loaded", str(r))
	assert_eq(_runtime.current_manifest.title, "Plaza")
	assert_true(is_instance_valid(_runtime.current_root) and _runtime.current_root.is_inside_tree())
	assert_eq(_runtime.current_url, _server.url("/plaza#fountain"))
	assert_eq(_runtime.state, SpaceRuntime.State.READY)

	r = await _open(_server.url("/copy"))
	assert_eq(r.kind, "loaded")
	assert_eq(_server.count("/copy/scene.glb"), 0, "same content: served from cache")
	assert_true(_runtime.history.can_back())

	var back := _wait_for_load()
	_runtime.back()
	r = await back.wait()
	assert_eq(_runtime.current_manifest.title, "Plaza")
	assert_true(_runtime.history.can_forward())
	var spaces := _runtime.get_children().filter(func(c: Node) -> bool: return c is Node3D)
	assert_eq(spaces.size(), 1, "the old space was freed")


## In a browser the page belongs to one server; WebPage takes the tab to another.
func test_a_page_sends_other_servers_elsewhere() -> void:
	WebPage.page_origin = _server.url("")
	watch_signals(_runtime)
	var r := await _open(_server.url("/plaza"))
	assert_eq(r.kind, "loaded", "the page's own server opens here")
	var other := "http://127.0.0.1:9/city#arrival"
	_runtime.preview(other)
	await wait_for_signal(_runtime.preview_ready, 5.0)
	assert_signal_emitted_with_parameters(_runtime, "preview_ready", [other, true, {}, other])
	_runtime.open(other)
	await wait_for_signal(_runtime.elsewhere, 5.0)
	assert_signal_emitted_with_parameters(_runtime, "elsewhere", [other])
	assert_signal_not_emitted(_runtime, "failed")


func test_errors_have_kinds() -> void:
	var r := await _open(_server.url("/nothing"))
	assert_eq(r.kind, "not_found")
	assert_eq(_runtime.state, SpaceRuntime.State.ERROR)
	r = await _open("http://example.com/")
	assert_eq(r.kind, "not_secure")
	_server.routes["/broken"] = '{"format":"webspace/1"}'.to_utf8_buffer()
	_server.headers["/broken"] = "Content-Type: application/webspace+json\r\n"
	r = await _open(_server.url("/broken"))
	assert_eq(r.kind, "invalid_manifest")


func test_newest_open_wins() -> void:
	var waiter := _wait_for_load()
	_runtime.open(_server.url("/copy"))
	_runtime.open(_server.url("/plaza"))
	var r: Dictionary = await waiter.wait()
	assert_eq(r.kind, "loaded")
	assert_eq(_runtime.current_manifest.title, "Plaza")


func test_shell_pages() -> void:
	var shell := BrowserShell.new()
	shell.space.attach(_runtime)
	add_child_autofree(shell)
	var waiter := _wait_for_load()
	shell.address.text = _server.url("/nothing")
	shell.address.edit.text_submitted.emit(shell.address.text)
	assert_true(shell.loading.panel.visible, "loading screen while resolving")
	await waiter.wait()
	assert_eq(shell.space.phase, SpaceModel.Phase.FAILED, "the error page's turn (AppNavigation opens it)")
	assert_false(shell.loading.panel.visible)
	assert_eq(shell.address.leading_icon, &"triangle-alert", "the site button warns: it failed")
	assert_eq(shell.address.leading_tone, &"danger")

	waiter = _wait_for_load()
	shell.address.edit.text_submitted.emit(_server.url("/plaza"))
	await waiter.wait()
	assert_eq(shell.space.phase, SpaceModel.Phase.READY)
	assert_false(shell.loading.panel.visible)
	assert_eq(shell.address.text, _server.url("/plaza"))
	assert_eq(shell.address.leading_icon, &"lock-open", "LAN http: an open lock")
	assert_eq(shell.address.leading_tone, &"warn")


func test_twenty_swaps_do_not_grow_memory() -> void:
	var urls := [_server.url("/plaza"), _server.url("/copy")]
	# Warm up: first download, shader and extension caches.
	for i in 4:
		assert_eq((await _open(urls[i % 2])).kind, "loaded")
	await _settle()
	var before := Performance.get_monitor(Performance.MEMORY_STATIC)
	var objects_before := Performance.get_monitor(Performance.OBJECT_COUNT)
	for i in 20:
		assert_eq((await _open(urls[i % 2])).kind, "loaded")
	await _settle()
	var after := Performance.get_monitor(Performance.MEMORY_STATIC)
	var growth := (after - before) / before
	gut.p("static memory %.1f MB -> %.1f MB (%.2f%%), objects %d -> %d" % [
		before / 1048576.0, after / 1048576.0, growth * 100.0,
		objects_before, Performance.get_monitor(Performance.OBJECT_COUNT)])
	assert_lt(growth, 0.05, "memory growth over 20 swaps must stay under 5%")


func _open(address: String) -> Dictionary:
	var waiter := _wait_for_load()
	_runtime.open(address)
	return await waiter.wait()


# Starts listening for the next loaded/failed before the action that causes it.
func _wait_for_load() -> LoadWaiter:
	return LoadWaiter.new(_runtime, _server, get_tree())


class LoadWaiter:
	extends RefCounted
	var out := {}
	var _runtime: SpaceRuntime
	var _server: RefCounted
	var _tree: SceneTree

	func _init(rt: SpaceRuntime, server: RefCounted, tree: SceneTree) -> void:
		_runtime = rt
		_server = server
		_tree = tree
		rt.loaded.connect(_on_loaded)
		rt.failed.connect(_on_failed)

	func _on_loaded(_u: String, _m: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void:
		if out.is_empty():
			out.kind = "loaded"

	func _on_failed(kind: String, message: String, _u: String) -> void:
		if out.is_empty():
			out.kind = kind
			out.message = message

	## {kind: "loaded"} or {kind: <error kind>, message}, or {kind: "timeout"}.
	func wait() -> Dictionary:
		var deadline := Time.get_ticks_msec() + 20000
		while out.is_empty() and Time.get_ticks_msec() < deadline:
			_server.poll()
			await _tree.process_frame
		_runtime.loaded.disconnect(_on_loaded)
		_runtime.failed.disconnect(_on_failed)
		if out.is_empty():
			out.kind = "timeout"
		return out


func _settle() -> void:
	for i in 5:
		_server.poll()
		await get_tree().process_frame


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
