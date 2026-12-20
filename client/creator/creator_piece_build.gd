class_name CreatorPieceBuild
extends RefCounted
## What a piece becomes, for the editor's preview (0.4.0 M23-C,
## docs/pieces.md): the template's build, filled in with the piece's place
## and settings the way tools/gltfgen/pieces.py and wsd expand it (${...},
## $at, $dir, $box, $yaw, $sum, $mul, $if, $lookup, $each), and each
## $model's boxes and block letters as cubes. Only the parts that show are
## kept: props, sets, panes, lights, portals, npcs, spawns, zones and
## canvases. Rules, logic, files and When/Then steps are wsd's business;
## this never decides what a piece does, only how it looks.
##
## expand() gives {} when the template uses something this app can't fill
## in (a newer library): the editor then shows the plain marker.

const SHOWN := ["props", "sets", "panes", "lights", "portals", "npcs", "spawns", "zones", "canvases"]
const MISSING := &"$missing"

var lib: CreatorLibrary
var _pos := Vector3.ZERO
var _yaw := 0.0
var _failed := false
var _full := RegEx.create_from_string("^\\$\\{([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z0-9_]+)*)\\}$")
var _part := RegEx.create_from_string("\\$\\{([A-Za-z_][A-Za-z0-9_]*(?:\\.[A-Za-z0-9_]+)*)\\}")


func _init(library: CreatorLibrary = null) -> void:
	lib = library if library else CreatorLibrary.shared()


## The shown parts of piece `kind` called `name` at `at`, turned `yaw`
## degrees, with `settings` (every param): {props: [...], ...}, or {}.
func expand(kind: String, name: String, at: Vector3, yaw: float, settings: Dictionary) -> Dictionary:
	var t := lib.template(kind)
	var build: Variant = t.get("build")
	if not build is Dictionary:
		return {}
	_pos = at
	_yaw = yaw
	_failed = false
	var env := {"name": name, "kind": kind, "x": at.x, "y": at.y, "z": at.z, "yaw": yaw, "position": [at.x, at.y, at.z]}
	env.merge(settings, true)
	var out := {}
	for key: String in SHOWN:
		if (build as Dictionary).has(key):
			var v: Variant = value(build[key], env)
			if v is Array:
				out[key] = v
	return {} if _failed else out


## The cubes of an expanded $model: {voxel, colours: PackedColorArray,
## cells: {Vector3i: colour from 1}}, or {} when it has none.
func model_cells(spec: Variant) -> Dictionary:
	if not spec is Dictionary:
		return {}
	var colours := PackedColorArray()
	for c: Variant in spec.get("colours", []):
		colours.append(Color.html(String(c)) if Color.html_is_valid(String(c)) else Color.MAGENTA)
	var cells := {}
	for b: Variant in spec.get("boxes", []):
		if b is Array and (b as Array).size() == 3 and b[0] is Array and b[1] is Array:
			_fill(cells, _cell(b[0]), _cell(b[1]), int(b[2]))
	var lt: Variant = spec.get("letters")
	if lt is Dictionary:
		_letters(cells, lt)
	if cells.is_empty():
		return {}
	return {voxel = float(spec.get("voxel", 0.125)), colours = colours, cells = cells}


func _letters(cells: Dictionary, lt: Dictionary) -> void:
	var glyphs: Dictionary = lib.font.get("glyphs", {})
	var height := int(lib.font.get("height", 5))
	var text := String(lt.get("text", "")).to_upper()
	var rows: Array[String] = []
	for r in height:
		var row := ""
		for i in text.length():
			var g: Array = glyphs.get(text[i], [])
			if g.size() == height:
				row += ("." if i > 0 else "") + String(g[r])
		rows.append(row)
	var width := rows[0].length() if not rows.is_empty() else 0
	var at := _cell(lt.get("at", [0, 0, 0]))
	var depth := maxi(int(lt.get("depth", 1)), 1)
	var c := int(lt.get("colour", 1))
	var x0 := at.x - width / 2 if lt.get("centre", true) else at.x
	for ri in rows.size():
		for col in rows[ri].length():
			if rows[ri][col] != "#":
				continue
			if lt.get("plane", "up") == "up":
				var y := at.y + height - 1 - ri
				_fill(cells, Vector3i(x0 + col, y, at.z), Vector3i(x0 + col + 1, y + 1, at.z + depth), c)
			else:
				var z := at.z + ri
				_fill(cells, Vector3i(x0 + col, at.y, z), Vector3i(x0 + col + 1, at.y + depth, z + 1), c)


static func _fill(cells: Dictionary, lo: Vector3i, hi: Vector3i, c: int) -> void:
	var n := (hi - lo)
	if n.x <= 0 or n.y <= 0 or n.z <= 0 or n.x * n.y * n.z > 65536:
		return
	for x in range(lo.x, hi.x):
		for y in range(lo.y, hi.y):
			for z in range(lo.z, hi.z):
				cells[Vector3i(x, y, z)] = c


static func _cell(v: Variant) -> Vector3i:
	if v is Array and (v as Array).size() >= 3:
		return Vector3i(int(v[0]), int(v[1]), int(v[2]))
	return Vector3i.ZERO


# --- substitution (pieces.py _Expander) --------------------------------------

func value(v: Variant, env: Dictionary) -> Variant:
	if v is String:
		return _string(v, env)
	if v is Array:
		return _list(v, env)
	if v is Dictionary:
		var d: Dictionary = v
		for k: String in d:
			if k.begins_with("$") and not k.begins_with("${") and k != "$model":
				return _op(d, env)
		var out := {}
		for k: String in d:
			if k == "$model":
				continue
			var item: Variant = value(d[k], env)
			if not (item is StringName and item == MISSING):
				out[_string(k, env)] = item
		if d.has("$model"):
			out["model"] = value(d["$model"], env)
		return out
	return v


func _list(items: Array, env: Dictionary) -> Array:
	var out := []
	for item: Variant in items:
		if item is Dictionary and (item as Dictionary).has("$each"):
			var values: Variant = _lookup(String(item["$each"]), env)
			if values is Array:
				for i in (values as Array).size():
					var sub := env.duplicate()
					sub[String(item.get("as", "item"))] = values[i]
					sub["i"] = i
					sub["n"] = i + 1
					var each: Variant = value(item.get("do"), sub)
					if not (each is StringName and each == MISSING):
						out.append(each)
			continue
		if item is Dictionary and (item as Dictionary).has("$steps"):
			continue  # what a piece does, not how it looks
		var val: Variant = value(item, env)
		if not (val is StringName and val == MISSING):
			out.append(val)
	return out


func _string(s: String, env: Dictionary) -> Variant:
	if not s.contains("${"):
		return s
	var m := _full.search(s)
	if m:
		return _lookup(m.get_string(1), env)
	var out := ""
	var at := 0
	for mm in _part.search_all(s):
		out += s.substr(at, mm.get_start() - at) + _text(_lookup(mm.get_string(1), env))
		at = mm.get_end()
	return out + s.substr(at)


func _lookup(path: String, env: Dictionary) -> Variant:
	var parts := path.split(".")
	if not env.has(parts[0]):
		_failed = true
		return null
	var v: Variant = env[parts[0]]
	for part in parts.slice(1):
		if part == "count" and v is Array:
			v = (v as Array).size()
		elif v is Array and part.is_valid_int() and int(part) < (v as Array).size():
			v = v[int(part)]
		elif v is Dictionary and (v as Dictionary).has(part):
			v = v[part]
		else:
			_failed = true
			return null
	return v.duplicate(true) if v is Array or v is Dictionary else v


func _op(d: Dictionary, env: Dictionary) -> Variant:
	if d.has("$at"):
		var off := _point(value(d["$at"], env))
		if d.has("from"):
			return _arr(_point(value(d["from"], env)) + off)
		return _arr(_pos + _turn(off))
	if d.has("$dir"):
		return _arr(_turn(_point(value(d["$dir"], env))))
	if d.has("$box"):
		var b: Variant = value(d["$box"], env)
		if not b is Array or (b as Array).size() != 2:
			_failed = true
			return null
		var lo := _point(b[0])
		var hi := _point(b[1])
		var base := _point(value(d["from"], env)) if d.has("from") else _pos
		var a := Vector3.INF
		var z := -Vector3.INF
		for corner: Vector3 in [Vector3(lo.x, 0, lo.z), Vector3(hi.x, 0, lo.z), Vector3(lo.x, 0, hi.z), Vector3(hi.x, 0, hi.z)]:
			var p: Vector3 = base + (corner if d.has("from") else _turn(corner))
			a = a.min(p)
			z = z.max(p)
		return {"lo": [a.x, base.y + lo.y, a.z], "hi": [z.x, base.y + hi.y, z.z]}
	if d.has("$yaw"):
		return fposmod(_yaw + float(value(d["$yaw"], env)), 360.0)
	if d.has("$sum") or d.has("$mul"):
		var items: Variant = value(d.get("$sum", d.get("$mul")), env)
		if not items is Array or (items as Array).is_empty():
			_failed = true
			return 0.0
		var acc := float(items[0])
		for x: Variant in (items as Array).slice(1):
			acc = acc + float(x) if d.has("$sum") else acc * float(x)
		return acc
	if d.has("$if"):
		var v: Variant = _lookup(String(d["$if"]), env)
		var hit := false
		if d.has("is"):
			hit = _same(v, value(d["is"], env))
		elif d.has("not"):
			hit = not _same(v, value(d["not"], env))
		else:
			hit = _truthy(v)
		if hit:
			return value(d["then"], env) if d.has("then") else true
		return value(d["else"], env) if d.has("else") else MISSING
	if d.has("$lookup"):
		var key := _text(_lookup(String(d["$lookup"]), env))
		var table: Variant = d.get("in")
		if table is Dictionary and (table as Dictionary).has(key):
			return value(table[key], env)
		_failed = true
		return null
	if d.has("$library"):
		return null  # a file wsd copies; nothing to show
	_failed = true
	return null


func _turn(d: Vector3) -> Vector3:
	return Vector3(d.x, d.y, d.z).rotated(Vector3.UP, deg_to_rad(_yaw))


func _point(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() == 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	_failed = true
	return Vector3.ZERO


static func _arr(p: Vector3) -> Array:
	return [p.x, p.y, p.z]


static func _same(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return typeof(a) == typeof(b) and a == b


static func _truthy(v: Variant) -> bool:
	if v is bool:
		return v
	if v == null:
		return false
	if v is float or v is int:
		return float(v) != 0.0
	if v is String or v is Array or v is Dictionary:
		return not v.is_empty()
	return true


static func _text(v: Variant) -> String:
	if v is bool:
		return "true" if v else "false"
	if v is float and is_equal_approx(v, roundf(v)) and absf(v) < 1e15:
		return str(int(v))
	return str(v)
