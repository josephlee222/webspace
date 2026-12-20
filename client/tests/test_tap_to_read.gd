extends GutTest
## v0.4.0 R-E (R.25, R.27, R.28): world panes in reach are something to
## press ("Read <title>") and open as a sheet; the thumb cluster keeps to
## the free area's corner, sliding beside a side panel; nights keep a floor
## on the renderers that draw them darkest.

const LOGIC := {
	"format": "webspace-logic/1",
	"interactables": {"button": {"at": [0, 1, 0], "range": 3, "prompt": "Switch the fountain"}},
	"panes": {"board": {"document": "panes/board.json", "visible": true}},
}


func _model(avatar_at: Vector3, reads: Array[Dictionary]) -> Dictionary:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var root := Node3D.new()
	add_child_autofree(root)
	logic.scene.add_root(root)
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	var avatar := Node3D.new()
	add_child_autofree(avatar)
	avatar.global_position = avatar_at
	var m := InteractModel.new()
	m.attach(logic, avatar)
	var opened: Array[String] = []
	m.readables = func(_at: Vector3) -> Array[Dictionary]: return reads
	m.read = func(pane: String) -> void: opened.append(pane)
	return {model = m, opened = opened}


func test_a_nearer_pane_offers_read_and_opens_it() -> void:
	var reads: Array[Dictionary] = [{name = "board", at = Vector3(2.5, 1.5, 0), dist = 0.5, prompt = "Read Plaza board"}]
	var t := _model(Vector3(2.4, 0, 0), reads)
	var m: InteractModel = t.model
	m.refresh()
	assert_eq(m.target, InteractModel.READ + "board", "the board is nearer than the button")
	assert_eq(m.prompt, "Read Plaza board")
	assert_eq(m.note, "", "reading needs no room")
	assert_true(m.press(), "pressing reads it")
	assert_eq(t.opened, ["board"])


func test_the_nearer_button_still_wins() -> void:
	var reads: Array[Dictionary] = [{name = "board", at = Vector3(3.5, 1.5, 0), dist = 3.5, prompt = "Read Plaza board"}]
	var t := _model(Vector3(0.3, 0, 0), reads)
	var m: InteractModel = t.model
	m.refresh()
	assert_eq(m.target, "button")
	assert_eq(m.prompt, "Switch the fountain")


func test_app_panes_lists_world_panes_in_reach() -> void:
	var app := Node.new()
	add_child_autofree(app)
	var ap := AppPanes.new(app)
	add_child_autofree(ap)
	ap.logic = SpaceLogic.new()
	add_child_autofree(ap.logic)
	ap.logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	ap.logic.handle({type = "logic", full = true, panes = {board = {visible = true, data = {}}}})
	ap.panes = add_child_autofree(SpacePanes.new())
	ap.sheet = add_child_autofree(PaneSheet.new())
	var surface := PaneSurface.new()
	surface.pane = "board"
	add_child_autofree(surface)
	surface.global_position = Vector3(0, 1.5, -3)
	ap.panes.surfaces.append(surface)
	ap.model("board").set_document({"format": "webspace-pane/1", "title": "Plaza board", "blocks": []}, "")
	var near := ap.readable(Vector3.ZERO)
	assert_eq(near.size(), 1, "3.4 m away: in reach")
	assert_eq(near[0].prompt, "Read Plaza board")
	assert_eq(ap.readable(Vector3(0, 0, 20)).size(), 0, "too far to read")


func test_the_thumb_cluster_keeps_to_the_free_corner() -> void:
	var size := Vector2(860, 400)
	var corner := ThumbCluster.corner_in(Rect2(0, 48, 860, 352), size, 12.0)
	assert_eq(corner, Vector2(848, 388), "no panel: the screen's corner, inside the margin")
	var beside := ThumbCluster.corner_in(Rect2(0, 48, 452, 352), size, 12.0)
	assert_eq(beside.x, 452.0, "a side panel: its left edge")
	var at := Vector2(848, 388)
	for i in 30:
		at = ThumbCluster.slide(at, beside, 1.0 / 60.0)
	assert_eq(at, beside, "it slides there within half a second")


func test_nights_keep_a_floor_on_the_mobile_renderer() -> void:
	var night := Color("#2c3762")
	var desk := NightFloor.for_renderer("forward_plus")
	assert_eq(NightFloor.ambient(0.4, night, desk.ambient), 0.4, "desktop draws the night as made")
	assert_eq(NightFloor.exposure(1.0, desk), 1.0)
	var phone := NightFloor.for_renderer("mobile")
	var lifted := NightFloor.ambient(0.4, night, phone.ambient)
	assert_gt(lifted, 0.4, "a phone's night gets more ambient light")
	assert_almost_eq(lifted * night.get_luminance(), float(phone.ambient), 0.001, "up to the floor")
	assert_gt(NightFloor.exposure(1.0, phone), 1.0, "and more exposure")
	assert_eq(NightFloor.exposure(0.0, phone), 1.0, "day is never touched")
	assert_eq(NightFloor.ambient(0.6, Color("#dbe7ff"), phone.ambient), 0.6, "bright ambient stays")
