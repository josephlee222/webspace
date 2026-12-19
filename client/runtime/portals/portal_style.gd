class_name PortalStyle
extends RefCounted
## How a portal looks, sounds and travels (v0.3 M16, docs/portals.md#styles):
## the "ws:portal_style" extras on an OMI_link node. Every key is optional.
## A value this app does not know falls back to the plain look, so a newer
## space never breaks an older app; `wsd validate` tells authors why.
##
## The lists match docs/schemas/portal-style.schema.json and the server's
## portalstyle package (tests compare them).

const EXTRA := "ws:portal_style"

const FRAMES := ["none", "arch", "ring", "door", "gate"]
const SURFACES := ["none", "clear", "swirl", "shimmer", "stars", "fire", "preview"]
const PARTICLES := ["none", "sparkles", "embers", "snow", "bubbles", "leaves"]
const TRANSITIONS := ["fade", "iris", "warp", "white", "ink"]
const ARRIVES := ["none", "ring", "sparkle"]
const SOUNDS := ["none", "chimes", "hum", "wind", "water"]
const ENTER_SOUNDS := ["none", "whoosh", "bell", "pop"]
const KEYS := [
	"arrive", "color", "enter_sound", "frame", "label", "particles", "scroll", "sound", "surface", "texture",
	"transition",
]
const MAX_LABEL := 48
const MAX_PATH := 256
const MAX_SCROLL := 4.0
## Longest style written as JSON text.
const MAX_TEXT := 4096
const TEXTURE_EXTENSIONS := ["png", "jpg", "jpeg", "ktx2"]
## The colour when a style names none: the plain pane's blue.
const DEFAULT_COLOR := Color(0.35, 0.7, 1.0)

## "" means the key was missing or not understood: draw what a plain portal
## draws.
var frame := ""
var surface := ""
## A picture in the space folder, relative to the scene file.
var texture := ""
## Repeats a second the texture drifts by.
var scroll := Vector2.ZERO
var particles := ""
## A built-in name or an .ogg file in the space folder (M16-B plays them).
var sound := ""
var enter_sound := ""
var transition := ""
var arrive := ""
var color := DEFAULT_COLOR
var has_color := false
var label := ""


## Reads a style from the extras value: an object, or JSON text (Blender
## custom properties are text). Null when there is nothing usable. Safe on
## a worker thread (the glTF import).
static func parse(value: Variant) -> PortalStyle:
	if value is String and value.length() <= MAX_TEXT:
		var json := JSON.new()
		value = json.data if json.parse(value) == OK else null
	if not value is Dictionary:
		return null
	var d: Dictionary = value
	var s := PortalStyle.new()
	s.frame = _pick(d, "frame", FRAMES)
	s.surface = _pick(d, "surface", SURFACES)
	s.particles = _pick(d, "particles", PARTICLES)
	s.transition = _pick(d, "transition", TRANSITIONS)
	s.arrive = _pick(d, "arrive", ARRIVES)
	s.sound = _sound(d, "sound", SOUNDS)
	s.enter_sound = _sound(d, "enter_sound", ENTER_SOUNDS)
	var tex = d.get("texture")
	if tex is String and is_inside_folder(tex) and tex.get_extension().to_lower() in TEXTURE_EXTENSIONS:
		s.texture = tex
	var sc = d.get("scroll")
	if sc is Array and sc.size() == 2 and (sc[0] is float or sc[0] is int) and (sc[1] is float or sc[1] is int):
		s.scroll = Vector2(clampf(sc[0], -MAX_SCROLL, MAX_SCROLL), clampf(sc[1], -MAX_SCROLL, MAX_SCROLL))
	var c = d.get("color")
	if c is String and c.length() == 7 and c.begins_with("#") and c.substr(1).is_valid_hex_number():
		s.color = Color.html(c)
		s.has_color = true
	var l = d.get("label")
	if l is String:
		s.label = l.strip_edges().left(MAX_LABEL)
	return s


## True when the style asks for anything this app draws.
func is_plain() -> bool:
	return frame in ["", "none"] and surface == "" and texture == "" and particles in ["", "none"] and label == ""


## A path inside the space folder: relative, no "..", no scheme.
static func is_inside_folder(path: String) -> bool:
	if path.is_empty() or path.length() > MAX_PATH or path.begins_with("/") or path.contains("\\") \
			or path.contains("://"):
		return false
	var simple := path.simplify_path()
	return simple != ".." and not simple.begins_with("../")


static func _pick(d: Dictionary, key: String, allowed: Array) -> String:
	var v = d.get(key)
	return v if v is String and v in allowed else ""


static func _sound(d: Dictionary, key: String, built_in: Array) -> String:
	var v = d.get(key)
	if not v is String:
		return ""
	if v in built_in:
		return v
	return v if v.get_extension().to_lower() == "ogg" and is_inside_folder(v) else ""
