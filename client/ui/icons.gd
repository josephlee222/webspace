class_name UiIcons
extends RefCounted
## The icon set (plan M6.18): Lucide SVGs (ISC licence, see
## res://ui/icons/LICENSE), only the ones the app uses. Each file is
## imported with "Keep File" so exports carry the SVG itself and the app
## rasterises it at the pixel size it is drawn at, sharp at any UI size or
## screen density.
##
## To add an icon: copy it from lucide-static (VERSIONS.md) into
## res://ui/icons with a .import file next to it (importer="keep"), and add
## its name to NAMES. test_ui_kit.gd fails if the folder and NAMES differ or
## code asks for a name that is not here.

const DIR := "res://ui/icons"
const NAMES: Array[StringName] = [
	&"app-window", &"armchair", &"arrow-down", &"arrow-up", &"arrow-up-from-line", &"bone", &"bot", &"box",
	&"calendar", &"check", &"chevron-down", &"chevron-left", &"chevron-right", &"chevron-up", &"chevrons-up",
	&"circle", &"circle-alert", &"circle-arrow-up", &"circle-check", &"circle-x", &"clipboard-paste", &"coins",
	&"copy", &"door-open", &"download", &"droplets", &"ellipsis", &"eraser", &"external-link", &"eye", &"eye-off",
	&"file-text", &"file-warning", &"flag", &"flask-conical", &"flip-horizontal-2", &"footprints", &"gamepad-2",
	&"gem", &"hammer", &"hand", &"hard-drive", &"history", &"house", &"image", &"info", &"key-round", &"keyboard",
	&"layers", &"layout-grid", &"leaf", &"lightbulb", &"link", &"loader-circle", &"lock", &"lock-open", &"map-pin",
	&"message-circle", &"message-square-off", &"minus", &"monitor", &"mouse-pointer-2", &"newspaper", &"paint-bucket",
	&"paintbrush", &"party-popper", &"pencil", &"pipette", &"plus", &"pointer", &"presentation", &"puzzle", &"redo-2",
	&"replace", &"rotate-cw", &"route", &"save", &"search", &"search-x", &"send", &"server-crash", &"settings",
	&"share-2", &"shield-alert", &"signpost", &"smile", &"soup", &"sparkles", &"sprout", &"square", &"stamp", &"star",
	&"star-off", &"ticket", &"timer", &"train-front", &"trash-2", &"triangle-alert", &"trophy", &"undo-2", &"upload",
	&"user", &"user-plus", &"user-x", &"users", &"volume-2", &"wifi-off", &"x", &"zap",
]


static func has(name: StringName) -> bool:
	return name in NAMES


## `name` rasterised to `px` pixels square, shown at `logical` canvas units.
## A missing name logs an error and gives a visible placeholder.
static func texture(name: StringName, px: int, logical: float, tint := Color.WHITE) -> Texture2D:
	var img := _rasterise(name, px, tint)
	if img == null:
		push_error("UiIcons: no icon named '%s'" % name)
		img = Image.create_empty(px, px, false, Image.FORMAT_RGBA8)
		img.fill(Color(1, 0, 1))
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(roundi(logical), roundi(logical)))
	return tex


## `name` with a `ring` coloured edge `ring_px` wide round its strokes, so
## it reads over any background like an outlined Label3D (tags over
## avatars, v0.3 M17.9). An Image `px` square, or null.
static func outlined(name: StringName, px: int, tint: Color, ring: Color, ring_px: float) -> Image:
	var back := _rasterise(name, px, ring, 2.0 + 2.0 * ring_px * 24.0 / px)
	var front := _rasterise(name, px, tint)
	if back == null or front == null:
		return null
	back.clear_mipmaps()
	front.clear_mipmaps()
	back.blend_rect(front, Rect2i(Vector2i.ZERO, front.get_size()), Vector2i.ZERO)
	back.generate_mipmaps()
	return back


static func _rasterise(name: StringName, px: int, tint := Color.WHITE, stroke := 0.0) -> Image:
	if not has(name):
		return null
	var svg := FileAccess.get_file_as_string("%s/%s.svg" % [DIR, name])
	if svg.is_empty():
		return null
	if stroke > 0.0:
		svg = svg.replace("stroke-width=\"2\"", "stroke-width=\"%.2f\"" % stroke)
	# White strokes by default, so Button icon colours and modulate tint
	# the icon.
	svg = svg.replace("currentColor", "#" + tint.to_html(false))
	if tint.a < 1.0:
		svg = svg.replace("<svg ", "<svg opacity=\"%.3f\" " % tint.a)
	var img := Image.new()
	if img.load_svg_from_string(svg, px / 24.0) != OK:  # Lucide draws on 24x24
		return null
	img.generate_mipmaps()
	return img
