extends GutTest
## The game of a space in the editor, without its screens: each ready-made
## start leads step by step to a game that can be played, and a real wsd
## builds it with stand-in players when WSD_BIN is set; set-up, teams,
## counters and rules change the source as one undo step each and leave
## defaults out; rules read as sentences; what is wrong is said in words; a
## server from before games is not sent one.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const ROOT := "user://test_creator_game"
const WHEN := CreatorLines.Part.WHEN
const IF := CreatorLines.Part.IF
const THEN := CreatorLines.Part.THEN

var pieces: CreatorPieces
var history: CreatorHistory
var game: CreatorGame
var _was_root := ""
var _wsd: WsdProcess


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_was_root = CreatorServers.root
	CreatorServers.root = ROOT
	_edit({"version": 9, "spawns": [{"name": "start", "position": [0, 0, 6]}]})


func after_each() -> void:
	CreatorServers.root = _was_root
	if _wsd:
		_wsd.stop()
		_wsd = null


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_each_start_leads_to_a_game_that_can_be_played() -> void:
	var asked := {}
	for s in CreatorGame.STARTS:
		_edit({"version": 9})
		game.start(s.id)
		assert_eq(int(pieces.doc.version), CreatorPieces.VERSION)
		asked[s.id] = _follow_steps()
		assert_true(CreatorGameCheck.next_step(game).ready, "%s is ready: %s" % [s.id, asked[s.id]])
		assert_eq(CreatorGameCheck.problems(game), [] as Array[Dictionary])
		assert_eq(pieces.problems(), [] as Array[Dictionary])
	assert_eq(asked[&"zone"], ["Put down a start for Red.", "Put down a start for Blue.", "Rule 2 needs a zone."])
	assert_eq(asked[&"coins"], ["Nothing gives points yet: put down some coins."])
	assert_eq(asked[&"last"], ["Nothing takes a life yet: put down some lava."])


func test_a_start_takes_the_pieces_that_are_there() -> void:
	pieces.add("zone", Vector3.ZERO)
	game.start(&"zone")
	assert_eq(game.rules()[1]["if"][0].zone, "zone")


func test_a_real_wsd_builds_each_start_with_stand_ins() -> void:
	var identity := IdentityStore.new(ROOT.path_join("seeds.cfg"))
	_wsd = WsdProcess.new()
	_wsd.port = WsdProcess._free_port()
	var origin := "http://127.0.0.1:%d" % _wsd.port
	if not _wsd.start({"wsd.toml": 'data_dir = "."\n\n[creator]\nenabled = true\ndir = "creator"\n\n[roles]\ncreator = ["%s"]\n'
			% identity.public_key_for(origin)}, "wsd.toml"):
		pass_test("WSD_BIN not set: skipped")
		return
	var projects := CreatorProjects.new(ROOT)
	var p := CreatorPublisher.new()
	p.identity = identity
	add_child_autofree(p)
	for s in CreatorGame.STARTS:
		var id := projects.create(String(s.id), "lawn")
		var file := projects.source_dir(id).path_join("voxspace.json")
		_edit(JSON.parse_string(FileAccess.get_file_as_string(file)))
		game.start(s.id)
		_follow_steps()
		if s.id == &"empty":  # and one with a line of each kind that fits
			_add_every_line()
		CreatorProjects.write_file(file, JSON.stringify(pieces.doc).to_utf8_buffer())
		p.open_project(id, projects)
		if p.servers.find(origin).is_empty():
			var added := await p.add_server(origin)
			assert_true(added.ok, str(added))
		var r := await p.choose(origin, "/" + String(s.id), String(s.title))
		assert_true(r.ok, str(r))
		r = await p.test(2)
		assert_true(r.ok and bool(p.report.get("ok", false)), "%s: %s %s" % [s.id, r, p.report])
	await get_tree().process_frame


func test_an_older_server_is_not_sent_a_game() -> void:
	var projects := CreatorProjects.new(ROOT)
	var id := projects.create("Pond", "lawn")
	var p := CreatorPublisher.new()
	add_child_autofree(p)
	p.open_project(id, projects)
	assert_eq(p.source_version(), CreatorPieces.PLAIN_VERSION)
	var file := projects.source_dir(id).path_join("voxspace.json")
	_edit(JSON.parse_string(FileAccess.get_file_as_string(file)))
	game.start(&"empty")
	CreatorProjects.write_file(file, JSON.stringify(pieces.doc).to_utf8_buffer())
	assert_eq(p.source_version(), CreatorPieces.VERSION)
	var asked: Array[String] = []
	p.server("https://old.example.org").fake = func(method: int, path: String, _body: Variant) -> Dictionary:
		asked.append("%d %s" % [method, path])
		return {ok = true, status = 200, body = {"role": "creator"}, error = "", message = ""}
	p.link = {origin = "https://old.example.org", id = "s1", path = "/pond", base = 0}
	var r := await p.build()
	assert_false(r.ok)
	assert_string_contains(r.message, "can't build this space yet")
	assert_eq(asked.size(), 1, "nothing is uploaded: %s" % [asked])


func test_turning_it_off_leaves_the_pieces_and_the_old_version() -> void:
	pieces.add("zone", Vector3.ZERO)
	game.start(&"zone")
	game.stop()
	assert_false(pieces.doc.has("game"))
	assert_eq(int(pieces.doc.version), 9)
	assert_eq(pieces.pieces().size(), 1)
	history.undo()
	assert_true(game.is_on())
	assert_eq(int(pieces.doc.version), 10)
	history.undo()
	assert_false(game.is_on())
	assert_eq(int(pieces.doc.version), 9)
	pieces.doc["version"] = 10
	pieces.doc["zones"] = [{"name": "in_play", "round": true}]
	game.start(&"empty")
	game.stop()
	assert_eq(int(pieces.doc.version), 10, "a hand-written part needs it")


func test_setup_leaves_defaults_out() -> void:
	game.start(&"empty")
	game.set_value("round.seconds", 90)
	game.set_value("round.start", "button")
	assert_eq(pieces.game().round, {"seconds": 90, "start": "button"})
	game.set_value("round.start", "auto")
	game.set_value("round.seconds", 180)
	assert_false(pieces.game().has("round"))
	game.set_value("win.by", "first")
	assert_eq(pieces.game().win, {"by": "first", "target": CreatorGame.TARGET})
	game.set_value("win.by", "last")
	assert_eq(pieces.game().win, {"by": "last"})
	assert_eq(game.value("lives"), 3)
	game.set_team_count(3)
	assert_eq(game.value("round.players"), 3, "one for each team")
	assert_eq(pieces.teams().map(func(t: Dictionary) -> String: return t.name), ["Red", "Blue", "Green"])
	game.set_team(0, "name", "Blue sky")
	game.set_team_count(4)
	assert_eq(pieces.teams()[3].name, "Yellow")
	game.set_team_count(0)
	assert_false(pieces.game().has("teams"))


func test_quick_changes_to_one_setting_are_one_undo_step() -> void:
	game.start(&"empty")
	for s in [195, 210, 225]:
		game.set_value("round.seconds", s)
	history.undo()
	assert_eq(game.value("round.seconds"), 180)
	assert_true(game.is_on())
	history.redo()
	assert_eq(game.value("round.seconds"), 225)


func test_counters() -> void:
	game.start(&"empty")
	for i in Contract.MAX_GAME_COUNTERS + 1:
		game.add_counter()
	assert_eq(game.counters().size(), Contract.MAX_GAME_COUNTERS)
	game.set_counter(0, "title", "Keys")
	game.set_counter(0, "each", true)
	assert_eq(game.counters()[0], {"name": "counter_1", "title": "Keys", "each": true})
	game.set_counter(0, "each", false)
	assert_false(game.counters()[0].has("each"))
	game.add_rule("round_start")
	game.set_rule(0, {"when": {"on": "round_start"}, "then": [{"do": "counter", "counter": "counter_1", "change": "add", "by": 1}]})
	assert_eq(CreatorGameCheck.rule_problem(game, 0), "")
	game.remove_counter(0)
	assert_ne(CreatorGameCheck.rule_problem(game, 0), "", "it changed a counter that is gone")


func test_rules_move_copy_and_go() -> void:
	game.start(&"empty")
	assert_eq(game.add_rule("round_start"), 0)
	assert_eq(game.add_rule("round_end"), 1)
	game.move_rule(1, -1)
	assert_eq(game.rules()[0].when.on, "round_end")
	game.copy_rule(0)
	assert_eq(game.rules().map(func(r: Dictionary) -> String: return r.when.on), ["round_end", "round_end", "round_start"])
	game.remove_rule(0)
	game.remove_rule(0)
	game.remove_rule(0)
	assert_false(pieces.game().has("rules"))
	for i in Contract.MAX_GAME_RULES:
		game.add_rule("round_start")
	assert_eq(game.add_rule("round_start"), -1)


func test_rules_read_as_sentences() -> void:
	game.start(&"zone")
	_follow_steps()
	pieces.add("hazard", Vector3(3, 0, 3))
	pieces.rename("hazard", "lava")
	var l := game.lines
	assert_eq(l.text(WHEN, {"on": "every", "seconds": 1.0}, {}), "Every 1 second of a round")
	assert_eq(l.text(WHEN, {"on": "every", "seconds": 2.5}, {}), "Every 2.5 seconds of a round")
	assert_eq(l.text(WHEN, {"on": "touch", "piece": "lava"}, {}), "Someone touches Lava")
	assert_string_contains(l.text(WHEN, {"on": "touch", "piece": ""}, {}), CreatorLines.BLANK)
	assert_eq(l.text(IF, {"is": "only_in", "zone": "zone"}, {}), "Only one team is in Zone")
	assert_eq(l.text(THEN, {"do": "points", "who": "team", "by": 2}, {found = true, team = true}), "Give that team 2 points")
	assert_eq(l.text(THEN, {"do": "points", "who": "player", "by": -1}, {player = true}), "Take 1 point from them")
	assert_eq(l.text(THEN, {"do": "toast", "text": "Go!"}, {}), "Say “Go!”")
	for part: CreatorLines.Part in [WHEN, IF, THEN]:
		for kind: String in l.defs(part):
			var said := l.text(part, l.new_line(part, kind, {player = true, team = true}), {player = true, team = true})
			assert_false(said.contains("{") or said.contains(".0"), "%s: %s" % [kind, said])
	assert_ne(l.text(IF, {"is": "round_on", "not": true}, {}), l.text(IF, {"is": "round_on"}, {}))


func test_what_is_wrong_is_said() -> void:
	game.start(&"empty")
	game.add_rule("enter")
	var p := CreatorGameCheck.problems(game)
	assert_eq(p.size(), 1)
	assert_eq(p[0].rule, 0)
	pieces.add("zone", Vector3.ZERO)
	game.placed("zone")
	assert_eq(CreatorGameCheck.rule_problem(game, 0), "Say what happens.")
	game.set_team_count(2)
	game.set_team(1, "name", "red")
	assert_eq(CreatorGameCheck.problems(game)[0].text, "Two teams are called red.")
	game.set_team(1, "name", " ")
	assert_eq(CreatorGameCheck.problems(game)[0].text, "A team has no name.")


func test_a_new_name_follows_into_the_rules() -> void:
	game.start(&"zone")
	_follow_steps()
	assert_eq(pieces.rename("zone", "middle"), "")
	assert_eq(game.rules()[1]["if"][0].zone, "middle")


# --- helpers --------------------------------------------------------------------

func _edit(doc: Dictionary) -> void:
	pieces = CreatorPieces.new(doc)
	history = CreatorHistory.new()
	history.reset(null, pieces)
	game = CreatorGame.new()
	game.reset(pieces, history)


## Puts down what the pill asks for until it asks for nothing: what it said.
func _follow_steps() -> Array:
	var said := []
	for i in 12:
		var step := CreatorGameCheck.next_step(game)
		if step.ready or step.kind == "":
			break
		said.append(step.text)
		var name := pieces.add(step.kind, Vector3(-6 + 2 * i, 0, -2))
		for key: String in step.settings:
			pieces.set_setting(name, key, step.settings[key])
		game.placed(name)
	return said


## A rule for each When, with the If and Then lines offered there in turn,
## as many as a rule may have.
func _add_every_line() -> void:
	game.set_team_count(2)
	game.add_counter()
	for kind in ["zone", "button", "door", "pickup", "checkpoint", "hazard", "lamp"]:
		pieces.add(kind, Vector3(-6 + 2 * pieces.pieces().size(), 0, 3))
	_follow_steps()
	var used := {IF: {}, THEN: {}}
	for on: String in game.lines.offered(WHEN, {}):
		var i := game.add_rule(on)
		var rule: Dictionary = (game.rules()[i] as Dictionary).duplicate(true)
		_fill(rule.when, WHEN, on)
		for part: CreatorLines.Part in [IF, THEN]:
			var lines: Array = []
			var roles := game.roles(rule, part == THEN)
			for kind: String in game.lines.offered(part, roles):
				if not used[part].has(kind) and _can_fill(part, kind) and lines.size() < (1 if part == IF else 4):
					used[part][kind] = true
					var line := game.lines.new_line(part, kind, roles)
					_fill(line, part, kind)
					lines.append(line)
			if part == THEN and lines.is_empty():
				lines.append({"do": "toast", "text": "Hi"})
			rule["if" if part == IF else "then"] = lines
		game.set_rule(i, rule)
		assert_eq(CreatorGameCheck.rule_problem(game, i), "", JSON.stringify(rule))
	gut.p("every line: %d If, %d Then of %d and %d" % [used[IF].size(), used[THEN].size(),
		game.lines.defs(IF).size(), game.lines.defs(THEN).size()])


## Picks something for what new_line() leaves to the person.
func _fill(line: Dictionary, part: CreatorLines.Part, kind: String) -> void:
	for f: Dictionary in game.lines.defs(part)[kind].get("fields", []):
		if str(line.get(f.name, "-")) != "":
			continue
		line[f.name] = game.lines.options(f)[0] if f.type in ["piece", "counter", "spawn"] else "Hi"


## Whether there is a piece here for each field of the line that names one.
func _can_fill(part: CreatorLines.Part, kind: String) -> bool:
	return (game.lines.defs(part)[kind].get("fields", []) as Array).all(func(f: Dictionary) -> bool:
		return f.get("optional", false) or not f.type in ["piece", "counter", "spawn"] or not game.lines.options(f).is_empty())
