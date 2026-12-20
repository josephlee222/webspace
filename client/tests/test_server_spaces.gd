extends GutTest
## v0.4.0 R-E (R.29, mockup board 8): a server's spaces from wsd's GET
## /api/spaces, kept on this device for offline; the start page's row for
## the last server visited, the Spaces page, and the site panel's entry.

const ANSWER := {"spaces": [
	{"path": "/plaza", "title": "Plaza", "players": 22, "thumbnail": "/plaza/thumbnail.png", "auth": "open"},
	{"path": "/farm", "title": "Farm", "players": 0},
	{"path": "nope", "title": "Not a path"},
	{"path": "/evil", "title": "Elsewhere", "thumbnail": "//evil.example/x.png"},
]}

var _fake: Callable
var _dir := ""
var _asked: Array[String] = []
var _online := true


func before_each() -> void:
	_fake = ServerSpaces.fake
	_dir = OS.get_cache_dir().path_join("webspace-gut-spaces-%d" % Time.get_ticks_usec())
	ServerSpaces.cache_dir = _dir
	_asked.clear()
	_online = true
	ServerSpaces.fake = func(url: String) -> PackedByteArray:
		_asked.append(url)
		if not _online:
			return PackedByteArray()
		return JSON.stringify(ANSWER).to_utf8_buffer() if url.ends_with(ServerSpaces.PATH) else PackedByteArray([1, 2])


func after_each() -> void:
	ServerSpaces.fake = _fake
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)


func test_addresses_name_their_server() -> void:
	assert_eq(ServerSpaces.origin_of("https://Play.Example.net:8080/plaza#lobby"), "https://play.example.net:8080")
	assert_eq(ServerSpaces.origin_of("http://host/farm?x=1"), "http://host")
	assert_eq(ServerSpaces.origin_of("/home/you/plaza/scene.glb"), "", "a file has no server")
	assert_eq(ServerSpaces.origin_of("about:settings"), "")
	assert_eq(ServerSpaces.path_of("https://host/plaza#lobby"), "/plaza")
	assert_eq(ServerSpaces.path_of("https://host/a/b?c"), "/a/b")
	assert_eq(ServerSpaces.path_of("https://host"), "/")


func test_the_answer_is_cleaned() -> void:
	var spaces: Array = ServerSpaces.parse(JSON.stringify(ANSWER).to_utf8_buffer())
	assert_eq(spaces.size(), 3, "an entry without a path is left out")
	assert_eq(spaces[0].players, 22)
	assert_eq(spaces[0].thumbnail, "/plaza/thumbnail.png")
	assert_eq(spaces[2].thumbnail, "", "pictures only from this server")
	assert_null(ServerSpaces.parse("<html>".to_utf8_buffer()), "a proxy's page is no list")


func test_the_list_is_kept_for_offline() -> void:
	var api := ServerSpaces.new()
	add_child_autofree(api)
	var fresh: Dictionary = await api.list("https://play.example.net")
	assert_true(fresh.ok and not fresh.cached)
	assert_eq(_asked, ["https://play.example.net/api/spaces"])
	_online = false
	var kept: Dictionary = await api.list("https://play.example.net")
	assert_true(kept.ok and kept.cached, "offline: the list as last seen")
	assert_eq(kept.spaces.size(), 3)
	var none: Dictionary = await api.list("https://other.example.net")
	assert_false(none.ok, "a server never reached has nothing kept")


func test_pictures_are_fetched_once() -> void:
	var api := ServerSpaces.new()
	add_child_autofree(api)
	var file: String = await api.picture("https://h", "/plaza/thumbnail.png")
	assert_true(FileAccess.file_exists(file))
	var again: String = await api.picture("https://h", "/plaza/thumbnail.png")
	assert_eq(again, file)
	assert_eq(_asked.size(), 1, "the second time comes from this device")
	assert_eq(await api.picture("https://h", "https://evil.example/x.png"), "", "never another server's")


func test_the_model_counts_people_and_marks_where_you_are() -> void:
	var api := ServerSpaces.new()
	add_child_autofree(api)
	var m := SpacesModel.new()
	m.api = api
	await m.load_from("https://play.example.net/farm#gate", "/farm")
	assert_eq(m.state, SpacesModel.State.READY)
	assert_eq(m.title(), "Spaces on play.example.net")
	assert_eq(m.summary(), "22 people here now")
	var rows := m.rows()
	assert_eq(rows[0].address, "https://play.example.net/plaza")
	assert_eq(SpacesModel.people_text(rows[0]), "22 here")
	assert_eq(SpacesModel.people_text(rows[1]), "You're here")
	assert_eq(SpacesModel.people_text({people = 0, here = false}), "nobody yet")
	_online = false
	await m.load_from("https://play.example.net", "", true)
	assert_eq(m.state, SpacesModel.State.OFFLINE)
	assert_eq(m.summary(), "Offline · as last seen", "old counts are not passed off as now")


func test_the_start_row_lists_the_last_server() -> void:
	var opened: Array[String] = []
	var row := ServerSpacesRow.new(func(a: String) -> void: opened.append(a), func(_o: String) -> void: pass)
	add_child_autofree(row)
	row.show_for("", 5, false)
	assert_false(row.visible, "no server visited: no row")
	row.show_for("https://play.example.net", 2, false)
	await wait_for_signal(row.model.changed, 2.0)
	await wait_process_frames(1)
	assert_true(row.visible)
	assert_eq(row.grid.get_child_count(), 2, "one row of cards")
	(row.grid.get_child(0) as Card).pressed.emit()
	assert_eq(opened, ["https://play.example.net/plaza"])


func test_the_site_panel_offers_the_list_only_for_a_server() -> void:
	var m := SiteModel.new()
	var asked: Array = []
	m.spaces_requested.connect(func(o: String, h: String) -> void: asked.append([o, h]))
	m.set_from({url = "https://play.example.net/farm#gate"})
	assert_true(m.has_spaces())
	m.open_spaces()
	assert_eq(asked, [["https://play.example.net", "/farm"]])
	m.set_from({file = "/home/you/plaza/scene.glb"})
	assert_false(m.has_spaces(), "a file has no server")
