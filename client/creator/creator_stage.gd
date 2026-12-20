class_name CreatorStage
extends Node3D
## The editor's 3D world (0.4.0 M23-B, docs/creating.md): every layer of a
## WebspaceVoxelWorld drawn as one MeshInstance3D per 16³ brick, meshed on
## WorkerThreadPool tasks (the M20-C mesher in C++, rule 4) and swapped in
## on the main thread. Edits mark bricks dirty in the world; the stage takes
## them each frame and remeshes only those, so a placed cube shows in about
## two frames whatever the space's size.
##
## Bricks farther than COARSE_M from the camera show a coarse copy (cubes
## twice the size, WebspaceVoxelWorld.mesh_brick factor 2). Every job also
## counts the brick's full triangles, so the budget meter (triangles()) is
## the real count whatever is shown.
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

	## Worker thread: a brick's meshes at `factor`, and its full triangles.
	func mesh(w: WebspaceVoxelWorld, key: Vector4i, factor: int, token: int) -> void:
		var brick := Vector3i(key.y, key.z, key.w)
		var full := w.mesh_brick(key.x, brick, 1)
		var tris := 0
		for kind: String in ["solid", "glow", "water"]:
			var arrays: Array = full.get(kind, [])
			if not arrays.is_empty() and arrays[Mesh.ARRAY_INDEX] != null:
				tris += (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		var shown := full if factor == 1 else w.mesh_brick(key.x, brick, factor)
		_mu.lock()
		_done.append([key, factor, token, shown, tris])
		_mu.unlock()

	func take() -> Array:
		_mu.lock()
		var out := _done
		_done = []
		_mu.unlock()
		return out

var world: WebspaceVoxelWorld
var grid: CreatorGrid
var ghost: CreatorGhost
var markers: CreatorMarkers
## Materials for solid, glow and water cubes.
var materials: Array[Material] = []
## The camera tiers follow (the editor's; Walk here's while walking).
var camera: Camera3D

var _layers: Array[Node3D] = []
var _bricks := {}  # Vector4i(layer, bx, by, bz) -> MeshInstance3D
var _shown := {}  # key -> factor shown
var _tris := {}  # key -> full triangles
var _tris_total := 0
var _queue := {}  # key -> true: wants a (re)mesh
var _urgent := {}  # key -> true: an edit, waited for next frame
var _tokens := {}  # key -> newest token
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
		_queue[Vector4i(layer, b[i], b[i + 1], b[i + 2])] = true


## Drops a layer's bricks and node; later layers move down one.
func remove_layer(layer: int) -> void:
	if layer < 0 or layer >= _layers.size():
		return
	var moved := {}
	for key: Vector4i in _bricks.keys():
		if key.x == layer:
			_drop(key)
	for dict: Dictionary in [_bricks, _shown, _tris, _queue, _tokens]:
		moved.clear()
		for key: Vector4i in dict.keys():
			if key.x > layer:
				moved[Vector4i(key.x - 1, key.y, key.z, key.w)] = dict[key]
				dict.erase(key)
		dict.merge(moved)
	_layers[layer].queue_free()
	_layers.remove_at(layer)


func set_layer_visible(layer: int, on: bool) -> void:
	if layer >= 0 and layer < _layers.size():
		_layers[layer].visible = on


func is_layer_visible(layer: int) -> bool:
	return layer >= 0 and layer < _layers.size() and _layers[layer].visible


## Everything drawn goes; jobs still running are waited for.
func clear() -> void:
	_wait_jobs()
	for n in _layers:
		n.queue_free()
	_layers.clear()
	_bricks.clear()
	_shown.clear()
	_tris.clear()
	_tris_total = 0
	_queue.clear()
	_urgent.clear()
	remove_colliders()
	markers.clear()
	world = null


## Triangles of every brick at full detail (what the build will have, near
## enough: wsd meshes whole layers, so faces across brick edges merge there).
func triangles() -> int:
	return _tris_total


## True while bricks are waiting or meshing.
func busy() -> bool:
	return not _queue.is_empty() or not _jobs.is_empty()


func brick_count() -> int:
	return _bricks.size()


## The factor a brick shows (1 full, 2 coarse; 0 when not drawn).
func shown_factor(key: Vector4i) -> int:
	return int(_shown.get(key, 0))


func _process(delta: float) -> void:
	if world == null:
		return
	var d := world.take_dirty()
	var urgent := d.size() <= URGENT_MAX * 4
	for i in range(0, d.size(), 4):
		var key := Vector4i(d[i], d[i + 1], d[i + 2], d[i + 3])
		_queue[key] = true
		if urgent:
			_urgent[key] = true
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
		var key: Vector4i = r[0]
		if _tokens.get(key, -1) != r[2] or key.x >= _layers.size():
			continue  # a newer mesh is coming, or the layer went
		_tris_total += int(r[4]) - int(_tris.get(key, 0))
		_tris[key] = r[4]
		_set_brick(key, r[3], r[1])
	return not got.is_empty()


func _pump() -> void:
	for key: Vector4i in _queue.keys():
		var urgent: bool = _urgent.has(key)
		if _jobs.size() >= MAX_JOBS and not urgent:
			return
		_queue.erase(key)
		_urgent.erase(key)
		_token += 1
		_tokens[key] = _token
		var task := _results.mesh.bind(world, key, _factor_for(key), _token)
		_jobs.append([WorkerThreadPool.add_task(task, urgent, "Creator brick"),
			Engine.get_process_frames() if urgent else -1])


## Bricks that crossed COARSE_M since they were meshed are queued again.
func _tiers() -> void:
	for key: Vector4i in _shown:
		if not _queue.has(key) and _factor_for(key) != int(_shown[key]):
			_queue[key] = true


func _factor_for(key: Vector4i) -> int:
	var cam := camera if is_instance_valid(camera) else (get_viewport().get_camera_3d() if is_inside_tree() else null)
	if cam == null:
		return 1
	var box := brick_box(key)
	var p := cam.global_position
	return 2 if p.distance_to(p.clamp(box.position, box.end)) > COARSE_M else 1


## A brick's box in metres in the space.
func brick_box(key: Vector4i) -> AABB:
	var side := world.layer_voxel(key.x) * 16.0
	return AABB(world.layer_origin(key.x) + Vector3(key.y, key.z, key.w) * side, Vector3.ONE * side)


func _set_brick(key: Vector4i, m: Dictionary, factor: int) -> void:
	var mesh := ArrayMesh.new()
	var kinds := ["solid", "glow", "water"]
	for k in kinds.size():
		var arrays: Array = m.get(kinds[k], [])
		if arrays.is_empty():
			continue
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, materials[k])
	if mesh.get_surface_count() == 0:
		_drop(key)
		_tris.erase(key)
		return
	var mi: MeshInstance3D = _bricks.get(key)
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "b%d_%d_%d" % [key.y, key.z, key.w]
		_layers[key.x].add_child(mi)
		_bricks[key] = mi
	mi.mesh = mesh
	mi.position = m.get("origin", Vector3.ZERO)
	_shown[key] = factor


func _drop(key: Vector4i) -> void:
	var mi: MeshInstance3D = _bricks.get(key)
	if mi:
		mi.queue_free()
	_bricks.erase(key)
	_shown.erase(key)


func _add_layer_node() -> void:
	var n := Node3D.new()
	n.name = "Layer%d" % _layers.size()
	add_child(n)
	_layers.append(n)


func _wait_jobs() -> void:
	for j: Array in _jobs:
		WorkerThreadPool.wait_for_task_completion(j[0])
	_jobs.clear()
	_results.take()
	_tokens.clear()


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
