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
	for name: String in d.npcs:
		if d.npcs[name].title == "":
			d.npcs[name].title = name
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
		and npcs.is_empty()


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
	return {file = file, volume = volume}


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
