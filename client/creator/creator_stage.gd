class_name CreatorStage
extends Node3D
## The editor's 3D world (0.4.0 M23-B, docs/creating.md): every layer of a
## WebspaceVoxelWorld drawn as one MeshInstance3D per 16³ brick, meshed on
## WorkerThreadPool tasks (the M20-C mesher in C++, rule 4) and swapped in
## on the main thread. Edits mark bricks dirty in the world; the stage takes
## them each frame and remeshes only those, so a placed cube shows in about
## two frames whatever the space's size.
##
## Groups of 2×2×2 bricks farther than COARSE_M from the camera show one
## coarse copy instead (cubes twice the size, WebspaceVoxelWorld.mesh_brick
## factor 2, which names the 32-cube block): an eighth of the draw calls and
## about a quarter of the triangles. Edited bricks are always counted at
## full detail, so the budget meter (triangles()) is the real count
## whatever is shown.
##
## Also here: the grid plane building on air uses (CreatorGrid), the ghost
## cube and shape preview with handles (CreatorGhost), the pieces' previews
## and markers (CreatorMarkers, M23-C) and Walk here's colliders
## (make_colliders).

signal meshed

## Bricks past this many metres from the camera show their coarse copy.
const COARSE_M := 48.0
## Seconds between distance checks.
const TIER_EVERY := 0.4
## Mesh tasks running at once, besides edits (which never wait).
const MAX_JOBS := 6
## An edit marking up to this many bricks is waited for next frame; more
## (a recoloured layer, a huge box) mesh at the pool's pace instead of
## stalling a frame.
const URGENT_MAX := 48
const SOLID := 0
const GLOW := 1
const WATER := 2

## Results of mesh tasks, handed from worker threads to the main thread.
class Results:
	extends RefCounted
	var _mu := Mutex.new()
	var _done: Array = []

	## Worker thread: a brick's full meshes and triangles.
	func fine(w: WebspaceVoxelWorld, s: Layer, at: int, brick: Vector3i, token: int) -> void:
		var m := w.mesh_brick(at, brick, 1)
		_put([s, 1, brick, token, m, CreatorStage.count_triangles(m)])

	## Worker thread: a group's coarse meshes, and the full triangles of
	## its bricks in `count` (edited since they were last counted).
	func coarse(w: WebspaceVoxelWorld, s: Layer, at: int, group: Vector3i, count: Array, token: int) -> void:
		var tris := {}
		for brick: Vector3i in count:
			tris[brick] = CreatorStage.count_triangles(w.mesh_brick(at, brick, 1))
		_put([s, 2, group, token, w.mesh_brick(at, group, 2), tris])

	func _put(r: Array) -> void:
		_mu.lock()
		_done.append(r)
		_mu.unlock()

	func take() -> Array:
		_mu.lock()
		var out := _done
		_done = []
		_mu.unlock()
		return out


## One layer's drawing. Bricks are 16³ cubes; a group is the 2×2×2 bricks
## one coarse brick covers (WebspaceVoxelWorld.mesh_brick factor 2), and
## the tier (full or coarse) is chosen per group.
class Layer:
	extends RefCounted
	var node: Node3D
	var bricks := {}  # brick -> MeshInstance3D (full detail)
	var coarse := {}  # group -> MeshInstance3D (coarse copy)
	var tris := {}  # brick -> full triangles
	var members := {}  # group -> {brick: true}: bricks seen in it
	var tier := {}  # group -> 1 or 2
	var pending := {}  # group -> {brick: true}: full meshes awaited before the coarse copy goes
	var queue := {}  # brick -> true: wants a full (re)mesh
	var cqueue := {}  # group -> {brick: true}: wants a coarse mesh, and these counted
	var urgent := {}  # brick or group -> true: an edit, waited for next frame
	var tokens := {}  # brick -> newest token
	var ctokens := {}  # group -> newest token

	func _init(n: Node3D) -> void:
		node = n

	static func group_of(brick: Vector3i) -> Vector3i:
		return Vector3i(brick.x >> 1, brick.y >> 1, brick.z >> 1)

var world: WebspaceVoxelWorld
var grid: CreatorGrid
var ghost: CreatorGhost
var markers: CreatorMarkers
## Materials for solid, glow and water cubes.
var materials: Array[Material] = []
## The camera tiers follow (the editor's; Walk here's while walking).
var camera: Camera3D

var _layers: Array[Layer] = []
var _tris_total := 0
var _jobs: Array = []  # [task id, frame to wait from or -1]
var _results := Results.new()
var _token := 0
var _tier_wait := 0.0
var _colliders: StaticBody3D


func _init() -> void:
	name = "CreatorStage"
	materials = make_materials()
	grid = CreatorGrid.new()
	add_child(grid)
	ghost = CreatorGhost.new()
	add_child(ghost)
	markers = CreatorMarkers.new()
	add_child(markers)


## Shows `w`: every brick of every layer is queued for meshing.
func show_world(w: WebspaceVoxelWorld) -> void:
	clear()
	world = w
	if w == null:
		return
	w.take_dirty()  # everything is queued below anyway
	for layer in w.layer_count():
		_add_layer_node()
		queue_layer(layer)


## Queues every brick of `layer` (it was added, or its settings changed).
func queue_layer(layer: int) -> void:
	while _layers.size() <= layer:
		_add_layer_node()
	var b := world.layer_bricks(layer)
	for i in range(0, b.size(), 3):
		_want(_layers[layer], Vector3i(b[i], b[i + 1], b[i + 2]), false)


## Drops a layer's bricks and node; later layers move down one. Jobs in
## flight are finished first: they name layers by number.
func remove_layer(layer: int) -> void:
	if layer < 0 or layer >= _layers.size():
		return
	_wait_jobs()
	var s := _layers[layer]
	for brick: Vector3i in s.tris:
		_tris_total -= int(s.tris[brick])
	s.node.queue_free()
	_layers.remove_at(layer)


func set_layer_visible(layer: int, on: bool) -> void:
	if layer >= 0 and layer < _layers.size():
		_layers[layer].node.visible = on


func is_layer_visible(layer: int) -> bool:
	return layer >= 0 and layer < _layers.size() and _layers[layer].node.visible


## Everything drawn goes; jobs still running are waited for.
func clear() -> void:
	_wait_jobs()
	for s in _layers:
		s.node.queue_free()
	_layers.clear()
	_tris_total = 0
	remove_colliders()
	markers.clear()
	world = null


## Triangles of every brick at full detail (what the build will have, near
## enough: wsd meshes whole layers, so faces across brick edges merge there).
func triangles() -> int:
	return _tris_total


## True while bricks are waiting or meshing.
func busy() -> bool:
	if not _jobs.is_empty():
		return true
	for s in _layers:
		if not s.queue.is_empty() or not s.cqueue.is_empty() or not s.pending.is_empty():
			return true
	return false


## Mesh instances drawn (full bricks and coarse groups).
func brick_count() -> int:
	var n := 0
	for s in _layers:
		n += s.bricks.size() + s.coarse.size()
	return n


## The factor a brick (layer, x, y, z) shows: 1 full, 2 coarse, 0 none.
func shown_factor(key: Vector4i) -> int:
	if key.x < 0 or key.x >= _layers.size():
		return 0
	var s := _layers[key.x]
	var brick := Vector3i(key.y, key.z, key.w)
	if s.bricks.has(brick):
		return 1
	return 2 if s.coarse.has(Layer.group_of(brick)) else 0


static func count_triangles(m: Dictionary) -> int:
	var tris := 0
	for kind: String in ["solid", "glow", "water"]:
		var arrays: Array = m.get(kind, [])
		if not arrays.is_empty() and arrays[Mesh.ARRAY_INDEX] != null:
			tris += (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return tris


func _process(delta: float) -> void:
	if world == null:
		return
	var d := world.take_dirty()
	var urgent := d.size() <= URGENT_MAX * 4
	for i in range(0, d.size(), 4):
		if d[i] < _layers.size():
			_want(_layers[d[i]], Vector3i(d[i + 1], d[i + 2], d[i + 3]), urgent)
	var got := _collect()
	_tier_wait -= delta
	if _tier_wait <= 0.0:
		_tier_wait = TIER_EVERY
		_tiers()
	_pump()
	if got:
		meshed.emit()


func _exit_tree() -> void:
	_wait_jobs()


## A brick changed (or is new): it meshes at its group's tier.
func _want(s: Layer, brick: Vector3i, urgent: bool) -> void:
	var g := Layer.group_of(brick)
	if not s.members.has(g):
		s.members[g] = {}
		s.tier[g] = _factor_for(s, g)
	(s.members[g] as Dictionary)[brick] = true
	if int(s.tier[g]) == 1:
		s.queue[brick] = true
		if urgent:
			s.urgent[brick] = true
		return
	var count: Dictionary = s.cqueue.get(g, {})
	count[brick] = true
	s.cqueue[g] = count
	if urgent:
		s.urgent[g] = true


## Takes finished meshes; edit jobs started a frame ago are waited for.
func _collect() -> bool:
	var frame := Engine.get_process_frames()
	var left: Array = []
	for j: Array in _jobs:
		if WorkerThreadPool.is_task_completed(j[0]) or (j[1] >= 0 and j[1] < frame):
			WorkerThreadPool.wait_for_task_completion(j[0])
		else:
			left.append(j)
	_jobs = left
	var got := _results.take()
	for r: Array in got:
		var s: Layer = r[0]
		if not _layers.has(s):
			continue  # the layer went
		if int(r[1]) == 1:
			_take_fine(s, r[2], int(r[3]), r[4], int(r[5]))
		else:
			_take_coarse(s, r[2], int(r[3]), r[4], r[5])
	return not got.is_empty()


func _take_fine(s: Layer, brick: Vector3i, token: int, m: Dictionary, tris: int) -> void:
	if int(s.tokens.get(brick, -1)) != token:
		return  # a newer mesh is coming
	_count(s, brick, tris)
	var g := Layer.group_of(brick)
	if int(s.tier.get(g, 1)) != 1:
		return  # went coarse meanwhile; the coarse copy shows it
	_show(s.bricks, s.node, brick, m)
	var wait: Dictionary = s.pending.get(g, {})
	wait.erase(brick)
	if wait.is_empty() and s.pending.has(g):
		s.pending.erase(g)
		_hide(s.coarse, g)  # every full brick is in: the coarse copy goes


func _take_coarse(s: Layer, g: Vector3i, token: int, m: Dictionary, tris: Dictionary) -> void:
	for brick: Vector3i in tris:
		_count(s, brick, int(tris[brick]))
	if int(s.ctokens.get(g, -1)) != token or int(s.tier.get(g, 1)) != 2:
		return
	_show(s.coarse, s.node, g, m)
	for brick: Vector3i in s.members.get(g, {}):
		_hide(s.bricks, brick)


func _count(s: Layer, brick: Vector3i, tris: int) -> void:
	_tris_total += tris - int(s.tris.get(brick, 0))
	s.tris[brick] = tris


func _pump() -> void:
	for at in _layers.size():
		var s := _layers[at]
		for brick: Vector3i in s.queue.keys():
			var urgent := s.urgent.has(brick)
			if _jobs.size() >= MAX_JOBS and not urgent:
				return
			s.queue.erase(brick)
			s.urgent.erase(brick)
			_token += 1
			s.tokens[brick] = _token
			_start(_results.fine.bind(world, s, at, brick, _token), urgent)
		for g: Vector3i in s.cqueue.keys():
			var urgent := s.urgent.has(g)
			if _jobs.size() >= MAX_JOBS and not urgent:
				return
			var count: Array = (s.cqueue[g] as Dictionary).keys()
			s.cqueue.erase(g)
			s.urgent.erase(g)
			_token += 1
			s.ctokens[g] = _token
			_start(_results.coarse.bind(world, s, at, g, count, _token), urgent)


func _start(task: Callable, urgent: bool) -> void:
	_jobs.append([WorkerThreadPool.add_task(task, urgent, "Creator brick"),
		Engine.get_process_frames() if urgent else -1])


## Groups that crossed COARSE_M swap tiers. Going coarse, the full bricks
## stay until the coarse copy is in; going full, the coarse copy stays
## until every full brick is, so nothing blinks out.
func _tiers() -> void:
	for s in _layers:
		for g: Vector3i in s.members:
			var want := _factor_for(s, g)
			if want == int(s.tier[g]):
				continue
			s.tier[g] = want
			var bricks: Dictionary = s.members[g]
			if want == 2:
				s.pending.erase(g)
				var count: Dictionary = s.cqueue.get(g, {})
				for brick: Vector3i in bricks:
					if s.queue.has(brick):  # edited, not yet counted
						s.queue.erase(brick)
						count[brick] = true
				s.cqueue[g] = count
			else:
				s.cqueue.erase(g)
				s.pending[g] = bricks.duplicate()
				for brick: Vector3i in bricks:
					s.queue[brick] = true


func _factor_for(s: Layer, g: Vector3i) -> int:
	var cam := camera if is_instance_valid(camera) else (get_viewport().get_camera_3d() if is_inside_tree() else null)
	if cam == null:
		return 1
	var box := group_box(_layers.find(s), g)
	var p := cam.global_position
	return 2 if p.distance_to(p.clamp(box.position, box.end)) > COARSE_M else 1


## A group's box (2×2×2 bricks) in metres in the space.
func group_box(layer: int, g: Vector3i) -> AABB:
	var side := world.layer_voxel(layer) * 32.0
	return AABB(world.layer_origin(layer) + Vector3(g) * side, Vector3.ONE * side)


## Shows mesh `m` for `key` in `drawn` (bricks or coarse); no surfaces
## takes the instance away.
func _show(drawn: Dictionary, parent: Node3D, key: Vector3i, m: Dictionary) -> void:
	var mesh := ArrayMesh.new()
	var kinds := ["solid", "glow", "water"]
	for k in kinds.size():
		var arrays: Array = m.get(kinds[k], [])
		if arrays.is_empty():
			continue
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, materials[k])
	if mesh.get_surface_count() == 0:
		_hide(drawn, key)
		return
	var mi: MeshInstance3D = drawn.get(key)
	if mi == null:
		mi = MeshInstance3D.new()
		parent.add_child(mi)
		drawn[key] = mi
	mi.mesh = mesh
	mi.position = m.get("origin", Vector3.ZERO)


func _hide(drawn: Dictionary, key: Vector3i) -> void:
	var mi: MeshInstance3D = drawn.get(key)
	if mi:
		mi.queue_free()
		drawn.erase(key)


func _add_layer_node() -> void:
	var n := Node3D.new()
	n.name = "Layer%d" % _layers.size()
	add_child(n)
	_layers.append(Layer.new(n))


## Waits for every job and applies what they made (they name layers by
## number, so nothing may move while one runs).
func _wait_jobs() -> void:
	for j: Array in _jobs:
		WorkerThreadPool.wait_for_task_completion(j[0])
	_jobs.clear()
	_collect()

## Walk here's floor and walls: the solid layers' auto boxes (the boxes the
## build makes, so walking feels like the published space).
func make_colliders(layers: Array[int]) -> int:
	remove_colliders()
	_colliders = StaticBody3D.new()
	_colliders.name = "WalkColliders"
	add_child(_colliders)
	var count := 0
	for layer in layers:
		var b := world.auto_boxes(layer)
		for i in range(0, b.size(), 6):
			var shape := BoxShape3D.new()
			shape.size = Vector3(b[i + 3], b[i + 4], b[i + 5])
			var cs := CollisionShape3D.new()
			cs.shape = shape
			cs.position = Vector3(b[i], b[i + 1], b[i + 2])
			_colliders.add_child(cs)
			count += 1
	return count


func remove_colliders() -> void:
	if is_instance_valid(_colliders):
		_colliders.queue_free()
	_colliders = null


## Plain vertex-colour materials: lit solid cubes, unshaded bright glow
## cubes (the preview shows neon colours but not baked spill), see-through
## water.
static func make_materials() -> Array[Material]:
	var solid := StandardMaterial3D.new()
	solid.resource_name = "creator_voxel"
	solid.vertex_color_use_as_albedo = true
	solid.roughness = 0.92
	var glow := StandardMaterial3D.new()
	glow.resource_name = "creator_glow"
	glow.vertex_color_use_as_albedo = true
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var water := StandardMaterial3D.new()
	water.resource_name = "creator_water"
	water.vertex_color_use_as_albedo = true
	water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water.albedo_color = Color(1, 1, 1, 0.72)
	water.roughness = 0.1
	water.cull_mode = BaseMaterial3D.CULL_DISABLED
	return [solid, glow, water]
