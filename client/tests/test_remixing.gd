extends GutTest
## Remixing: the maker's part of the Publish sheet (who may, the credit,
## Allow and Not now), About this space for a visitor (ask, wait, later,
## remix), the counts on the start page, what a zip from a server may write,
## and, with WSD_BIN, two people going from asking to a published remix on a
## real server.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const ROOT := "user://test_remixing"
const ORIGIN := "https://make.example.org"
const BEN := "QmVuLWtleS1mb3ItdGVzdHMtMDEyMzQ1Njc4OQ"

var _was_root := ""
var _was_name := ""
var _wsd: WsdProcess


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_was_root = CreatorServers.root
	CreatorServers.root = ROOT
	_was_name = Settings.get_value(UserSettings.DISPLAY_NAME)
	Settings.set_value(UserSettings.DISPLAY_NAME, "Ada")


func after_each() -> void:
	CreatorServers.root = _was_root
	Settings.set_value(UserSettings.DISPLAY_NAME, _was_name)
	Snackbar.clear_all()
	if _wsd:
		_wsd.stop()
		_wsd = null


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_the_maker_chooses_and_answers() -> void:
	var f := FakeServer.new()
	var p := _publisher("Garden")
	p.server(ORIGIN).fake = f.answer
	p.link = {origin = ORIGIN, id = "s1", path = "/garden", base = 1}
	var m := CreatorModel.new()
	m.project.projects = p.projects
	m.publisher = p
	var view := CreatorRemixView.new(m)
	add_child_autofree(view)
	p.changed.connect(view.show_space)
	await p.refresh()
	assert_true(view.visible)
	assert_eq(view.who.index, 0, "nobody, until its maker says so")
	assert_false(view.details.visible)
	view.who.selected.emit(1)
	assert_eq(f.remix.who, "allowed")
	assert_eq(f.remix.name, "Ada", "credited by name unless they turn it off")
	assert_true(view.details.visible)
	assert_true(CreatorServers.link(p.projects.folder(p.project_id)).asks, "the start page asks about it from now on")
	view.credit.check.button_pressed = false
	assert_eq(f.remix.name, "")
	assert_string_contains(view.credit.hint_label.text, "Remixed from Garden”")

	f.remix.asks = [{key = BEN, name = "Ben", message = "Can I make a snow version?", at = "2026-12-20T10:00:00Z"}]
	await p.refresh()
	assert_true(view.asks_box.visible)
	assert_eq(view.asks_title.text, "Asked to remix (1)")
	(view.asks.get_child(0).find_child("Allow", true, false) as Button).pressed.emit()
	assert_eq(f.answers, [[BEN, true]])
	assert_false(view.asks_box.visible)
	assert_eq(view.allowed.get_child_count(), 1)
	await p.remix.answer(BEN, false)
	assert_false(view.allowed_box.visible, "taken back")
	await p.remix.choose("nobody")
	assert_eq(f.remix.name, "", "no name is shown while nobody may")

	f.can_remix = false
	await p.refresh()
	assert_false(view.visible, "an editor has no say in it")
	await get_tree().process_frame


func test_a_visitor_asks_waits_and_remixes() -> void:
	var f := FakeServer.new()
	f.remix.who = "allowed"
	f.remix.name = "Ada"
	var s := _server(f)
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.mount(host)
	var m := Router.model(&"space_info") as SpaceInfoModel
	var was := m.server_for
	m.server_for = func(_origin: String) -> CreatorServer: return s
	m.projects = CreatorProjects.new(ROOT)
	var screen := Router.open(&"space_info", {url = ORIGIN + "/garden#gate", title = "Garden",
		description = "A pond and a bench.", in_room = true, people = 3, picture = _picture(),
		credits = [{title = "Pond", by = "Sam", address = "make.example.org/pond"}, {title = "Lawn", by = "", address = ""}],
	}) as SpaceInfoScreen
	await _frames(3)
	var lines := m.facts().map(func(l: Dictionary) -> String: return l.text)
	assert_eq(lines, ["Made by Ada", "Remixed from Pond", "Which came from Lawn", "3 people here now"])
	assert_string_starts_with(m.facts()[0].detail, "Version 2 · ")
	assert_eq(m.facts()[1].detail, "by Sam")
	watch_signals(m)
	(screen.facts.get_child(1) as ListRow).pressed.emit()
	assert_signal_emitted_with_parameters(m, "open_requested", ["make.example.org/pond"])

	assert_eq(m.remix_state(), SpaceInfoModel.Remix.ASK)
	assert_true(screen.card.visible and screen.note.visible)
	screen.note.edit.text = "Can I make\na snow version?"
	screen.note.edit.text_changed.emit()
	screen.action.pressed.emit()
	await _frames(3)
	assert_eq(f.remix.asks[0].message, "Can I make a snow version?", "one paragraph")
	assert_eq(m.remix_state(), SpaceInfoModel.Remix.ASKED)
	assert_false(screen.note.visible)
	f.remix.asks = []
	f.state = "later"
	f.again = Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + 6 * 86400 + 60) + "Z"
	await m.load_info()
	await _frames(2)
	assert_string_contains(screen.card_text.text, "7 days")
	assert_false(screen.action.visible)

	f.state = "may"
	f.zip = _zip({"voxspace.json": FileAccess.get_file_as_bytes(CreatorTemplates.new().source_dir("lawn").path_join("voxspace.json"))})
	await m.load_info()
	await _frames(2)
	screen.action.pressed.emit()
	for i in 200:
		if get_signal_emit_count(m, "remixed") > 0:
			break
		await _frames(1)
	assert_signal_emitted(m, "remixed")
	var id: String = m.projects.list()[0].id
	assert_eq(m.projects.meta(id).title, "Garden remix")
	assert_string_contains(FileAccess.get_file_as_string(m.projects.source_dir(id).path_join("voxspace.json")), "Garden remix")
	assert_not_null(m.projects.picture(id), "with the picture of the space it came from")
	assert_true(CreatorServers.link(m.projects.folder(id)).is_empty(), "it goes nowhere until its new maker says so")

	f.remix.who = "nobody"
	await m.load_info()
	await _frames(2)
	assert_false(screen.card.visible)
	Router.close(&"space_info")
	m.server_for = was
	m.projects = CreatorProjects.new()
	Router.reset()


func test_the_start_page_counts_requests() -> void:
	var projects := CreatorProjects.new(ROOT)
	var one := projects.create("Garden", "lawn")
	var two := projects.create("Pond", "lawn")
	CreatorServers.set_link(projects.folder(one), {origin = ORIGIN, id = "s1", path = "/garden", base = 1, asks = true})
	CreatorServers.set_link(projects.folder(two), {origin = "https://quiet.example.org", id = "s9", path = "/pond", base = 1})
	var f := FakeServer.new()
	f.remix.asks = [{key = BEN, name = "Ben", message = "", at = "2026-12-20T10:00:00Z"}]
	var s := _server(f)
	var asked := []
	var r := CreatorRequests.new()
	var server_for := func(origin: String) -> CreatorServer:
		asked.append(origin)
		return s
	await r.check(projects, server_for)
	assert_eq(asked, [ORIGIN], "only servers of spaces that take requests")
	assert_eq(r.counts, {one: 1})
	await r.check(projects, server_for)
	assert_eq(asked.size(), 1, "not again at once")
	r.note(one, 0)
	assert_eq(r.counts, {}, "answered in the editor")


func test_a_zip_writes_only_a_source() -> void:
	for good in ["voxspace.json", "voxels/a.vox", "pictures/cat.PNG"]:
		assert_true(CreatorZip.is_source_file(good), good)
	for bad in ["../voxspace.json", "/etc/a.json", "C:/a.json", "a\\..\\b.json", ".hidden/a.json", "a//b.json", "run.gd", "x.exe",
			"voxels/", ""]:
		assert_false(CreatorZip.is_source_file(bad), bad)
	var projects := CreatorProjects.new(ROOT)
	var doc := FileAccess.get_file_as_bytes(CreatorTemplates.new().source_dir("lawn").path_join("voxspace.json"))
	var id := CreatorZip.unpack(projects, "Mine", _zip({"voxspace.json": doc, "../../../out.json": doc, "run.gd": doc}))
	assert_ne(id, "")
	assert_eq(Array(DirAccess.get_files_at(projects.source_dir(id))), ["voxspace.json"])
	assert_false(FileAccess.file_exists(ROOT.path_join("out.json")))
	assert_eq(CreatorZip.unpack(projects, "Mine", _zip({"notes.txt": doc})), "", "no source in it")
	assert_eq(CreatorZip.unpack(projects, "Mine", "not a zip".to_utf8_buffer()), "")
	var bomb := _zip({"voxspace.json": doc})
	var at := bomb.size() - CreatorZip.END_SIZE
	bomb.encode_u32(bomb.decode_u32(at + 16) + 24, CreatorZip.MAX_BYTES + 1)
	assert_eq(CreatorZip.unpack(projects, "Mine", bomb), "", "it says it unpacks to too much")
	assert_eq(projects.list().size(), 1, "nothing is left of those")


func test_two_people_from_asking_to_a_published_remix() -> void:
	var keys := {}
	for who: String in ["Ada", "Ben"]:
		keys[who] = IdentityStore.new(ROOT.path_join(who + ".cfg"))
	_wsd = WsdProcess.new()
	_wsd.port = WsdProcess._free_port()
	var origin := "http://127.0.0.1:%d" % _wsd.port
	var toml := 'data_dir = "."\n\n[creator]\nenabled = true\ndir = "creator"\n\n[roles]\ncreator = ["%s", "%s"]\n' \
		% [keys.Ada.public_key_for(origin), keys.Ben.public_key_for(origin)]
	if not _wsd.start({"wsd.toml": toml}, "wsd.toml"):
		pass_test("WSD_BIN not set: skipped")
		return
	# Ada publishes a game and lets people ask.
	var ada := _publisher("Sunset Arena", "arena", keys.Ada)
	await ada.choose(origin, "/sunset-arena", "Sunset Arena")
	var r := await ada.publish()
	assert_true(r.ok, "%s %s" % [r, ada.report])
	r = await ada.remix.choose("allowed")
	assert_true(r.ok, str(r))

	# Ben asks from About this space.
	Settings.set_value(UserSettings.DISPLAY_NAME, "Ben")
	var ben := _publisher("Something", "lawn", keys.Ben)
	var visit := SpaceInfoModel.new()
	visit.server_for = ben.server
	visit.projects = ben.projects
	visit.set_from({url = origin + "/sunset-arena", title = "Sunset Arena"})
	await _until(func() -> bool: return visit.remix_state() == SpaceInfoModel.Remix.ASK)
	assert_eq(visit.remix_state(), SpaceInfoModel.Remix.ASK)
	assert_eq(visit.facts()[0].text, "Made by Ada")
	visit.message = "Can I make a snow version for our club?"
	await visit.ask()
	assert_eq(visit.remix_state(), SpaceInfoModel.Remix.ASKED, visit.failure)
	await visit.remix()
	assert_ne(visit.failure, "", "no copy before Ada's answer")

	# Ada sees who asks and what for, and allows it.
	await ada.refresh()
	assert_eq(ada.remix.asks().size(), 1)
	assert_eq(ada.remix.asks()[0].name, "Ben")
	assert_eq(ada.remix.asks()[0].message, "Can I make a snow version for our club?")
	r = await ada.remix.answer(ada.remix.asks()[0].key, true)
	assert_true(r.ok, str(r))

	# Ben makes and publishes the remix.
	await visit.load_info()
	assert_eq(visit.remix_state(), SpaceInfoModel.Remix.MAY)
	var made := []
	visit.remixed.connect(func(id: String) -> void: made.append(id))
	await visit.remix()
	assert_eq(made.size(), 1, visit.failure)
	if made.is_empty():
		return
	ben.open_project(made[0], ben.projects)
	await ben.choose(origin, "/snow-arena", "Snow Arena")
	r = await ben.publish()
	assert_true(r.ok, "%s %s" % [r, ben.report])

	# Everyone sees where it came from.
	var url := origin + "/snow-arena/space.json"
	var dl: RefCounted = ClassDB.instantiate("AssetDownloader")
	dl.open(OS.get_cache_dir().path_join("gut-remix-dl"), 16)
	var got := {}
	dl.finished.connect(func(_t: int, res: Dictionary) -> void: got.merge(res))
	dl.request(url, "", 0, 0)
	await _until(func() -> bool: return not got.is_empty())
	var parsed: Dictionary = WebspaceManifest.parse(FileAccess.get_file_as_bytes(got.get("path", "")), url)
	assert_true(parsed.get("ok", false), str(parsed))
	var host := origin.trim_prefix("http://")
	assert_eq(parsed.get("manifest", {}).get("credits", []),
		[{title = "Sunset Arena", by = "Ada", address = host + "/sunset-arena"}])
	dl.close()
	await _frames(1)  # the last requests let go before the publishers do


# --- helpers -------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _until(done: Callable, ms := 5000) -> void:
	var end := Time.get_ticks_msec() + ms
	while not done.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


func _publisher(title: String, template := "lawn", keys: IdentityStore = null) -> CreatorPublisher:
	var projects := CreatorProjects.new(ROOT)
	var p := CreatorPublisher.new()
	p.identity = keys
	add_child_autofree(p)
	p.open_project(projects.create(title, template), projects)
	return p


func _server(f: FakeServer) -> CreatorServer:
	var s := CreatorServer.new(ORIGIN)
	s.fake = f.answer
	add_child_autofree(s)
	return s


func _picture() -> Texture2D:
	var img := Image.create_empty(640, 360, false, Image.FORMAT_RGB8)
	img.fill(Color("#3a7a4a"))
	return ImageTexture.create_from_image(img)


func _zip(files: Dictionary) -> PackedByteArray:
	var tmp := OS.get_cache_dir().path_join("gut-remix-%d.zip" % Time.get_ticks_usec())
	var zip := ZIPPacker.new()
	zip.open(tmp)
	for name: String in files:
		zip.start_file(name)
		zip.write_file(files[name])
		zip.close_file()
	zip.close()
	var bytes := FileAccess.get_file_as_bytes(tmp)
	DirAccess.remove_absolute(tmp)
	return bytes


## The remix part of a creator API, in memory: one published space.
class FakeServer:
	var remix := {who = "nobody", name = "", asks = [], allowed = []}
	var can_remix := true
	var answers := []
	var state := ""
	var again := ""
	var zip := PackedByteArray()

	func view() -> Dictionary:
		return {id = "s1", path = "/garden", title = "Garden", live = 2, revisions = [], editors = [], remix = remix,
			can = {publish = true, remix = can_remix}}

	func answer(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
		var rest := path.trim_prefix(CreatorServer.PREFIX)
		if rest == "/me":
			return {status = 200, body = {spaces = [view()]}}
		if rest == "/spaces/s1":
			return {status = 200, body = view()}
		if rest == "/spaces/s1/remix":
			remix.merge(body, true)
			return {status = 204}
		if rest == "/spaces/s1/remix/answer":
			answers.append([body.key, body.allow])
			remix.asks = remix.asks.filter(func(a: Dictionary) -> bool: return a.key != body.key)
			remix.allowed = [{key = body.key, name = "Ben", at = "2026-12-20T10:00:00Z"}] if body.allow else []
			return {status = 204}
		if rest == "/remix?path=%2Fgarden":
			var s := state if state != "" else ("asked" if not remix.asks.is_empty() else "")
			return {status = 200, body = {path = "/garden", title = "Garden", by = remix.name, revision = 2,
				at = "2026-12-20T10:00:00Z", who = remix.who, state = s, again = again}}
		if rest == "/remix/ask" and method == HTTPClient.METHOD_POST:
			remix.asks = [{key = "me", name = body.name, message = body.message, at = "2026-12-20T10:00:00Z"}]
			return {status = 204}
		if rest.begins_with("/remix/source.zip"):
			return {ok = true, status = 200, error = "", message = "", body = zip}
		return {status = 404, body = {error = "not_found", message = rest}}
