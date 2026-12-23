extends GutTest
## Pieces in the editor. The bundled library loads; pieces are added, named,
## moved, turned, renamed (with the settings that name them) and checked; what
## a piece becomes is filled in for its preview the way wsd expands it; one
## undo walks cube and piece edits back in order; a place setting is set by a
## tap; the source's spawns count as pieces.

## wsd's expected expansion of every template's example.
const EXPECTED := "res://../server/internal/pieces/testdata/expected"

var lib: CreatorLibrary
var doc: Dictionary
var p: CreatorPieces


func before_each() -> void:
	lib = CreatorLibrary.shared()
	doc = {"version": 9, "manifest": {"spawn": "start"}, "layers": [],
		"spawns": [{"name": "start", "position": [0.0, 0.0, 8.0]}]}
	p = CreatorPieces.new(doc, lib)


func test_the_library_is_bundled() -> void:
	assert_eq(lib.error, "")
	assert_gte(lib.templates.size(), 19, "every piece of server/internal/pieces/library")
	for kind in ["button", "door", "lamp", "npc", "portal", "sign_board", "spawn", "quiz_board"]:
		assert_true(lib.has(kind), kind)
	assert_true(lib.steps.has("open_door"))
	assert_eq((lib.font.glyphs as Dictionary).size(), 37, "A to Z, 0 to 9 and space")
	var cats := lib.kinds().map(func(k: String) -> String: return String(lib.template(k).category))
	var order := CreatorLibrary.CATEGORIES.map(func(c: Dictionary) -> String: return c.name)
	for i in range(1, cats.size()):
		assert_true(order.find(cats[i - 1]) <= order.find(cats[i]), "sheet order follows the categories")
	assert_eq(lib.kinds("", "notice").size(), 1, "search finds a word in a title or summary")
	assert_true(lib.kinds("games").has("race"))


func test_add_name_move_and_turn() -> void:
	var a := p.add("button", Vector3(1.1, 0.0, 2.3), 10.0)
	assert_eq(a, "button")
	assert_eq(p.add("button", Vector3.ZERO), "button_2", "names are new")
	var e: Dictionary = doc.pieces[0]
	assert_eq(e.position, [1, 0, 2.25], "a 25 cm grid; whole metres stay whole")
	assert_eq(float(e.yaw), 10.0)
	p.move(a, Vector3(4.0, 0.5, -3.0))
	assert_eq(p.position_of(a), Vector3(4.0, 0.5, -3.0))
	var bench := p.add("build_bench", Vector3.ZERO, 100.0)
	assert_eq(p.yaw_of(bench), 90.0, "a build bench turns in quarter turns")
	p.turn_step(bench, 1)
	assert_eq(p.yaw_of(bench), 180.0)
	p.turn(a, 0.0)
	assert_false((doc.pieces[0] as Dictionary).has("yaw"), "no yaw written for 0")
	assert_eq(p.items().size(), 4, "three pieces and the source's spawn")
	assert_true(p.is_fixed("start"))
	assert_eq(p.kind_of("start"), "spawn")


func test_settings_keep_only_what_differs() -> void:
	var b := p.add("button", Vector3.ZERO)
	assert_eq(p.settings(b).prompt, "Press", "defaults fill in")
	p.set_setting(b, "prompt", "Ring")
	assert_eq(doc.pieces[0].settings, {"prompt": "Ring"})
	p.set_setting(b, "prompt", "Press")
	assert_false((doc.pieces[0] as Dictionary).has("settings"), "back to the default: left out")
	p.set_setting(b, "nonsense", 1)
	assert_false((doc.pieces[0] as Dictionary).has("settings"))
	p.set_setting("start", "title", "Front gate")
	assert_eq(doc.spawns[0].title, "Front gate", "a source spawn keeps only its title")


func test_rename_follows_references_and_problems_say_why() -> void:
	var door := p.add("door", Vector3(4, 0, 0))
	var b := p.add("button", Vector3.ZERO)
	p.set_setting(b, "press", [{"do": "open_door", "door": door}, {"do": "toast", "text": "Hi"}])
	assert_eq(p.problems(), [], "a door to open: nothing wrong")
	assert_eq(p.rename(door, "Gate"), "")
	assert_eq(p.settings(b).press[0].door, "gate", "the button's line follows the new name")
	assert_ne(p.rename(b, "gate"), "", "names are once")
	assert_ne(p.rename(b, "9lives"), "", "a name starts with a letter")
	assert_ne(p.rename("start", "x"), "", "a source spawn keeps its name")
	p.remove("gate")
	var probs := p.problems()
	assert_eq(probs.size(), 1)
	assert_string_contains(probs[0].text, "Gate")
	assert_eq(probs[0].name, b)
	var tp := p.add("teleport_pad", Vector3.ZERO)
	assert_eq(p.problems().size(), 2, "a teleport pad needs a spawn point")
	p.set_setting(tp, "to", "start")
	assert_eq(p.problems().size(), 1)
	var spawn := p.add("spawn", Vector3(3, 0, 3))
	assert_eq(p.spawn_points().size(), 2, "spawn pieces are spawn points")
	assert_eq(p.pieces_for([], "open"), [], "only doors open")
	p.add("door", Vector3.ZERO)
	assert_eq(p.pieces_for([], "open"), ["door"])
	assert_true(spawn != "")


func test_lines_with_conditions_are_checked_and_renamed() -> void:
	var door := p.add("door", Vector3(4, 0, 0))
	var gate := p.add("spawn", Vector3(6, 0, 0))
	var b := p.add("button", Vector3.ZERO)
	p.set_setting(b, "press", {"if": [{"is": "door_open", "door": door, "not": true}],
		"then": [{"do": "open_door", "door": door}, {"do": "teleport", "spawn": gate}]})
	assert_eq(p.problems(), [])
	assert_eq(p.rename(door, "front"), "")
	assert_eq(p.rename(gate, "yard"), "")
	var press: Dictionary = p.settings(b).press
	assert_eq(press["if"][0].door, "front")
	assert_eq(press.then[0].door, "front")
	assert_eq(press.then[1].spawn, "yard", "a spawn point's new name too")
	p.remove("front")
	assert_string_contains(p.problems()[0].text, "Front")
	assert_eq(CreatorLibrary.with_lines(press["if"], [{"do": "toast"}]), {"if": press["if"], "then": [{"do": "toast"}]})
	assert_eq(CreatorLibrary.with_lines([], [{"do": "toast"}]), [{"do": "toast"}])


func test_a_new_line_leaves_optional_fields_out() -> void:
	assert_eq(CreatorLines.new(p).new_line(CreatorLines.Part.THEN, "toast", {player = true, team = true}),
		{"do": "toast", "text": ""}, "older servers read it too")


func test_teams_and_counters_are_picked_by_name() -> void:
	doc["game"] = {"teams": [{"name": "Lime", "colour": "#88cc22"}, {"name": "Plum", "colour": "#884488"}],
		"counters": [{"name": "keys", "title": "Keys"}, {"name": "wood"}]}
	var tool := CreatorPieceTool.new()
	tool.pieces = p
	var texts := func(param: Dictionary) -> Array:
		return tool.choices(param).map(func(c: Dictionary) -> String: return "%s=%s" % [c.id, c.text])
	assert_eq(texts.call({"type": "team"}), ["team1=Lime", "team2=Plum"])
	assert_eq(texts.call({"type": "who", "choices": ["player", "everyone", "teams"]}),
		["player=Whoever did it", "everyone=Everyone", "team1=Lime", "team2=Plum"])
	assert_eq(texts.call({"type": "counter"}), ["keys=Keys", "wood=wood"])


func test_game_pieces_need_a_game() -> void:
	assert_true(lib.kinds("games").has("pickup"))
	assert_false(lib.kinds("games", "", false).has("pickup"))
	assert_true(lib.kinds("games", "", false).has("hazard"), "lava needs no game")
	assert_true(lib.whens.has("round_start") and lib.ifs.has("only_in"))
	var start := p.add("team_start", Vector3.ZERO)
	assert_true(p.spawn_points().any(func(s: Dictionary) -> bool: return s.name == start), "people can be sent to it")
	assert_eq(p.pieces_for([], "", "touch"), [])
	var lava := p.add("hazard", Vector3.ZERO)
	assert_eq(p.pieces_for([], "", "touch"), [lava])


func test_team_pieces_wear_the_teams_colours() -> void:
	var build := CreatorPieceBuild.new(lib)
	var colour := func() -> String:
		var parts := build.expand("team_start", "red1", Vector3.ZERO, 0.0, {"team": "team1"})
		return parts.props[0].model.colours[0]
	assert_eq(colour.call(), CreatorPieceBuild.TEAM_COLOURS[0])
	build.game = {"teams": [{"name": "Lime", "colour": "#88cc22"}, {"name": "Plum", "colour": "#884488"}]}
	assert_eq(colour.call(), "#88cc22")


func test_checks_count_spawn_pieces() -> void:
	var w := WebspaceVoxelWorld.new()
	doc.erase("spawns")
	var probs := CreatorChecks.run(doc, w, 0)
	assert_true(probs.any(func(x: Dictionary) -> bool: return x.id == &"no_spawn"))
	p.add("spawn", Vector3.ZERO)
	probs = CreatorChecks.run(doc, w, 0)
	assert_false(probs.any(func(x: Dictionary) -> bool: return x.id == &"no_spawn"), "a spawn piece counts")


## Every template's example, expanded by the app and by wsd (its expected
## files, server/internal/pieces/testdata/expected): what the preview shows
## is what gets built.
func test_previews_expand_like_wsd() -> void:
	var build := CreatorPieceBuild.new(lib)
	for kind in lib.kinds():
		var want: Dictionary = _json(EXPECTED.path_join(kind + ".json"))
		var ex: Dictionary = lib.template(kind).example
		var source := {"manifest": {}, "layers": [], "spawns": [{"name": "start", "position": [0.0, 0.0, 8.0]}], "pieces": []}
		for piece: Dictionary in [ex.merged({"kind": kind})] + (ex.get("with", []) as Array):
			(source.pieces as Array).append(piece.duplicate(true))
		var here := CreatorPieces.new(source, lib)
		build.game = ex.get("game", {})
		var got := {"spawns": [{"name": "start", "position": [0.0, 0.0, 8.0]}]}
		for item in here.pieces():
			var n := String(item.name)
			var parts := build.expand(here.kind_of(n), n, here.position_of(n), here.yaw_of(n), here.settings(n))
			assert_false(parts.is_empty(), "%s expands" % kind)
			for key: String in parts:
				got[key] = (got.get(key, []) as Array) + (parts[key] as Array)
		for key: String in CreatorPieceBuild.SHOWN:
			assert_eq(_differences(build, "%s: %s" % [kind, key], got.get(key, []), want.doc.get(key, []), want.models),
				[] as Array[String])


## What differs between a preview's part and wsd's, as "path: got, want".
func _differences(build: CreatorPieceBuild, path: String, got: Variant, want: Variant, models: Dictionary) -> Array[String]:
	if got is Array and want is Array and (got as Array).size() == (want as Array).size():
		var out: Array[String] = []
		for i in (got as Array).size():
			out.append_array(_differences(build, "%s[%d]" % [path, i], got[i], want[i], models))
		return out
	if got is Dictionary and want is Dictionary:
		var out: Array[String] = []
		var g: Dictionary = (got as Dictionary).duplicate()
		if g.has("model"):
			g.merge(_model_facts(build.model_cells(g.model), g.model))
			g.erase("model")
			var w: Dictionary = (want as Dictionary).duplicate()
			w.cubes = models[w.file].cubes
			w.erase("file")
			want = w
		for k: String in g.merged(want):
			if g.has(k) and (want as Dictionary).has(k):
				out.append_array(_differences(build, "%s.%s" % [path, k], g[k], want[k], models))
			else:
				out.append("%s.%s: only in %s" % [path, k, "the preview" if g.has(k) else "wsd's"])
		return out
	var same: bool = got == want
	if (got is float or got is int) and (want is float or want is int):
		same = absf(float(got) - float(want)) < 1e-4
	return [] if same else ["%s: %s, want %s" % [path, got, want]]


## A preview model as wsd's expected files describe one.
func _model_facts(m: Dictionary, spec: Dictionary) -> Dictionary:
	var lo := Vector3i.MAX
	var hi := Vector3i.MIN
	var cubes := {}
	for cell: Vector3i in m.cells:
		lo = lo.min(cell)
		hi = hi.max(cell + Vector3i.ONE)
		var c := "#" + (m.colours[int(m.cells[cell]) - 1] as Color).to_html(false)
		cubes[c] = int(cubes.get(c, 0)) + 1
	var a := Vector3(lo) * float(m.voxel)
	var b := Vector3(hi) * float(m.voxel)
	var out := {"voxel": m.voxel, "bounds": {"lo": [a.x, a.y, a.z], "hi": [b.x, b.y, b.z]}, "cubes": cubes}
	if not (spec.get("materials", {}) as Dictionary).is_empty():
		out.materials = spec.materials
	return out


func _json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(path)))


func test_a_preview_without_its_settings_is_the_plain_marker() -> void:
	assert_eq(CreatorPieceBuild.new(lib).expand("door", "x", Vector3.ZERO, 0.0, {}), {})


func test_markers_draw_and_pick_pieces() -> void:
	var markers: CreatorMarkers = autofree(CreatorMarkers.new())
	add_child(markers)
	var b := p.add("button", Vector3(2, 0, 0))
	p.add("portal", Vector3(-4, 0, 0))
	p.add("npc", Vector3(0, 0, -4))
	markers.sync(p)
	assert_eq(markers.count(), 4, "three pieces and the spawn")
	var v := markers.view(b)
	var built := v.built_from
	markers.sync(p)
	assert_eq(v.built_from, built)
	assert_eq(markers.view(b), v, "unchanged pieces aren't built again")
	assert_eq(markers.pick(Vector3(2.0, 10.0, 0.0), Vector3.DOWN, 100.0), b, "picked from above")
	assert_eq(markers.pick(Vector3(20.0, 10.0, 0.0), Vector3.DOWN, 100.0), "")
	p.move(b, Vector3(3, 0, 0))
	markers.sync(p, b)
	assert_eq(v.built_from, built, "a dragged piece moves without a rebuild")
	assert_eq(markers.pick(Vector3(3.0, 10.0, 0.0), Vector3.DOWN, 100.0), b)
	p.remove(b)
	markers.sync(p)
	assert_eq(markers.count(), 3)
	markers.show_markers(false)
	assert_false(markers.view("start").marker.visible, "Walk here hides markers")


func test_one_undo_for_cubes_and_pieces() -> void:
	var w := WebspaceVoxelWorld.new()
	var entry := {"name": "ground", "file": "voxels/ground.vox", "voxel": 0.25,
		"bounds": {"lo": [-4.0, 0.0, -4.0], "hi": [4.0, 4.0, 4.0]}}
	assert_eq(w.add_layer(entry, PackedByteArray()), "")
	var h := CreatorHistory.new()
	h.reset(w, p)
	assert_eq(w.set_cell(0, Vector3i(0, 0, 0), 1, 1), 1)
	h.world_step()
	h.before_pieces()
	var b := p.add("button", Vector3.ZERO)
	h.before_pieces("%s.prompt" % b)
	p.set_setting(b, "prompt", "R")
	h.before_pieces("%s.prompt" % b)
	p.set_setting(b, "prompt", "Ri")
	assert_eq(w.set_cell(0, Vector3i(1, 0, 0), 1, 1), 1)
	h.world_step()
	assert_eq(h.undo(), "world")
	assert_eq(w.get_cell(0, Vector3i(1, 0, 0)), 0)
	assert_eq(h.undo(), "pieces")
	assert_eq(p.settings(b).prompt, "Press", "typing was one step")
	assert_eq(h.undo(), "pieces")
	assert_false(p.has(b))
	assert_eq(h.undo(), "world")
	assert_eq(w.get_cell(0, Vector3i(0, 0, 0)), 0)
	assert_false(h.can_undo())
	assert_eq(h.redo(), "world")
	assert_eq(h.redo(), "pieces")
	assert_true(p.has(b))
	h.before_pieces()
	p.remove(b)
	assert_false(h.can_redo(), "a new edit drops what was undone")
