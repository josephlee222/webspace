class_name SpaceCanvases
extends Node
## The space's build canvases in the app (0.4.0 M20-C, docs/logic.md
## "Canvases"): boxes of small blocks the room keeps and visitors edit.
##
## - Each canvas is a CanvasView under the space's root, meshed on
##   WorkerThreadPool tasks (WebspaceCanvas, the voxel kit's mesher in C++)
##   with the scene's own voxel material, so a build looks like the space
##   around it. At rest it is one mesh (one draw call); while someone
##   builds, one mesh per 8-block region, so an edit remeshes only the
##   regions it touches and shows within two frames.
## - Tiers by distance from the camera: every region within FULL_M, one
##   coarse mesh (2x blocks) to COARSE_M, nothing beyond; and at most
##   BUDGET_TRIS triangles of full meshes, the nearest canvases first.
## - Edits this visitor sends show at once (CanvasView.predict) and are
##   rolled back when the room refuses them.
## - A canvas with a blueprint (its ghost) shows the blocks still to build
##   in blue and the extra ones in red (CanvasGhost cubes, near tier only).
## - Builds by someone this visitor blocked show only "Hidden build".
## - The Build prompt: "canvas:<name>" targets for SpaceLogic, shown when
##   the room lets this visitor build there and someone opens the build
##   view (`open_build`, set by the build view's owner).
##
## SpaceLogic owns it.

## The interact target of a canvas: PREFIX + name.
const PREFIX := "canvas:"
const FULL_M := 24.0
const COARSE_M := 80.0
const BUDGET_TRIS := 120000
const COARSE_FACTOR := 2
const COARSE_MIN_FILLED := 3
const TIER_EVERY := 0.25
const GHOST_EVERY := 0.15
## Mesh tasks running at once.
const MAX_JOBS := 8
## Edits in one Build message (the room's limit).
const MAX_EDITS := 64
## Mesh jobs other than a region's.
const WHOLE := -1
const COARSE := -2
const GHOST_MISSING := Color(0.35, 0.72, 1.0, 0.9)
const GHOST_EXTRA := Color(1.0, 0.32, 0.3, 0.9)
const GHOST_SHADER := preload("res://runtime/logic/canvas_ghost.gdshader")
## The room's limit on a blueprint file.
const BLUEPRINT_MAX_BYTES := 256 * 1024
const BLUEPRINT_PRIORITY := 10

## Results of mesh tasks, handed from worker threads to the main thread.
class Results:
	extends RefCounted
	var _mu := Mutex.new()
	var _done: Array = []

	## Worker thread: one region's (or the coarse copy's) mesh arrays.
	func mesh(c: WebspaceCanvas, view: String, region: int, voxel: float, token: int) -> void:
		var arrays: Array
		if region == SpaceCanvases.WHOLE:
			arrays = c.mesh_whole(voxel)
		elif region == SpaceCanvases.COARSE:
			arrays = c.mesh_coarse(voxel, SpaceCanvases.COARSE_FACTOR, SpaceCanvases.COARSE_MIN_FILLED)
		else:
			arrays = c.mesh_region(region, voxel)
		_mu.lock()
		_done.append([view, region, token, arrays])
		_mu.unlock()

	func take() -> Array:
		_mu.lock()
		var out := _done
		_done = []
		_mu.unlock()
		return out

## Emitted when a canvas's cells changed here (the room's or a prediction).
signal canvas_changed(name: String)

var def: LogicDef
var root: Node3D
var presence: PresenceSync
## SpaceRuntime.fetch_asset / release_asset, url -> absolute url.
var fetch: Callable
var release: Callable
var resolve: Callable = func(url: String) -> String: return url
var origins: Array = []
## Opens the build view for a canvas (M20-D); while unset there is no
## Build prompt.
var open_build: Callable
## Key ids (WebspaceCanvas.key_id) of people this visitor blocked here.
var blocked_ids: Callable = func() -> Dictionary: return {}
## name -> CanvasView
var views := {}
## The voxel material canvases use (the scene's, else a plain one).
var material: Material
## The build view's cursor (show_cursor), made on first use.
var cursor: BuildCursor

var _results := Results.new()
var _jobs: Array = []  # [task id, frame to wait from (urgent) or -1]
## Canvases with edits this visitor just made: their meshes are waited for.
var _urgent := {}
var _tokens := {}  # "view#region" -> newest token
var _inflight := {}  # view -> region and whole mesh tasks running
var _whole_version := {}  # view -> CanvasView.version its whole mesh task started from
var _token := 0
var _seq := 0
var _tier_wait := 0.0
var _ghost_wait := 0.0
var _ghost_dirty := {}
## url -> WebspaceCanvas (the blueprint's cells) or null while loading / failed.
var _blueprints := {}
var _reading := 0
var _gen := 0


func _init() -> void:
	name = "Canvases"


static func key(canvas: String) -> String:
	return PREFIX + canvas


## The canvas a target names, or "".
static func canvas_of(target: String) -> String:
	return target.trim_prefix(PREFIX) if target.begins_with(PREFIX) else ""


func set_def(d: LogicDef) -> void:
	_free_views()
	def = d
	if d == null or not _rooted() or not ClassDB.class_exists("WebspaceCanvas"):
		return
	material = _find_material(root)
	for n: String in d.canvases:
		var v := CanvasView.new()
		v.setup(n, d.canvases[n])
		root.add_child(v)
		views[n] = v
		if String(d.canvases[n].initial) != "":
			_load_initial(n, String(d.canvases[n].initial))
	_tier_wait = 0.0


## A full state is coming: the room sends every canvas again.
func reset() -> void:
	for v: CanvasView in views.values():
		v.pending.clear()
		v.rev = -1


func clear() -> void:
	_gen += 1
	_wait_jobs()
	_free_views()
	def = null
	_blueprints.clear()


## The room's word on canvas `n` (a "logic" event's canvases entry).
func apply(n: String, st: Dictionary) -> void:
	var v: CanvasView = views.get(n)
	if v == null:
		return
	var had_ghost := v.ghost
	v.apply_state(st)
	v.set_hidden_build(_hidden(v.owner_id))
	if v.ghost != had_ghost:
		_ghost_dirty[n] = true
		_load_blueprint(v.ghost)
	_changed(v)


## A "canvas_edits" event of the room.
func apply_edits(e: Dictionary) -> void:
	var me: int = presence.your_id if presence else 0
	for b: Dictionary in e.get("batches", []):
		var v: CanvasView = views.get(String(b.get("canvas", "")))
		if v:
			v.apply_batch(b, me)
			_changed(v)


## Builds on canvas `n`: `cells` (Vector3i) take `colours` (0 erases; one
## colour for all when it has one entry). Sent in messages of 64, shown at
## once. False when the room can't take it (no room, an old server, not
## allowed here, nothing to change).
func build(n: String, cells: Array, colours: PackedByteArray) -> bool:
	var v: CanvasView = views.get(n)
	if v == null or not v.can_build or colours.is_empty() or presence == null or presence.room == null \
			or not presence.room.has_canvases():
		return false
	var indexes := PackedInt32Array()
	var cols := PackedByteArray()
	var top := (def.canvases[n].palette as PackedColorArray).size()
	for i in cells.size():
		var at := v.index_of(cells[i])
		var c: int = colours[i] if colours.size() > 1 else colours[0]
		if at >= 0 and c <= top and v.canvas.get_cell(cells[i]) != c:
			indexes.append(at)
			cols.append(c)
	if indexes.is_empty():
		return false
	for from in range(0, indexes.size(), MAX_EDITS):
		var packed := WebspaceCanvas.pack_edits(indexes.slice(from, from + MAX_EDITS), cols.slice(from, from + MAX_EDITS))
		_seq += 1
		if not presence.room.send_build(n, packed, _seq):
			return from > 0
		v.predict(packed, _seq)
	_changed(v)
	_urgent[n] = true
	_pump()
	return true


## Canvases whose Build prompt shows within reach of `at` (world): [[distance, key]...].
func in_reach(at: Vector3) -> Array:
	var out := []
	if not open_build.is_valid():
		return out
	for n: String in views:
		var v: CanvasView = views[n]
		if not v.can_build or v.hidden_build or String(def.canvases[n].prompt) == "":
			continue
		var d := _distance(v.world_box(), at)
		if d <= float(def.canvases[n].range):
			out.append([d, key(n)])
	return out


func can_press(target: String) -> bool:
	return prompt(target) != ""


func prompt(target: String) -> String:
	var v: CanvasView = views.get(canvas_of(target))
	if v == null or not v.can_build or not open_build.is_valid():
		return ""
	return String(def.canvases[v.canvas_name].prompt)


func position_of(target: String) -> Vector3:
	var v: CanvasView = views.get(canvas_of(target))
	return v.world_box().get_center() if v else Vector3.ZERO


## Opens the build view for a canvas target; false when it can't.
func press(target: String) -> bool:
	if not can_press(target):
		return false
	open_build.call(canvas_of(target))
	return true


## What the build view reads of a canvas (0.4.0 M20-D): its view (or null
## when this visitor may not build there).
func buildable(n: String) -> CanvasView:
	var v: CanvasView = views.get(n)
	return v if v != null and v.can_build and not v.hidden_build else null


## Where a celebration over a canvas bursts (0.4.0 M25.4, VoxelConfetti):
## over canvas `n` when it is shown, else over the nearest canvas within
## `near_m` of `from` that is this visitor's or theirs to build on.
## {at: a block above the box's top centre, colours: its palette, voxel},
## or {} when there is none.
func burst_spot(n: String, from: Vector3, near_m: float) -> Dictionary:
	var v: CanvasView = views.get(n)
	if v == null or not v.is_inside_tree():
		v = null
		var best := near_m
		for c: CanvasView in views.values():
			if (c.mine or c.can_build) and c.is_inside_tree():
				var d := c.world_box().get_center().distance_to(from)
				if d <= best:
					best = d
					v = c
	if v == null:
		return {}
	var box := v.world_box()
	var voxel := float(v.def.voxel)
	return {at = Vector3(box.get_center().x, box.end.y + voxel, box.get_center().z),
		colours = def.canvases[v.canvas_name].palette, voxel = voxel}


## The cell a world ray meets on canvas `n` (CanvasHit as a Dictionary,
## cells in canvas cells; "hit" false for none), the floor of the box
## counting as a face to build on.
func pick(n: String, origin: Vector3, dir: Vector3) -> Dictionary:
	var v: CanvasView = views.get(n)
	if v == null:
		return {hit = false}
	var inv := v.global_transform.affine_inverse()
	var voxel := float(v.def.voxel)
	var o := inv * origin / voxel
	var d := (inv.basis * dir).normalized()
	return v.canvas.pick(o, d, 4096.0)


## Where a ray meets the plane `axis` = `at` of canvas `n` (in cells), or
## null when it runs along the plane or away from it: a drag paints along
## the face it started on.
func on_plane(n: String, origin: Vector3, dir: Vector3, axis: int, at: float) -> Variant:
	var v: CanvasView = views.get(n)
	if v == null:
		return null
	var inv := v.global_transform.affine_inverse()
	var o := inv * origin / float(v.def.voxel)
	var d := (inv.basis * dir).normalized()
	if absf(d[axis]) < 1e-4:
		return null
	var t := (at - o[axis]) / d[axis]
	return o + d * t if t > 0.0 else null


## A cell's box in the world, as a transform of the unit cube centred on 0.
func cell_transform(n: String, cell: Vector3i) -> Transform3D:
	var v: CanvasView = views.get(n)
	if v == null:
		return Transform3D()
	var voxel := float(v.def.voxel)
	var centre := (Vector3(cell) + Vector3.ONE * 0.5) * voxel
	return v.global_transform * Transform3D(Basis.from_scale(Vector3.ONE * voxel), centre)


## Shows the build cursor on `cell` of canvas `n`: a block of palette
## colour `colour` to place, or (erase) the box round a block to take away.
func show_cursor(n: String, cell: Vector3i, colour: int, erase: bool) -> void:
	var v: CanvasView = views.get(n)
	if v == null or root == null:
		hide_cursor()
		return
	if not is_instance_valid(cursor):
		cursor = BuildCursor.new()
	if cursor.get_parent() != root:
		if cursor.get_parent():
			cursor.get_parent().remove_child(cursor)
		root.add_child(cursor)
	var palette: PackedColorArray = def.canvases[n].palette
	var c := palette[colour - 1] if colour >= 1 and colour <= palette.size() else Color.WHITE
	cursor.show_at(cell_transform(n, cell), c, erase)


func hide_cursor() -> void:
	if is_instance_valid(cursor):
		cursor.visible = false


## Blocks changed (BlockList.changed): hide or show builds again.
func refresh_hidden() -> void:
	for v: CanvasView in views.values():
		v.set_hidden_build(_hidden(v.owner_id))


## True while files load or mesh tasks run or wait.
func busy() -> bool:
	if not _jobs.is_empty() or _reading > 0:
		return true
	for v: CanvasView in views.values():
		if v.hidden_build:
			continue
		if (v.tier == CanvasView.Tier.FULL and (not v.dirty.is_empty() or (v.whole_dirty and not v.active()))) \
				or (v.tier == CanvasView.Tier.COARSE and v.coarse_dirty):
			return true
	return false


## Triangles drawn now (full and coarse tiers), for the budget test.
func triangles() -> int:
	var n := 0
	for v: CanvasView in views.values():
		if v.hidden_build:
			continue
		if v.tier == CanvasView.Tier.FULL:
			n += v.full_triangles()
		elif v.tier == CanvasView.Tier.COARSE:
			n += v.coarse_triangles()
	return n


func _process(delta: float) -> void:
	if views.is_empty():
		return
	if _collect():
		_tier_wait = 0.0  # new sizes: check the budget again
	_tier_wait -= delta
	if _tier_wait <= 0.0:
		_tier_wait = TIER_EVERY
		_tiers()
	_pump()
	_ghost_wait -= delta
	if _ghost_wait <= 0.0 and not _ghost_dirty.is_empty():
		_ghost_wait = GHOST_EVERY
		for n: String in _ghost_dirty.keys():
			_show_ghost(n)
		_ghost_dirty.clear()


func _exit_tree() -> void:
	_wait_jobs()


## Takes finished meshes (true when any came in). A task for this
## visitor's own edit started a frame ago is waited for, so the edit shows
## within two frames; others (a canvas coming into view) arrive when done.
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
		if r[1] != COARSE:
			_inflight[r[0]] = int(_inflight.get(r[0], 1)) - 1
		var v: CanvasView = views.get(r[0])
		if v == null or _tokens.get("%s#%d" % [r[0], r[1]], -1) != r[2]:
			continue  # a newer mesh is coming, or the canvas went
		if r[1] == COARSE:
			v.set_coarse(r[3], material)
		elif r[1] == WHOLE:
			if _whole_version.get(r[0], -1) == v.version:
				v.set_whole(r[3], material)  # else the cells changed meanwhile: it is made again
		else:
			v.set_region(r[1], r[3], material)
	return not got.is_empty()


## Starts mesh tasks: dirty regions of canvases someone builds on, one
## whole mesh for canvases at rest, coarse copies far away.
func _pump() -> void:
	for n: String in views:
		var v: CanvasView = views[n]
		if v.hidden_build:
			continue
		var running := int(_inflight.get(n, 0))
		if v.tier == CanvasView.Tier.FULL:
			if v.by_region():
				var urgent: bool = _urgent.has(n)
				for id: int in v.dirty.keys():
					if _jobs.size() >= MAX_JOBS and not urgent:
						return
					v.dirty.erase(id)
					_start(v, id, urgent)
					running += 1
				_urgent.erase(n)
				if running == 0:
					v.finish_regions()
			if v.whole_dirty and running == 0 and not v.active():
				if _jobs.size() >= MAX_JOBS:
					return
				_whole_version[n] = v.version
				_start(v, WHOLE)  # at rest again: back to one mesh
		elif v.tier == CanvasView.Tier.COARSE and v.coarse_dirty:
			if _jobs.size() >= MAX_JOBS:
				return
			v.coarse_dirty = false
			_start(v, COARSE)


func _start(v: CanvasView, region: int, urgent := false) -> void:
	if region != COARSE:
		_inflight[v.canvas_name] = int(_inflight.get(v.canvas_name, 0)) + 1
	_token += 1
	_tokens["%s#%d" % [v.canvas_name, region]] = _token
	var task := _results.mesh.bind(v.canvas, v.canvas_name, region, float(v.def.voxel), _token)
	_jobs.append([WorkerThreadPool.add_task(task, urgent, "Canvas mesh"),
		Engine.get_process_frames() if urgent else -1])


## Picks each canvas's tier from its distance to the camera, keeping the
## full meshes under BUDGET_TRIS (the nearest canvases first).
func _tiers() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var order: Array = []
	for v: CanvasView in views.values():
		var d := _distance(v.world_box(), cam.global_position) if cam else 0.0
		order.append([d, v])
		if v.label_text != "" or v.hidden_build:
			v.fit_label(cam)
	order.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var used := 0
	for o: Array in order:
		var v: CanvasView = o[1]
		var t := CanvasView.Tier.HIDDEN
		if o[0] <= FULL_M and used + v.full_triangles() <= BUDGET_TRIS:
			t = CanvasView.Tier.FULL
			used += v.full_triangles()
		elif o[0] <= COARSE_M:
			t = CanvasView.Tier.COARSE
		if t != v.tier:
			v.set_tier(t)
			_ghost_dirty[v.canvas_name] = true


func _changed(v: CanvasView) -> void:
	if v.ghost != "":
		_ghost_dirty[v.canvas_name] = true
	canvas_changed.emit(v.canvas_name)


func _hidden(owner_id: String) -> bool:
	return owner_id != "" and blocked_ids.is_valid() and (blocked_ids.call() as Dictionary).has(owner_id)


func _show_ghost(n: String) -> void:
	var v: CanvasView = views.get(n)
	if v == null:
		return
	var mmi := v.get_node_or_null(^"Ghost") as MultiMeshInstance3D
	var bp: Variant = _blueprints.get(resolve.call(v.ghost)) if v.ghost != "" else null
	var show: bool = bp != null and v.tier == CanvasView.Tier.FULL and not v.hidden_build
	if not show:
		if mmi:
			mmi.visible = false
		return
	if mmi == null:
		mmi = MultiMeshInstance3D.new()
		mmi.name = "Ghost"
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		var m := ShaderMaterial.new()
		m.shader = GHOST_SHADER
		box.material = m
		mm.mesh = box
		mmi.multimesh = mm
		v.add_child(mmi)
	var buf := v.canvas.ghost_buffer(bp, float(v.def.voxel), GHOST_MISSING, GHOST_EXTRA)
	mmi.multimesh.instance_count = buf.size() / 16
	if buf.size() > 0:
		mmi.multimesh.buffer = buf
	mmi.visible = buf.size() > 0


## A canvas's starting blocks (its `initial` .vox), shown until the room
## sends its cells: offline, on an old server, in pictures.
func _load_initial(n: String, ref: String) -> void:
	var c: Variant = await _read_vox(ref)
	var v: CanvasView = views.get(n)
	if c != null and v != null and v.rev < 0:
		v.show_initial(c)
		_changed(v)


## A .vox of the space as canvas cells (WebspaceCanvas), or null.
func _read_vox(ref: String) -> Variant:
	var url: String = resolve.call(ref) if ref != "" else ""
	if url == "" or not fetch.is_valid():
		return null
	var gen := _gen
	_reading += 1
	var got: Dictionary = await fetch.call(url, "", 0, BLUEPRINT_PRIORITY, origins, BLUEPRINT_MAX_BYTES)
	_reading -= 1
	if not got.get("ok", false):
		return null
	var r := WebspaceCanvas.read_blueprint(FileAccess.get_file_as_bytes(String(got.path)))
	if release.is_valid():
		release.call(got.pin)
	if gen != _gen:
		return null
	if not r.ok:
		print("webspace: canvas file %s: %s" % [ref, r.error])
		return null
	var c := WebspaceCanvas.new()
	c.resize(r.size)
	c.set_cells(r.cells)
	return c


func _load_blueprint(ref: String) -> void:
	var url: String = resolve.call(ref) if ref != "" else ""
	if url == "" or _blueprints.has(url) or not fetch.is_valid():
		return
	_blueprints[url] = null
	var gen := _gen
	var c: Variant = await _read_vox(ref)
	if gen != _gen:
		return
	_blueprints[url] = c
	for n: String in views:
		if resolve.call(String(views[n].ghost)) == url:
			_ghost_dirty[n] = true


## The scene's voxel material (a glTF material named "voxel" or "*_voxel"
## with vertex colours), else a plain one like it.
static func _find_material(scene: Node) -> Material:
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s) as StandardMaterial3D
			if m and m.vertex_color_use_as_albedo and (m.resource_name == "voxel" or m.resource_name.ends_with("_voxel")):
				return m
	var plain := StandardMaterial3D.new()
	plain.resource_name = "canvas_voxel"
	plain.vertex_color_use_as_albedo = true
	plain.roughness = 0.92
	plain.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	return plain


## Distance from `p` to the box (0 inside).
static func _distance(box: AABB, p: Vector3) -> float:
	return p.distance_to(p.clamp(box.position, box.end))


func _rooted() -> bool:
	return root != null and is_instance_valid(root) and root.is_inside_tree()


func _wait_jobs() -> void:
	for j: Array in _jobs:
		WorkerThreadPool.wait_for_task_completion(j[0])
	_jobs.clear()
	_results.take()
	_tokens.clear()
	_inflight.clear()
	_whole_version.clear()


func _free_views() -> void:
	if is_instance_valid(cursor):
		cursor.queue_free()
	cursor = null
	for v: CanvasView in views.values():
		if is_instance_valid(v):
			v.queue_free()
	views.clear()
	_ghost_dirty.clear()
