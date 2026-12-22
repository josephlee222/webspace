extends Node
## The UI kit's entry point, registered as the `Ui` autoload.
##
## The look comes from design tokens (UiTokens) through ThemeBuilder; its
## dark output is saved as res://ui/theme.tres, which project.godot sets as
## the project theme, so every Control uses it with no per-screen setup.
## Sizes are dp at UI size 1.0. set_ui_scale() rewrites the project theme's
## sizes from an unscaled build, and set_scheme() / set_space_accent()
## rebuild that build, so the UI size (0.8x to 1.5x), the colour scheme and
## a space's accent colour need no code in the screens.
##
## Icons are Lucide SVGs rasterised at the exact pixel size they are drawn
## at (see UiIcons), tinted white so Button's icon colours and modulate tint
## them.

signal scale_changed(scale: float)
## The colour scheme or accent changed (after the theme is rebuilt).
signal colors_changed

const THEME_PATH := "res://ui/theme.tres"
const MIN_SCALE := 0.8
const MAX_SCALE := 1.5
## Compact (phone) layout below this short side, in dp.
const COMPACT_SHORT_SIDE := float(UiTokens.COMPACT_SHORT_SIDE)
## Smallest touch target a kit control may have, in dp.
const MIN_TOUCH := 48.0

## The person's UI size multiplier (Settings > UI size, 0.8x to 1.5x).
var ui_scale := 1.0
## Window pixels per dp from the screen's density (Platform.dp_scale).
var dp_scale := 1.0
## The colour scheme (Settings > Theme).
var scheme := UiTokens.Scheme.DARK
## Whether a space may tint the UI with its accent colour (Settings).
var space_colors := true
## The current space's accent colour, transparent for none.
var space_accent := Color(0, 0, 0, 0)

var _base: Theme
var _world: Theme  # world_theme(), built when a control first asks for it
var _icons := {}  # "name@px" -> Texture2D


func _ready() -> void:
	# The app applies the saved scheme, UI size and space colours
	# (AppSettings); the kit itself knows no settings file.
	set_ui_scale(ui_scale)
	# Canvas units are dp: the root window's content scale follows the screen's
	# density instead of stretching a fixed 1280x720 canvas, so a 48 dp button
	# is about 9 mm on every screen.
	if DisplayServer.get_name() != "headless":
		get_tree().root.size_changed.connect(apply_display_scale)
		# A move to a monitor with another density keeps the pixel size, so
		# size_changed alone misses it.
		get_tree().root.dpi_changed.connect(apply_display_scale)
		apply_display_scale()


## Sets the root window's canvas size to its pixel size divided by dp_scale.
## Runs again on resize, rotation and a move to another monitor.
func apply_display_scale() -> void:
	var root := get_tree().root
	var px := Vector2(DisplayServer.window_get_size())
	if px.x <= 0.0 or px.y <= 0.0:
		return
	dp_scale = Platform.dp_scale(DisplayServer.window_get_current_screen())
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	var target := canvas_size(px, dp_scale)
	if root.content_scale_size != target:
		root.content_scale_size = target


## Canvas size in dp for a window of `px` pixels at `scale` pixels per dp.
static func canvas_size(px: Vector2, scale: float) -> Vector2i:
	return Vector2i((px / maxf(scale, 0.01)).round())


## Screen pixels (such as the on-screen keyboard's height) to canvas units.
func screen_to_canvas(px: float) -> float:
	return px / _canvas_scale()


## Sets the UI size. Theme sizes, icons and kit controls follow at once.
func set_ui_scale(value: float) -> void:
	value = clampf(value, MIN_SCALE, MAX_SCALE)
	var theme := ThemeDB.get_project_theme()
	if theme == null:
		push_error("Ui: no project theme; set gui/theme/custom to %s" % THEME_PATH)
		return
	if _base == null:
		_base = _build_base()
	ui_scale = value
	scale_theme(_base, theme, value)
	_icons.clear()
	_add_icons(theme)
	_world = null
	get_tree().root.propagate_notification(Control.NOTIFICATION_THEME_CHANGED)
	scale_changed.emit(value)


## Theme icons that are rasterised at run time (at the screen's pixel
## size), for Controls that draw them untinted: TabBar's close icon and the
## slider's knob would otherwise be white on the light scheme's white.
func _add_icons(theme: Theme) -> void:
	theme.set_icon(&"close", &"TabBar", icon(&"x", 16, theme.get_color(&"muted", &"Palette")))
	for state: StringName in [&"grabber", &"grabber_highlight", &"grabber_disabled"]:
		var ring := &"disabled" if state == &"grabber_disabled" else &"accent"
		theme.set_icon(state, &"HSlider", _knob_icon(theme.get_color(ring, &"Palette")))


## The theme for controls on a dark scrim over the 3D world (WorldPanel): the
## dark scheme's while the light one is on, else null (the project theme is
## dark enough already).
func world_theme() -> Theme:
	if scheme != UiTokens.Scheme.LIGHT:
		return null
	if _world == null:
		_world = Theme.new()
		scale_theme(ThemeBuilder.for_scheme(UiTokens.Scheme.DARK, _accent()), _world, ui_scale)
		_add_icons(_world)
	return _world


## Switches the colour scheme; every Control restyles at once.
func set_scheme(value: UiTokens.Scheme) -> void:
	if value == scheme:
		return
	scheme = value
	_rebuild()


## A space's accent colour (from its manifest), or a transparent colour to
## clear it. Ignored when Settings turns space colours off or the colour
## is hard to read on this scheme (UiTokens.with_accent).
func set_space_accent(value: Color) -> void:
	if value == space_accent:
		return
	space_accent = value
	_rebuild()


func set_space_colors(on: bool) -> void:
	if on == space_colors:
		return
	space_colors = on
	_rebuild()


## The accent a space asks for, transparent for none or when Settings says no.
func _accent() -> Color:
	return space_accent if space_colors else Color(0, 0, 0, 0)


func _build_base() -> Theme:
	var accent := _accent()
	if scheme == UiTokens.Scheme.DARK and accent.a == 0.0:
		# Same as ThemeBuilder's dark output (test_ui_tokens), already on disk.
		return ResourceLoader.load(THEME_PATH, "", ResourceLoader.CACHE_MODE_IGNORE) as Theme
	return ThemeBuilder.for_scheme(scheme, accent)


func _rebuild() -> void:
	_base = _build_base()
	set_ui_scale(ui_scale)
	colors_changed.emit()


## dp at the current UI size to canvas units.
func dp(value: float) -> float:
	return value * ui_scale


## dp() for both sides of a size.
func dp_size(value: Vector2) -> Vector2:
	return Vector2(dp(value.x), dp(value.y))


## How far a control drawn smaller than MIN_TOUCH takes taps past its edge
## on each side, so its touch area is still MIN_TOUCH (plan P1). Kit
## controls that draw small (IconButton.size_dp, RoundButton.diameter, Card)
## grow their _has_point by this.
func touch_pad(drawn: Vector2, touch_dp := MIN_TOUCH) -> Vector2:
	var t := dp(maxf(touch_dp, MIN_TOUCH))
	return Vector2(maxf(t - drawn.x, 0.0), maxf(t - drawn.y, 0.0)) * 0.5


## The rect (global, canvas units) where `c` takes taps: its own rect, grown
## by the control's touch_pad() when it has one.
func touch_rect(c: Control) -> Rect2:
	var r := c.get_global_rect()
	if c.has_method(&"touch_pad"):
		var p: Vector2 = c.call(&"touch_pad")
		r = r.grow_individual(p.x, p.y, p.x, p.y)
	return r


## A palette colour from the theme (type "Palette"): bg, surface, text,
## muted, accent, link, warn, danger and the rest in theme.tres.
func color(name: StringName) -> Color:
	var theme := ThemeDB.get_project_theme()
	if not theme.has_color(name, &"Palette"):
		push_error("Ui.color: no palette colour %s (UiTokens)" % name)  # it would draw black
	return theme.get_color(name, &"Palette")


## A part of a tone (UiTokens.TONES: neutral, accent, good, warn, danger) in
## the current scheme: &"fill", &"on_fill", &"soft", &"on_soft" or &"text". Kit
## controls with a colour take a tone and read it here.
func tone(tone_name: StringName, part := &"fill") -> Color:
	if tone_name not in UiTokens.TONES:
		push_error("Ui.tone: %s is not a tone (UiTokens.TONES)" % tone_name)
		tone_name = &"neutral"
	return color(UiTokens.tone_key(tone_name, part))


## Icon `name` (a file in res://ui/icons, without .svg) at `size_dp`.
## White by default, for Buttons that colour icons themselves; pass `tint`
## where nothing else does (a TabBar's close icon).
func icon(name: StringName, size_dp := 20.0, tint := Color.WHITE) -> Texture2D:
	var logical := size_dp * ui_scale
	var px := maxi(1, roundi(logical * _canvas_scale()))
	var key := "%s@%d#%s" % [name, px, tint.to_html()]
	if not _icons.has(key):
		_icons[key] = UiIcons.texture(name, px, logical, tint)
	return _icons[key]


## A transparent icon `size_dp` square: keeps labels aligned in lists
## where only some rows have an icon (unchecked menu items).
func blank_icon(size_dp := 20.0) -> Texture2D:
	var logical := size_dp * ui_scale
	var key := "blank@%d" % roundi(logical)
	if not _icons.has(key):
		var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
		var tex := ImageTexture.create_from_image(img)
		tex.set_size_override(Vector2i(roundi(logical), roundi(logical)))
		_icons[key] = tex
	return _icons[key]


## Grows a full-rect backdrop (a dim, a page colour) past its parent by
## BLEED, so inside the SafeArea it still reaches under notches and the
## gesture bar. Its contents stay inset.
const BLEED := 400.0


func bleed(c: Control) -> void:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.offset_left = -BLEED
	c.offset_top = -BLEED
	c.offset_right = BLEED
	c.offset_bottom = BLEED


## An on/off switch drawn for CheckButton (accent track when on), sharp at
## the drawn size.
func switch_icon(on: bool) -> Texture2D:
	var logical := Vector2(44, 26) * ui_scale
	var scale := _canvas_scale()
	var key := "switch-%s@%d" % [on, roundi(logical.x * scale)]
	if _icons.has(key):
		return _icons[key]
	var track := color(&"accent") if on else color(&"border")
	var knob := Color.WHITE if on else color(&"muted")
	var cx := 31.0 if on else 13.0
	var svg := (
		'<svg xmlns="http://www.w3.org/2000/svg" width="44" height="26">'
		+ '<rect x="1" y="1" width="42" height="24" rx="12" fill="#%s"/>' % track.to_html(false)
		+ '<circle cx="%s" cy="13" r="9" fill="#%s"/></svg>' % [cx, knob.to_html(false)]
	)
	_icons[key] = _drawn(svg, logical, 44.0)
	return _icons[key]


## A slider's knob: a white disc with a `ring`, so it shows on any track.
func _knob_icon(ring: Color) -> Texture2D:
	var svg := (
		'<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18">'
		+ '<circle cx="9" cy="9" r="8" fill="#ffffff" stroke="#%s" stroke-width="2"/></svg>' % ring.to_html(false)
	)
	return _drawn(svg, Vector2(18, 18) * ui_scale, 18.0)


## `svg` (`width` units wide) rasterised to show `logical` canvas units big.
func _drawn(svg: String, logical: Vector2, width: float) -> Texture2D:
	var img := Image.new()
	img.load_svg_from_string(svg, logical.x * _canvas_scale() / width)
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(logical.round()))
	return tex


## True when the viewport's short side is under 600 dp: phone layout.
func is_compact(viewport: Viewport = null) -> bool:
	var vp := viewport if viewport else get_tree().root
	var size := vp.get_visible_rect().size
	return minf(size.x, size.y) < COMPACT_SHORT_SIDE * ui_scale


## True on a phone held sideways: phone layout, at least
## UiTokens.SIDE_PANEL_MIN_W wide. Too short for a bottom sheet, wide enough
## for a panel along the right edge. A larger UI size doesn't make it an
## upright phone: it has even less height for a bottom sheet then.
func is_phone_sideways(viewport: Viewport = null) -> bool:
	var vp := viewport if viewport else get_tree().root
	return is_compact(vp) and vp.get_visible_rect().size.x >= UiTokens.SIDE_PANEL_MIN_W * minf(ui_scale, 1.0)


## The size class of the viewport (UiTokens.SizeClass), by its size in dp.
func size_class(viewport: Viewport = null) -> UiTokens.SizeClass:
	var vp := viewport if viewport else get_tree().root
	return size_class_for(vp.get_visible_rect().size / ui_scale)


## The size class of a canvas `dp` big (tests and screens that lay out a part).
static func size_class_for(dp: Vector2) -> UiTokens.SizeClass:
	if minf(dp.x, dp.y) < UiTokens.COMPACT_SHORT_SIDE:
		return UiTokens.SizeClass.COMPACT
	if dp.x < UiTokens.EXPANDED_WIDTH:
		return UiTokens.SizeClass.MEDIUM
	return UiTokens.SizeClass.EXPANDED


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
	return maxf(root.get_final_transform().get_scale().x, 0.01)
