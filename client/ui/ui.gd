extends Node
## The UI kit's entry point (plan M6.18), registered as the `Ui` autoload.
##
## The look lives in one file, res://ui/theme.tres, which project.godot sets
## as the project theme, so every Control uses it with no per-screen setup.
## Sizes in that file are dp at UI size 1.0. set_ui_scale() rewrites the
## project theme's sizes from an untouched copy, so restyling stays a
## theme.tres edit and the UI size setting (0.8x to 1.5x) needs no code in
## the screens.
##
## Icons are Lucide SVGs rasterised at the exact pixel size they are drawn
## at (see UiIcons), tinted white so Button's icon colours and modulate tint
## them.

signal scale_changed(scale: float)

const THEME_PATH := "res://ui/theme.tres"
const MIN_SCALE := 0.8
const MAX_SCALE := 1.5
## Compact (phone) layout below this short side, in dp (plan M6.11).
const COMPACT_SHORT_SIDE := 600.0
## Smallest touch target a kit control may have, in dp.
const MIN_TOUCH := 44.0

var ui_scale := 1.0

var _base: Theme
var _icons := {}  # "name@px" -> Texture2D


func _ready() -> void:
	set_ui_scale(UserSettings.ui_scale())


## Sets the UI size. Theme sizes, icons and kit controls follow at once.
func set_ui_scale(value: float) -> void:
	value = clampf(value, MIN_SCALE, MAX_SCALE)
	var theme := ThemeDB.get_project_theme()
	if theme == null:
		push_error("Ui: no project theme; set gui/theme/custom to %s" % THEME_PATH)
		return
	if _base == null:
		_base = ResourceLoader.load(THEME_PATH, "", ResourceLoader.CACHE_MODE_IGNORE) as Theme
	ui_scale = value
	scale_theme(_base, theme, value)
	_icons.clear()
	get_tree().root.propagate_notification(Control.NOTIFICATION_THEME_CHANGED)
	scale_changed.emit(value)


## dp at the current UI size to canvas units.
func dp(value: float) -> float:
	return value * ui_scale


## A palette colour from the theme (type "Palette"): bg, surface, text,
## muted, accent, link, warn, danger and the rest in theme.tres.
func color(name: StringName) -> Color:
	return ThemeDB.get_project_theme().get_color(name, &"Palette")


## Icon `name` (a file in res://ui/icons, without .svg) at `size_dp`.
func icon(name: StringName, size_dp := 20.0) -> Texture2D:
	var logical := size_dp * ui_scale
	var px := maxi(1, roundi(logical * _canvas_scale()))
	var key := "%s@%d" % [name, px]
	if not _icons.has(key):
		_icons[key] = UiIcons.texture(name, px, logical)
	return _icons[key]


## True when the viewport's short side is under 600 dp: phone layout.
func is_compact(viewport: Viewport = null) -> bool:
	var vp := viewport if viewport else get_tree().root
	var size := vp.get_visible_rect().size
	return minf(size.x, size.y) < COMPACT_SHORT_SIDE * ui_scale


## Writes `base` scaled by `factor` into `target` (both Themes with the same
## items): font sizes, constants and stylebox margins, radii, borders and
## shadows. Colours and fonts are copied as they are.
static func scale_theme(base: Theme, target: Theme, factor: float) -> void:
	target.set_block_signals(true)
	target.default_font = base.default_font
	target.default_font_size = roundi(base.default_font_size * factor)
	for type in base.get_type_list():
		var variation := base.get_type_variation_base(type)
		if variation != &"":
			target.set_type_variation(type, variation)
		for name in base.get_font_size_list(type):
			target.set_font_size(name, type, roundi(base.get_font_size(name, type) * factor))
		for name in base.get_constant_list(type):
			target.set_constant(name, type, roundi(base.get_constant(name, type) * factor))
		for name in base.get_color_list(type):
			target.set_color(name, type, base.get_color(name, type))
		for name in base.get_font_list(type):
			target.set_font(name, type, base.get_font(name, type))
		for name in base.get_icon_list(type):
			target.set_icon(name, type, base.get_icon(name, type))
		for name in base.get_stylebox_list(type):
			target.set_stylebox(name, type, _scaled_box(base.get_stylebox(name, type), factor))
	target.set_block_signals(false)
	target.emit_changed()


static func _scaled_box(box: StyleBox, factor: float) -> StyleBox:
	var out := box.duplicate() as StyleBox
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		var m := box.get_content_margin(side)
		if m >= 0.0:
			out.set_content_margin(side, roundf(m * factor))
	var flat := box as StyleBoxFlat
	if flat:
		var o := out as StyleBoxFlat
		for corner in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_RIGHT, CORNER_BOTTOM_LEFT]:
			o.set_corner_radius(corner, roundi(flat.get_corner_radius(corner) * factor))
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			var w := flat.get_border_width(side)
			o.set_border_width(side, maxi(1, roundi(w * factor)) if w > 0 else 0)
			o.set_expand_margin(side, flat.get_expand_margin(side) * factor)
		o.shadow_size = roundi(flat.shadow_size * factor)
		o.shadow_offset = flat.shadow_offset * factor
	return out


## Canvas units to window pixels (stretch mode and screen scale), so icons
## rasterise at the size they are shown.
func _canvas_scale() -> float:
	var root := get_tree().root
	return maxf(root.get_final_transform().get_scale().x, 1.0)
