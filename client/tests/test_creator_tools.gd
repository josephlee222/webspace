extends GutTest
## 0.4.0 M23-B: the editor's block tools (CreatorEdit) on a real
## WebspaceVoxelWorld driven by rays, the stage's brick meshing and coarse
## copies, the fly camera's maths, colour kinds and the local checks.

const DOWN := Vector3.DOWN

var w: WebspaceVoxelWorld
var e: CreatorEdit
var grid: CreatorGrid


func before_each() -> void:
	w = WebspaceVoxelWorld.new()
	var entry := {"name": "ground", "file": "voxels/ground.vox", "voxel": 0.25,
		"bounds": {"lo": [-4.0, 0.0, -4.0], "hi": [4.0, 4.0, 4.0]}, "collide": "auto"}
	assert_eq(w.add_layer(entry, PackedByteArray()), "")
	grid = autofree(CreatorGrid.new())
	e = CreatorEdit.new()
	e.world = w
	e.grid = grid
	e.visible_layers = PackedInt32Array([0])
	e.colour = 3


## A ray straight down onto the middle of cell (x, z) of the 0.25 m layer.
func _down(x: int, z: int, from_y := 10.0) -> Array:
	return [Vector3((x + 0.5) * 0.25, from_y, (z + 0.5) * 0.25), DOWN]


func _target(ray: Array) -> Dictionary:
	return e.target(ray[0], ray[1])


func test_place_on_the_grid_then_on_a_cube() -> void:
	var t := _target(_down(2, 3))
	assert_true(t.on_grid, "nothing there: the grid plane")
	assert_eq(t.cell, Vector3i(2, 0, 3), "the cell sitting on the plane")
	assert_eq(e.tap(t), 1)
	assert_eq(w.get_cell(0, Vector3i(2, 0, 3)), 3)
	t = _target(_down(2, 3))
	assert_false(t.on_grid)
	assert_eq(t.cell, Vector3i(2, 1, 3), "on top of the cube")
	assert_eq(t.hit, Vector3i(2, 0, 3))
	e.tap(t)
	assert_eq(w.get_cell(0, Vector3i(2, 1, 3)), 3)
	# From the side: the cell beside the face.
	t = e.target(Vector3(-5.0, 0.1, 3.5 * 0.25), Vector3.RIGHT)
	assert_eq(t.cell, Vector3i(1, 0, 3))
	assert_eq(t.normal, Vector3i(-1, 0, 0))


func test_a_raised_grid_places_higher() -> void:
	grid.place(1.0, 0.25, Vector3.ZERO)
	assert_eq(_target(_down(0, 0)).cell, Vector3i(0, 4, 0))


func test_dragging_paints_along_the_face_as_one_undo_step() -> void:
	var t := _target(_down(0, 0))
	assert_true(e.begin(t))
	var r := _down(5, 0)
	e.drag(r[0], r[1])
	assert_eq(e.end(), 6, "a line of six on the plane")
	assert_eq(w.get_cell(0, Vector3i(5, 0, 0)), 3)
	assert_true(w.undo())
	assert_eq(w.get_cell(0, Vector3i(3, 0, 0)), 0, "one step")


func test_box_waits_with_handles_then_places() -> void:
	e.shape = CreatorEdit.Shape.BOX
	e.begin(_target(_down(0, 0)))
	var r := _down(3, 2)
	e.drag(r[0], r[1])
	assert_eq(e.shape_size(), Vector3i(4, 1, 3))
	assert_eq(e.end(), 0, "nothing yet: the box waits")
	assert_false(e.pending.is_empty())
	assert_eq(e.handle_points().size(), 2)
	# Raise it with the top handle: a ray passing x = 0.5, y = 0.6.
	e.grabbed = CreatorEdit.Handle.TOP
	var centre := e.span_box(e.pending.a, e.pending.b).get_center()
	e.move_handle(Vector3(centre.x, 0.6, -10.0), Vector3.BACK)
	assert_eq(e.shape_size(), Vector3i(4, 3, 3), "three cubes high")
	assert_eq(e.commit(), 4 * 3 * 3)
	assert_eq(w.get_cell(0, Vector3i(3, 2, 2)), 3)
	assert_true(e.pending.is_empty())


func test_line_sphere_and_erase() -> void:
	e.shape = CreatorEdit.Shape.LINE
	e.begin(_target(_down(0, 0)))
	var r := _down(4, 0)
	e.drag(r[0], r[1])
	assert_eq(e.end(), 5)
	e.shape = CreatorEdit.Shape.SPHERE
	grid.place(2.0, 0.25, Vector3.ZERO)
	e.begin(_target(_down(10, 10)))
	r = _down(12, 10)
	e.drag(r[0], r[1])
	assert_gt(e.end(), 20, "a ball of radius 2")
	e.erase = true
	e.shape = CreatorEdit.Shape.PLACE
	var t := _target(_down(4, 0))
	assert_eq(t.cell, Vector3i(4, 0, 0), "erasing aims at the cube itself")
	e.tap(t)
	assert_eq(w.get_cell(0, Vector3i(4, 0, 0)), 0)
	assert_true(_target(_down(-10, -10)).is_empty(), "erasing on air: nothing")


func test_fill_extrude_paint_and_pick() -> void:
	w.box(0, Vector3i(0, 0, 0), Vector3i(3, 0, 3), 1)
	e.shape = CreatorEdit.Shape.FILL
	var t := _target(_down(1, 1))
	assert_eq(t.cell, Vector3i(1, 1, 1), "fills the air over the face")
	assert_eq(e.tap(t), 32 * 32, "open air floods the plane to the layer's bounds (8 m of 0.25 m cubes)")
	e.shape = CreatorEdit.Shape.EXTRUDE
	t = _target(_down(1, 1))
	assert_eq(t.cell, Vector3i(1, 1, 1), "extrude grabs the top cube")
	assert_true(e.begin(t))
	e.stroke.distance = 2
	assert_eq(e.end(), 2 * 32 * 32, "the filled face pushed up two")
	e.painting = true
	e.colour = 7
	e.tap(_target(_down(0, 0)))
	assert_eq(w.get_cell(0, Vector3i(0, 3, 0)), 7, "the brush paints the top cube")
	assert_eq(w.get_cell(0, Vector3i(0, 4, 0)), 0, "and adds none")
	e.paint = CreatorEdit.Paint.REPLACE
	e.colour = 9
	assert_eq(e.tap(_target(_down(1, 1))), 3 * 32 * 32 - 1, "every other cube of colour 3")
	assert_eq(e.colour_at(_target(_down(0, 0))), 7)


func test_cancel_takes_back_a_brush_stroke() -> void:
	e.begin(_target(_down(0, 0)))
	var r := _down(3, 0)
	e.drag(r[0], r[1])
	e.cancel()
	assert_eq(w.layer_cubes(0), 0)


func test_locked_layers_refuse() -> void:
	e.locked[0] = true
	assert_eq(e.tap(_target(_down(0, 0))), 0)
	assert_false(e.begin(_target(_down(0, 0))))


func test_mirror_writes_both_sides() -> void:
	w.set_mirror(0, 0)  # across x = 0
	e.tap(_target(_down(2, 0)))
	assert_eq(w.get_cell(0, Vector3i(-3, 0, 0)), 3)


func test_stage_meshes_bricks_and_counts_triangles() -> void:
	w.box(0, Vector3i(-20, 0, -20), Vector3i(20, 0, 20), 2)
	var stage: CreatorStage = add_child_autofree(CreatorStage.new())
	var cam := CreatorCamera.new()
	add_child_autofree(cam)
	cam.look(Vector3(0, 10, 10), Vector3.ZERO)
	stage.camera = cam.camera
	stage.show_world(w)
	await _settle(stage)
	assert_gt(stage.brick_count(), 4, "a slab across several bricks")
	var near := stage.brick_count()
	var slab := stage.triangles()
	assert_gt(slab, 0)
	assert_eq(stage.shown_factor(Vector4i(0, 0, 0, 0)), 1)
	w.set_cell(0, Vector3i(0, 1, 0), 4, 0)
	await _settle(stage)
	assert_gt(stage.triangles(), slab, "the new cube remeshed")
	cam.look(Vector3(0, 300, 300), Vector3.ZERO)
	stage._tiers()
	await _settle(stage)
	assert_eq(stage.shown_factor(Vector4i(0, 0, 0, 0)), 2, "far away: the coarse copy")
	assert_eq(stage.shown_factor(Vector4i(0, -2, 0, 1)), 2, "bricks off the origin too")
	assert_lt(stage.brick_count(), near, "a coarse copy stands for up to 8 bricks")
	var tris := stage.triangles()
	assert_gt(tris, slab, "the count stays the full one")
	for mi: MeshInstance3D in stage.get_node("Layer0").get_children():
		var box := mi.get_aabb()
		box.position += mi.position
		assert_true(AABB(Vector3(-5.5, -1, -5.5), Vector3(11, 3, 11)).encloses(box),
			"the coarse copies sit where the cubes are: %s" % box)
	cam.look(Vector3(0, 10, 10), Vector3.ZERO)
	stage._tiers()
	await _settle(stage)
	assert_eq(stage.brick_count(), near, "back near: every brick at full detail again")
	assert_eq(stage.shown_factor(Vector4i(0, -2, 0, 1)), 1)
	assert_eq(stage.triangles(), tris)
	assert_gt(stage.make_colliders([0]), 0)
	stage.remove_layer(0)
	assert_eq(stage.brick_count(), 0)


func _settle(stage: CreatorStage) -> void:
	for i in 120:
		await get_tree().process_frame
		if not stage.busy():
			return


func test_camera_look_frame_zoom_and_fly() -> void:
	var cam := CreatorCamera.new()
	add_child_autofree(cam)
	cam.look(Vector3(10, 10, 10), Vector3.ZERO)
	assert_almost_eq(cam.eye().distance_to(Vector3(10, 10, 10)), 0.0, 0.01, "look puts the eye there")
	cam.frame(AABB(Vector3(-2, 0, -2), Vector3(4, 4, 4)))
	assert_almost_eq(cam.focus.distance_to(Vector3(0, 2, 0)), 0.0, 0.001)
	var d := cam.distance
	cam.zoom(1.0, Vector3(1, 2, 0))
	assert_lt(cam.distance, d, "closer")
	assert_gt(cam.focus.x, 0.0, "towards the pointer")
	var f := cam.focus
	cam.fly(Vector3(0, 0, 1), 0.5)
	assert_gt(f.distance_to(cam.focus), 0.5, "forward")
	assert_almost_eq(cam.focus.y, f.y, 0.001, "flat")
	cam.turn(Vector2(0, 100000))
	assert_almost_eq(cam.pitch, CreatorCamera.MIN_PITCH, 0.001, "pitch stops")


func test_colour_kinds_change_the_layer_entry() -> void:
	var entry := {"materials": {"glow": [15, {"index": 16, "light": true}], "water": [14]}}
	assert_eq(CreatorPalette.kind_of(entry, 16), CreatorPalette.Kind.GLOW)
	assert_eq(CreatorPalette.kind_of(entry, 3), CreatorPalette.Kind.SOLID)
	assert_true(CreatorPalette.set_kind(entry, 3, CreatorPalette.Kind.WATER))
	assert_eq(entry.materials.water, [3, 14], "sorted")
	assert_false(CreatorPalette.set_kind(entry, 16, CreatorPalette.Kind.GLOW), "kept with its light")
	assert_eq(entry.materials.glow[1], {"index": 16, "light": true})
	CreatorPalette.set_kind(entry, 14, CreatorPalette.Kind.SOLID)
	CreatorPalette.set_kind(entry, 3, CreatorPalette.Kind.SOLID)
	assert_false(entry.materials.has("water"), "an empty list goes")
	var pal := PackedColorArray()
	pal.resize(255)
	pal[19] = Color.RED
	var counts := PackedInt64Array()
	counts.resize(256)
	assert_eq(CreatorPalette.shown_count(pal, counts), 20)
	counts[30] = 5
	assert_eq(CreatorPalette.shown_count(pal, counts), 30, "a used colour shows")


func test_checks_find_what_a_build_refuses() -> void:
	var doc := {"spawns": []}
	var found := CreatorChecks.run(doc, w, 0)
	var ids := found.map(func(p: Dictionary) -> StringName: return p.id)
	assert_has(ids, &"empty")
	assert_has(ids, &"no_spawn")
	assert_true(CreatorChecks.blocks(found))
	w.box(0, Vector3i(-8, 0, -8), Vector3i(8, 0, 8), 1)
	doc = {"spawns": [{"name": "start", "position": [0.0, 0.25, 0.0]}], "budget": {"triangles": 100}}
	assert_eq(CreatorChecks.run(doc, w, 50).size(), 0, "a floor and a spawn on it")
	assert_eq(CreatorChecks.run(doc, w, 95)[0].id, &"budget_near")
	assert_eq(CreatorChecks.run(doc, w, 500)[0].id, &"budget")
	doc.spawns[0].position = [0.0, 0.0, 0.0]
	assert_eq(CreatorChecks.run(doc, w, 0)[0].id, &"spawn_blocked", "feet in the floor")
	doc.spawns[0].position = [30.0, 0.0, 30.0]
	assert_eq(CreatorChecks.run(doc, w, 0)[0].id, &"spawn_floating")
	assert_false(CreatorChecks.blocks(CreatorChecks.run(doc, w, 0)), "a warning only")
	w.set_cell(0, Vector3i(600, 0, 0), 1, 0)
	assert_has(CreatorChecks.run(doc, w, 0).map(func(p: Dictionary) -> StringName: return p.id), &"too_wide")
