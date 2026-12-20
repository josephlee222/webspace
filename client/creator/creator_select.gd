class_name CreatorSelect
extends RefCounted
## The Select tool's cubes and the Stamps tool (0.4.0 M23-C,
## docs/creating.md), on the current layer of a CreatorEdit's world.
##
## - Select: drag across an area to select every cube of the layer in it
##   (as high as the layer's cubes go); drag the selection to move it, turn
##   it in quarter turns, raise or lower it, copy, paste, delete, or save it
##   as a stamp. Each change is one undo step.
## - Stamps: the chosen stamp (CreatorStamps), fitted to the layer, stands
##   with its bottom middle on the cell under the pointer; a tap writes it.
##
## No nodes: tests drive it with rays alone, like CreatorEdit.

var edit: CreatorEdit
## The selection: {} or {a: Vector3i, b: Vector3i} (cells, inclusive).
var box := {}
## Cubes copied: {} or {size, cells, palette, voxel, kinds, used}.
var clipboard := {}
## A drag: "" none, "area" selecting, "move" moving the selection.
var dragging := ""
## The chosen stamp, its quarter turns and its cubes fitted to the layer.
var stamp := {}
var stamp_turns := 0
var _drag_start := Vector3i.ZERO
var _drag_plane := 0.0
var _moved := Vector3i.ZERO
## The last paste or stamp added colours to the layer (its entry may have
## new glow or water colours too).
var palette_changed := false


func _init(e: CreatorEdit) -> void:
	edit = e


func clear() -> void:
	box = {}
	dragging = ""


func has_selection() -> bool:
	return not box.is_empty()


## The selection's box in metres, or null.
func area() -> Variant:
	return edit.span_box(box.a, box.b) if has_selection() else null


func size() -> Vector3i:
	return ((box.a as Vector3i) - (box.b as Vector3i)).abs() + Vector3i.ONE if has_selection() else Vector3i.ZERO


## Whether the ray passes through the selection.
func over(origin: Vector3, dir: Vector3) -> bool:
	return has_selection() and (area() as AABB).intersects_ray(origin, dir) != null


# --- selecting and moving -------------------------------------------------------

## A drag starts on `t` (a CreatorEdit.target) with the ray: moves the
## selection when the ray is on it, else starts a new area.
func begin(t: Dictionary, origin: Vector3, dir: Vector3) -> bool:
	if not edit.can_edit():
		return false
	if over(origin, dir):
		dragging = "move"
		var lo: Vector3i = (box.a as Vector3i).min(box.b)
		_drag_plane = edit.world.layer_origin(edit.layer).y + float(lo.y) * edit.world.layer_voxel(edit.layer)
		var c: Variant = _on_plane(origin, dir)
		_drag_start = c if c != null else lo
		_moved = Vector3i.ZERO
		edit.world.begin_step()
		return true
	if t.is_empty():
		return false
	dragging = "area"
	var c: Vector3i = t.hit if not t.on_grid else t.cell
	_drag_plane = edit.world.layer_origin(edit.layer).y + (float(c.y) + 0.5) * edit.world.layer_voxel(edit.layer)
	_drag_start = c
	box = _columns(c, c)
	return true


func drag(origin: Vector3, dir: Vector3) -> int:
	var c: Variant = _on_plane(origin, dir)
	if c == null:
		return 0
	if dragging == "area":
		box = _columns(_drag_start, c)
		return 0
	if dragging == "move":
		var want := Vector3i((c as Vector3i).x - _drag_start.x, 0, (c as Vector3i).z - _drag_start.z)
		var step := want - _moved
		if step == Vector3i.ZERO:
			return 0
		var n := edit.world.move(edit.layer, box.a, box.b, step, 0, false)
		if n >= 0:
			_moved = want
			box = {a = (box.a as Vector3i) + step, b = (box.b as Vector3i) + step}
		return n
	return 0


## The drag ended: true when it made a world step (a move).
func end() -> bool:
	var was := dragging
	dragging = ""
	if was == "move":
		edit.world.end_step()
		return _moved != Vector3i.ZERO
	return false


## Moves the selection by `by` cells (arrows, raise and lower). Cubes moved.
func nudge(by: Vector3i) -> int:
	if not has_selection() or not edit.can_edit():
		return 0
	var n := edit.world.move(edit.layer, box.a, box.b, by, 0, false)
	if n >= 0:
		box = {a = (box.a as Vector3i) + by, b = (box.b as Vector3i) + by}
	return n


## A quarter turn clockwise about the selection's middle. Cubes moved.
func turn() -> int:
	if not has_selection() or not edit.can_edit():
		return 0
	var lo: Vector3i = (box.a as Vector3i).min(box.b)
	var s := size()
	var turned := Vector3i(s.z, s.y, s.x)
	var to := lo + Vector3i((s.x - turned.x) / 2, 0, (s.z - turned.z) / 2)
	var n := edit.world.move(edit.layer, box.a, box.b, to - lo, 1, false)
	if n >= 0:
		box = {a = to, b = to + turned - Vector3i.ONE}
	return n


func delete() -> int:
	if not has_selection() or not edit.can_edit():
		return 0
	return edit.world.box(edit.layer, box.a, box.b, 0, 0, false)


## Copies the selection with its colours. False when it holds no cubes.
func copy(layer_entry: Dictionary) -> bool:
	if not has_selection():
		return false
	var c: Dictionary = edit.world.copy(edit.layer, box.a, box.b)
	if c.is_empty() or CreatorStamps.used_colours(c.cells).is_empty():
		return false
	var kinds := {}
	var used := CreatorStamps.used_colours(c.cells)
	for i in used:
		var k := CreatorPalette.kind_of(layer_entry, i)
		if k != CreatorPalette.Kind.SOLID:
			kinds[str(i)] = CreatorPalette.KEYS[k]
	clipboard = {size = c.size, cells = c.cells, palette = edit.world.get_palette(edit.layer),
		voxel = edit.world.layer_voxel(edit.layer), kinds = kinds, used = used}
	return true


## Pastes the clipboard with its low corner's middle at cell `at` (the
## layer's colours and cube size); the pasted cubes become the selection.
func paste(at: Vector3i, layer_entry: Dictionary) -> int:
	if clipboard.is_empty() or not edit.can_edit():
		return 0
	return _write(clipboard, 0, at, layer_entry, true)


## Saves the selection as a stamp called `title` in `stamps`: "" or why not.
func save_stamp(stamps: CreatorStamps, title: String, layer_entry: Dictionary) -> String:
	if not has_selection():
		return tr("Select some cubes first.")
	var s := size()
	if maxi(s.x, maxi(s.y, s.z)) > CreatorStamps.SAVE_MAX_SIDE:
		return tr("A stamp is at most %d cubes a side.") % CreatorStamps.SAVE_MAX_SIDE
	var copied: Dictionary = edit.world.copy(edit.layer, box.a, box.b)
	if copied.is_empty() or CreatorStamps.used_colours(copied.cells).is_empty():
		return tr("The selection has no cubes.")
	if stamps.save(title, copied, edit.world, edit.layer, layer_entry) == "":
		return tr("Couldn't save the stamp.")
	return ""


# --- stamps ------------------------------------------------------------------

## Picks the stamp to write (a CreatorStamps.stamp()).
func set_stamp(s: Dictionary) -> void:
	stamp = s
	stamp_turns = 0


func turn_stamp() -> void:
	stamp_turns = (stamp_turns + 1) % 4


## Where the stamp would go for target `t`, metres, or null.
func stamp_area(t: Dictionary) -> Variant:
	if stamp.is_empty() or t.is_empty():
		return null
	var s := scaled_size(stamp)
	if s == Vector3i.ZERO:
		return null
	if stamp_turns % 2 == 1:
		s = Vector3i(s.z, s.y, s.x)
	var lo := _low_corner(t.cell, s)
	return edit.span_box(lo, lo + s - Vector3i.ONE)


## Writes the stamp at target `t`. Cubes written, or -1.
func place_stamp(t: Dictionary, layer_entry: Dictionary) -> int:
	if stamp.is_empty() or t.is_empty() or not edit.can_edit():
		return 0
	return _write(stamp, stamp_turns, t.cell, layer_entry, false)


func _write(s: Dictionary, turns: int, at: Vector3i, layer_entry: Dictionary, select: bool) -> int:
	var f := CreatorStamps.fit(s, edit.world, edit.layer, layer_entry)
	palette_changed = bool(f.get("palette_changed", false))
	if f.is_empty():
		return -1
	var size: Vector3i = f.size
	if turns % 2 == 1:
		size = Vector3i(size.z, size.y, size.x)
	var lo := _low_corner(at, size)
	var n := edit.world.paste(edit.layer, f, lo, turns, false, 0)
	if n > 0 and select:
		box = {a = lo, b = lo + size - Vector3i.ONE}
	return n


## The stamp's size in the layer's cubes.
func scaled_size(s: Dictionary) -> Vector3i:
	var size: Vector3i = s.get("size", Vector3i.ZERO)
	var ratio := float(s.get("voxel", 0.25)) / edit.world.layer_voxel(edit.layer)
	if ratio >= 1.0:
		return size * roundi(ratio)
	var down := roundi(1.0 / ratio)
	return Vector3i(ceili(size.x / float(down)), ceili(size.y / float(down)), ceili(size.z / float(down)))


static func _low_corner(at: Vector3i, size: Vector3i) -> Vector3i:
	return at - Vector3i(size.x / 2, 0, size.z / 2)


## Cells from `a` to `b` across, and as high as the layer's cubes go.
func _columns(a: Vector3i, b: Vector3i) -> Dictionary:
	var e: Dictionary = edit.world.layer_extent(edit.layer)
	var y0 := mini(a.y, b.y)
	var y1 := maxi(a.y, b.y)
	if not e.is_empty():
		y0 = mini(y0, (e.lo as Vector3i).y)
		y1 = maxi(y1, (e.hi as Vector3i).y)
	return {a = Vector3i(mini(a.x, b.x), y0, mini(a.z, b.z)), b = Vector3i(maxi(a.x, b.x), y1, maxi(a.z, b.z))}


func _on_plane(origin: Vector3, dir: Vector3) -> Variant:
	if absf(dir.y) < 1e-5:
		return null
	var t := (_drag_plane - origin.y) / dir.y
	if t <= 0.0 or t > CreatorEdit.REACH_M:
		return null
	return edit.cell_at(origin + dir * t + Vector3.UP * 0.001)
