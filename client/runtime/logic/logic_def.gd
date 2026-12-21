class_name LogicDef
extends RefCounted
## A space's public logic file, logic.json ("webspace-logic/1", docs/logic.md):
## the parts the room's logic changes and the app draws or sends input for.
## The rules live in logic/rules.json on the server and never reach the app.
##
## parse() runs on a worker thread (SpaceLogic): it only reads text and
## makes plain values. It is strict about types and limits, the same ones
## wsd checks (server/internal/logic/schema.go), and skips a bad entry
## rather than failing the whole file, so one typo never hides the rest.

const FORMAT := "webspace-logic/1"
## Bytes; the server refuses bigger files too.
const MAX_BYTES := 256 * 1024
## Entries of each kind, and nodes per thing or light.
const MAX_ENTRIES := 64
const MAX_NODES := 32
const MAX_NAME := 32
const MAX_PROMPT := 40
const DEFAULT_RANGE := 2.5
const MAX_RANGE := 10.0
const MAX_ENERGY := 100.0
## NPCs (v0.3 M17): metres a second, and how near a visitor fires npc.near.
const DEFAULT_NPC_SPEED := 1.4
const MAX_NPC_SPEED := 6.0
const MAX_NOTICE := 20.0
## Pane styles: a dialogue pane (v0.3 M17.11) shows its NPC's portrait.
const PANE_STYLES := ["", "dialogue"]
## Prop sets and HUD stats (v0.3 M18, server/internal/logic/sets.go).
const MAX_SETS := 16
const MAX_SET_ITEMS := 256
const MAX_SET_MODELS := 16
const MAX_SET_LABEL := 40
## Chips a space may declare (0.4.0: 6); the app shows the first
## MAX_HUD_SHOWN whose `if` holds.
const MAX_HUD := 6
const MAX_HUD_SHOWN := 3
const MAX_HUD_LABEL := 24
## Build canvases (0.4.0 M20, server/internal/logic/canvas.go).
const MAX_CANVASES := 32
const MAX_CANVAS_SIDE := 32
const MAX_CANVAS_COLOURS := 63
const MAX_PALETTES := 16
const MIN_CANVAS_VOXEL := 0.0625
const MAX_CANVAS_VOXEL := 1.0
const DEFAULT_CANVAS_RANGE := 4.0

## name -> {nodes: PackedStringArray, visible: bool}
var things := {}
## name -> {nodes: PackedStringArray, on: bool, color: Color or null, energy: float (-1 = the scene's)}
var lights := {}
## name -> {box: AABB}
var zones := {}
## name -> {at: Vector3, range: float, prompt: String, nodes: PackedStringArray}
var interactables := {}
## name -> {document: String, focus: float, visible: bool, style: String, npc: String}
var panes := {}
## name -> {file: String, volume: float}
var sounds := {}
## name -> {node: String (the portal's node), active: bool} (v0.3 M16)
var portals := {}
## name -> {title: String, avatar: String, model: String, at: Vector3, yaw: float,
## speed: float, visible: bool, prompt: String, range: float, notice: float,
## look_at_players: bool} (v0.3 M17). title is the name over its head.
var npcs := {}
## name -> {points: PackedVector3Array, yaw: float (degrees), models: {model: file},
## initial: String, labels: PackedStringArray, prompts: {model: prompt}, range: float}
## (v0.3 M18). Items are addressed by index into points.
var sets := {}
## name -> {at: Vector3 (low corner), size: Vector3i, voxel: float, yaw: float
## (0, 90, 180 or 270), palette: PackedColorArray (sRGB; colour i is
## palette[i - 1]), prompt: String, range: float, initial: String (a .vox
## of the starting blocks, shown until the room sends the cells)} (0.4.0
## M20). Who may build, the cells and the blueprint outline come from the
## room.
var canvases := {}
## name -> PackedColorArray: palettes canvases share.
var palettes := {}
## HUD stat chips: [{icon: StringName, label: String, value: String (a
## binding, or "" for a timer chip), timer: String (a timer's name, or ""),
## when: String (a condition: a binding or "!" and one, or "" for always)}].
var hud: Array[Dictionary] = []
## The oldest app the space works in ("" any); wsd turns older ones away.
var min_app := ""
## What was skipped and why (the debug menu shows them).
var problems: PackedStringArray = []


## Parses logic.json text. Returns null when it is not a logic file at all.
static func parse(text: String) -> LogicDef:
	if text.length() > MAX_BYTES:
		return null
	var json := JSON.new()
	if json.parse(text) != OK:  # quietly: a space's file, not our bug
		return null
	var data: Variant = json.data
	if not data is Dictionary or data.get("format") != FORMAT:
		return null
	var d := LogicDef.new()
	d.things = d._section(data, "things", d._thing)
	d.lights = d._section(data, "lights", d._light)
	d.zones = d._section(data, "zones", d._zone)
	d.interactables = d._section(data, "interactables", d._interactable)
	d.panes = d._section(data, "panes", d._pane)
	d.sounds = d._section(data, "sounds", d._sound)
	d.portals = d._section(data, "portals", d._portal)
	d.npcs = d._section(data, "npcs", d._npc)
	d.sets = d._section(data, "sets", d._prop_set)
	if d.sets.size() > MAX_SETS:
		d.problems.append("sets: more than %d" % MAX_SETS)
	for name: String in d.sets.keys():
		if d.interactables.has(name) or d.npcs.has(name):
			d.sets.erase(name)
			d.problems.append("sets.%s: an interactable or NPC has the same name" % name)
	d.palettes = d._palettes(data.get("palettes", {}))
	d.canvases = d._section(data, "canvases", d._canvas)
	if d.canvases.size() > MAX_CANVASES:
		d.problems.append("canvases: more than %d" % MAX_CANVASES)
	for name: String in d.canvases.keys():
		if d.interactables.has(name) or d.npcs.has(name) or d.sets.has(name):
			d.canvases.erase(name)
			d.problems.append("canvases.%s: an interactable, NPC or prop set has the same name" % name)
	d.hud = d._hud(data.get("hud", []))
	d.min_app = _text(data.get("min_app"), 16)
	for name: String in d.npcs:
		if d.npcs[name].title == "" and d.npcs[name].model == "":
			d.npcs[name].title = name  # a person shows its key; an untitled creature shows no tag
		if d.interactables.has(name):  # wsd refuses the file; keep the interactable
			d.npcs.erase(name)
			d.problems.append("npcs.%s: an interactable has the same name" % name)
	for name: String in d.portals:
		if d.portals[name].node == "":
			d.portals[name].node = name
	return d


## Names are letters, digits and _, starting with a letter or _ (so they
## read the same in rule expressions).
static func is_name(s: Variant) -> bool:
	if not s is String or s.is_empty() or s.length() > MAX_NAME:
		return false
	var first: int = s.unicode_at(0)
	if not (_letter(first) or first == 95):
		return false
	for i in s.length():
		var c: int = s.unicode_at(i)
		if not (_letter(c) or c == 95 or (c >= 48 and c <= 57)):
			return false
	return true


## True when the file has nothing a visitor can press.
func is_empty() -> bool:
	return things.is_empty() and lights.is_empty() and interactables.is_empty() and panes.is_empty() \
		and npcs.is_empty() and sets.is_empty() and canvases.is_empty()


func _section(data: Dictionary, key: String, read: Callable) -> Dictionary:
	var out := {}
	var v: Variant = data.get(key, {})
	if not v is Dictionary:
		problems.append("%s: not an object" % key)
		return out
	for name: Variant in v:
		if out.size() >= MAX_ENTRIES:
			problems.append("%s: more than %d" % [key, MAX_ENTRIES])
			break
		if not is_name(name):
			problems.append("%s: bad name %s" % [key, str(name).left(40)])
			continue
		var entry: Variant = v[name]
		var parsed: Variant = read.call(entry) if entry is Dictionary else null
		if parsed == null:
			problems.append("%s.%s: skipped" % [key, name])
			continue
		out[name] = parsed
	return out


func _thing(e: Dictionary) -> Variant:
	var nodes := _nodes(e.get("nodes"))
	if nodes.is_empty():
		return null
	return {nodes = nodes, visible = e.get("visible", true) != false}


func _light(e: Dictionary) -> Variant:
	var nodes := _nodes(e.get("nodes"))
	if nodes.is_empty():
		return null
	var color: Variant = null
	if e.get("color") is String and Color.html_is_valid(e.color):
		color = Color.html(e.color)
	var energy := -1.0
	if e.get("energy") is float or e.get("energy") is int:
		energy = clampf(float(e.energy), 0.0, MAX_ENERGY)
	return {nodes = nodes, on = e.get("on", true) != false, color = color, energy = energy}


func _portal(e: Dictionary) -> Variant:
	var node: Variant = e.get("node", "")
	if not node is String or node.length() > 128:
		return null
	return {node = node, active = e.get("active", true) != false}


func _zone(e: Dictionary) -> Variant:
	var box: Variant = e.get("box")
	if not box is Array or box.size() != 2:
		return null
	var lo: Variant = _vec(box[0])
	var hi: Variant = _vec(box[1])
	if lo == null or hi == null:
		return null
	return {box = AABB(lo, hi - lo).abs()}


func _interactable(e: Dictionary) -> Variant:
	var at: Variant = _vec(e.get("at"))
	if at == null:
		return null
	var r := DEFAULT_RANGE
	if e.get("range") is float or e.get("range") is int:
		r = clampf(float(e.range), 0.1, MAX_RANGE)
	var prompt: String = e.get("prompt") if e.get("prompt") is String else ""
	return {at = at, range = r, prompt = prompt.left(MAX_PROMPT), nodes = _nodes(e.get("nodes", []))}


func _pane(e: Dictionary) -> Variant:
	var focus := 0.0
	if e.get("focus") is float or e.get("focus") is int:
		focus = clampf(float(e.focus), 0.0, MAX_RANGE)
	var doc: String = e.get("document") if e.get("document") is String else ""
	var style: String = e.get("style") if e.get("style") in PANE_STYLES else ""
	var npc: String = e.get("npc") if is_name(e.get("npc")) else ""
	return {document = doc.left(256), focus = focus, visible = e.get("visible") == true, style = style, npc = npc}


func _npc(e: Dictionary) -> Variant:
	var at: Variant = _vec(e.get("at"))
	if at == null:
		return null
	var out := {at = at, title = _text(e.get("name"), MAX_NAME), avatar = _text(e.get("avatar"), 256),
		model = _text(e.get("model"), 256), prompt = _text(e.get("prompt"), MAX_PROMPT),
		visible = e.get("visible", true) != false, look_at_players = e.get("look_at_players") == true}
	out.yaw = _num(e.get("yaw"), 0.0, -360.0, 360.0)
	out.speed = _num(e.get("speed"), DEFAULT_NPC_SPEED, 0.01, MAX_NPC_SPEED)
	out.range = _num(e.get("range"), DEFAULT_RANGE, 0.1, MAX_RANGE)
	out.notice = _num(e.get("notice"), 0.0, 0.0, MAX_NOTICE)
	return out


func _prop_set(e: Dictionary) -> Variant:
	var points := PackedVector3Array()
	var grid: Variant = e.get("grid")
	if grid is Dictionary:
		var at: Variant = _vec(grid.get("at"))
		var step: Variant = grid.get("step")
		var cols := int(_num(grid.get("columns"), 0, 0, MAX_SET_ITEMS))
		var rows := int(_num(grid.get("rows"), 0, 0, MAX_SET_ITEMS))
		if at == null or not step is Array or step.size() != 2 or cols * rows > MAX_SET_ITEMS:
			return null
		var dx := _num(step[0], 0.0, -1000.0, 1000.0)
		var dz := _num(step[1], 0.0, -1000.0, 1000.0)
		for r in rows:
			for c in cols:
				points.append(at + Vector3(c * dx, 0, r * dz))
	elif e.get("positions") is Array:
		for p: Variant in e.positions:
			var v: Variant = _vec(p)
			if v == null or points.size() >= MAX_SET_ITEMS:
				return null
			points.append(v)
	var models := {}
	if e.get("models") is Dictionary:
		for m: Variant in e.models:
			var file := _text(e.models[m], 256)
			if is_name(m) and file.get_extension().to_lower() == "glb" and models.size() < MAX_SET_MODELS:
				models[m] = file
	if points.is_empty() or models.is_empty():
		return null
	var prompts := {}
	if e.get("prompts") is Dictionary:
		for m: Variant in e.prompts:
			if models.has(m):
				prompts[m] = _text(e.prompts[m], MAX_PROMPT)
	var labels := PackedStringArray()
	if e.get("labels") is Array:
		for l: Variant in (e.labels as Array).slice(0, points.size()):
			labels.append(_text(l, MAX_SET_LABEL))
	var initial := _text(e.get("initial"), MAX_NAME)
	return {points = points, yaw = _num(e.get("yaw"), 0.0, -360.0, 360.0), models = models,
		initial = initial if models.has(initial) else "", labels = labels, prompts = prompts,
		range = _num(e.get("range"), DEFAULT_RANGE, 0.1, MAX_RANGE)}


func _palettes(v: Variant) -> Dictionary:
	var out := {}
	if not v is Dictionary:
		problems.append("palettes: not an object")
		return out
	for name: Variant in v:
		var colours: Variant = _colours(v[name])
		if not is_name(name) or colours == null or out.size() >= MAX_PALETTES:
			problems.append("palettes.%s: skipped" % str(name).left(40))
			continue
		out[name] = colours
	return out


## A palette: a list of "#rrggbb", 1 to MAX_CANVAS_COLOURS, or null.
static func _colours(v: Variant) -> Variant:
	if not v is Array or v.is_empty() or v.size() > MAX_CANVAS_COLOURS:
		return null
	var out := PackedColorArray()
	for c: Variant in v:
		if not c is String or (c as String).length() != 7 or not (c as String).begins_with("#") \
				or not (c as String).substr(1).is_valid_hex_number():
			return null
		out.append(Color.html(c))
	return out


func _canvas(e: Dictionary) -> Variant:
	var at: Variant = _vec(e.get("at"))
	var size: Variant = e.get("size")
	if at == null or not size is Array or size.size() != 3:
		return null
	var cells := Vector3i.ZERO
	for k in 3:
		var n: Variant = size[k]
		if not (n is float or n is int) or float(n) != floorf(float(n)) or n < 1 or n > MAX_CANVAS_SIDE:
			return null
		cells[k] = int(n)
	var voxel: Variant = e.get("voxel")
	if not (voxel is float or voxel is int) or voxel < MIN_CANVAS_VOXEL or voxel > MAX_CANVAS_VOXEL:
		return null
	var yaw := float(e.get("yaw", 0)) if (e.get("yaw", 0) is float or e.get("yaw", 0) is int) else -1.0
	if not [0.0, 90.0, 180.0, 270.0].has(yaw):
		return null
	var initial := _text(e.get("initial"), 256)
	var pal: Variant = e.get("palette")
	var colours: Variant = palettes.get(pal) if pal is String else _colours(pal)
	if colours == null:
		return null
	return {at = at, size = cells, voxel = float(voxel), yaw = yaw, palette = colours,
		prompt = _text(e.get("prompt"), MAX_PROMPT), range = _num(e.get("range"), DEFAULT_CANVAS_RANGE, 0.1, MAX_RANGE),
		initial = initial if initial.get_extension().to_lower() == "vox" else ""}


func _hud(v: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not v is Array:
		problems.append("hud: not a list")
		return out
	for e: Variant in v:
		if out.size() >= MAX_HUD:
			problems.append("hud: more than %d" % MAX_HUD)
			break
		var d: Dictionary = e if e is Dictionary else {}
		var value := _text(d.get("value"), 64)
		var timer := _text(d.get("timer"), 32)
		var when := _text(d.get("if"), 64)
		var label := _text(d.get("label"), MAX_HUD_LABEL)
		var bound := value.count(".") == 1 if timer == "" else value == ""
		if not bound or label == "" or (when != "" and when.trim_prefix("!").count(".") != 1):
			problems.append("hud[%d]: skipped" % out.size())
			continue
		out.append({icon = StringName(_text(d.get("icon"), 40)), label = label, value = value, timer = timer, when = when})
	return out


static func _text(v: Variant, most: int) -> String:
	return (v as String).left(most) if v is String else ""


static func _num(v: Variant, default: float, lo: float, hi: float) -> float:
	if (v is float or v is int) and is_finite(float(v)) and float(v) != 0.0:
		return clampf(float(v), lo, hi)
	return default


func _sound(e: Dictionary) -> Variant:
	var file: Variant = e.get("file")
	if not file is String or file.is_empty() or file.length() > 256:
		return null
	var volume := 1.0
	if e.get("volume") is float or e.get("volume") is int:
		volume = clampf(float(e.volume), 0.0, 1.0)
	return {file = file, volume = volume, confetti = e.get("confetti") == true}


func _nodes(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if not v is Array:
		return out
	for n: Variant in v:
		if n is String and not n.is_empty() and n.length() <= 128 and out.size() < MAX_NODES:
			out.append(n)
	return out


static func _vec(v: Variant) -> Variant:
	if not v is Array or v.size() != 3:
		return null
	for x: Variant in v:
		if not (x is float or x is int) or not is_finite(float(x)):
			return null
	return Vector3(v[0], v[1], v[2])


static func _letter(c: int) -> bool:
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
