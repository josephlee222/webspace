extends GutTest
## 0.4.0 M23-C: pieces in the editor. The bundled library loads; pieces are
## added, named, moved, turned, renamed (with the settings that name them)
## and checked; what a piece becomes is filled in for its preview the way
## pieces.py expands it; one undo walks cube and piece edits back in order;
## a place setting is set by a tap; the source's spawns count as pieces.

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
	assert_gte(lib.templates.size(), 19, "every piece of tools/gltfgen/piece_library")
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
	assert_string_contains(probs[0].text, "gate")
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


func test_checks_count_spawn_pieces() -> void:
	var w := WebspaceVoxelWorld.new()
	doc.erase("spawns")
	var probs := CreatorChecks.run(doc, w, 0)
	assert_true(probs.any(func(x: Dictionary) -> bool: return x.id == &"no_spawn"))
	p.add("spawn", Vector3.ZERO)
	probs = CreatorChecks.run(doc, w, 0)
	assert_false(probs.any(func(x: Dictionary) -> bool: return x.id == &"no_spawn"), "a spawn piece counts")


func test_previews_expand_like_the_kit() -> void:
	var build := CreatorPieceBuild.new(lib)
	var b := p.add("button", Vector3(2, 0, -2))
	var parts := build.expand("button", b, Vector3(2, 0, -2), 90.0, p.settings(b))
	assert_eq(parts.props.size(), 1)
	assert_eq(parts.props[0].name, "button")
	assert_eq(parts.props[0].position, [2.0, 0.0, -2.0])
	assert_eq(float(parts.props[0].yaw), 90.0)
	var cells := build.model_cells(parts.props[0].model)
	assert_eq(cells.voxel, 0.125)
	assert_eq((cells.cells as Dictionary).size(), 4 * 7 * 4 + 2 * 2, "the post and the cap")
	assert_eq(cells.colours[1], Color.html("#d23c3c"), "the colour setting reaches the model")
	# $at turns with the piece: the sign's pane is in front of it.
	var s := p.add("sign_board", Vector3.ZERO)
	parts = build.expand("sign_board", s, Vector3.ZERO, 90.0, p.settings(s))
	var at: Array = parts.panes[0].position
	assert_almost_eq(float(at[0]), 0.01, 1e-6, "+z turned a quarter is +x")
	assert_almost_eq(float(at[2]), 0.0, 1e-6)
	# Block letters draw the font.
	var letters := p.add("block_letters", Vector3.ZERO)
	parts = build.expand("block_letters", letters, Vector3.ZERO, 0.0, p.settings(letters))
	assert_gt((build.model_cells(parts.props[0].model).cells as Dictionary).size(), 10)
	# Portals, NPCs, spawns, lights and zones come through for their own drawing.
	for kind in ["portal", "npc", "spawn", "lamp", "teleport_pad", "build_bench", "race", "coin_hunt"]:
		var n := p.add(kind, Vector3.ZERO)
		var got := build.expand(kind, n, Vector3.ZERO, 0.0, p.settings(n))
		assert_false(got.is_empty(), "%s expands" % kind)
	assert_eq(build.expand("door", "x", Vector3.ZERO, 0.0, {}), {}, "missing settings: the plain marker")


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
