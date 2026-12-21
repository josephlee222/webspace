class_name BuildKeep
extends RefCounted
## Keeping a copy of a build (0.4.0 M25.3, docs/building.md): the canvas's
## blocks as a .vox file the person saves where they like (the OS's save
## picker: FilePicker), or as one of their stamps in Create's editor
## (CreatorStamps), cut to the blocks it holds. BuildModel calls these;
## they hold no state.

const EXTENSION := "vox"
## File names keep this many characters of the canvas's title.
const NAME_MAX := 40


## The cells of `v` as a .vox file in its palette (MagicaVoxel reads it,
## and so do blueprints and the editor's stamps).
static func vox_bytes(v: CanvasView) -> PackedByteArray:
	return v.canvas.to_vox(v.def.palette)


## A file name for a build titled `title`: "castle.vox", "build.vox" for
## one with no letters a file system takes everywhere.
static func file_name(title: String) -> String:
	var out := ""
	for ch in title.strip_edges().to_lower():
		if ch == " " or ch == "-":
			out += "-" if not out.ends_with("-") else ""
		elif "abcdefghijklmnopqrstuvwxyz0123456789_".contains(ch):
			out += ch
	out = out.left(NAME_MAX).trim_suffix("-").trim_prefix("-")
	return "%s.%s" % [out if out != "" else "build", EXTENSION]


## The smallest box holding every block of `cells` (x + size.x * (z +
## size.z * y)): {size: Vector3i, cells}, size zero when it is empty.
static func crop(cells: PackedByteArray, size: Vector3i) -> Dictionary:
	var lo := size
	var hi := Vector3i(-1, -1, -1)
	var i := 0
	for y in size.y:
		for z in size.z:
			for x in size.x:
				if cells[i] != 0:
					lo = Vector3i(mini(lo.x, x), mini(lo.y, y), mini(lo.z, z))
					hi = Vector3i(maxi(hi.x, x), maxi(hi.y, y), maxi(hi.z, z))
				i += 1
	if hi.x < 0:
		return {size = Vector3i.ZERO, cells = PackedByteArray()}
	var n := hi - lo + Vector3i.ONE
	var out := PackedByteArray()
	out.resize(n.x * n.y * n.z)
	var o := 0
	for y in range(lo.y, hi.y + 1):
		for z in range(lo.z, hi.z + 1):
			var row := lo.x + size.x * (z + size.z * y)
			for x in n.x:
				out[o] = cells[row + x]
				o += 1
	return {size = n, cells = out}


## Saves the build on `v`, titled `title`, as one of the person's stamps:
## its name, or "" when it is empty or could not be written.
static func to_stamps(v: CanvasView, title: String, stamps: CreatorStamps) -> String:
	var cut := crop(v.canvas.get_cells(), v.def.size)
	if (cut.size as Vector3i).x == 0:
		return ""
	return stamps.save_cells(title, cut.size, cut.cells, v.def.palette, float(v.def.voxel))
