class_name CreatorEdit
extends RefCounted
## The editor's block tools (0.4.0 M23-B, docs/creating.md): what a tap or
## a drag with the current tool does to a WebspaceVoxelWorld. The screen's
## model hands it rays (origin, direction in metres) from the pointer; this
## finds the cube or grid cell under them, previews the shape, and writes it
## as one undo step. No nodes: tests drive it with rays alone.
##
## - Place: a cube on the face under the pointer (or on the grid plane);
##   a drag paints along that face's plane.
## - Box: drag corner to corner on a plane; the box then waits with its
##   corners as handles (resize, raise) until commit() or cancel().
## - Line and Sphere: drag from start to end (the sphere's radius).
## - Fill: floods the flat area under the pointer (air beside a face, or
##   cubes of one colour when erasing or painting).
## - Extrude: drag a face out or in, whole cubes along its normal.
## - Erase: the same shapes, removing. Paint recolours (brush or replace a
##   colour across the layer). Pick takes a cube's colour.

enum Shape { PLACE, BOX, LINE, SPHERE, FILL, EXTRUDE }
enum Paint { BRUSH, REPLACE }
## Pending box handles: the far corner (moves on the box's plane) and the
## top (moves up and down).
enum Handle { NONE = -1, CORNER = 0, TOP = 1 }

## How far rays look, metres.
const REACH_M := 400.0
## A handle is grabbed within this many pixels.
const HANDLE_GRAB_PX := 28.0
## Spheres bigger than this many cubes are refused before they reach C++.
const MAX_RADIUS := 64

var world: WebspaceVoxelWorld
var grid: CreatorGrid
var layer := 0
## 1-based colour placed or painted.
var colour := 1
var shape := Shape.PLACE
var erase := false
## The pipette: the next tap takes a colour.
var picking := false
var painting := false
var paint := Paint.BRUSH
## Layers the pointer can hit when placing (visible ones).
var visible_layers := PackedInt32Array()
## Layers no tool writes to.
var locked := {}

## The stroke being drawn: {} when none, else {start: Vector3i, at:
## Vector3i, axis, plane: int, normal: Vector3i, last: Vector3i}.
var stroke := {}
## A box drawn and waiting: {} or {a: Vector3i, b: Vector3i}.
var pending := {}
var grabbed := Handle.NONE
## What the last edit changed (cubes), or -1 when it was refused.
var last_count := 0


## What the pointer is over for the current tool: {} for nothing, else
## {cell: Vector3i (the cell the tool starts at), hit: Vector3i (the cube
## or grid cell under the pointer), normal: Vector3i, on_grid: bool}.
func target(origin: Vector3, dir: Vector3) -> Dictionary:
	if world == null or layer < 0 or layer >= world.layer_count():
		return {}
	# Erasing, painting, filling and extruding work on the layer's own cubes;
	# placing aims at any visible cube's face.
	var own := erase or painting or shape == Shape.EXTRUDE or shape == Shape.FILL
	var layers := PackedInt32Array([layer]) if own else visible_layers
	var h: Dictionary = world.pick(layers, origin, dir, REACH_M)
	var v := world.layer_voxel(layer)
	if h.get("hit", false):
		var normal: Vector3i = h.normal
		if shape == Shape.FILL and not erase and not painting:
			return {cell = h.cell + normal, hit = h.cell, normal = normal, on_grid = false}  # the air over the face
		if own:
			return {cell = h.cell, hit = h.cell, normal = normal, on_grid = false}
		# Half a cube of the current layer out from the face: the cell beside
		# it, whatever layer (and cube size) the face belongs to.
		var p: Vector3 = origin + dir * float(h.distance) + Vector3(normal) * v * 0.5
		var c := cell_at(p)
		return {cell = c, hit = c - normal, normal = normal, on_grid = false}
	if erase or painting or grid == null:
		return {}
	var g: Variant = grid.hit(origin, dir)
	if g == null:
		return {}
	var on := cell_at((g as Vector3) + Vector3.UP * v * 0.5)
	return {cell = on, hit = on - Vector3i.UP, normal = Vector3i.UP, on_grid = true}


## target() as if the tool were `as_shape`, erasing or painting.
func target_as(origin: Vector3, dir: Vector3, as_shape: Shape, as_erase: bool, as_paint: bool) -> Dictionary:
	var was := [shape, erase, painting]
	shape = as_shape
	erase = as_erase
	painting = as_paint
	var t := target(origin, dir)
	shape = was[0]
	erase = was[1]
	painting = was[2]
	return t


## tap() with the eraser and shape `as_shape`, whatever the tool.
func erase_tap(t: Dictionary, as_shape: Shape) -> int:
	var was := [shape, erase, painting]
	shape = as_shape
	erase = true
	painting = false
	var n := tap(t)
	shape = was[0]
	erase = was[1]
	painting = was[2]
	return n


## The current layer's cell holding the point `p` (metres).
func cell_at(p: Vector3) -> Vector3i:
	var v := world.layer_voxel(layer)
	var q := (p - world.layer_origin(layer)) / v
	return Vector3i(floori(q.x), floori(q.y), floori(q.z))


## A cell's box in metres.
func cell_box(c: Vector3i) -> AABB:
	var v := world.layer_voxel(layer)
	return AABB(world.layer_origin(layer) + Vector3(c) * v, Vector3.ONE * v)


## The box spanning cells `a` and `b` (inclusive), metres.
func span_box(a: Vector3i, b: Vector3i) -> AABB:
	return cell_box(a.min(b)).merge(cell_box(a.max(b)))


func can_edit() -> bool:
	return world != null and layer >= 0 and layer < world.layer_count() and not locked.has(layer)


## A tap: the tool's one-shot action at `t` (a target()). Shapes that need
## a drag place a single cube (box, line), or do nothing (sphere: radius 0
## is one cube). The edit's cube count, or -1.
func tap(t: Dictionary) -> int:
	if t.is_empty() or not can_edit():
		return 0
	if painting:
		if paint == Paint.REPLACE:
			return _done(replace_colour(world.get_cell(layer, t.cell)))
		return _done(world.set_cell(layer, t.cell, colour, 2))
	match shape:
		Shape.FILL:
			return _done(world.fill(layer, t.cell, _axis(t.normal), 0 if erase else colour))
		Shape.EXTRUDE:
			return _done(world.extrude(layer, t.cell, t.normal, -1 if erase else 1))
	return _done(world.set_cell(layer, t.cell, 0 if erase else colour, 0 if erase else 1))


## Recolours every cube of `from` in the layer to the current colour.
func replace_colour(from: int) -> int:
	var e: Dictionary = world.layer_extent(layer)
	if from <= 0 or e.is_empty():
		return 0
	return world.replace_colour(layer, e.lo, e.hi, from, colour)


## The colour of the cube under `t` (0 for air).
func colour_at(t: Dictionary) -> int:
	if t.is_empty() or t.on_grid:
		return 0
	return world.get_cell(layer, t.hit)


## A drag starts at `t`. False when there is nothing to draw on.
func begin(t: Dictionary) -> bool:
	stroke = {}
	last_count = 0
	if t.is_empty() or not can_edit():
		return false
	var axis := _axis(t.normal)
	var c: Vector3i = t.cell
	stroke = {start = c, at = c, axis = axis, plane = c[axis], normal = t.normal, last = c, distance = 0}
	if _brushes():
		world.begin_step()
		_brush(c, c)
	return true


## The drag moved: `origin`/`dir` is the pointer's ray. Place and paint
## brush lines as they go; shapes only move their preview.
func drag(origin: Vector3, dir: Vector3) -> void:
	if stroke.is_empty():
		return
	if shape == Shape.EXTRUDE and not painting:
		stroke.distance = _along_normal(origin, dir)
		return
	var c: Variant = _on_stroke_plane(origin, dir)
	if c == null:
		return
	stroke.at = c
	if _brushes() and c != stroke.last:
		_brush(stroke.last, c)
		stroke.last = c


## The drag ended: writes the shape (a box waits as `pending`). The cubes
## changed, or -1.
func end() -> int:
	if stroke.is_empty():
		return 0
	var s := stroke
	stroke = {}
	if _brushes():
		world.end_step()
		return last_count
	var mode := 0 if erase else 1
	var c := 0 if erase else colour
	match shape:
		Shape.BOX:
			pending = {a = s.start, b = s.at}
			return 0
		Shape.LINE:
			return _done(world.line(layer, s.start, s.at, c, mode))
		Shape.SPHERE:
			var r := minf(Vector3(s.at - s.start).length(), MAX_RADIUS)
			return _done(world.sphere(layer, s.start, r, c, mode, false))
		Shape.EXTRUDE:
			if int(s.distance) == 0:
				return 0
			return _done(world.extrude(layer, s.start, s.normal, int(s.distance)))
		Shape.FILL:
			return tap({cell = s.start, hit = s.start, normal = s.normal, on_grid = false})
	return 0


## Drops the drag without writing (a second finger, Esc).
func cancel() -> void:
	if not stroke.is_empty() and _brushes():
		world.end_step()
		world.undo()  # what the brush already wrote
	stroke = {}
	pending = {}
	grabbed = Handle.NONE


## Writes the pending box. The cubes changed, or -1.
func commit() -> int:
	if pending.is_empty():
		return 0
	var p := pending
	pending = {}
	grabbed = Handle.NONE
	if not can_edit():
		return 0
	return _done(world.box(layer, p.a, p.b, 0 if erase else colour, 0 if erase else 1, false))


## The pending box's handles in metres: [corner, top].
func handle_points() -> Array[Vector3]:
	if pending.is_empty():
		return []
	var a: Vector3i = pending.a
	var b: Vector3i = pending.b
	var box := span_box(a, b)
	var corner := cell_box(b).get_center()
	corner.y = box.position.y
	var top := box.get_center()
	top.y = box.end.y
	return [corner, top]


## Grabs the handle under screen point `at`, given `project` (Vector3 ->
## Vector2, the camera's unproject). True when one was grabbed.
func grab(at: Vector2, project: Callable) -> bool:
	grabbed = Handle.NONE
	var pts := handle_points()
	var best := HANDLE_GRAB_PX
	for i in pts.size():
		var d := at.distance_to(project.call(pts[i]))
		if d < best:
			best = d
			grabbed = i as Handle
	return grabbed != Handle.NONE


## Moves the grabbed handle along the pointer's ray.
func move_handle(origin: Vector3, dir: Vector3) -> void:
	if pending.is_empty() or grabbed == Handle.NONE:
		return
	var a: Vector3i = pending.a
	var b: Vector3i = pending.b
	if grabbed == Handle.CORNER:
		var y := world.layer_origin(layer).y + float(mini(a.y, b.y)) * world.layer_voxel(layer)
		if absf(dir.y) < 1e-5:
			return
		var t := (y - origin.y) / dir.y
		if t <= 0.0:
			return
		var c := cell_at(origin + dir * t)
		pending.b = Vector3i(c.x, b.y, c.z)
	else:
		# The top follows the pointer up a vertical line through the box.
		var centre := span_box(a, b).get_center()
		var h := _closest_on_line(origin, dir, centre, Vector3.UP)
		var top := cell_at(Vector3(centre.x, h, centre.z)).y
		var low := mini(a.y, b.y)
		pending.a = Vector3i(a.x, low, a.z)
		pending.b = Vector3i(b.x, maxi(top, low), b.z)


## The area the tool would change now (for the ghost), or null.
func preview(t: Dictionary) -> Variant:
	if not pending.is_empty():
		return span_box(pending.a, pending.b)
	if not stroke.is_empty():
		var s := stroke
		match shape:
			Shape.BOX, Shape.LINE:
				if not painting:
					return span_box(s.start, s.at)
			Shape.SPHERE:
				if not painting:
					var r := ceili(minf(Vector3(s.at - s.start).length(), MAX_RADIUS))
					return span_box(s.start - Vector3i.ONE * r, s.start + Vector3i.ONE * r)
			Shape.EXTRUDE:
				var n: Vector3i = s.normal
				var d := int(s.distance)
				if d > 0:
					return span_box(s.start + n, s.start + n * d)
				if d < 0:
					return span_box(s.start, s.start + n * (d + 1))
				return cell_box(s.start)
		return cell_box(s.at)
	if t.is_empty():
		return null
	return cell_box(t.hit if (erase or painting or shape == Shape.EXTRUDE) else t.cell)


## Size of the shape being drawn, in cubes (for the hint), or ZERO.
func shape_size() -> Vector3i:
	var a: Variant = null
	var b: Variant = null
	if not pending.is_empty():
		a = pending.a
		b = pending.b
	elif not stroke.is_empty() and shape == Shape.BOX:
		a = stroke.start
		b = stroke.at
	if a == null:
		return Vector3i.ZERO
	return ((a as Vector3i) - (b as Vector3i)).abs() + Vector3i.ONE


func _brushes() -> bool:
	return painting or shape == Shape.PLACE


func _brush(from: Vector3i, to: Vector3i) -> void:
	var mode := 2 if painting else (0 if erase else 1)
	var c := 0 if erase and not painting else colour
	var n := world.line(layer, from, to, c, mode) if from != to else world.set_cell(layer, to, c, mode)
	if n > 0:
		last_count += n


func _done(n: int) -> int:
	last_count = n
	return n


## Where the ray meets the stroke's plane, as a cell on it.
func _on_stroke_plane(origin: Vector3, dir: Vector3) -> Variant:
	var axis: int = stroke.axis
	var v := world.layer_voxel(layer)
	var o := world.layer_origin(layer)
	# Through the middle of the plane's cells.
	var at := o[axis] + (float(stroke.plane) + 0.5) * v
	if absf(dir[axis]) < 1e-5:
		return null
	var t := (at - origin[axis]) / dir[axis]
	if t <= 0.0 or t > REACH_M:
		return null
	var c := cell_at(origin + dir * t)
	c[axis] = stroke.plane
	return c


## Whole cubes from the stroke's face to where the pointer's ray passes
## closest to the line out along its normal.
func _along_normal(origin: Vector3, dir: Vector3) -> int:
	var n := Vector3(stroke.normal)
	var face := cell_box(stroke.start).get_center() - n * world.layer_voxel(layer) * 0.5
	var t := _closest_on_line(origin, dir, face, n) - face.dot(n)
	return clampi(roundi(t / world.layer_voxel(layer)), -128, 128)


## The point on the line (`p` + s `d`, d a unit axis) closest to the ray,
## as its coordinate along d (p·d + s).
static func _closest_on_line(origin: Vector3, dir: Vector3, p: Vector3, d: Vector3) -> float:
	var w := origin - p
	var b := dir.dot(d)
	var den := 1.0 - b * b
	if den < 1e-6:
		return p.dot(d)
	var s := (d.dot(w) - b * dir.dot(w)) / den
	return p.dot(d) + s


static func _axis(n: Vector3i) -> int:
	if n.x != 0:
		return 0
	if n.z != 0:
		return 2
	return 1
