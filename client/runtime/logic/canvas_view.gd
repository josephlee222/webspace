class_name CanvasView
extends Node3D
## One build canvas in the scene: its cells as the room has them (`server`, at
## revision `rev`) and as shown here (`canvas`: the room's cells plus this
## visitor's edits it has not answered yet). SpaceCanvases owns it, meshes it
## on worker threads and picks its tier:
##
## - At rest a canvas is one mesh (one draw call), however big.
## - While someone builds on it (an edit in the last ACTIVE_MS), it is one
##   mesh per 8-block region, so an edit remeshes and uploads only the
##   regions it touches. It goes back to one mesh once building stops.
## - Far away it is a coarse copy (2x blocks), further still nothing.
##
## The room's rule (docs/logic.md "Canvases"): a batch applies when its
## rev is newer than ours, whole cells when theirs is at least ours. A
## batch answering our own edits (by = us) ends our predictions up to its
## seq: those it holds are now the room's, the others were refused and go
## back to the room's cells.

enum Tier { FULL, COARSE, HIDDEN }

## Building on it in the last ACTIVE_MS keeps it in regions.
const ACTIVE_MS := 3000

## How the room sees the canvas, and this visitor's place in it.
var canvas_name := ""
var def: Dictionary
var canvas := WebspaceCanvas.new()
var rev := -1
var server := PackedByteArray()
var can_build := false
var mine := false
var ghost := ""
var label_text := ""
var owner_id := ""
## Built by someone this visitor blocked: nothing shows but a note.
var hidden_build := false
var tier := Tier.FULL
## Edits sent and shown here before the room answers: [{seq, edits}].
var pending: Array[Dictionary] = []
## Region ids to mesh again (while drawn by region).
var dirty := {}
## The whole-canvas mesh is out of date.
var whole_dirty := true
var coarse_dirty := true
## When someone last built on it (Time.get_ticks_msec()).
var built_ms := -ACTIVE_MS
## Counts changes to the cells: a whole mesh made from older cells is dropped.
var version := 0

var _regions: Array[MeshInstance3D] = []
var _region_tris := PackedInt32Array()
## Going from the whole mesh to regions: it stays until they are all in.
var _swapping := false
var _whole: MeshInstance3D
var _whole_tris := 0
var _coarse: MeshInstance3D
var _coarse_tris := 0
var _label: Label3D


## `material` draws it: its mesh colours are stored as that material reads them
## (VertexColours).
func setup(name_: String, d: Dictionary, material: Material) -> void:
	canvas_name = name_
	name = "Canvas_%s" % name_
	def = d
	position = d.at
	basis = Basis(Vector3.UP, deg_to_rad(float(d.yaw)))
	var lit := material as StandardMaterial3D
	canvas.set_palette(d.palette, lit != null and lit.vertex_color_is_srgb)
	_resize(d.size)


## Box in the canvas's own space (metres).
func local_box() -> AABB:
	return AABB(Vector3.ZERO, Vector3(def.size) * float(def.voxel))


## Box in the world.
func world_box() -> AABB:
	return global_transform * local_box()


## Someone built on it lately: it is drawn by region.
func active() -> bool:
	return Time.get_ticks_msec() - built_ms < ACTIVE_MS


## Drawn one mesh per region (or about to be).
func by_region() -> bool:
	return _swapping or _has_regions() or not dirty.is_empty()


## Triangles drawn in the full tier.
func full_triangles() -> int:
	if _whole and _whole.mesh and not by_region():
		return _whole_tris
	var n := 0
	for t in _region_tris:
		n += t
	return maxi(n, _whole_tris if _swapping else 0)


func coarse_triangles() -> int:
	return _coarse_tris


## The room's word on this canvas (a "logic" event's canvases entry).
func apply_state(st: Dictionary) -> void:
	can_build = bool(st.get("can_build", can_build))
	mine = bool(st.get("mine", mine))
	ghost = String(st.get("ghost", ghost))
	owner_id = String(st.get("owner", owner_id))
	_set_label(String(st.get("label", label_text)))
	var r := int(st.get("rev", rev))
	var size: Variant = st.get("size")
	if size is Vector3i and size != canvas.get_size() and st.has("cells"):
		_resize(size)  # the room's size wins (a space update changed it)
		rev = -1
	if st.has("cells") and r >= rev:
		var cells: PackedByteArray = st.cells
		if cells.size() == server.size():
			server = cells.duplicate()  # ours to change (packed arrays pass by reference)
			rev = r
			canvas.set_cells(cells)
			for p in pending:
				canvas.apply_edits(p.edits)
			_replaced()


## A LogicCanvasBatch of the room's "canvas_edits" event; `me` is this
## visitor's id in the room.
func apply_batch(b: Dictionary, me: int) -> void:
	var edits: PackedByteArray = b.get("edits", PackedByteArray())
	var newer := int(b.get("rev", 0)) > rev
	var fix := PackedByteArray()
	if newer:
		rev = int(b.rev)
		for i in range(0, edits.size() - 2, 3):
			var at := edits.decode_u16(i)
			if at < server.size():
				server[at] = edits[i + 2]
		fix.append_array(edits)
	if me != 0 and int(b.get("by", 0)) == me:
		var seq := int(b.get("seq", 0))
		while not pending.is_empty() and int(pending[0].seq) <= seq:
			# Answered: the room's cells now say what became of each edit.
			var done: PackedByteArray = pending.pop_front().edits
			for i in range(0, done.size() - 2, 3):
				var at := done.decode_u16(i)
				if at < server.size():
					fix.append_array(PackedByteArray([done[i], done[i + 1], server[at]]))
	if fix.is_empty():
		return
	for p in pending:
		fix.append_array(p.edits)  # still ours until the room answers
	_built(canvas.apply_edits(fix))


## Shows edits this visitor just sent (seq) before the room answers.
func predict(edits: PackedByteArray, seq: int) -> void:
	pending.append({seq = seq, edits = edits})
	_built(canvas.apply_edits(edits))


## Shows a canvas's starting blocks (a WebspaceCanvas from its .vox).
func show_initial(blocks: WebspaceCanvas) -> void:
	canvas.paste(blocks)
	server = canvas.get_cells()
	_replaced()


## Region meshes are all in after a swap: they replace the whole mesh.
func finish_regions() -> void:
	if _swapping and dirty.is_empty():
		_swapping = false
		if _whole:
			_whole.mesh = null
			_whole_tris = 0
		_show()


## Puts a region's mesh in (main thread): `arrays` from mesh_region, [] for none.
func set_region(id: int, arrays: Array, material: Material) -> void:
	if id < 0 or id >= _regions.size():
		return
	var mi := _regions[id]
	_region_tris[id] = 0
	if arrays.is_empty():
		if mi:
			mi.free()
			_regions[id] = null
		return
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "Region%d" % id
		add_child(mi)
		_regions[id] = mi
	var mesh := mi.mesh as ArrayMesh
	if mesh == null:
		mesh = ArrayMesh.new()
		mi.mesh = mesh
	mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	_region_tris[id] = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	mi.visible = _drawn(Tier.FULL) and not _swapping


## Puts the whole-canvas mesh in; region meshes go.
func set_whole(arrays: Array, material: Material) -> void:
	whole_dirty = false
	if _whole == null:
		_whole = MeshInstance3D.new()
		_whole.name = "Whole"
		add_child(_whole)
	_whole_tris = 0
	_whole.mesh = null
	if not arrays.is_empty():
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		_whole.mesh = mesh
		_whole_tris = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_swapping = false
	dirty.clear()
	for id in _regions.size():
		if _regions[id]:
			_regions[id].free()
			_regions[id] = null
		_region_tris[id] = 0
	_show()


func set_coarse(arrays: Array, material: Material) -> void:
	coarse_dirty = false
	if _coarse == null:
		_coarse = MeshInstance3D.new()
		_coarse.name = "Coarse"
		_coarse.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_coarse)
	_coarse_tris = 0
	_coarse.mesh = null
	if not arrays.is_empty():
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		_coarse.mesh = mesh
		_coarse_tris = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_show()


func set_tier(t: Tier) -> void:
	if t != tier:
		tier = t
		_show()


func set_hidden_build(on: bool) -> void:
	if on != hidden_build:
		hidden_build = on
		_set_label(label_text)
		_show()


## Keeps the label readable near and far (WorldText).
func fit_label(cam: Camera3D) -> void:
	if _label and _label.visible and cam:
		WorldText.fit(_label, _label.font_size * _label.pixel_size, cam)


## The cell index of (x, y, z), -1 outside.
func index_of(cell: Vector3i) -> int:
	return canvas.get_index(cell)


func _resize(size: Vector3i) -> void:
	canvas.resize(size)
	server = canvas.get_cells()
	pending.clear()
	for mi in _regions:
		if mi:
			mi.free()
	var r := canvas.get_regions()
	_regions.clear()
	_regions.resize(r.x * r.y * r.z)
	_region_tris = PackedInt32Array()
	_region_tris.resize(_regions.size())
	_swapping = false
	dirty.clear()
	_replaced()


## Every cell may have changed (whole cells from the room, a new size).
func _replaced() -> void:
	version += 1
	whole_dirty = true
	coarse_dirty = true
	if by_region():
		_all_regions()


## Edits changed these regions: someone is building.
func _built(touched: PackedInt32Array) -> void:
	if touched.is_empty():
		return
	built_ms = Time.get_ticks_msec()
	version += 1
	whole_dirty = true
	coarse_dirty = true
	if not by_region() and _whole and _whole.mesh:
		_swapping = true  # the whole mesh stays until every region is in
		_all_regions()
	for id in touched:
		dirty[id] = true


func _all_regions() -> void:
	for id in _regions.size():
		dirty[id] = true


func _has_regions() -> bool:
	for mi in _regions:
		if mi:
			return true
	return false


func _drawn(t: Tier) -> bool:
	return tier == t and not hidden_build


func _show() -> void:
	for mi in _regions:
		if mi:
			mi.visible = _drawn(Tier.FULL) and not _swapping
	if _whole:
		_whole.visible = _drawn(Tier.FULL)
	if _coarse:
		_coarse.visible = _drawn(Tier.COARSE)


func _set_label(text: String) -> void:
	label_text = text
	var shown := tr("Hidden build") if hidden_build else text
	if shown == "":
		if _label:
			_label.visible = false
		return
	if _label == null:
		_label = Label3D.new()
		_label.name = "Label"
		_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_label.font_size = 40
		_label.pixel_size = 0.004
		_label.outline_size = 10
		_label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_label)
	var box := local_box()
	_label.position = Vector3(box.size.x * 0.5, box.size.y + 0.3, box.size.z * 0.5)
	_label.text = shown
	_label.visible = true
