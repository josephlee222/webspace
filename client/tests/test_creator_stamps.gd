extends GutTest
## 0.4.0 M23-C: the Stamps catalog (CreatorStamps), fitting a stamp's
## colours and cube size to a layer, the Stamps tool and the Select tool's
## move, turn, copy, paste, delete and "Save as stamp" (CreatorSelect), on a
## real WebspaceVoxelWorld driven by rays.

const DOWN := Vector3.DOWN
const SCRATCH := "user://test-creator-stamps"

var w: WebspaceVoxelWorld
var e: CreatorEdit
var sel: CreatorSelect
var entry: Dictionary
var _was_dir := ""


func before_each() -> void:
	_was_dir = CreatorStamps.user_dir
	CreatorStamps.user_dir = SCRATCH
	_clear_scratch()
	w = WebspaceVoxelWorld.new()
	entry = {"name": "ground", "file": "voxels/ground.vox", "voxel": 0.25,
		"bounds": {"lo": [-8.0, 0.0, -8.0], "hi": [8.0, 8.0, 8.0]}, "collide": "auto"}
	assert_eq(w.add_layer(entry, PackedByteArray()), "")
	e = CreatorEdit.new()
	e.world = w
	e.grid = autofree(CreatorGrid.new())
	e.visible_layers = PackedInt32Array([0])
	e.colour = 3
	sel = CreatorSelect.new(e)


func after_each() -> void:
	_clear_scratch()
	CreatorStamps.user_dir = _was_dir


func _clear_scratch() -> void:
	if DirAccess.dir_exists_absolute(SCRATCH):
		for f in DirAccess.get_files_at(SCRATCH):
			DirAccess.remove_absolute(SCRATCH.path_join(f))
		DirAccess.remove_absolute(SCRATCH)


## A target straight down onto cell (x, z) of the 0.25 m layer.
func _at(x: int, z: int) -> Dictionary:
	return e.target(Vector3((x + 0.5) * 0.25, 10.0, (z + 0.5) * 0.25), DOWN)


func _ray(x: float, z: float) -> Array:
	return [Vector3((x + 0.5) * 0.25, 10.0, (z + 0.5) * 0.25), DOWN]


func _count(lo: Vector3i, hi: Vector3i) -> int:
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				if w.get_cell(0, Vector3i(x, y, z)) != 0:
					n += 1
	return n


func test_the_catalog_lists_stamps_with_pictures() -> void:
	var stamps := CreatorStamps.new()
	assert_gte(stamps.entries.size(), 40, "a good few built-in stamps")
	assert_gte(stamps.categories.size(), 5)
	assert_false(stamps.categories.any(func(c: Dictionary) -> bool: return c.name == CreatorStamps.MINE),
		"no Saved by you tab until something is saved")
	var oak := stamps.entry("oak")
	assert_eq(oak.category, "trees")
	assert_true(stamps.picture("oak") is Texture2D, "a picture for the sheet")
	assert_true(stamps.find("trees").all(func(s: Dictionary) -> bool: return s.category == "trees"))
	assert_eq(stamps.find("", "LAMP").size(), stamps.find("", "lamp").size(), "search ignores case")
	assert_gt(stamps.find("", "lamp").size(), 0)
	var s := stamps.stamp("oak")
	var size := Vector3i(oak.size[0], oak.size[1], oak.size[2])
	assert_eq(s.size, size, "the catalog says the size the file has")
	assert_eq(s.cells.size(), size.x * size.y * size.z)
	assert_gt(s.used.size(), 1, "it uses a few colours")
	assert_eq(s.palette.size(), 255)
	assert_same(stamps.stamp("oak"), s, "read once")
	assert_eq(stamps.stamp("no_such"), {})


func test_fitting_adds_missing_colours_once_and_scales_cubes() -> void:
	var stamps := CreatorStamps.new()
	var lamp := stamps.stamp("lamp_post")
	assert_eq(lamp.voxel, 0.125)
	var f := CreatorStamps.fit(lamp, w, 0, entry)
	var half := Vector3i(ceili(lamp.size.x / 2.0), ceili(lamp.size.y / 2.0), ceili(lamp.size.z / 2.0))
	assert_eq(f.size, half, "0.125 m cubes on a 0.25 m layer: half as many")
	assert_true(f.palette_changed, "the layer didn't have its colours")
	var glows := 0
	for c in CreatorStamps.used_colours(f.cells):
		var want: Color = lamp.palette[lamp.used[0] - 1]
		assert_gt(c, 200, "new colours take free slots from the top")
		if CreatorPalette.kind_of(entry, c) == CreatorPalette.Kind.GLOW:
			glows += 1
		assert_true(want is Color)
	assert_eq(glows, 1, "the lamp's glow colour glows on the layer too")
	w.paste(0, f, Vector3i.ZERO, 0, false, 0)
	var again := CreatorStamps.fit(lamp, w, 0, entry)
	assert_false(again.palette_changed, "the second time the colours are there")
	assert_eq(again.cells, f.cells)
	# Up: a 0.125 m layer gets twice as many cubes of a 0.25 m stamp.
	var fine := {"name": "fine", "file": "voxels/fine.vox", "voxel": 0.125,
		"bounds": {"lo": [-4.0, 0.0, -4.0], "hi": [4.0, 4.0, 4.0]}, "collide": "none"}
	assert_eq(w.add_layer(fine, PackedByteArray()), "")
	var bench := stamps.stamp("bench")
	var up := CreatorStamps.fit(bench, w, 1, fine)
	assert_eq(up.size, (bench.size as Vector3i) * roundi(float(bench.voxel) / 0.125))


func test_the_stamps_tool_writes_the_stamp_centred_and_turned() -> void:
	var stamps := CreatorStamps.new()
	sel.set_stamp(stamps.stamp("bench"))
	var s := sel.scaled_size(sel.stamp)
	var t := _at(0, 0)
	var area: AABB = sel.stamp_area(t)
	assert_almost_eq(area.size, Vector3(s) * 0.25, Vector3.ONE * 0.001)
	assert_eq(w.colour_counts(0)[1], 0, "hovering changes nothing")
	sel.turn_stamp()
	var turned: AABB = sel.stamp_area(t)
	assert_almost_eq(turned.size.x, area.size.z, 0.001, "a quarter turn swaps the sides")
	var n := sel.place_stamp(t, entry)
	assert_gt(n, 0)
	var lo := Vector3i(-s.z / 2, 0, -s.x / 2)
	assert_eq(_count(lo, lo + Vector3i(s.z, s.y, s.x) - Vector3i.ONE), n, "every cube inside the shown box")
	assert_true(w.undo(), "one undo step")
	assert_eq(_count(lo, lo + Vector3i(s.z, s.y, s.x) - Vector3i.ONE), 0)
	sel.set_stamp({})
	assert_null(sel.stamp_area(t))


func test_select_moves_turns_copies_pastes_and_deletes() -> void:
	w.box(0, Vector3i(0, 0, 0), Vector3i(3, 1, 1), 5, 0, false)
	assert_eq(_count(Vector3i(-16, 0, -16), Vector3i(15, 4, 15)), 16)
	# Drag an area across the cubes: the selection reaches as high as they go.
	var r := _ray(0, 0)
	assert_true(sel.begin(_at(0, 0), r[0], r[1]))
	r = _ray(3, 1)
	sel.drag(r[0], r[1])
	assert_false(sel.end(), "selecting isn't an edit")
	assert_eq(sel.size(), Vector3i(4, 2, 2))
	# Drag the selection itself: a move, one undo step.
	r = _ray(1, 0)
	assert_true(sel.over(r[0], r[1]))
	assert_true(sel.begin(_at(1, 0), r[0], r[1]))
	assert_eq(sel.dragging, "move")
	r = _ray(1, 3)
	sel.drag(r[0], r[1])
	r = _ray(1, 5)
	sel.drag(r[0], r[1])
	assert_true(sel.end())
	assert_eq(w.get_cell(0, Vector3i(0, 0, 5)), 5, "moved 5 cells")
	assert_eq(w.get_cell(0, Vector3i(0, 0, 0)), 0)
	assert_true(w.undo())
	assert_eq(w.get_cell(0, Vector3i(0, 0, 0)), 5, "the whole move undoes at once")
	sel.box = {a = Vector3i(0, 0, 0), b = Vector3i(3, 1, 1)}
	# Turn about the middle: 4 x 2 becomes 2 x 4.
	assert_gt(sel.turn(), 0)
	assert_eq(sel.size(), Vector3i(2, 2, 4))
	assert_eq(_count(sel.box.a, sel.box.b), 16)
	assert_gt(sel.nudge(Vector3i.UP), 0)
	assert_eq(w.get_cell(0, (sel.box.a as Vector3i)), 5)
	assert_eq(w.get_cell(0, (sel.box.a as Vector3i) - Vector3i.UP), 0, "raised a cube")
	# Copy and paste somewhere else: the copy becomes the selection.
	assert_true(sel.copy(entry))
	assert_eq(sel.paste(Vector3i(-8, 0, -8), entry), 16)
	assert_eq(_count(sel.box.a, sel.box.b), 16)
	assert_eq((sel.box.a as Vector3i).y, 0, "pasted on the ground")
	assert_eq(sel.delete(), 16)
	assert_eq(_count(Vector3i(-16, 0, -16), Vector3i(15, 4, 15)), 16, "the first cubes stay")
	sel.clear()
	assert_false(sel.copy(entry), "nothing selected")
	sel.box = {a = Vector3i(-12, 0, -12), b = Vector3i(-10, 2, -10)}
	assert_false(sel.copy(entry), "an empty selection copies nothing")


func test_a_selection_saves_as_a_stamp_and_comes_back() -> void:
	w.set_colour(0, 9, Color.html("#ff8800"))
	CreatorPalette.set_kind(entry, 9, CreatorPalette.Kind.GLOW)
	w.box(0, Vector3i(0, 0, 0), Vector3i(2, 2, 2), 9, 0, false)
	var stamps := CreatorStamps.new()
	assert_eq(sel.save_stamp(stamps, "Box", entry), "Select some cubes first.")
	sel.box = {a = Vector3i(0, 0, 0), b = Vector3i(2, 2, 2)}
	assert_eq(sel.save_stamp(stamps, "  My box!  ", entry), "")
	assert_eq(stamps.categories[0].name, CreatorStamps.MINE, "Saved by you comes first")
	var mine := stamps.find(CreatorStamps.MINE)
	assert_eq(mine.size(), 1)
	assert_eq(mine[0].title, "My box!")
	assert_eq(mine[0].name, "my_box", "a safe file name")
	var s := stamps.stamp(mine[0].name)
	assert_eq(s.size, Vector3i(3, 3, 3))
	assert_eq(s.used, PackedInt32Array([9]))
	assert_eq((s.palette as PackedColorArray)[8].to_html(false), "ff8800")
	# A second one with the same title gets its own file.
	assert_eq(sel.save_stamp(stamps, "My box!", entry), "")
	assert_eq(stamps.find(CreatorStamps.MINE).size(), 2)
	# Stamped on another layer, the colour and its glow come along.
	var other := {"name": "other", "file": "voxels/other.vox", "voxel": 0.25,
		"bounds": {"lo": [-4.0, 0.0, -4.0], "hi": [4.0, 4.0, 4.0]}, "collide": "none"}
	assert_eq(w.add_layer(other, PackedByteArray()), "")
	var f := CreatorStamps.fit(s, w, 1, other)
	var c := CreatorStamps.used_colours(f.cells)[0]
	assert_eq(w.get_palette(1)[c - 1].to_html(false), "ff8800")
	assert_eq(CreatorPalette.kind_of(other, c), CreatorPalette.Kind.GLOW)
	stamps.remove_saved("my_box")
	stamps.remove_saved("my_box_2")
	assert_eq(stamps.find(CreatorStamps.MINE).size(), 0)
	assert_ne(stamps.categories[0].name, CreatorStamps.MINE)
	# Too big to save.
	sel.box = {a = Vector3i(-32, 0, -32), b = Vector3i(32, 0, 0)}
	assert_eq(sel.save_stamp(stamps, "Big", entry), "A stamp is at most 64 cubes a side.")
	sel.box = {a = Vector3i(-12, 0, -12), b = Vector3i(-10, 2, -10)}
	assert_eq(sel.save_stamp(stamps, "Air", entry), "The selection has no cubes.")
