class_name ChunkStreamer
extends Node
## Streams a space's chunks around the viewer (plan M5.4).
##
## A manifest may list chunks: separate .glb files with a bounding box in
## space coordinates. Chunks within LOAD_RADIUS of the viewer are fetched and
## parsed (both off the main thread, at most MAX_IN_FLIGHT at a time, nearest
## and in-view first); chunks past UNLOAD_RADIUS are freed. The gap between
## the two radii stops a chunk on the edge from loading and unloading over
## and over.
##
## When the OS runs short of memory (trim_memory(), Android review P6) both
## radii shrink to LOW_MEMORY_SCALE and far chunks are freed at once; they
## grow back after RELAX_AFTER_S without another warning.
##
## The streamer does no I/O itself: `fetch` gets a chunk file (from the asset
## cache in SpaceRuntime, from disk in tests) and `release` hands it back.

signal chunk_loaded(id: String, root: Node3D)
signal chunk_unloaded(id: String)
signal chunk_failed(id: String, message: String)

const LOAD_RADIUS := 60.0
const UNLOAD_RADIUS := 90.0
const MAX_IN_FLIGHT := 2
## How often the plan is rebuilt. Walking speed is a few m/s, so 4 Hz is
## plenty and keeps the cost off most frames.
const PLAN_INTERVAL := 0.25
## How much looking at a chunk pulls it forward: a chunk straight ahead
## counts as half as far away as one straight behind.
const VIEW_WEIGHT := 0.5
const LOW_MEMORY_SCALE := 0.5
const RELAX_AFTER_S := 60.0

enum Status { FETCHING, LOADING, LOADED }

## func(chunk: Dictionary) -> Dictionary { ok, path, pin, message }; may await.
## chunk is a manifest entry: { id, url, sha256, bytes, min, max }.
var fetch: Callable
## func(pin: String): the chunk file is no longer needed. Optional.
var release: Callable
## Chunk roots are added here (the space root: chunks use space coordinates).
var parent: Node3D
## Drives streaming; null means the viewport's current camera.
var viewer: Node3D
## 1.0 normally, LOW_MEMORY_SCALE after a memory warning.
var radius_scale := 1.0

var _chunks: Array[Dictionary] = []
var _state := {}  # id -> { status, root, pin }
var _in_flight := 0
var _since_plan := INF
var _generation := 0
var _loaders: Array[SpaceLoader] = []
var _relax_left := 0.0


## Starts streaming a new chunk list (drops whatever was loaded before).
func setup(chunks: Array) -> void:
	clear()
	for c in chunks:
		if c is Dictionary and c.has("id") and c.has("min") and c.has("max"):
			_chunks.append(c)
	_since_plan = INF


## Frees every chunk and forgets the list. Loads still running are dropped
## when they finish.
func clear() -> void:
	_generation += 1
	for id in _state:
		var s: Dictionary = _state[id]
		if s.status == Status.LOADED:
			_free_chunk(id, s)
	_state.clear()
	_chunks.clear()
	_in_flight = 0


func loaded_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for id in _state:
		if _state[id].status == Status.LOADED:
			out.append(id)
	return out


func in_flight() -> int:
	return _in_flight


## The OS is short of memory: shrink the radii and free far chunks now.
func trim_memory() -> void:
	radius_scale = LOW_MEMORY_SCALE
	_relax_left = RELAX_AFTER_S
	update_now()


func _process(delta: float) -> void:
	if _relax_left > 0.0:
		_relax_left -= delta
		if _relax_left <= 0.0:
			radius_scale = 1.0
	if _chunks.is_empty():
		return
	_since_plan += delta
	if _since_plan < PLAN_INTERVAL:
		return
	_since_plan = 0.0
	update_now()


## Plans and acts at once (normally every PLAN_INTERVAL).
func update_now() -> void:
	var view := _view()
	if view.is_empty():
		return
	var p := plan(_chunks, view.pos, view.forward, _state, _in_flight, radius_scale)
	for id in p.unload:
		_free_chunk(id, _state[id])
		_state.erase(id)
		chunk_unloaded.emit(id)
	for chunk in p.load:
		_load(chunk)


## { pos, forward } of the viewer in space coordinates, or {} without one.
func _view() -> Dictionary:
	var v := viewer if viewer else get_viewport().get_camera_3d() as Node3D
	if v == null or not v.is_inside_tree():
		return {}
	var to_space := parent.global_transform.affine_inverse() if parent and parent.is_inside_tree() else Transform3D()
	return {"pos": to_space * v.global_position, "forward": (to_space.basis * -v.global_basis.z).normalized()}


## The decisions, without side effects:
## { load: Array[Dictionary] (best first), unload: PackedStringArray }.
static func plan(chunks: Array, pos: Vector3, forward: Vector3, state: Dictionary, busy: int, scale := 1.0) -> Dictionary:
	var load_r := LOAD_RADIUS * scale
	var unload_r := UNLOAD_RADIUS * scale
	var unload := PackedStringArray()
	var wanted: Array = []
	for c in chunks:
		var box := AABB(c.min, c.max - c.min)
		var dist := distance_to_box(box, pos)
		var s: Dictionary = state.get(c.id, {})
		if s.is_empty():
			if dist <= load_r:
				var to_center := box.get_center() - pos
				var facing := maxf(0.0, forward.dot(to_center.normalized())) if to_center.length_squared() > 0.0001 else 1.0
				wanted.append([dist * (1.0 - VIEW_WEIGHT * facing), c])
		elif s.status == Status.LOADED and dist > unload_r:
			unload.append(c.id)
	wanted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var load: Array[Dictionary] = []
	for i in mini(wanted.size(), MAX_IN_FLIGHT - busy):
		load.append(wanted[i][1])
	return {"load": load, "unload": unload}


static func distance_to_box(box: AABB, p: Vector3) -> float:
	var q := p.clamp(box.position, box.end)
	return q.distance_to(p)


func _load(chunk: Dictionary) -> void:
	var id: String = chunk.id
	var generation := _generation
	_state[id] = {"status": Status.FETCHING, "root": null, "pin": ""}
	_in_flight += 1
	var f: Dictionary = await fetch.call(chunk)
	if generation != _generation or not is_inside_tree():
		_release(f.get("pin", ""))
		return
	if not f.get("ok", false):
		_finish_failed(id, f.get("message", "fetch failed"))
		return
	_state[id].pin = f.get("pin", "")
	_state[id].status = Status.LOADING
	var loader := SpaceLoader.new()
	_loaders.append(loader)
	var r: SpaceLoader.Result = await loader.load_glb(f.path)
	_loaders.erase(loader)
	if generation != _generation or not is_inside_tree():
		SpaceRuntime._discard_result(r)
		_release(f.get("pin", ""))
		return
	if not r.ok():
		_release(_state[id].pin)
		_finish_failed(id, r.message)
		return
	_in_flight -= 1
	# The viewer may have moved on while it loaded: adding it now would only
	# cost a frame and be freed at the next plan.
	var view := _view()
	if not view.is_empty() and distance_to_box(AABB(chunk.min, chunk.max - chunk.min), view.pos) > UNLOAD_RADIUS:
		SpaceRuntime._discard_result(r)
		_release(_state[id].pin)
		_state.erase(id)
		return
	r.root.name = ("Chunk_" + id).validate_node_name()
	_state[id].root = r.root
	_state[id].status = Status.LOADED
	if parent:
		parent.add_child(r.root)
	chunk_loaded.emit(id, r.root)


func _finish_failed(id: String, message: String) -> void:
	_in_flight -= 1
	# Kept as "loaded" with no scene, so a broken chunk is not fetched again
	# four times a second. It is retried once the viewer has gone past
	# UNLOAD_RADIUS and comes back.
	_state[id] = {"status": Status.LOADED, "root": null, "pin": ""}
	push_warning("chunk %s: %s" % [id, message])
	chunk_failed.emit(id, message)


func _free_chunk(_id: String, s: Dictionary) -> void:
	var root: Node = s.root
	if is_instance_valid(root):
		if root.get_parent():
			root.get_parent().remove_child(root)
		root.queue_free()
	_release(s.pin)


func _release(pin: String) -> void:
	if pin != "" and release.is_valid():
		release.call(pin)


func _exit_tree() -> void:
	# Loads still running cannot resume into a freed streamer: free their
	# scenes when they arrive.
	_generation += 1
	for loader in _loaders:
		loader.finished.connect(SpaceRuntime._discard_result, CONNECT_ONE_SHOT)
	_loaders.clear()
