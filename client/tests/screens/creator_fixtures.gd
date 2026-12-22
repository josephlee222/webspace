class_name CreatorFixtures
extends RefCounted
## Screen catalog states for the space editor (0.4.0 M23-B): the start
## page's Create section and New space sheet, and the editor over a
## template (docked inspector on desktop, sheet on a phone, the problems
## sheet); M23-C: the Pieces and Stamps sheets, a piece's settings and a
## selection with its action bar. M23-D: the Publish sheet before any
## server, and with an address, a build report and revisions (a fake
## server answers). Projects go into a scratch folder that each state empties, so
## shots never see a person's own spaces. 3D is off once the space is open.

const ROOT := "user://screens-creator"

var f: ScreenFixtures


func _init(fixtures: ScreenFixtures) -> void:
	f = fixtures


## Create with nothing made yet: the empty state says how to start.
func start_create_empty() -> Node:
	_projects([])
	return await _create_section()


## Two spaces of mine, last edited first.
func start_create() -> Node:
	_projects([["Pond garden", "garden"], ["Beach day", "island"]])
	return await _create_section()


## The New space sheet: four templates, the lawn picked.
func start_new_space() -> Node:
	_projects([])
	var main := await _create_section()
	(main.start_page as StartScreen).create.open_new()
	await f._frames(8)
	return main


## The editor over the garden template, Place picked.
func editor() -> Node:
	return await _editor("garden")


## A phone's inspector sheet over the editor (layers, the colour).
func editor_inspector() -> Node:
	var main := await _editor("garden")
	(Router.screen(AppCreator.ROUTE) as CreatorScreen)._open_inspector()
	await f._frames(8)
	return main


## The inspector scrolled to the space's settings: a megacity horizon
## and rain (0.4.0 M24-B).
func editor_space() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	CreatorLook.pick_horizon(screen.model, &"megacity")
	CreatorLook.pick_rain_level(screen.model, 2)
	screen._open_inspector()
	screen.refresh()
	await f._frames(8)
	var space: Control = screen.inspector.space
	var scroll := space.get_parent()
	while scroll and not scroll is ScrollContainer:
		scroll = scroll.get_parent()
	if scroll:
		# Scroll the section's top to the top: ensure_control_visible
		# depends on the sheet's height mid-layout and landed a pixel
		# apart from run to run.
		var content := (scroll as ScrollContainer).get_child(0) as Control
		var top := space.get_global_rect().position.y - content.get_global_rect().position.y
		(scroll as ScrollContainer).scroll_vertical = roundi(top)
	await f._frames(8)
	return main


## The problems sheet: a layer too wide and no spawn point.
func editor_problems() -> Node:
	var main := await _editor("lawn")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	m.project.problems = [
		{id = &"no_spawn", level = CreatorChecks.Level.PROBLEM,
			text = "There is no spawn point: people would have nowhere to arrive.", where = null},
		{id = &"too_wide", level = CreatorChecks.Level.PROBLEM, text = "The space is 140 m across: keep it within 128 m.",
			where = AABB(Vector3(-70, 0, -8), Vector3(140, 8, 16))},
		{id = &"budget_near", level = CreatorChecks.Level.WARNING,
			text = "152k of 160k triangles used: near the budget.", where = null},
	]
	screen._open_problems()
	screen.refresh()
	await f._frames(8)
	return main


## The Pieces sheet (beside the rail on desktop, from the bottom on a phone).
func editor_pieces() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	screen.model.tools.set_tool(CreatorTools.Tool.PIECES)
	screen.dialogs.open_pieces(screen._compact)
	await f._frames(12)
	return main


## A sign just placed: its settings (the docked panel, or the sheet the
## action bar's Settings opens on a phone).
func editor_piece() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	m.tools.set_tool(CreatorTools.Tool.PIECES)
	var name := m.tools.pieces.add("sign_board", Vector3(0, 0.125, 2))
	m.tools.pieces.set_setting(name, "text", "Pond this way")
	m.tools.piece_tool.select(name)
	m.project.edited_doc()
	screen.refresh()
	if screen._compact:
		screen._open_inspector()
	await f._frames(12)
	return main


## The Stamps sheet with a stamp chosen.
func editor_stamps() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	screen.model.tools.choose_stamp("oak")
	screen.dialogs.open_stamps(screen._compact)
	await f._frames(12)
	return main


## Select with some cubes selected: the action bar's move, copy and save.
func editor_select() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	m.tools.set_tool(CreatorTools.Tool.SELECT)
	m.tools.select.box = {a = Vector3i(-4, 0, -4), b = Vector3i(3, 2, 3)}
	m.notify_changed()
	await f._frames(8)
	return main


## Publish with no server yet: how to get one.
func editor_publish() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	_servers(screen.model)
	screen.publishing.open(screen._compact)
	await f._frames(12)
	return main


## Publish on a server: the address, a draft report with a saved-data
## warning (so Publish anyway) and three revisions, the second live.
func editor_publish_report() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var p := _servers(screen.model)
	var origin := "https://make.example.org"
	p.servers.put(origin, "creator", "/")
	var now := int(Time.get_unix_time_from_system())
	# Minutes ago, never a date: shots match at any time of day.
	var at := func(ago: int) -> String: return Time.get_datetime_string_from_unix_time(now - ago) + "Z"
	p.space = {id = "s1", path = "/pond-garden", title = "Pond garden", live = 2, editors = ["Q2l0cnVzLWtleS1mb3ItdGVzdHM"],
		can = {publish = true, rollback = true, delete = true, editors = true}, revisions = [
			{n = 1, at = at.call(2400), by = "admin", bytes = 812000},
			{n = 2, at = at.call(1800), by = "Q2l0cnVzLWtleS1mb3ItdGVzdHM", bytes = 845000},
			{n = 3, at = at.call(1500), by = "Q2l0cnVzLWtleS1mb3ItdGVzdHM", bytes = 851000}]}
	p.link = {origin = origin, id = "s1", path = "/pond-garden", base = 2}
	p.server(origin).fake = func(_m: HTTPClient.Method, _path: String, _b: Variant) -> Dictionary:
		return {status = 200, body = p.space}
	p.report = {ok = true, problems = [], bytes = 851000, seconds = 1.4, min_app = "0.4.0",
		saved = ["vars.fish_caught: the new rules no longer use it, so visitors' counts stop showing"],
		budgets = [{label = "Phones", tier = "low", bytes = 851000, triangles = 48200},
			{label = "Computers", tier = "high", bytes = 851000, triangles = 48200}]}
	p.phase = CreatorPublisher.Phase.REPORT
	screen.publishing.open(screen._compact)
	await f._frames(12)
	return main


static func reset() -> void:
	CreatorProjects._remove_tree(ROOT)
	CreatorProjects.default_root = CreatorProjects.ROOT
	CreatorServers.root = CreatorProjects.ROOT


## The editor's publisher over the scratch folder's (empty) server list,
## never the person's own.
func _servers(m: CreatorModel) -> CreatorPublisher:
	CreatorServers.root = ROOT
	m.publisher.servers.load_list()
	m.publisher.link = {}
	return m.publisher


## A fresh scratch folder holding `spaces` ([title, template] each).
func _projects(spaces: Array) -> CreatorProjects:
	CreatorProjects._remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	CreatorProjects.default_root = ROOT
	var p := CreatorProjects.new()
	var now := Time.get_unix_time_from_system()
	for i in spaces.size():
		var made := p.create(spaces[i][0], spaces[i][1])
		# A fixed id (its tint) and edit time (the order, "2 min ago"): shots
		# must match on every run.
		var id := "fixture" + "abcdefgh"[i].repeat(3)  # ID_CHARS only
		if made == "" or DirAccess.rename_absolute(p.folder(made), p.folder(id)) != OK:
			push_error("creator fixtures: could not make %s" % spaces[i][0])
			continue
		var m := p.meta(id)
		m.erase("id")
		m.changed = now - 30.0 - 120.0 * i
		p._write_meta(id, m)
	return p


func _create_section() -> Node:
	var main := await f._start()
	var start := main.start_page as StartScreen
	(start.model as StartModel).set_section(StartModel.Section.CREATE)
	await f._frames(4)
	return main


func _editor(template: String) -> Node:
	_projects([["My garden" if template == "garden" else "My lawn", template]])
	var id := "fixtureaaa"
	var main := await f._start()
	(main.creator as AppCreator).open_project(id)
	var m := Router.model(AppCreator.ROUTE) as CreatorModel
	var deadline := Time.get_ticks_msec() + 30000
	while (m.project.state == CreatorProject.State.LOADING or m.stage.busy()) and Time.get_ticks_msec() < deadline:
		await f._frames(1)
	if m.project.state != CreatorProject.State.READY:
		push_error("creator fixtures: the space did not open: %s" % m.project.error)
	f.host.get_viewport().disable_3d = true
	await f._frames(8)
	return main
