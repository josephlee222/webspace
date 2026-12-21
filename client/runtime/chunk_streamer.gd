class_name ChunkStreamer
extends Node
## Streams a space's chunks around the viewer (plan M5.4, rings 0.4.0 M24-A).
##
## A manifest may list chunks: separate .glb files with a bounding box in
## space coordinates. Chunks within their load radius of the viewer are
## fetched and parsed (both off the main thread, at most MAX_IN_FLIGHT at a
## time, nearest and in-view first); chunks past their free radius are freed.
## The gap between the two radii stops a chunk on the edge from loading and
## unloading over and over. Each chunk may set its own radii ("load", "free";
## LOAD_RADIUS and load * FREE_FACTOR otherwise), so a city streams in rings:
## near districts at 60 m and coarse mid-ring tiles at 350 m.
##
## A chunk "covers" the coarser chunks it stands in for. A covered chunk is
## hidden (and its colliders switched off) only while every chunk covering it
## draws its place: is in the tree, or is itself drawn over that way (rings
## nest: a near district covers its mid tile, which covers a far block, so
## the far block hides under the district even when the mid tile was never
## fetched). There is never a hole and never two drawn at once; a
## covering chunk is not freed while a chunk it covers is wanted but not in
## yet; and a covered chunk is not fetched at all while its coverers are in
## and staying (inside their load radius).
##
## When the OS runs short of memory (trim_memory(), Android review P6) every
## radius shrinks to LOW_MEMORY_SCALE and far chunks are freed at once; they
## grow back after RELAX_AFTER_S without another warning.
##
## Weaker quality tiers draw less of a big streamed space: QualityManager's
## ring_scale() (tier_scale here) shortens every radius too.
##
## The streamer does no I/O itself: `fetch` gets a chunk file (from the asset
## cache in SpaceRuntime, from disk in tests) and `release` hands it back.

signal chunk_loaded(id: String, root: Node3D)
signal chunk_unloaded(id: String)
signal chunk_failed(id: String, message: String)
## A loaded chunk was hidden because the chunks covering it are all in
## (covered), or shown again because one of them went.
signal chunk_covered(id: String, covered: bool)

## Radii for a chunk that sets none (manifest.hpp kChunkLoadDefault).
const LOAD_RADIUS := 60.0
const FREE_FACTOR := 1.5
const UNLOAD_RADIUS := LOAD_RADIUS * FREE_FACTOR
const MAX_IN_FLIGHT := 2
## How often the plan is rebuilt. Walking speed is a few m/s, so 4 Hz is
## plenty and keeps the cost off most frames.
const PLAN_INTERVAL := 0.25
## How much looking at a chunk pulls it forward: a chunk straight ahead
## counts as half as far away as one straight behind.
const VIEW_WEIGHT := 0.5
const LOW_MEMORY_SCALE := 0.5
const RELAX_AFTER_S := 60.0
## Rings deeper than this are not followed (a city has three).
const MAX_COVER_DEPTH := 8

enum Status { FETCHING, LOADING, LOADED }

## func(chunk: Dictionary) -> Dictionary { ok, path, pin, message }; may await.
## chunk is a manifest entry: { id, url, sha256, bytes, min, max, load?,
## free?, covers? }.
var fetch: Callable
## func(pin: String): the chunk file is no longer needed. Optional.
var release: Callable
## Chunk roots are added here (the space root: chunks use space coordinates).
var parent: Node3D
## Drives streaming; null means the viewport's current camera.
var viewer: Node3D
## 1.0 normally, LOW_MEMORY_SCALE after a memory warning.
var radius_scale := 1.0
## The quality tier's share of every radius (QualityManager.ring_scale()).
var tier_scale := 1.0:
	set(v):
		tier_scale = v
		if is_inside_tree():
			update_now()

var _chunks: Array[Dictionary] = []
var _links := {}  # links_of(_chunks)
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
	_links = links_of(_chunks)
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
	_links = {}
	_in_flight = 0


func loaded_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for id in _state:
		if _state[id].status == Status.LOADED:
			out.append(id)
	return out


func in_flight() -> int:
	return _in_flight


## Loaded chunks drawn now: in the tree and not hidden by the chunks covering them.
func shown_ids() -> PackedStringArray:
	var out := PackedStringArray()
	for id in _state:
		var root: Node3D = _state[id].get("root")
		if _state[id].status == Status.LOADED and is_instance_valid(root) and root.visible:
			out.append(id)
	return out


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


## What every load and free radius is multiplied by now.
func scale() -> float:
	return radius_scale * tier_scale


## Plans and acts at once (normally every PLAN_INTERVAL).
func update_now() -> void:
	var view := _view()
	if view.is_empty():
		return
	var p := plan(_chunks, view.pos, view.forward, _state, _in_flight, scale(), _links)
	for id in p.unload:
		_free_chunk(id, _state[id])
		_state.erase(id)
		# What it stood in for shows again in the same frame: no hole.
		_refresh_below(id)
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
## `links` is links_of(chunks), made here when not given.
static func plan(chunks: Array, pos: Vector3, forward: Vector3, state: Dictionary, busy: int, scale := 1.0,
		links := {}) -> Dictionary:
	if links.is_empty():
		links = links_of(chunks)
	var dist := {}
	for c in chunks:
		dist[c.id] = distance_to_box(AABB(c.min, c.max - c.min), pos)
	var unload := PackedStringArray()
	var wanted: Array = []
	for c in chunks:
		var d: float = dist[c.id]
		var s: Dictionary = state.get(c.id, {})
		if s.is_empty():
			if d > load_radius(c) * scale:
				continue
			var later := 0
			var coverers: PackedStringArray = links.covered_by.get(c.id, PackedStringArray())
			if not coverers.is_empty() and _all_staying(coverers, links.by_id, dist, scale):
				if _all_shown(coverers, state, links.covered_by):
					continue  # they draw this place and stay: it would never be seen
				later = 1  # they will: fetch them first
			elif _any_loaded(coverers, state):
				# A coverer on its way out waits for this stand-in before it
				# may go (no hole): fetch it first, so the big one is freed.
				later = -1
			var box := AABB(c.min, c.max - c.min)
			var to_center := box.get_center() - pos
			var facing := maxf(0.0, forward.dot(to_center.normalized())) if to_center.length_squared() > 0.0001 else 1.0
			wanted.append([later, d * (1.0 - VIEW_WEIGHT * facing), c])
		elif s.status == Status.LOADED and d > free_radius(c) * scale:
			if not _holds_a_hole(c, links.by_id, dist, state, scale):
				unload.append(c.id)
	wanted.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var load: Array[Dictionary] = []
	for i in mini(wanted.size(), MAX_IN_FLIGHT - busy):
		load.append(wanted[i][2])
	return {"load": load, "unload": unload}


## { by_id: { id: chunk }, covered_by: { id: PackedStringArray of the
## chunks covering it } }. Covers naming no chunk are left out (the
## manifest reader refuses them).
static func links_of(chunks: Array) -> Dictionary:
	var by_id := {}
	for c in chunks:
		by_id[c.id] = c
	var covered_by := {}
	for c in chunks:
		for id: String in c.get("covers", []):
			if by_id.has(id) and id != c.id:
				if not covered_by.has(id):
					covered_by[id] = PackedStringArray()
				covered_by[id].append(c.id)
	return {"by_id": by_id, "covered_by": covered_by}


static func load_radius(c: Dictionary) -> float:
	return float(c.get("load", LOAD_RADIUS))


static func free_radius(c: Dictionary) -> float:
	return maxf(float(c.get("free", load_radius(c) * FREE_FACTOR)), load_radius(c))


## Every one is inside its load radius, so once in it stays.
static func _all_staying(ids: PackedStringArray, by_id: Dictionary, dist: Dictionary, scale: float) -> bool:
	for id in ids:
		if dist[id] > load_radius(by_id[id]) * scale:
			return false
	return true


## Every one draws its place: it is in the tree (a failed chunk has no
## scene, so it covers nothing), or the chunks covering it all do, and so on
## down the rings (the manifest refuses cover cycles; MAX_COVER_DEPTH guards).
static func _all_shown(ids: PackedStringArray, state: Dictionary, covered_by := {}, depth := 0) -> bool:
	for id in ids:
		var s: Dictionary = state.get(id, {})
		if s.get("status", -1) == Status.LOADED and s.get("root") != null:
			continue
		var above: PackedStringArray = covered_by.get(id, PackedStringArray())
		if above.is_empty() or depth >= MAX_COVER_DEPTH or not _all_shown(above, state, covered_by, depth + 1):
			return false
	return true


static func _any_loaded(ids: PackedStringArray, state: Dictionary) -> bool:
	for id in ids:
		if state.get(id, {}).get("status", -1) == Status.LOADED:
			return true
	return false


## Freeing `c` now would leave a hole: a chunk it covers is wanted (inside its
## load radius) but still on its way.
static func _holds_a_hole(c: Dictionary, by_id: Dictionary, dist: Dictionary, state: Dictionary, scale: float) -> bool:
	for id: String in c.get("covers", []):
		if not by_id.has(id) or dist[id] > load_radius(by_id[id]) * scale:
			continue
		var s: Dictionary = state.get(id, {})
		if s.is_empty() or s.status != Status.LOADED:
			return true
	return false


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
	var box := AABB(chunk.min, chunk.max - chunk.min)
	if not view.is_empty() and distance_to_box(box, view.pos) > free_radius(chunk) * scale():
		SpaceRuntime._discard_result(r)
		_release(_state[id].pin)
		_state.erase(id)
		return
	r.root.name = ("Chunk_" + id).validate_node_name()
	_state[id].root = r.root
	_state[id].status = Status.LOADED
	_refresh_cover(id, false)  # hidden before it enters the tree if its coverers are in
	if parent:
		parent.add_child(r.root)
	# Only now that it is in the tree may what it stands in for go.
	_refresh_below(id)
	chunk_loaded.emit(id, r.root)
	if not r.root.visible:
		chunk_covered.emit(id, true)


## Refreshes every chunk `id` covers, and the ones they cover, down the rings.
func _refresh_below(id: String, depth := 0) -> void:
	if depth >= MAX_COVER_DEPTH:
		return
	for covered: String in _links.by_id[id].get("covers", []):
		if _links.by_id.has(covered):
			_refresh_cover(covered)
			_refresh_below(covered, depth + 1)


## Hides a loaded chunk while every chunk covering it draws its place
## (_all_shown), shows it otherwise; colliders and portals go with it
## (process mode).
func _refresh_cover(id: String, announce := true) -> void:
	var s: Dictionary = _state.get(id, {})
	var root: Node3D = s.get("root")
	if s.get("status", -1) != Status.LOADED or not is_instance_valid(root):
		return
	var coverers: PackedStringArray = _links.covered_by.get(id, PackedStringArray())
	var covered := not coverers.is_empty() and _all_shown(coverers, _state, _links.covered_by)
	if root.visible != covered:
		return
	root.visible = not covered
	root.process_mode = Node.PROCESS_MODE_DISABLED if covered else Node.PROCESS_MODE_INHERIT
	if announce:
		chunk_covered.emit(id, covered)


func _finish_failed(id: String, message: String) -> void:
	_in_flight -= 1
	# Kept as "loaded" with no scene, so a broken chunk is not fetched again
	# four times a second. It is retried once the viewer has gone past its
	# free radius and comes back.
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
