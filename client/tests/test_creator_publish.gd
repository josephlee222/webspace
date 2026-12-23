extends GutTest
## Test on server and Publish. Invite links and addresses, the source manifest,
## the publisher's whole flow over a fake server (choose an address, upload
## only what is missing, draft, saved-data warnings to confirm, publish,
## someone else's newer revision, replace theirs, roll back, editors), the
## Publish sheet over it, and the same against a real wsd when WSD_BIN is set
## (sign-in, draft served only with the creator token on the app's own
## downloads, publish). Visitors of the old version get a Reload card.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const ROOT := "user://test_creator_publish"
const ORIGIN := "https://make.example.org"

var _was_root := ""
var _wsd: WsdProcess


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_was_root = CreatorServers.root
	CreatorServers.root = ROOT


func after_each() -> void:
	CreatorServers.root = _was_root
	if _wsd:
		_wsd.stop()  # also when a test failed half way
		_wsd = null


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_invite_links_and_addresses() -> void:
	assert_eq(CreatorServers.invite_of("webspace://make.example.org/_invite/abc-DEF_9"),
		{origin = ORIGIN, code = "abc-DEF_9"})
	assert_eq(CreatorServers.invite_of("https://make.example.org/_invite/abc?x=1").code, "abc")
	assert_eq(CreatorServers.invite_of("http://192.168.1.5:8080/_invite/k").origin, "http://192.168.1.5:8080")
	for bad in ["webspace://make.example.org/plaza", "webspace://h/sub/_invite/abc", "webspace://h/_invite/",
			"webspace://h/_invite/a%20b", "_invite/abc"]:
		assert_false(CreatorServers.is_invite(bad), bad)
	assert_eq(CreatorServers.path_for("Pond Garden!", "/"), "/pond-garden")
	assert_eq(CreatorServers.path_for("  ", "/make/"), "/make/my-space")
	assert_eq(CreatorServers.share_link(ORIGIN, "/pond"), "webspace://make.example.org/pond")
	var list := CreatorServers.new()
	list.put(ORIGIN, "creator", "/make")
	list.put(ORIGIN, "creator", "/")
	assert_eq(CreatorServers.new().servers.size(), 1, "kept once, in the file")
	assert_eq(CreatorServers.new().find(ORIGIN).prefix, "/")


func test_manifest_hashes_the_source() -> void:
	var projects := CreatorProjects.new(ROOT)
	var id := projects.create("Pond", "lawn")
	var dir := projects.source_dir(id)
	CreatorProjects.write_file(dir.path_join(".hidden.json"), "{}".to_utf8_buffer())
	CreatorProjects.write_file(dir.path_join("notes.exe"), "x".to_utf8_buffer())
	var m := CreatorUpload.manifest(dir)
	assert_eq(m.error, "")
	var paths: Array = m.files.map(func(f: Dictionary) -> String: return f.path)
	assert_has(paths, "voxspace.json")
	assert_does_not_have(paths, ".hidden.json")
	assert_does_not_have(paths, "notes.exe")
	var sorted := paths.duplicate()
	sorted.sort()
	assert_eq(paths, sorted)
	var vs: Dictionary = m.files[paths.find("voxspace.json")]
	assert_eq(vs.sha256, FileAccess.get_sha256(dir.path_join("voxspace.json")))
	assert_eq(vs.size, FileAccess.get_file_as_bytes(dir.path_join("voxspace.json")).size())


func test_publish_flow_over_a_fake_server() -> void:
	var f := FakeServer.new()
	var p := _publisher(f)
	var r := await p.choose(ORIGIN, "/pond", "Pond")
	assert_true(r.ok, str(r))
	assert_eq(p.link.path, "/pond")
	assert_eq(CreatorServers.link(p.projects.folder(p.project_id)).id, "s1", "the link is kept with the project")

	# Test on server: every file goes up once, the draft builds, the draft opens.
	var opened := []
	p.draft_ready.connect(func(address: String, _o: String, path: String, auth: String) -> void:
		opened.append([address, path, auth]))
	r = await p.test()
	assert_true(r.ok, str(r))
	assert_gt(f.blobs.size(), 0)
	assert_eq(opened, [[ORIGIN + "/pond~draft", "/pond~draft", "Bearer "]])
	var uploaded := f.blobs.size()
	r = await p.test()
	assert_eq(f.blobs.size(), uploaded, "nothing changed: nothing uploaded")

	# Saved-data warnings stop a publish until the person has seen them.
	f.saved = ["vars.score: the new rules don't use it"]
	r = await p.publish()
	assert_eq(r.error, "confirm")
	assert_eq(p.phase, CreatorPublisher.Phase.REPORT)
	r = await p.publish(f.saved.duplicate())
	assert_true(r.ok, str(r))
	assert_eq(p.published, 1)
	assert_eq(p.phase, CreatorPublisher.Phase.PUBLISHED)
	assert_eq(int(p.link.base), 1)
	f.saved = []

	# Someone else publishes revision 2: ours is refused, then replaces theirs.
	f.publish_as_someone_else()
	r = await p.publish()
	assert_eq(r.error, "conflict")
	assert_true(p.conflict)
	assert_eq(p.phase, CreatorPublisher.Phase.FAILED)
	r = await p.publish([], true)
	assert_true(r.ok, str(r))
	assert_eq(p.published, 3)
	assert_false(p.conflict)
	var revs := p.revisions()
	assert_eq(revs.map(func(x: Dictionary) -> int: return x.n), [3, 2, 1], "newest first")
	assert_true(revs[0].live)
	assert_eq(revs[1].by, CreatorPublisher.short_key(FakeServer.SOMEONE))

	# Roll back, editors.
	r = await p.rollback(1)
	assert_true(r.ok, str(r))
	assert_eq(int(p.space.live), 1)
	r = await p.set_editors(["k2"])
	assert_true(r.ok, str(r))
	assert_eq(p.space.editors, ["k2"])


func test_delete_takes_the_space_off_the_server_only() -> void:
	var f := FakeServer.new()
	var p := _publisher(f)
	await p.choose(ORIGIN, "/pond", "Pond")
	await p.publish()
	var sheet := CreatorPublishSheet.new(_model(p))
	add_child_autofree(sheet)
	sheet.open_for()
	await get_tree().process_frame
	assert_true(sheet.delete.visible)
	f.down = true
	assert_false((await p.delete_space()).ok)
	assert_eq(p.phase, CreatorPublisher.Phase.FAILED)
	assert_false(p.link.is_empty(), "still linked: it is still there")
	f.down = false
	assert_true((await p.delete_space()).ok)
	assert_true(f.deleted)
	assert_true(p.link.is_empty())
	assert_true(CreatorServers.link(p.projects.folder(p.project_id)).is_empty(), "the project forgot the address")
	assert_true(DirAccess.dir_exists_absolute(p.projects.source_dir(p.project_id)), "and is still here")
	sheet.show_state()
	assert_false(sheet.delete.visible)
	assert_false(sheet.published.visible)
	assert_true(sheet.no_server.visible or sheet.choose_box.visible, "choose where it goes again")
	assert_false((await p.delete_space()).ok, "nothing left to delete")
	await get_tree().process_frame


func test_failed_build_and_server_errors() -> void:
	var f := FakeServer.new()
	var p := _publisher(f)
	await p.choose(ORIGIN, "/pond", "Pond")
	f.problems = ["voxspace.json: no spawn"]
	var r := await p.publish()
	assert_true(r.ok, "the draft call worked")
	assert_false(bool(p.report.ok))
	assert_eq(f.live, 0, "a broken build never publishes")
	f.down = true
	r = await p.test()
	assert_eq(r.error, "busy")
	assert_eq(p.phase, CreatorPublisher.Phase.FAILED)
	assert_string_contains(ErrorCatalog.creator_text(p.failure, "make.example.org"), "make.example.org")


func test_open_theirs_unpacks_a_copy() -> void:
	var f := FakeServer.new()
	var p := _publisher(f)
	await p.choose(ORIGIN, "/pond", "Pond")
	await p.publish()
	var src := p.projects.source_dir(p.project_id)
	var zip := ZIPPacker.new()
	var tmp := OS.get_cache_dir().path_join("gut-theirs.zip")
	zip.open(tmp)
	for name in ["voxspace.json"]:
		zip.start_file(name)
		zip.write_file(FileAccess.get_file_as_bytes(src.path_join(name)))
		zip.close_file()
	zip.close()
	f.zip = FileAccess.get_file_as_bytes(tmp)
	DirAccess.remove_absolute(tmp)
	var id := await p.open_theirs()
	assert_ne(id, "")
	assert_eq(String(p.projects.meta(id).title), "Pond (theirs)")
	assert_true(FileAccess.file_exists(p.projects.source_dir(id).path_join("voxspace.json")))
	assert_eq(CreatorServers.link(p.projects.folder(id)).id, "s1", "the copy publishes to the same space")


func test_publish_sheet_over_the_publisher() -> void:
	var f := FakeServer.new()
	var p := _publisher(f)
	var sheet := CreatorPublishSheet.new(_model(p))
	add_child_autofree(sheet)
	sheet.open_for()
	await get_tree().process_frame
	assert_true(sheet.no_server.visible, "no server yet")
	p.servers.put(ORIGIN, "creator", "/")
	sheet.use_server(ORIGIN)
	assert_true(sheet.choose_box.visible)
	assert_eq(sheet.address.text, "/pond")
	await p.choose(ORIGIN, sheet.address.text, "Pond")
	f.saved = ["vars.score"]
	await p.build()
	sheet.show_state()
	assert_true(sheet.where_box.visible)
	assert_eq(sheet.publish.text, "Publish anyway")
	assert_true(sheet.report.server_box.visible)
	f.saved = []
	await p.publish()
	sheet.show_state()
	assert_true(sheet.published.visible)
	assert_true(sheet.revisions.visible)
	await get_tree().process_frame  # rows it replaced go


func test_against_a_real_wsd() -> void:
	var identity := IdentityStore.new(ROOT.path_join("seeds.cfg"))
	var wsd := WsdProcess.new()
	_wsd = wsd
	wsd.port = WsdProcess._free_port()
	var origin := "http://127.0.0.1:%d" % wsd.port
	var key := identity.public_key_for(origin)
	var toml := 'data_dir = "."\n\n[creator]\nenabled = true\ndir = "creator"\n\n[roles]\ncreator = ["%s"]\n' % key
	if not wsd.start({"wsd.toml": toml}, "wsd.toml"):
		pass_test("WSD_BIN not set: skipped")
		return
	var projects := CreatorProjects.new(ROOT)
	var p := CreatorPublisher.new()
	p.identity = identity
	add_child_autofree(p)
	p.open_project(projects.create("Pond", "lawn"), projects)
	var r := await p.add_server(origin)
	assert_true(r.ok, str(r))
	assert_eq(p.servers.find(origin).role, "creator")
	r = await p.choose(origin, "/pond", "Pond")
	assert_true(r.ok, str(r))
	var draft := []
	p.draft_ready.connect(func(_a: String, o: String, path: String, auth: String) -> void: draft.append([o, path, auth]))
	r = await p.test()
	assert_true(r.ok and bool(p.report.get("ok", false)), "%s %s" % [r, p.report])
	assert_eq(draft.size(), 1)
	if draft.size() == 1:
		var dl: RefCounted = ClassDB.instantiate("AssetDownloader")
		dl.open(OS.get_cache_dir().path_join("gut-creator-dl"), 16)
		var url: String = origin + draft[0][1] + "/space.json"
		var refused := await _fetch(dl, url)
		assert_false(refused.ok, "the draft is for its editors")
		AssetDownloader.set_credential(draft[0][0], draft[0][1], draft[0][2])
		var allowed := await _fetch(dl, url)
		AssetDownloader.clear_credential(draft[0][0], "")
		assert_true(allowed.ok, str(allowed))
		dl.close()
	r = await p.publish()
	assert_true(r.ok, str(r))
	assert_eq(p.published, 1)
	assert_eq(p.revisions()[0].by, "you")
	assert_true(p.space.can.delete, "its creator may delete it")
	r = await p.delete_space()
	assert_true(r.ok, str(r))
	assert_true(p.link.is_empty())
	await get_tree().process_frame  # its last request lets go before the publisher does


## The app and wsd each read a source their own way: what New space starts
## from publishes from the app as it is.
func test_every_template_publishes_to_a_real_wsd() -> void:
	var identity := IdentityStore.new(ROOT.path_join("seeds.cfg"))
	_wsd = WsdProcess.new()
	_wsd.port = WsdProcess._free_port()
	var origin := "http://127.0.0.1:%d" % _wsd.port
	var toml := 'data_dir = "."\n\n[creator]\nenabled = true\ndir = "creator"\nspaces_per_creator = 50\nbuilds_per_hour = 100\n\n[roles]\ncreator = ["%s"]\n'
	if not _wsd.start({"wsd.toml": toml % identity.public_key_for(origin)}, "wsd.toml"):
		pass_test("WSD_BIN not set: skipped")
		return
	var projects := CreatorProjects.new(ROOT)
	var p := CreatorPublisher.new()
	p.identity = identity
	add_child_autofree(p)
	var r := {}
	for t in CreatorTemplates.bundled():
		p.open_project(projects.create(t.title, t.name), projects)
		if p.servers.find(origin).is_empty():
			r = await p.add_server(origin)
			assert_true(r.ok, str(r))
		r = await p.choose(origin, "/" + String(t.name), t.title)
		assert_true(r.ok, "%s %s" % [t.name, r])
		r = await p.publish()
		assert_true(r.ok and p.published == 1, "%s %s %s" % [t.name, r, p.report])
	await get_tree().process_frame  # its last request lets go before the publisher does


func test_visitors_get_a_reload_card() -> void:
	var app := FakeApp.new()
	add_child_autofree(app)
	var logic := AppLogic.new(app)
	logic._on_space_updated()
	var card: Notice = Notice.notices()[-1]
	assert_eq(card.label.text, "This space was updated")
	assert_true(card.action_button.visible, "with Reload")
	card.action_button.pressed.emit()
	await _until(func() -> bool: return app.runtime.reloads > 0)
	assert_eq(app.runtime.reloads, 1, "Reload opens the new version")
	# Somewhere else by the time the card leaves: nothing reloads.
	logic._on_space_updated()
	card = Notice.notices()[-1]
	app.runtime.current_url = "https://other.example/plaza"
	card.leave()
	await _until(func() -> bool: return not is_instance_valid(card) or not card.is_open(), 3000)
	await wait_process_frames(30)
	assert_eq(app.runtime.reloads, 1)
	logic.free()


func _until(done: Callable, ms := 3000) -> void:
	var deadline := Time.get_ticks_msec() + ms
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _fetch(dl: RefCounted, url: String) -> Dictionary:
	var result := {}
	var on_done := func(_t: int, r: Dictionary) -> void: result.merge(r)
	dl.finished.connect(on_done)
	dl.request(url, "", 0, 0)
	var deadline := Time.get_ticks_msec() + 10000
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	dl.finished.disconnect(on_done)
	return result


func _model(p: CreatorPublisher) -> CreatorModel:
	var m := CreatorModel.new()
	m.project.projects = p.projects
	m.publisher = p
	m.project.title = "Pond"
	return m


func _publisher(f: FakeServer) -> CreatorPublisher:
	var projects := CreatorProjects.new(ROOT)
	var p := CreatorPublisher.new()
	add_child_autofree(p)
	p.open_project(projects.create("Pond", "lawn"), projects)
	p.server(ORIGIN).fake = f.answer
	return p


## A creator API in memory: one space, revisions, blobs by hash.
class FakeServer:
	const SOMEONE := "someone-elses-key-abcdef"
	var blobs := {}
	var source := []
	var live := 0
	var revisions: Array = []
	var editors: Array = []
	var saved: Array = []
	var problems: Array = []
	var zip := PackedByteArray()
	var down := false
	var deleted := false

	func publish_as_someone_else() -> void:
		live = revisions.size() + 1
		revisions.append({n = live, at = "2026-12-20T10:00:00.5Z", by = SOMEONE, bytes = 10})

	func view() -> Dictionary:
		return {id = "s1", path = "/pond", title = "Pond", live = live, revisions = revisions, editors = editors,
			can = {publish = true, rollback = true, delete = true, editors = true}}

	func answer(method: HTTPClient.Method, path: String, body: Variant) -> Dictionary:
		if down:
			return {status = 503, body = {error = "busy", message = "builder busy"}}
		var rest := path.trim_prefix(CreatorServer.PREFIX)
		if rest == "/spaces" and method == HTTPClient.METHOD_POST:
			return {status = 201, body = view()}
		if deleted:
			return {status = 404, body = {error = "not_found", message = "no such space"}}
		if rest == "/spaces/s1" and method == HTTPClient.METHOD_DELETE:
			deleted = true
			return {status = 204, body = {}}
		if rest == "/spaces/s1" and method == HTTPClient.METHOD_GET:
			return {status = 200, body = view()}
		if rest == "/spaces/s1/files":
			source = body.files
			var missing := []
			for f: Dictionary in body.files:
				if not blobs.has(f.sha256):
					missing.append(f.sha256)
			return {status = 200, body = {missing = missing}}
		if rest.begins_with("/spaces/s1/blobs/"):
			blobs[rest.get_file()] = body
			return {status = 200, body = {}}
		if rest == "/spaces/s1/draft":
			return {status = 200, body = {ok = problems.is_empty(), problems = problems, saved = saved, bytes = 1000,
				seconds = 0.5, budgets = [{label = "Phone", tier = "low", bytes = 1000, triangles = 500}]}}
		if rest == "/spaces/s1/publish":
			if int(body.base) != live:
				return {status = 409, body = {error = "conflict", message = "someone published revision %d" % live}}
			live = revisions.size() + 1
			revisions.append({n = live, at = "2026-12-20T11:00:00Z", by = "me", bytes = 1000})
			return {status = 200, body = revisions[-1]}
		if rest == "/spaces/s1/rollback":
			live = int(body.revision)
			return {status = 200, body = view()}
		if rest == "/spaces/s1/editors":
			editors = body.editors
			return {status = 200, body = view()}
		if rest.begins_with("/spaces/s1/source.zip"):
			return {ok = true, status = 200, error = "", message = "", body = zip}
		return {status = 404, body = {error = "not_found", message = rest}}


class FakeRuntime:
	extends RefCounted
	var current_url := "https://make.example.org/pond"
	var current_manifest := {title = "Pond"}
	var reloads := 0

	func reload() -> void:
		reloads += 1


class FakeApp:
	extends Node
	var runtime := FakeRuntime.new()
