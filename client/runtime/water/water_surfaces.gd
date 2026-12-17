class_name WaterSurfaces
extends RefCounted
## Where a space's water is (v0.2 M8.9): the upward-facing rectangles
## WsMaterialExtension records at import, in a grid for quick lookups.
##
##     var w := WaterSurfaces.new()
##     w.add(space_root)                 # and each streamed chunk
##     var i := w.surface_at(feet)       # -1 when not in water
##     var depth := w.height(i) - feet.y

## Grid cell size, metres.
const CELL := 4.0
## A surface counts from this far below the point (standing on the bed of
## a shallow pool puts the feet a hair under it, never above).
const BELOW := 0.05
## ...up to this far above it (water higher up is another pool).
const ABOVE := 6.0

var rects := PackedFloat32Array()
var _grid := {}  # Vector2i -> Array of rect numbers
var _owners := {}  # instance id of a root -> [first rect, count]


func count() -> int:
	return rects.size() / WsMaterialExtension.RECT_STRIDE


func is_empty() -> bool:
	return rects.is_empty()


## Adds the water of a loaded scene root (its meta from the importer),
## moved by where the root sits now. False when it has none (or was added).
func add(root: Node3D) -> bool:
	var data: PackedFloat32Array = root.get_meta(WsMaterialExtension.META, PackedFloat32Array())
	if data.is_empty() or _owners.has(root.get_instance_id()):
		return false
	var xf := root.global_transform if root.is_inside_tree() else root.transform
	var first := count()
	var s := WsMaterialExtension.RECT_STRIDE
	for i in range(0, data.size(), s):
		var a := xf * Vector3(data[i], data[i + 4], data[i + 1])
		var b := xf * Vector3(data[i + 2], data[i + 4], data[i + 3])
		rects.append_array([minf(a.x, b.x), minf(a.z, b.z), maxf(a.x, b.x), maxf(a.z, b.z), maxf(a.y, b.y),
				data[i + 5], data[i + 6], data[i + 7]])
		_index(count() - 1)
	_owners[root.get_instance_id()] = [first, count() - first]
	return true


## Drops a root's water (a chunk was unloaded). Rebuilds the grid; chunks
## come and go rarely.
func remove(root: Node3D) -> void:
	var id := root.get_instance_id()
	if not _owners.has(id):
		return
	var span: Array = _owners[id]
	var s := WsMaterialExtension.RECT_STRIDE
	var keep := rects.slice(0, span[0] * s)
	keep.append_array(rects.slice((span[0] + span[1]) * s))
	_owners.erase(id)
	for k in _owners:
		if _owners[k][0] > span[0]:
			_owners[k][0] -= span[1]
	rects = keep
	_grid.clear()
	for i in count():
		_index(i)


func clear() -> void:
	rects = PackedFloat32Array()
	_grid.clear()
	_owners.clear()


## The rectangle of the water `point` is in: the lowest surface above it
## (within ABOVE), or -1.
func surface_at(point: Vector3) -> int:
	var cell := Vector2i(floori(point.x / CELL), floori(point.z / CELL))
	if not _grid.has(cell):
		return -1
	var best := -1
	var best_y := INF
	var s := WsMaterialExtension.RECT_STRIDE
	for r in _grid[cell]:
		var i: int = r * s
		if point.x < rects[i] or point.z < rects[i + 1] or point.x > rects[i + 2] or point.z > rects[i + 3]:
			continue
		var y := rects[i + 4]
		if y >= point.y - BELOW and y - point.y <= ABOVE and y < best_y:
			best = r
			best_y = y
	return best


func height(rect: int) -> float:
	return rects[rect * WsMaterialExtension.RECT_STRIDE + 4]


func color(rect: int) -> Color:
	var i := rect * WsMaterialExtension.RECT_STRIDE
	return Color(rects[i + 5], rects[i + 6], rects[i + 7])


func _index(r: int) -> void:
	var i := r * WsMaterialExtension.RECT_STRIDE
	for cx in range(floori(rects[i] / CELL), floori(rects[i + 2] / CELL) + 1):
		for cz in range(floori(rects[i + 1] / CELL), floori(rects[i + 3] / CELL) + 1):
			var cell := Vector2i(cx, cz)
			_grid.get_or_add(cell, []).append(r)
