extends GutTest
## 0.4.0 M20-C frame budget: a space with 30 canvases built as detailed
## as the room allows (about 6000 faces each). Meshing runs on worker
## threads; the main thread only swaps meshes in, the nearest canvases
## draw in full up to the triangle budget and the rest as coarse copies.
## The time limits are loose for shared CI machines and debug builds; the
## device session measures the real frame time on a phone.

const COUNT := 30
const SIZE := Vector3i(16, 8, 16)
const VOXEL := 0.25
const GAP_M := 6.0


func test_thirty_detailed_canvases_stay_in_budget() -> void:
	var canvases := {}
	for i in COUNT:
		canvases["c%d" % i] = {"at": [(i % 6) * GAP_M - 15.0, 0, int(i / 6.0) * GAP_M - 12.0],
			"size": [SIZE.x, SIZE.y, SIZE.z], "voxel": VOXEL, "palette": ["#c83c28", "#f0c850", "#3e6fa8"]}
	var root := Node3D.new()
	add_child_autofree(root)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	cam.position = Vector3(0, 2, 0)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.canvases.root = root
	logic.use(LogicDef.parse(JSON.stringify({"format": "webspace-logic/1", "canvases": canvases})))
	# A 3D checkerboard: every block alone, about 5600 faces a canvas.
	var cells := PackedByteArray()
	cells.resize(SIZE.x * SIZE.y * SIZE.z)
	for y in SIZE.y:
		for z in SIZE.z:
			for x in SIZE.x:
				if (x + y + z) % 2 == 0:
					cells[x + SIZE.x * (z + SIZE.z * y)] = 1 + (x + z) % 3
	var states := {}
	for n: String in canvases:
		states[n] = {rev = 1, size = SIZE, cells = cells}
	logic.handle({type = "logic", full = true, canvases = states})
	var c := logic.canvases
	var worst := 0.0
	var total := 0.0
	var frames := 0
	c._tier_wait = 0.0
	while c.busy() and frames < 600:
		var t0 := Time.get_ticks_usec()
		c._process(1.0 / 60.0)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		worst = maxf(worst, ms)
		total += ms
		frames += 1
		await get_tree().process_frame
	assert_false(c.busy(), "every mesh in")
	var full := 0
	var coarse := 0
	for v: CanvasView in c.views.values():
		if v.tier == CanvasView.Tier.FULL:
			full += 1
		elif v.tier == CanvasView.Tier.COARSE:
			coarse += 1
	gut.p("30 canvases: %d full, %d coarse, %d triangles, meshed in %d frames, main thread avg %.2f ms, worst %.2f ms"
		% [full, coarse, c.triangles(), frames, total / maxf(frames, 1), worst])
	assert_gt(full, 0)
	assert_gt(coarse, 0, "past the budget, canvases draw coarse")
	var full_tris := 0
	for v: CanvasView in c.views.values():
		if v.tier == CanvasView.Tier.FULL:
			full_tris += v.full_triangles()
	assert_lte(full_tris, SpaceCanvases.BUDGET_TRIS)
	assert_lt(total / maxf(frames, 1), 16.0, "the main thread keeps up while meshing")
	# Steady state: nothing to mesh, the frame cost is the tier check.
	var t1 := Time.get_ticks_usec()
	for k in 60:
		c._process(1.0 / 60.0)
	assert_lt((Time.get_ticks_usec() - t1) / 60000.0, 2.0, "an idle frame costs next to nothing")
