class_name PortalFrames
extends RefCounted
## The frames a portal style can ask for (v0.3 M16.2): arch, ring, door
## and gate, built as small voxel meshes around the opening so they sit in
## voxel spaces. Cubes are VOXEL metres; only faces between a cube and air
## are drawn. Meshes are grey (vertex colour carries the voxel-to-voxel
## shading); the material tints them with the style's colour, so one mesh
## serves every colour. Built once per (kind, size) on the main thread and
## cached.

const VOXEL := 0.125
## How thick the frame is around the opening, in cubes.
const THICK := 2
## How deep, front to back, in cubes.
const DEPTH := 2
## Most different meshes kept (each a few thousand triangles).
const CACHE_MAX := 16
## Brightness range of the cubes (a little variation reads as voxel art).
const SHADE_LO := 0.78
const SHADE_HI := 1.0

static var _cache := {}  # "kind:w:h" -> ArrayMesh


## The mesh for `kind` around an opening `opening` metres wide and high,
## with its bottom at y 0; null for "none", "" or a kind it does not know.
static func mesh(kind: String, opening: Vector2) -> ArrayMesh:
	if not kind in ["arch", "ring", "door", "gate"]:
		return null
	var w := snappedf(maxf(opening.x, VOXEL * 2), VOXEL)
	var h := snappedf(maxf(opening.y, VOXEL * 2), VOXEL)
	var key := "%s:%.3f:%.3f" % [kind, w, h]
	if _cache.has(key):
		return _cache[key]
	var cells := cells_of(kind, Vector2(w, h))
	var m := _build(cells)
	if _cache.size() >= CACHE_MAX:
		_cache.erase(_cache.keys()[0])
	_cache[key] = m
	return m


## How far up the opening sits: a ring stands on its rim, so its opening
## starts one rim's thickness above the floor.
static func lift_of(kind: String) -> float:
	return THICK * VOXEL if kind == "ring" else 0.0


## The highest point of a frame, for the floating label.
static func top_of(kind: String, opening: Vector2) -> float:
	match kind:
		"ring":
			return opening.y + THICK * VOXEL * 2.0
		"arch":
			return opening.y + THICK * VOXEL
		"door":
			return opening.y + (THICK + 1) * VOXEL
		"gate":
			return opening.y + (THICK + 2) * VOXEL
	return opening.y


## The cubes of a frame as grid cells (x right, y up, z front), centred in
## x and z, bottom on y 0. Public for tests.
static func cells_of(kind: String, opening: Vector2) -> Dictionary:
	var cells := {}
	var half := opening.x * 0.5
	var t := THICK * VOXEL
	var nx := ceili((half + t + VOXEL * 2) / VOXEL)
	var ny := ceili((opening.y + t + VOXEL * 4) / VOXEL)
	var depth := DEPTH + (1 if kind == "door" else 0)
	for iy in range(0, ny):
		for ix in range(-nx, nx):
			var p := Vector2((ix + 0.5) * VOXEL, (iy + 0.5) * VOXEL)
			if _solid(kind, p, opening):
				for iz in depth:
					cells[Vector3i(ix, iy, iz - depth / 2)] = true
	return cells


static func _solid(kind: String, p: Vector2, opening: Vector2) -> bool:
	var half := opening.x * 0.5
	var t := THICK * VOXEL
	match kind:
		"arch":
			var ry := minf(half, opening.y * 0.5)
			return _arch(p, half + t, opening.y + t, ry + t) and not _arch(p, half, opening.y, ry)
		"ring":
			var c := Vector2(0, opening.y * 0.5 + t)
			var r := Vector2(half, opening.y * 0.5)
			return _ellipse(p, c, r + Vector2(t, t)) and not _ellipse(p, c, r)
		"door":
			var post := absf(p.x) >= half and absf(p.x) < half + t and p.y < opening.y
			var lintel := absf(p.x) < half + t + VOXEL and p.y >= opening.y and p.y < opening.y + t + VOXEL
			return post or lintel
		"gate":
			var post := absf(p.x) >= half and absf(p.x) < half + t + VOXEL and p.y < opening.y + t
			var cap := absf(p.x) >= half - VOXEL and absf(p.x) < half + t + VOXEL * 2 \
				and p.y >= opening.y + t and p.y < opening.y + t + VOXEL * 2
			var beam := absf(p.x) < half and p.y >= opening.y and p.y < opening.y + t
			return post or cap or beam
	return false


# An opening with straight sides `half` out and a rounded top of height ry.
static func _arch(p: Vector2, half: float, top: float, ry: float) -> bool:
	if absf(p.x) >= half or p.y >= top:
		return false
	var spring := top - ry
	if p.y <= spring:
		return true
	var q := Vector2(p.x / half, (p.y - spring) / ry)
	return q.length_squared() < 1.0


static func _ellipse(p: Vector2, c: Vector2, r: Vector2) -> bool:
	var q := (p - c) / r
	return q.length_squared() < 1.0


static func _build(cells: Dictionary) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := [
		[Vector3i.RIGHT, Vector3.RIGHT], [Vector3i.LEFT, Vector3.LEFT], [Vector3i.UP, Vector3.UP],
		[Vector3i.DOWN, Vector3.DOWN], [Vector3i.BACK, Vector3.BACK], [Vector3i.FORWARD, Vector3.FORWARD],
	]
	for c: Vector3i in cells:
		var shade := lerpf(SHADE_LO, SHADE_HI, _hash(c))
		var base := Vector3(c) * VOXEL
		for f: Array in faces:
			if cells.has(c + (f[0] as Vector3i)):
				continue
			_face(st, base, f[1], Color(shade, shade, shade))
	return st.commit()


# One square face of the cube at `base` (its low corner) facing `n`.
static func _face(st: SurfaceTool, base: Vector3, n: Vector3, color: Color) -> void:
	var center := base + Vector3.ONE * (VOXEL * 0.5) + n * (VOXEL * 0.5)
	var u := Vector3(n.y, n.z, n.x) * (VOXEL * 0.5)
	var v := n.cross(u)
	var corners := [center - u - v, center + u - v, center + u + v, center - u + v]
	st.set_normal(n)
	st.set_color(color)
	for i in [0, 2, 1, 0, 3, 2]:
		st.add_vertex(corners[i])


static func _hash(c: Vector3i) -> float:
	var h := (c.x * 73856093) ^ (c.y * 19349663) ^ (c.z * 83492791)
	return float(absi(h) % 1000) / 999.0
