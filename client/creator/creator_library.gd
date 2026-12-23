class_name CreatorLibrary
extends RefCounted
## The piece library as the editor reads it (docs/pieces.md): the
## webspace-piece/1 templates (what the Pieces sheet lists and the inspector
## shows), the When, If and Then lines (steps.json) and the block font piece previews
## draw letters with. They live in server/internal/pieces/library, where wsd
## expands pieces with them; build.py copies them into res://creator/pieces
## before every import (not committed), so neither the app nor wsd knows any
## one piece.
##
## Read once and shared (shared()); everything here is read-only.

const DIR := "res://creator/pieces"
const STEPS_FILE := "steps.json"
const FONT_FILE := "font.json"
const FORMAT := "webspace-piece/1"
const STEPS_FORMAT := "webspace-piece-steps/1"
## Sheet order; titles and icons for the category chips and rows.
const CATEGORIES: Array[Dictionary] = [
	{name = "arrive", title = "Arrive and leave", icon = &"map-pin"},
	{name = "signs", title = "Signs", icon = &"signpost"},
	{name = "light_sound", title = "Light and sound", icon = &"lightbulb"},
	{name = "people", title = "People", icon = &"users"},
	{name = "interactive", title = "Buttons and doors", icon = &"door-open"},
	{name = "games", title = "Games", icon = &"gamepad-2"},
]
## The built-in sounds a "sound" setting picks from (library/sounds), with their names.
const SOUNDS := {"chime": "Chime", "click": "Click", "coin": "Coin", "door": "Door", "fanfare": "Fanfare",
	"tune": "Tune", "whoosh": "Whoosh"}

static var _shared: CreatorLibrary

## kind -> template dictionary, in sheet order (category, then title).
var templates := {}
## Then lines: name -> {title, player, game, fields, ...}.
var steps := {}
## If lines, and what starts a game's rule (docs/game-rules.md), the same way.
var ifs := {}
var whens := {}
## The block font: {height, glyphs: {char: [rows]}}.
var font := {}
var error := ""


static func shared() -> CreatorLibrary:
	if _shared == null:
		_shared = CreatorLibrary.new()
		_shared.load_from(DIR)
	return _shared


## Reads the library from `dir`; `error` says what was wrong, if anything.
func load_from(dir: String) -> void:
	templates.clear()
	var found: Array[Dictionary] = []
	for file in DirAccess.get_files_at(dir):
		if not file.ends_with(".json") or file in [STEPS_FILE, FONT_FILE]:
			continue
		var t: Variant = _read(dir.path_join(file))
		if t is Dictionary and t.get("format") == FORMAT and String(t.get("kind", "")) == file.get_basename():
			found.append(t)
		else:
			error = tr("%s is not a piece template") % file
	var order := CATEGORIES.map(func(c: Dictionary) -> String: return c.name)
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := order.find(a.category)
		var cb := order.find(b.category)
		return ca < cb if ca != cb else String(a.title) < String(b.title))
	for t in found:
		templates[String(t.kind)] = t
	var s: Variant = _read(dir.path_join(STEPS_FILE))
	var good: bool = s is Dictionary and s.get("format") == STEPS_FORMAT
	steps = s.get("steps", {}) if good else {}
	ifs = s.get("if", {}) if good else {}
	whens = s.get("when", {}) if good else {}
	var f: Variant = _read(dir.path_join(FONT_FILE))
	font = f if f is Dictionary else {}
	if templates.is_empty() or steps.is_empty():
		error = tr("the piece library is missing from %s") % dir


func has(kind: String) -> bool:
	return templates.has(kind)


func template(kind: String) -> Dictionary:
	return templates.get(kind, {})


## The template's params: [{name, type, title, default, ...}].
func params(kind: String) -> Array:
	return template(kind).get("params", [])


## One param of a kind's template, or {}.
func param(kind: String, name: String) -> Dictionary:
	for p: Dictionary in params(kind):
		if p.name == name:
			return p
	return {}


## Kinds in sheet order, of `category` ("" for all) whose title or
## summary holds `text` (any case); `with_game` false leaves out the ones that
## are for a game.
func kinds(category := "", text := "", with_game := true) -> Array[String]:
	var out: Array[String] = []
	var needle := text.strip_edges().to_lower()
	for kind: String in templates:
		var t: Dictionary = templates[kind]
		if category != "" and t.category != category:
			continue
		if t.get("game", false) and not with_game:
			continue
		if needle != "" and not (String(t.title).to_lower().contains(needle) or
				String(t.summary).to_lower().contains(needle)):
			continue
		out.append(kind)
	return out


## Settings a new piece of `kind` starts with: a copy of every default.
func defaults(kind: String) -> Dictionary:
	var out := {}
	for p: Dictionary in params(kind):
		out[p.name] = p.default.duplicate(true) if p.default is Array or p.default is Dictionary else p.default
	return out


## Turn step in degrees: 90 for kinds that only turn in quarter turns.
func yaw_step(kind: String) -> int:
	return int(template(kind).get("yaw_step", 1))


## What other pieces can ask a kind to do (open, show, on, ...).
func answers(kind: String) -> Array:
	return template(kind).get("answers", [])


## People can start at a piece of `kind`, or be sent to it.
func is_spawn(kind: String) -> bool:
	return (template(kind).get("build", {}) as Dictionary).has("spawns")


## The Then lines of a "steps" setting, which is a list of them or
## {"if": [...], "then": [...]}.
static func then_lines(value: Variant) -> Array:
	if value is Dictionary:
		value = value.get("then")
	return value if value is Array else []


## A "steps" setting's If lines.
static func if_lines(value: Variant) -> Array:
	var lines: Variant = value.get("if") if value is Dictionary else null
	return lines if lines is Array else []


## A "steps" setting with these lines: a plain list while there are no If
## lines, which older servers read too.
static func with_lines(ifs_: Array, then: Array) -> Variant:
	return then if ifs_.is_empty() else {"if": ifs_, "then": then}


## A template's icon: its own, else its category's.
static func icon_of(t: Dictionary) -> StringName:
	return StringName(t.get("icon", category(String(t.get("category", ""))).icon))


static func category(name: String) -> Dictionary:
	for c in CATEGORIES:
		if c.name == name:
			return c
	return {name = name, title = name.capitalize(), icon = &"puzzle"}


static func _read(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		return null
	return JSON.parse_string(text)
