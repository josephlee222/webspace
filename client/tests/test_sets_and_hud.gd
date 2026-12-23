extends GutTest
## The game kit in the app. logic.json's prop sets lay out on a grid or at
## points, draw one MultiMesh per model part, change with the room's LogicSet,
## label only the nearest items and press by index; HUD stats show the room's
## numbers under the top bar and count to new ones.

const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

const LOGIC := {
	"format": "webspace-logic/1",
	"min_app": "0.3.0",
	"sets": {
		"plots": {"grid": {"at": [0, 0, 0], "columns": 4, "rows": 2, "step": [2, 3]}, "yaw": 90,
			"models": {"soil": "models/soil.glb", "sign": "models/sign.glb"}, "initial": "sign",
			"labels": ["For sale", "", "Ada's"], "prompts": {"sign": "Buy", "soil": "Plant"}, "range": 1.5},
		"rocks": {"positions": [[10, 0, 0], [12, 0, 1]], "models": {"rock": "models/rock.glb"}, "initial": "rock"},
	},
	"hud": [
		{"icon": "coins", "label": "coins", "value": "me.coins"},
		{"icon": "no-such-icon", "label": "Day", "value": "vars.day"},
		{"icon": "leaf", "label": "Season", "value": "state.season"},
		{"icon": "leaf", "label": "Fourth", "value": "vars.x"},
	],
}


class FakeRoom:
	extends RefCounted
	var sent: Array = []

	func stop() -> void:
		pass

	func send_logic_input(kind: String, target: String, button := "", value := "", index := -1) -> bool:
		sent.append([kind, target, button, value, index])
		return true


func test_logic_file_reads_sets_and_hud() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_eq(d.min_app, "0.3.0")
	var plots: Dictionary = d.sets.plots
	assert_eq(plots.points.size(), 8)
	assert_eq(plots.points[1], Vector3(2, 0, 0), "columns go along +X")
	assert_eq(plots.points[4], Vector3(0, 0, 3), "rows along +Z")
	assert_eq(plots.initial, "sign")
	assert_eq(plots.labels, PackedStringArray(["For sale", "", "Ada's"]))
	assert_eq(plots.prompts, {"sign": "Buy", "soil": "Plant"})
	assert_eq(plots.range, 1.5)
	assert_eq(d.sets.rocks.points, PackedVector3Array([Vector3(10, 0, 0), Vector3(12, 0, 1)]))
	assert_eq(d.sets.rocks.range, Contract.DEFAULT_INTERACT_RANGE)
	assert_eq(d.hud.size(), 4, "every chip is kept (six at most); the HUD shows three of them")
	assert_eq(d.hud[0], {icon = &"coins", label = "coins", value = "me.coins", timer = "", when = ""})
	assert_false(d.is_empty())
	var odd := LogicDef.parse(JSON.stringify({
		"format": "webspace-logic/1",
		"interactables": {"twin": {"at": [0, 0, 0]}},
		"sets": {"twin": {"positions": [[0, 0, 0]], "models": {"a": "a.glb"}},
			"flat": {"positions": [[0, 0, 0]], "models": {"a": "a.png"}},
			"huge": {"grid": {"at": [0, 0, 0], "columns": 100, "rows": 100, "step": [1, 1]}, "models": {"a": "a.glb"}}},
		"hud": [{"icon": "coins", "label": "", "value": "me.coins"}],
	}))
	assert_eq(odd.sets.size(), 0, "a clash, no .glb model and too many items are all skipped")
	assert_eq(odd.hud.size(), 0, "a chip needs a label")
	assert_gt(odd.problems.size(), 0)


func test_items_change_with_the_room_and_press_by_index() -> void:
	var s := _space()
	var logic: SpaceLogic = s.logic
	var sets: SpaceSets = logic.sets
	assert_eq(SpaceSets.key("plots", 4), "plots#4")
	assert_eq(SpaceSets.split("plots#4"), ["plots", 4])
	assert_eq(SpaceSets.split("plots"), ["", -1])
	assert_eq(sets.items.plots[0], ["sign", "For sale"], "logic.json's start")
	assert_eq(sets.items.plots[3], ["sign", ""])
	# Only items whose model has a prompt, within the set's range, nearest first.
	var near := logic.in_reach(Vector3(2.2, 0, 0))
	assert_eq(near, PackedStringArray(["plots#1"]), "plots 0 and 2 are 2.2 and 1.8 m away, past the range")
	assert_eq(logic.in_reach(Vector3(11, 0, 0)), PackedStringArray(), "rocks have no prompt")
	assert_eq(logic.prompt("plots#1"), "Buy")
	sets.apply("plots", {full = false, items = {1: {model = "soil", label = "Bo's"}, 2: {model = "", label = ""},
		7: {model = "nonsense", label = ""}}})
	assert_eq(sets.items.plots[1], ["soil", "Bo's"])
	assert_eq(logic.prompt("plots#1"), "Plant", "the prompt follows the model")
	assert_eq(sets.items.plots[7], ["", ""], "an unknown model shows nothing")
	assert_eq(logic.in_reach(Vector3(3.2, 0, 0)), PackedStringArray(["plots#1"]), "plot 2 shows nothing: nothing to press")
	# Offline nothing is sent; in a room the set's name and the index go.
	assert_false(logic.interact("plots#1"), "no room")
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	var room := FakeRoom.new()
	presence.room = room
	presence.state = "joined"
	logic.presence = presence
	logic.live = true
	assert_true(logic.interact("plots#1"))
	assert_eq(room.sent, [["interact", "plots", "", "", 1]])
	assert_false(logic.interact("plots#2"), "an empty item can't be pressed")
	assert_false(logic.interact("plots#99"))
	# A full state replaces everything.
	logic.handle({type = "logic", full = true, sets = {plots = {full = true, items = {0: {model = "soil", label = ""}}}}})
	assert_eq(sets.items.plots[0], ["soil", ""])
	assert_eq(sets.items.plots[1], ["", ""], "a full set clears what it doesn't list")
	assert_eq(sets.items.rocks[0], ["rock", ""], "sets the room didn't send start again")


func test_models_draw_as_multimeshes_with_labels() -> void:
	var s := _space(true)
	var logic: SpaceLogic = s.logic
	var sets: SpaceSets = logic.sets
	await wait_until(func() -> bool: return sets._models.size() == 3 and sets._loading.is_empty(), 10.0)
	assert_eq(sets._models.size(), 3, "each model file loads once")
	sets._process(0.0)
	var mmis: Array = s.root.find_children("plots_sign*", "MultiMeshInstance3D", true, false)
	assert_eq(mmis.size(), 1, "one MultiMesh per model part")
	assert_eq((mmis[0] as MultiMeshInstance3D).multimesh.visible_instance_count, 8, "every plot shows the sign")
	var t := sets._place("plots", 1)  # what the MultiMesh gets (headless keeps no instance data)
	assert_almost_eq(t.origin, Vector3(2, 0, 0), Vector3.ONE * 1e-4)
	assert_almost_eq(t.basis.z, Vector3(1, 0, 0), Vector3.ONE * 1e-4, "turned by the set's yaw")
	sets.apply("plots", {full = false, items = {0: {model = "soil", label = ""}, 1: {model = "soil", label = ""}}})
	sets._process(0.0)
	assert_eq((mmis[0] as MultiMeshInstance3D).multimesh.visible_instance_count, 6)
	var soil: Array = s.root.find_children("plots_soil*", "MultiMeshInstance3D", true, false)
	assert_eq((soil[0] as MultiMeshInstance3D).multimesh.visible_instance_count, 2)
	var box := logic.boxes_of("plots#0")
	assert_eq(box.size(), 1, "a tap can land on the item's model")
	assert_true(box[0].has_point(Vector3(0.2, 0.2, 0.0)) or box[0].grow(0.01).has_point(Vector3(0.0, 0.2, -0.2)))
	# Labels: only the nearest LABELS labelled items show.
	var many := {}
	for i in 8:
		many[i] = {model = "soil", label = "Plot %d" % i}
	sets.apply("plots", {full = false, items = many})
	var cam := Camera3D.new()
	s.root.add_child(cam)
	cam.position = Vector3(0, 2, 0)
	cam.make_current()
	sets._process(1.0)
	var labels: Array = s.root.find_children("*", "Label3D", true, false).filter(
		func(l: Label3D) -> bool: return l.visible)
	assert_eq(labels.size(), 8)
	assert_eq((labels[0] as Label3D).text, "Plot 0", "nearest first")


func test_things_to_pick_up_turn_and_come_and_go() -> void:
	var spin := SetSpin.new()
	spin.start("coins", [["coin", ""], ["coin", ""], ["", ""]])
	assert_eq(spin.model_of("coins", 2), "")
	var rest := Transform3D(Basis.IDENTITY, Vector3(1, 0, 2))
	var a := spin.place("coins", 0, rest)
	spin.step(SetSpin.TURN_S * 0.25)
	var b := spin.place("coins", 0, rest)
	assert_almost_eq(a.basis.x.angle_to(b.basis.x), PI * 0.5, 0.01, "a quarter turn")
	assert_almost_eq(b.origin.x, 1.0, 1e-4)
	assert_gt(b.origin.y, 0.0, "it hangs over the ground")
	assert_ne(b.basis, spin.place("coins", 1, rest).basis, "not all in step")
	# Taken: it lifts and shrinks, then it is gone.
	spin.changed("coins", [["", ""], ["coin", ""], ["coin", ""]])
	assert_eq(spin.model_of("coins", 0), "coin", "still there while it shrinks")
	assert_almost_eq(spin.place("coins", 2, rest).basis.x.length(), 0.001, 1e-3, "back: from nothing")
	assert_eq(spin.step(SetSpin.GONE_S * 0.5).size(), 0)
	assert_lt(spin.place("coins", 0, rest).basis.x.length(), 0.6)
	assert_eq(Array(spin.step(SetSpin.GONE_S)), ["coins"], "to be laid out without it")
	assert_eq(spin.model_of("coins", 0), "")
	spin.step(SetSpin.GROW_S)
	assert_almost_eq(spin.place("coins", 2, rest).basis.x.length(), 1.0, 1e-3)
	Motion.reduce_motion = true
	assert_eq(spin.place("coins", 1, rest), rest, "still with Reduce motion")
	spin.changed("coins", [["", ""], ["", ""], ["", ""]])
	assert_eq(spin.model_of("coins", 1), "", "gone at once")
	Motion.reduce_motion = false


func test_hud_stats_show_and_count() -> void:
	var s := _space()
	var logic: SpaceLogic = s.logic
	var stats := HudStats.new()
	add_child_autofree(stats)
	stats.model.attach(logic)
	stats.model.flush()
	assert_true(stats.visible)
	assert_eq(stats.get_child_count(), 3)
	var coins := stats.get_child(0) as ScrimChip
	assert_eq(coins.label.text, "%s coins" % PaneModel.MISSING, "before the room speaks")
	assert_eq(coins.icon_name, &"coins")
	assert_eq((stats.get_child(1) as ScrimChip).icon_name, &"", "an icon the app doesn't have shows none")
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	presence.people.your_id = 7
	logic.presence = presence
	logic.handle({type = "logic", full = true, vars = {day = 3}, machines = {season = "spring"}, players = {7: {coins = 50}}})
	stats.model.flush()
	assert_eq(coins.label.text, "50 coins")
	assert_eq((stats.get_child(1) as ScrimChip).label.text, "3 Day")
	assert_eq((stats.get_child(2) as ScrimChip).label.text, "spring Season")
	Motion.manual = true
	logic.handle({type = "logic", players = {7: {coins = 80}}})
	stats.model.flush()
	assert_true(Motion.is_animating(coins.label), "a new number counts up")
	Motion.finish_now(coins.label)
	Motion.manual = false
	assert_eq(coins.label.text, "80 coins")
	stats.compact = true
	assert_eq(coins.label.text, "80 coins", "phones too say what the number is (v0.3.1)")
	assert_eq(coins.accessibility_name, "80 coins")
	logic.use(LogicDef.parse(JSON.stringify({"format": "webspace-logic/1"})))
	stats.model.flush()
	assert_false(stats.visible, "no stats: nothing under the bar")


## When the chips don't fit their share of a narrow window, the labels go
## first, from the last chip back; the values always show.
func test_hud_labels_shrink_before_values() -> void:
	var s := _space()
	var logic: SpaceLogic = s.logic
	var vp := SubViewport.new()
	vp.size = Vector2i(480, 300)
	vp.disable_3d = true
	add_child_autofree(vp)
	var stats := HudStats.new()
	stats.compact = true
	vp.add_child(stats)
	stats.model.attach(logic)
	stats.model.flush()
	var texts := func() -> Array: return stats.get_children().map(func(c: ScrimChip) -> String: return c.label.text)
	var t: Array = texts.call()
	assert_eq(String(t[0]), "%s coins" % PaneModel.MISSING, "the first keeps its label")
	assert_eq(String(t[2]), PaneModel.MISSING, "the last loses its label first")
	assert_eq((stats.get_child(2) as ScrimChip).accessibility_name, "%s Season" % PaneModel.MISSING,
		"its accessible name still says what it is")
	vp.size = Vector2i(2400, 300)
	await wait_process_frames(1)
	t = texts.call()
	assert_eq(String(t[2]), "%s Season" % PaneModel.MISSING, "room again: labels come back")


func test_stats_sit_under_the_top_row() -> void:
	var layout := HudLayout.new()
	layout.size = Vector2(1280, 720)
	add_child_autofree(layout)
	var top := Button.new()
	top.custom_minimum_size = Vector2(200, 40)
	layout.register(top, HudLayout.Slot.TOP)
	var stats := HudStats.new()
	var chip := ScrimChip.make("50 coins", &"coins")
	stats.add_child(chip)
	stats.visible = true
	layout.register(stats, HudLayout.Slot.STATS)
	await wait_process_frames(2)
	var slot := layout.slot(HudLayout.Slot.STATS)
	assert_gt(slot.position.y, top.get_global_rect().end.y - layout.global_position.y - 1.0, "under the top row")
	assert_almost_eq(slot.position.x, Ui.dp(HudLayout.MARGIN), 1.0, "at the left, clear of side sheets")


func _space(with_models := false) -> Dictionary:
	var root := Node3D.new()
	root.name = "Space"
	add_child_autofree(root)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.sets.root = root
	if with_models:
		var dir := "user://test_sets"
		DirAccess.make_dir_recursive_absolute(dir)
		var glb := GlbBuilder.with_triangle([{"mesh": 0}])
		var files := {}
		for m in ["soil", "sign", "rock"]:
			var path := "%s/%s.glb" % [dir, m]
			var f := FileAccess.open(path, FileAccess.WRITE)
			f.store_buffer(glb)
			f.close()
			files["models/%s.glb" % m] = ProjectSettings.globalize_path(path)
		logic.sets.fetch = func(url: String, _a: String, _b: int, _p: int, _o: Array, _m: int) -> Dictionary:
			return {ok = files.has(url), path = files.get(url, ""), pin = ""}
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	return {logic = logic, root = root}
