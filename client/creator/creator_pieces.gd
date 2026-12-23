class_name CreatorPieces
extends RefCounted
## The pieces of the space being edited (docs/creating.md): voxspace.json's
## "pieces" list ({kind, name, position, yaw, settings}, docs/pieces.md) and
## its own "spawns", which the editor shows the same way (a spawn point the
## template made is a piece that can't be deleted). Adds, moves, turns, renames
## and changes settings; snapshot() and restore() are what the editor's undo
## keeps; problems() is the local check of what wsd's expander refuses (a
## When/Then line with no door, an empty address), worded for the creator.
##
## Settings keep only what differs from the template's defaults, like the
## files the kit writes.

## Pieces land on this grid (metres) across, and turn by this much (a kind
## with yaw_step 90 turns in quarter turns).
const SNAP_M := 0.25
const TURN_DEG := 15
const NAME_CHARS := "abcdefghijklmnopqrstuvwxyz0123456789_"
## A piece's box for Show me and picking, metres.
const BOX_HALF := 0.6
const BOX_HEIGHT := 2.0

var doc: Dictionary
var lib: CreatorLibrary


func _init(source_doc: Dictionary, library: CreatorLibrary = null) -> void:
	doc = source_doc
	lib = library if library else CreatorLibrary.shared()


func pieces() -> Array:
	if not doc.get("pieces") is Array:
		doc["pieces"] = []
	return doc.pieces


## The source's "game" (docs/game-rules.md), {} without one.
func game() -> Dictionary:
	return doc.game if doc.get("game") is Dictionary else {}


func spawns() -> Array:
	return doc.spawns if doc.get("spawns") is Array else []


## Everything the editor draws a marker for, pieces then spawns:
## [{name, kind, position: Vector3, yaw: float, fixed: bool}] (fixed: one of
## the source's own spawns).
func items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Variant in pieces():
		if p is Dictionary and lib.has(String(p.get("kind", ""))):
			out.append({name = String(p.name), kind = String(p.kind), position = vec(p.get("position")),
				yaw = float(p.get("yaw", 0.0)), fixed = false})
	for s: Variant in spawns():
		if s is Dictionary:
			out.append({name = String(s.get("name", "")), kind = "spawn", position = vec(s.get("position")),
				yaw = float(s.get("yaw", 0.0)), fixed = true})
	return out


func has(name: String) -> bool:
	return not _entry(name).is_empty()


## The piece or spawn entry called `name` (the dictionary in doc), or {}.
func _entry(name: String) -> Dictionary:
	for p: Variant in pieces():
		if p is Dictionary and p.get("name") == name:
			return p
	for s: Variant in spawns():
		if s is Dictionary and s.get("name") == name:
			return s
	return {}


func is_fixed(name: String) -> bool:
	for s: Variant in spawns():
		if s is Dictionary and s.get("name") == name:
			return true
	return false


func kind_of(name: String) -> String:
	if is_fixed(name):
		return "spawn"
	return String(_entry(name).get("kind", ""))


func position_of(name: String) -> Vector3:
	return vec(_entry(name).get("position"))


func yaw_of(name: String) -> float:
	return float(_entry(name).get("yaw", 0.0))


## Every setting of `name`: the template's defaults with the piece's own.
func settings(name: String) -> Dictionary:
	var e := _entry(name)
	if is_fixed(name):
		return {title = String(e.get("title", e.get("name", "")))}
	var out := lib.defaults(String(e.get("kind", "")))
	var own: Variant = e.get("settings")
	if own is Dictionary:
		for k: String in own:
			if out.has(k):
				out[k] = own[k]
	return out


## A new piece of `kind` at `at` facing `yaw`: its name, or "".
func add(kind: String, at: Vector3, yaw := 0.0) -> String:
	if not lib.has(kind) or pieces().size() >= Contract.MAX_PIECES:
		return ""
	var name := new_name(kind)
	var p := {"kind": kind, "name": name, "position": point(snap(at))}
	var y := _turned(kind, yaw)
	if y != 0.0:
		p["yaw"] = y
	pieces().append(p)
	return name


## A copy of `name` beside it: the copy's name, or "".
func duplicate_piece(name: String, offset: Vector3) -> String:
	var e := _entry(name)
	if e.is_empty() or is_fixed(name) or pieces().size() >= Contract.MAX_PIECES:
		return ""
	var copy := e.duplicate(true)
	copy["name"] = new_name(String(e.kind))
	copy["position"] = point(snap(position_of(name) + offset))
	pieces().append(copy)
	return copy.name


## A name no piece or spawn has: the kind's own name, then kind_2, kind_3.
func new_name(kind: String) -> String:
	var base := clean_name(kind).left(Contract.MAX_PIECE_NAME - 3)
	if base == "":
		base = "piece"
	if not has(base):
		return base
	var n := 2
	while has("%s_%d" % [base, n]):
		n += 1
	return "%s_%d" % [base, n]


func move(name: String, at: Vector3) -> void:
	var e := _entry(name)
	if not e.is_empty():
		e["position"] = point(snap(at))


## Turns `name` to `yaw` degrees (quarter turns for kinds that need them).
func turn(name: String, yaw: float) -> void:
	var e := _entry(name)
	if e.is_empty():
		return
	var y := _turned(kind_of(name), yaw)
	if y == 0.0:
		e.erase("yaw")
	else:
		e["yaw"] = y


## The next turn of `name` clockwise (by = 1) or back (by = -1).
func turn_step(name: String, by: int) -> void:
	var step := maxi(lib.yaw_step(kind_of(name)), TURN_DEG) if kind_of(name) != "spawn" else 45
	turn(name, yaw_of(name) + by * step)


## Sets one setting; a default is left out of the file. For a spawn from
## the source, only its title.
func set_setting(name: String, key: String, value: Variant) -> void:
	var e := _entry(name)
	if e.is_empty():
		return
	if is_fixed(name):
		if key == "title":
			e["title"] = String(value)
		return
	var p := lib.param(String(e.kind), key)
	if p.is_empty():
		return
	var own: Dictionary = e.get("settings", {}) if e.get("settings") is Dictionary else {}
	if JSON.stringify(value) == JSON.stringify(p.default):
		own.erase(key)
	else:
		own[key] = value.duplicate(true) if value is Array or value is Dictionary else value
	if own.is_empty():
		e.erase("settings")
	else:
		e["settings"] = own


## Renames a piece and every setting that names it: "" or why not.
func rename(name: String, to: String) -> String:
	to = clean_name(to)
	if to == name:
		return ""
	if is_fixed(name):
		return tr("A spawn the space started with keeps its name.")
	if to == "" or to[0] < "a" or to[0] > "z":
		return tr("Start the name with a letter; use letters, digits and _.")
	if has(to):
		return tr("Another piece is already called %s.") % to
	var e := _entry(name)
	if e.is_empty():
		return "no such piece"
	e["name"] = to
	for p: Variant in pieces():
		if p is Dictionary:
			_rename_refs(p, name, to)
	return ""


func remove(name: String) -> void:
	if is_fixed(name):
		return
	var list := pieces()
	for i in list.size():
		if list[i] is Dictionary and list[i].get("name") == name:
			list.remove_at(i)
			return


## The pieces' and spawns' state, for undo.
func snapshot() -> Dictionary:
	return {pieces = pieces().duplicate(true), spawns = spawns().duplicate(true)}


func restore(snap: Dictionary) -> void:
	doc["pieces"] = (snap.pieces as Array).duplicate(true)
	if doc.get("spawns") is Array or not (snap.spawns as Array).is_empty():
		doc["spawns"] = (snap.spawns as Array).duplicate(true)
	if (doc.pieces as Array).is_empty():
		doc.erase("pieces")


## Spawn points: the source's and its spawn pieces' [{name, title,
## position: Vector3}].
func spawn_points() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in items():
		if lib.is_spawn(it.kind):
			var title := String(settings(it.name).get("title", it.name))
			out.append({name = it.name, title = title if title != "" else it.name, position = it.position})
	return out


## Names of the pieces a "piece" setting may name: of `kinds` (any when
## empty) that can do `answer` and where `event` happens (anything when "").
func pieces_for(kinds: Array, answer: String, event := "") -> Array[String]:
	var out: Array[String] = []
	for it in items():
		if it.fixed or (not kinds.is_empty() and it.kind not in kinds):
			continue
		if answer != "" and answer not in lib.answers(it.kind):
			continue
		if event != "" and not (lib.template(it.kind).get("events", {}) as Dictionary).has(event):
			continue
		out.append(it.name)
	return out


## A piece's box, metres (Show me, picking).
func box_of(name: String) -> AABB:
	var at := position_of(name)
	return AABB(at - Vector3(BOX_HALF, 0.0, BOX_HALF), Vector3(BOX_HALF * 2.0, BOX_HEIGHT, BOX_HALF * 2.0))


## What wsd would refuse, worded for the creator: [{name, text}].
func problems() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var spawn_names := spawn_points().map(func(s: Dictionary) -> String: return s.name)
	for it in items():
		if it.fixed:
			continue
		var t := lib.template(it.kind)
		var s := settings(it.name)
		for p: Dictionary in t.get("params", []):
			var why := _check(p, s.get(p.name), spawn_names)
			if why != "":
				out.append({name = it.name, text = "%s “%s”: %s" % [tr(t.title), it.name, why]})
	if pieces().size() > Contract.MAX_PIECES:
		out.append({name = "", text = tr("A space has at most %d pieces.") % Contract.MAX_PIECES})
	return out


func _check(p: Dictionary, v: Variant, spawn_names: Array) -> String:
	var title := tr(String(p.title))
	match String(p.type):
		"address":
			if String(v).strip_edges() == "":
				return tr("say where %s goes.") % title.to_lower()
		"spawn":
			if String(v) == "" and not p.get("optional", false):
				return tr("pick a spawn point for %s.") % title.to_lower()
			if String(v) != "" and String(v) not in spawn_names:
				return tr("there is no spawn point “%s” any more.") % v
		"piece":
			return _check_piece(p, String(v), title)
		"text":
			if p.get("charset") == "font":
				for ch in String(v).to_upper():
					if not (lib.font.get("glyphs", {}) as Dictionary).has(ch):
						return tr("block letters have A to Z, 0 to 9 and spaces, not “%s”.") % ch
		"steps":
			return _check_lines(v, spawn_names)
	return ""


func _check_lines(v: Variant, spawn_names: Array) -> String:
	for line in _lines(v):
		for f: Dictionary in line.def.get("fields", []):
			var why := _check(f, line.line.get(f.name), spawn_names)
			if why != "":
				return "%s: %s" % [tr(String(line.def.title)), why]
	return ""


## Every If and Then line of a "steps" setting with its definition:
## [{line, def}].
func _lines(v: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for line: Variant in CreatorLibrary.if_lines(v):
		if line is Dictionary:
			out.append({line = line, def = lib.ifs.get(String(line.get("is", "")), {})})
	for line: Variant in CreatorLibrary.then_lines(v):
		if line is Dictionary:
			out.append({line = line, def = lib.steps.get(String(line.get("do", "")), {})})
	return out


func _check_piece(p: Dictionary, v: String, title: String) -> String:
	if v == "":
		return "" if p.get("optional", false) else tr("pick a piece for %s.") % title.to_lower()
	if not has(v) or is_fixed(v):
		return tr("there is no piece “%s” any more.") % v
	var kind := kind_of(v)
	if p.has("kinds") and kind not in (p.kinds as Array):
		return tr("“%s” is not the right kind of piece.") % v
	if p.has("answers") and String(p.answers) not in lib.answers(kind):
		return tr("“%s” can't do that.") % v
	if p.has("event") and not (lib.template(kind).get("events", {}) as Dictionary).has(String(p.event)):
		return tr("“%s” is not the right kind of piece.") % v
	return ""


func _rename_refs(p: Dictionary, from: String, to: String) -> void:
	var own: Variant = p.get("settings")
	if not own is Dictionary:
		return
	for k: String in own:
		var param := lib.param(String(p.get("kind", "")), k)
		match String(param.get("type", "")):
			"piece", "spawn":
				if own[k] == from:
					own[k] = to
			"steps":
				for line in _lines(own[k]):
					for f: Dictionary in line.def.get("fields", []):
						if f.type in ["piece", "spawn"] and line.line.get(f.name) == from:
							line.line[f.name] = to


func _turned(kind: String, yaw: float) -> float:
	var step := lib.yaw_step(kind) if kind != "spawn" else 1
	var y := fposmod(yaw, 360.0)
	if step >= 90:
		y = fposmod(roundf(y / 90.0) * 90.0, 360.0)
	return snappedf(y, 0.1)


## Letters, digits and _ in lower case, at most MAX_NAME long.
static func clean_name(s: String) -> String:
	var out := ""
	for ch in s.strip_edges().to_lower().replace(" ", "_"):
		if NAME_CHARS.contains(ch):
			out += ch
	return out.left(Contract.MAX_PIECE_NAME)


static func snap(at: Vector3) -> Vector3:
	return Vector3(snappedf(at.x, SNAP_M), snappedf(at.y, 0.125), snappedf(at.z, SNAP_M))


## [x, y, z] as the file keeps it (whole numbers stay whole).
static func point(at: Vector3) -> Array:
	return [_num(at.x), _num(at.y), _num(at.z)]


static func vec(v: Variant) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return Vector3.ZERO


static func _num(f: float) -> Variant:
	var r := snappedf(f, 0.001)
	return int(r) if is_equal_approx(r, roundf(r)) else r
