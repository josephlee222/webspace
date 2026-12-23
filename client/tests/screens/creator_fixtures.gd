class_name CreatorFixtures
extends RefCounted
## Screen catalog states for the space editor: the start page's Create section
## and New space sheet, and the editor over a template (docked inspector on
## desktop, sheet on a phone, the problems sheet), the Pieces and Stamps sheets,
## a piece's settings and a selection with its action bar, the Publish sheet
## before any server, and with an address, a build report and revisions (a fake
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


## Two spaces of mine, last edited first; people ask to remix the second.
func start_create() -> Node:
	var spaces := _projects([["Pond garden", "garden"], ["Beach day", "island"]])
	var main := await _create_section()
	((main.start_page as StartScreen).model as StartModel).show_requests({spaces.list()[1].id: 2})
	await f._frames(4)
	return main


## New space with a template of one's own: the first one picked on desktop.
func new_space() -> Node:
	_projects([["Sunset arena", "arena"]])
	var own := CreatorTemplates.new()
	own.save(CreatorProjects.new(), CreatorProjects.new().list()[0].id, "Sunset arena")
	var main := await _create_section()
	Router.open(&"new_space")
	await f._frames(12)
	return main


## A template's details, in a sheet on a phone.
func new_space_details() -> Node:
	var main := await new_space()
	(Router.screen(&"new_space") as NewSpaceScreen)._pick(&"coins")
	await f._frames(12)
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


## The inspector scrolled to the space's settings: a megacity horizon and rain.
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


## A quiz board's settings: a full question, and one with room for an answer.
func editor_quiz() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	m.tools.set_tool(CreatorTools.Tool.PIECES)
	var name := m.tools.pieces.add("quiz_board", Vector3(0, 0.125, 2))
	m.tools.pieces.set_setting(name, "questions", [
		{"q": "Which planet is the largest?", "answers": ["Jupiter", "Saturn", "Earth", "Mars"], "correct": 0},
		{"q": "How many hearts does an octopus have?", "answers": ["One", "Three"], "correct": 1}])
	m.tools.piece_tool.select(name)
	m.project.edited_doc()
	screen.refresh()
	if screen._compact:
		screen._open_inspector()
	await f._frames(12)
	return main


## A picture's settings: a photo of the maker's own among the built-in ones.
func editor_picture() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	m.tools.set_tool(CreatorTools.Tool.PIECES)
	var photo := CreatorTemplates.picture("island").get_image()
	var added := CreatorPhotos.add(m.tools.photos.dir, photo.save_png_to_buffer())
	m.tools.photos.texture(added.file)
	await m.tools.photos.loaded
	var name := m.tools.pieces.add("picture", Vector3(0, 0.125, 2))
	m.tools.pieces.set_setting(name, "image", added.file)
	m.tools.piece_tool.select(name)
	m.project.edited_doc()
	screen.refresh()
	if screen._compact:
		screen._open_inspector()
	await f._frames(12)
	return main


## A game template just opened: the "Make it yours" list, one line done.
func editor_yours() -> Node:
	var main := await _editor("arena")
	(Router.model(AppCreator.ROUTE) as CreatorModel).yours.toggle(0)
	await f._frames(8)
	return main


## The Game tool in a space without a game: the ready-made starts.
func editor_game_start() -> Node:
	return (await _game(&""))[0]


## A team game's Setup: two teams, one start still to put down.
func editor_game_setup() -> Node:
	return (await _game(&"zone", ["red"]))[0]


## Its Rules, everything in place and ready to try.
func editor_game_rules() -> Node:
	var made := await _game(&"zone", ["red", "blue", "zone", "lava"])
	var screen: CreatorScreen = made[1]
	var game := (screen.model as CreatorModel).tools.game
	game.add_rule("touch")
	game.set_rule(2, {"when": {"on": "touch", "piece": "lava"}, "if": [{"is": "round_on"}],
		"then": [{"do": "send", "who": "player"}, {"do": "points", "who": "player", "by": -1}]})
	screen.inspectors.game.tab = CreatorGameInspector.Tab.RULES
	screen.refresh()
	await f._frames(8)
	return made[0]


## A rule open for editing: its lines with their settings.
func editor_game_rule() -> Node:
	var made := await _game(&"zone", ["red", "blue", "zone"])
	(made[1] as CreatorScreen).inspectors.game.open_rule(1)
	(made[1] as CreatorScreen).refresh()
	await f._frames(8)
	return made[0]


## On a phone the world with the game's pieces named and what comes next.
func editor_game_next() -> Node:
	var made := await _game(&"zone", ["red", "zone"])
	(made[1] as CreatorScreen).inspector_sheet.close()
	await f._frames(30)
	return made[0]


## [main, screen]: the lawn with the Game tool in use, a game of `start` (one
## of CreatorGame.STARTS, or none) and some of its pieces put down.
func _game(start: StringName, place: Array = []) -> Array:
	var main := await _editor("lawn")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var m: CreatorModel = screen.model
	screen._open_game()
	if start != &"":
		m.tools.game.start(start)
	const PLACES := {
		"red": ["team_start", Vector3(-5, 0, -4), {"team": "team1"}], "blue": ["team_start", Vector3(5, 0, 4), {"team": "team2"}],
		"zone": ["zone", Vector3(0, 0, 0), {}], "lava": ["hazard", Vector3(4, 0, -4), {}]}
	for p: String in place:
		var name := m.tools.pieces.add(PLACES[p][0], PLACES[p][1])
		for key: String in PLACES[p][2]:
			m.tools.pieces.set_setting(name, key, PLACES[p][2][key])
		if p == "lava":
			m.tools.pieces.rename(name, "lava")
		m.tools.game.placed(name)
	m.tools.piece_tool.redraw()
	m.project.edited_doc()
	if screen._compact:
		screen._open_inspector()
	screen.refresh()
	await f._frames(16)
	return [main, screen]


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


## Publish on a space that takes requests to remix it: two open ones, and a
## person allowed.
func editor_publish_remix() -> Node:
	var main := await _editor("garden")
	var screen := Router.screen(AppCreator.ROUTE) as CreatorScreen
	var p := _servers(screen.model)
	var origin := "https://make.example.org"
	p.servers.put(origin, "creator", "/")
	var now := int(Time.get_unix_time_from_system())
	var at := func(ago: int) -> String: return Time.get_datetime_string_from_unix_time(now - ago) + "Z"
	p.space = {id = "s1", path = "/sunset-arena", title = "Sunset Arena", live = 6, editors = [], revisions = [],
		can = {publish = true, remix = true}, remix = {who = "allowed", name = "Ada", asks = [
			{key = "QmVuLWtleS1mb3ItdGVzdHM", name = "Ben", message = "Can I make a snow version for our club?", at = at.call(1200)},
			{key = "TWlhLWtleS1mb3ItdGVzdHM", name = "Mia", message = "I want to try three teams", at = at.call(2400)}],
			allowed = [{key = "TGVvLWtleS1mb3ItdGVzdHM", name = "Leo", at = at.call(3000)}]}}
	p.link = {origin = origin, id = "s1", path = "/sunset-arena", base = 6}
	p.server(origin).fake = func(_m: HTTPClient.Method, _path: String, _b: Variant) -> Dictionary:
		return {status = 200, body = p.space}
	screen.publishing.open(screen._compact)
	await f._frames(12)
	return main


static func reset() -> void:
	CreatorProjects.remove_tree(ROOT)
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
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	CreatorProjects.default_root = ROOT
	CreatorTemplates.default_root = ROOT + "-templates"
	CreatorProjects.remove_tree(CreatorTemplates.default_root)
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
	_projects([[{"garden": "My garden", "lawn": "My lawn"}.get(template, "Sunset arena"), template]])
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
