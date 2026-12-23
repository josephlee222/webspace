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
## Half as deep as the letters of a sign that hangs by itself, metres.
const HANG_GAP := 0.0625
## A piece's box for Show me and picking, metres.
const BOX_HALF := 0.6
const BOX_HEIGHT := 2.0
## The voxspace.json version games and pictures need, and the one before it,
## which older servers build too.
const VERSION := 10
const PLAIN_VERSION := 9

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


func has_game() -> bool:
	return doc.get("game") is Dictionary


## The game's teams, [{name, colour}]; none: everyone for themselves.
func teams() -> Array:
	return game().get("teams", [])


## Lives a player starts a round with (0: the game has none).
func lives() -> int:
	var g := game()
	return int(g.get("lives", 3 if (g.get("win", {}) as Dictionary).get("by") == "last" else 0))


## The game's counters by name.
func counters() -> Array[String]:
	var out: Array[String] = []
	for c: Dictionary in game().get("counters", []):
		out.append(String(c.name))
	return out


func counter_title(name: String) -> String:
	for c: Dictionary in game().get("counters", []):
		if c.name == name:
			return String(c.get("title", name))
	return pretty(name)


## The number of the team "team2" is (2), or 0.
static func team_number(team: String) -> int:
	return int(team.trim_prefix("team")) if team.begins_with("team") and team.trim_prefix("team").is_valid_int() else 0


## "Red" for "team1"; without such a team "Team 1".
func team_name(team: String) -> String:
	var n := team_number(team)
	if n >= 1 and n <= teams().size():
		return String(teams()[n - 1].get("name", ""))
	return tr("Team %d") % n if n > 0 else tr("Any team")


## A piece as people call it: a spawn point by its title, a team start by its
## team ("Red start", "Red start 2"), others by their name ("Hold zone").
func label(name: String) -> String:
	var kind := kind_of(name)
	if kind == "spawn":
		var title := String(settings(name).get("title", ""))
		return title if title != "" else pretty(name)
	if kind == "team_start" and name.begins_with(kind):
		var team := String(settings(name).team)
		var n := 0
		for p: Variant in pieces():
			if p is Dictionary and p.get("kind") == kind and String(settings(p.name).team) == team:
				n += 1
				if p.name == name:
					break
		var text := tr("%s start") % team_name(team) if team != "any" else tr("Start for any team")
		return "%s %d" % [text, n] if n > 1 else text
	return pretty(name)


## "hold_zone" as words: "Hold zone".
static func pretty(name: String) -> String:
	var words := name.replace("_", " ").strip_edges()
	return words.left(1).to_upper() + words.substr(1)


## Keeps the source at the oldest version that has what it uses, so older
## servers take it for as long as they can.
func settle_version() -> void:
	var now := int(doc.get("version", PLAIN_VERSION))
	if _needs_version():
		doc["version"] = maxi(now, VERSION)
	elif now == VERSION:
		doc["version"] = PLAIN_VERSION


func _needs_version() -> bool:
	if has_game() or doc.has("pictures") or doc.has("credits"):
		return true
	for part: String in ["zones", "sets"]:
		var list: Variant = doc.get(part)
		if list is Array and (list as Array).any(func(e: Variant) -> bool:
				return e is Dictionary and (e.has("round") or e.has("touch") or e.has("spin"))):
			return true
	return pieces().any(func(p: Variant) -> bool:
		return p is Dictionary and (lib.template(String(p.get("kind", ""))).get("build", {}) as Dictionary).has("pictures"))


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
	settle_version()
	return name


## The setting that says how high a piece that hangs on walls is ("" when the
## piece itself is up there), or null for one that stands.
func hangs(name: String) -> Variant:
	return lib.template(kind_of(name)).get("hangs")


## Hangs `name` flat on a wall: `at` is where its middle goes on the wall,
## `out` points away from the wall, `floor_y` is the ground below.
func hang(name: String, at: Vector3, out: Vector3, floor_y: float) -> void:
	var e := _entry(name)
	var how: Variant = hangs(name)
	if e.is_empty() or how == null:
		return
	# On the grid along the wall, and flat against it wherever it stands.
	var side := Vector3.RIGHT if absf(out.z) > absf(out.x) else Vector3.BACK
	var to := snap(at) * side + at * (Vector3.ONE - side)
	if how == "":
		to += out * HANG_GAP
		to.y = snappedf(at.y, SNAP_M)
	else:
		var p := lib.param(kind_of(name), how)
		to.y = floor_y
		set_setting(name, how, clampf(snappedf(at.y - floor_y, 0.1), float(p.min), float(p.max)))
	e["position"] = point(to)
	turn(name, rad_to_deg(atan2(out.x, out.z)))


## A copy of `name` beside it: the copy's name, or "".
func duplicate_piece(name: String, offset: Vector3) -> String:
	var e := _entry(name)
	if e.is_empty() or is_fixed(name) or pieces().size() >= Contract.MAX_PIECES:
		return ""
	var copy := e.duplicate(true)
	copy["name"] = new_name(String(e.kind))
	var to := position_of(name) + offset
	copy["position"] = point(snap(to) if hangs(name) == null else to)
	pieces().append(copy)
	settle_version()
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
	for r: Dictionary in game().get("rules", []):
		_rename_in(rule_lines(r), name, to)
	return ""


func remove(name: String) -> void:
	if is_fixed(name):
		return
	var list := pieces()
	for i in list.size():
		if list[i] is Dictionary and list[i].get("name") == name:
			list.remove_at(i)
			settle_version()
			return


## The pieces', spawns' and game's state, for undo.
func snapshot() -> Dictionary:
	return {pieces = pieces().duplicate(true), spawns = spawns().duplicate(true),
		game = game().duplicate(true) if has_game() else null, version = doc.get("version")}


func restore(snap: Dictionary) -> void:
	doc["pieces"] = (snap.pieces as Array).duplicate(true)
	if doc.get("spawns") is Array or not (snap.spawns as Array).is_empty():
		doc["spawns"] = (snap.spawns as Array).duplicate(true)
	if (doc.pieces as Array).is_empty():
		doc.erase("pieces")
	if snap.game == null:
		doc.erase("game")
	else:
		doc["game"] = (snap.game as Dictionary).duplicate(true)
	if snap.version != null:
		doc["version"] = snap.version


## Spawn points: the source's and its spawn pieces' [{name, title,
## position: Vector3}].
func spawn_points() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for it in items():
		if lib.is_spawn(it.kind):
			out.append({name = it.name, title = label(it.name), position = it.position})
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
	for it in items():
		if it.fixed:
			continue
		var t := lib.template(it.kind)
		var why := _check_kind(it.kind, settings(it.name))
		if why != "":
			out.append(_problem(t, it.name, why))
			continue
		var s := settings(it.name)
		for p: Dictionary in t.get("params", []):
			why = check_value(p, s.get(p.name))
			if why != "":
				out.append(_problem(t, it.name, why))
	if pieces().size() > Contract.MAX_PIECES:
		out.append({name = "", text = tr("A space has at most %d pieces.") % Contract.MAX_PIECES})
	if items().filter(func(it: Dictionary) -> bool: return it.kind == "picture").size() > Contract.MAX_PICTURES:
		out.append({name = "", text = tr("A space has at most %d pictures.") % Contract.MAX_PICTURES})
	return out


func _problem(t: Dictionary, name: String, why: String) -> Dictionary:
	return {name = name, text = "%s “%s”: %s" % [tr(t.title), label(name), why]}


## What a kind needs besides good settings: a game for the pieces that are
## for one, and that a pick-up gives something the game has.
func _check_kind(kind: String, s: Dictionary) -> String:
	if lib.template(kind).get("game", false) and not has_game():
		return tr("it is for a game. Turn one on with the Game tool, or delete it.")
	if kind == "pickup" and s.gives == "life" and lives() == 0:
		return tr("the game has no lives. Set how many under Game, Setup.")
	if kind == "pickup" and s.gives == "counter" and String(s.counter) == "":
		return tr("pick which counter it gives.")
	return ""


## Why wsd would refuse `v` for param or line field `p`, or "". `roles` says
## who a line can be for (CreatorLines).
func check_value(p: Dictionary, v: Variant, roles := {}) -> String:
	var title := tr(String(p.title))
	if p.get("optional", false) and v is String and v == "":
		return ""
	match String(p.type):
		"address":
			if String(v).strip_edges() == "":
				return tr("say where %s goes.") % title.to_lower()
		"spawn":
			if String(v) == "":
				return tr("pick a spawn point for %s.") % title.to_lower()
			if not lib.is_spawn(kind_of(String(v))) and not is_fixed(String(v)):
				return tr("there is no spawn point “%s” any more.") % pretty(String(v))
		"piece":
			return _check_piece(p, String(v), title)
		"counter":
			if String(v) == "":
				return tr("pick a counter.")
			if String(v) not in counters():
				return tr("there is no counter “%s” any more.") % pretty(String(v))
		"team", "who":
			if team_number(String(v)) > teams().size():
				return tr("there is no %s any more.") % team_name(String(v)).to_lower()
			if v == "player" and not roles.get("player", false) or v == "team" and not roles.get("team", false):
				return tr("nobody did anything here: pick who it is for.")
		"text":
			if p.get("charset") == "font":
				for ch in String(v).to_upper():
					if not (lib.font.get("glyphs", {}) as Dictionary).has(ch):
						return tr("block letters have A to Z, 0 to 9 and spaces, not “%s”.") % ch
		"choice":
			if has_game() and team_number(String(v)) > maxi(teams().size(), 1):
				return tr("there is no %s any more.") % team_name(String(v)).to_lower()
		"steps":
			var lines := CreatorLines.new(self)
			var wrong := lines.check_lines(CreatorLibrary.if_lines(v), CreatorLibrary.then_lines(v), CreatorLines.event_roles(p))
			if not wrong.is_empty():
				var all: Array = CreatorLibrary.if_lines(v) if wrong.part == CreatorLines.Part.IF else CreatorLibrary.then_lines(v)
				var def := lines.def_of(wrong.part, all[wrong.index])
				return "%s: %s" % [tr(String(def.get("title", ""))), wrong.text]
	return ""


## Every line of a game rule with its definition: [{line, def}].
func rule_lines(rule: Dictionary) -> Array[Dictionary]:
	var out := _lines({"if": rule.get("if", []), "then": rule.get("then", [])})
	if rule.get("when") is Dictionary:
		out.push_front({line = rule.when, def = lib.whens.get(String(rule.when.get("on", "")), {})})
	return out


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
		return tr("pick a piece for %s.") % title.to_lower()
	if not has(v) or is_fixed(v):
		return tr("there is no piece “%s” any more.") % pretty(v)
	var kind := kind_of(v)
	if p.has("kinds") and kind not in (p.kinds as Array):
		return tr("“%s” is not the right kind of piece.") % label(v)
	if p.has("answers") and String(p.answers) not in lib.answers(kind):
		return tr("“%s” can't do that.") % label(v)
	if p.has("event") and not (lib.template(kind).get("events", {}) as Dictionary).has(String(p.event)):
		return tr("“%s” is not the right kind of piece.") % label(v)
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
				_rename_in(_lines(own[k]), from, to)


static func _rename_in(lines: Array[Dictionary], from: String, to: String) -> void:
	for line in lines:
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
