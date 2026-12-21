extends GutTest
## M2.1-M2.4 through the GDExtension: URL and manifest parsing, and the
## AssetDownloader fetching into the cache from a local HTTP server.

const TinyHttpServer := preload("res://tests/helpers/tiny_http_server.gd")

var _server: TinyHttpServer
var _cache_dir := ""


func before_each() -> void:
	_server = TinyHttpServer.new()
	assert_true(_server.start(), "test server should listen")
	_cache_dir = OS.get_cache_dir().path_join("webspace-gut-%d" % Time.get_ticks_usec())


func after_each() -> void:
	_server.stop()
	_remove_dir(_cache_dir)


func test_url_from_address_bar() -> void:
	var u: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse_input", "192.168.1.20:8080/plaza#fountain")
	assert_true(u.ok)
	assert_eq(u.url, "http://192.168.1.20:8080/plaza#fountain")
	assert_eq(u.origin, "http://192.168.1.20:8080")
	assert_eq(u.fragment, "fountain")
	assert_false(u.secure, "LAN http shows the not-secure badge")

	var deep: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse_input", "webspace://example.com/museum")
	assert_eq(deep.url, "https://example.com/museum")
	assert_true(deep.secure)

	var bad: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse_input", "http://example.com/")
	assert_false(bad.ok, "public http is refused")
	assert_string_contains(bad.error, "LAN")


func test_manifest_parse() -> void:
	var json := '{"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb","bytes":3},"spawn":"lobby"}'
	var r: Dictionary = ClassDB.class_call_static(
		"WebspaceManifest", "parse", json.to_utf8_buffer(), "http://127.0.0.1:8080/plaza/space.json"
	)
	assert_true(r.ok, str(r))
	assert_eq(r.manifest.title, "Plaza")
	assert_eq(r.manifest.scene.url, "http://127.0.0.1:8080/plaza/scene.glb")
	assert_eq(r.manifest.spawn, "lobby")
	assert_has(r.manifest.allowed_origins, "http://127.0.0.1:8080")

	var newer: Dictionary = ClassDB.class_call_static(
		"WebspaceManifest", "parse", '{"format":"webspace/2"}'.to_utf8_buffer(), "https://example.com/"
	)
	assert_false(newer.ok)
	assert_eq(newer.error, "update_needed")

	# 0.4.0 M24-B: weather and the megacity skyline reach the look.
	var city: Dictionary = ClassDB.class_call_static("WebspaceManifest", "parse", JSON.stringify({
		"format": "webspace/1", "title": "City", "scene": {"url": "scene.glb"}, "environment": {
			"skybox": {"preset": "night", "horizon": "city", "skyline": "megacity"},
			"weather": {"rain": 0.5, "wind": 4, "wind_yaw": 30}}}).to_utf8_buffer(), "https://example.com/city/space.json")
	assert_true(city.ok, str(city))
	assert_eq(city.manifest.look.skybox.skyline, "megacity")
	assert_eq(city.manifest.look.weather, {"rain": 0.5, "wind": 4.0, "wind_yaw": 30.0})


func test_download_then_cache_hit() -> void:
	var body := PackedByteArray()
	body.resize(300000)
	for i in body.size():
		body[i] = (i * 31) % 251
	_server.routes["/plaza/scene.glb"] = body
	var sha := body.duplicate()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(sha)
	var hex := ctx.finish().hex_encode()

	var dl: RefCounted = ClassDB.instantiate("AssetDownloader")
	assert_true(dl.open(_cache_dir, 64))
	var first := await _fetch(dl, _server.url("/plaza/scene.glb"), hex, body.size())
	assert_true(first.ok, str(first))
	assert_false(first.from_cache)
	assert_eq(first.sha256, hex)
	assert_eq(FileAccess.get_file_as_bytes(first.path), body)

	var second := await _fetch(dl, _server.url("/plaza/scene.glb"), hex, body.size())
	assert_true(second.ok)
	assert_true(second.from_cache, "second visit loads from cache")
	assert_eq(_server.requests.size(), 1, "no network on the second visit")
	dl.close()


func test_hash_mismatch_is_refused() -> void:
	_server.routes["/x.glb"] = "tampered".to_utf8_buffer()
	var dl: RefCounted = ClassDB.instantiate("AssetDownloader")
	assert_true(dl.open(_cache_dir, 64))
	var r := await _fetch(dl, _server.url("/x.glb"), "0".repeat(64), 0)
	assert_false(r.ok)
	assert_eq(r.status, "hash mismatch")
	assert_eq(dl.cache_bytes(), 0)
	dl.close()


func test_missing_file_and_origin_rules() -> void:
	var dl: RefCounted = ClassDB.instantiate("AssetDownloader")
	assert_true(dl.open(_cache_dir, 64))
	var missing := await _fetch(dl, _server.url("/nope.glb"), "", 0)
	assert_eq(missing.status, "not found")
	var other := await _fetch(dl, _server.url("/x"), "", 0, PackedStringArray(["https://example.com"]))
	assert_eq(other.status, "origin not allowed")
	dl.close()


func _fetch(dl: RefCounted, url: String, sha: String, bytes: int, origins := PackedStringArray()) -> Dictionary:
	var result := {}
	var on_done := func(_t: int, r: Dictionary) -> void: result.merge(r)
	dl.finished.connect(on_done)
	dl.request(url, sha, bytes, 0, origins)
	var deadline := Time.get_ticks_msec() + 10000
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		_server.poll()
		await get_tree().process_frame
	dl.finished.disconnect(on_done)
	assert_false(result.is_empty(), "download should finish within 10 s")
	return result


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
