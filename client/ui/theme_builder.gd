class_name ThemeBuilder
extends RefCounted
## Builds the project theme from UiTokens (UI kit 2). res://ui/theme.tres is
## this builder's dark output, saved by `python tools/build.py theme` so the
## editor and the first frame use it; test_ui_tokens fails when the two differ,
## so restyling is a token edit, never a hand edit of theme.tres.
##
## Ui builds the light and high-contrast schemes (and a space's accent) at
## run time with the same function. Everything here is dp at UI size 1.0;
## Ui.scale_theme() applies the UI size afterwards.
##
## No autoloads in here: tools/build.py runs it from a -s script.

const FONT_PATH := "res://ui/fonts/VarelaRound-Regular.ttf"
## Arrows, shapes and marks Varela Round lacks.
const SYMBOLS_PATH := "res://ui/fonts/Symbols.ttf"

## Button-like stylebox states.
const _STATES: Array[StringName] = [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]
const _FONT_STATES: Array[StringName] = [
	&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"
]
const _ICON_STATES: Array[StringName] = [
	&"icon_normal_color", &"icon_hover_color", &"icon_pressed_color", &"icon_hover_pressed_color", &"icon_focus_color"
]

## Box types that get one variation per spacing step (UiTokens.STEPS):
## VBoxMd, HBoxXs, HFlowLg, PadLg (MarginContainer, all sides). Views name
## the step and B picks the variation (UiTokens.step_type).
const STEP_BOXES := {
	&"VBox": &"VBoxContainer", &"HBox": &"HBoxContainer", &"HFlow": &"HFlowContainer", &"Grid": &"GridContainer",
	&"Pad": &"MarginContainer",
}

var p: Dictionary
var outline := false
var theme: Theme


## The theme for `scheme`, optionally with a space's accent colour (checked
## for contrast by UiTokens.with_accent).
static func for_scheme(scheme: UiTokens.Scheme = UiTokens.Scheme.DARK, accent := Color(0, 0, 0, 0)) -> Theme:
	var pal := UiTokens.palette(scheme)
	if accent.a > 0.0:
		pal = UiTokens.with_accent(pal, accent)
	return build(pal, scheme == UiTokens.Scheme.HIGH_CONTRAST)


## The theme for palette `pal`. `outlined` draws a border on every surface
## (high contrast).
static func build(pal: Dictionary, outlined := false) -> Theme:
	var b := ThemeBuilder.new()
	b.p = pal
	b.outline = outlined
	b.theme = Theme.new()
	b._build()
	return b.theme


func _build() -> void:
	_fonts()
	_palette()
	_buttons()
	_labels()
	_fields()
	_panels()
	_containers()
	_separators()
	_bars()
	_popups()
	_tabs()


func _c(name: StringName) -> Color:
	return p[name]


func _fonts() -> void:
	var fallback := SystemFont.new()
	fallback.font_names = PackedStringArray(["sans-serif"])
	# Browsers have no system fonts to fall back on: without these two, symbols
	# were blank there and code had no letters at all.
	var symbols := load(SYMBOLS_PATH) as FontFile
	var base := load(FONT_PATH) as FontFile
	var body := FontVariation.new()
	body.base_font = base
	body.fallbacks = [fallback, symbols]
	theme.default_font = body
	theme.default_font_size = UiTokens.TYPE_BODY
	var bold := FontVariation.new()
	bold.base_font = base
	bold.fallbacks = [fallback, symbols]
	bold.variation_embolden = UiTokens.BOLD_EMBOLDEN
	_bold = bold
	# Varela Round has one style: italics are slanted (pane Markdown).
	var italic := FontVariation.new()
	italic.base_font = base
	italic.fallbacks = [fallback, symbols]
	italic.variation_transform = Transform2D(Vector2(1, 0), Vector2(ITALIC_SLANT, 1), Vector2.ZERO)
	_italic = italic
	_mono = SystemFont.new()
	_mono.font_names = PackedStringArray(["monospace", "Consolas", "Menlo", "Roboto Mono", "Droid Sans Mono"])
	_mono.fallbacks = [base, symbols]


## How far italics lean (x per y).
const ITALIC_SLANT := 0.2

var _bold: FontVariation
var _italic: FontVariation
var _mono: SystemFont


func _palette() -> void:
	for name: StringName in p:
		theme.set_color(name, &"Palette", p[name])


## A rounded flat box with the kit's anti-aliasing. `m` is the content
## margin: one value, [h, v] or [left, top, right, bottom].
func _flat(bg: Color, radius: int, m: Variant = 0, draw := true) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.draw_center = draw
	s.set_corner_radius_all(radius)
	s.corner_detail = 6
	s.anti_aliasing_size = 0.8
	var mm: Array = m if m is Array else [m]
	if mm.size() == 1:
		mm = [mm[0], mm[0], mm[0], mm[0]]
	elif mm.size() == 2:
		mm = [mm[0], mm[1], mm[0], mm[1]]
	s.content_margin_left = mm[0]
	s.content_margin_top = mm[1]
	s.content_margin_right = mm[2]
	s.content_margin_bottom = mm[3]
	return s


func _bordered(s: StyleBoxFlat, color: Color, width := UiTokens.BORDER) -> StyleBoxFlat:
	s.set_border_width_all(width)
	s.border_color = color
	return s


func _shadow(s: StyleBoxFlat, size: int) -> StyleBoxFlat:
	s.shadow_color = _c(&"shadow")
	s.shadow_size = size
	s.shadow_offset = UiTokens.SHADOW_OFFSET
	return s


## High contrast: a visible edge on every filled surface.
func _edge(s: StyleBoxFlat) -> StyleBoxFlat:
	if outline and s.draw_center and s.border_width_left == 0:
		_bordered(s, _c(&"border"))
	return s


func _focus(radius: int, m: Variant) -> StyleBoxFlat:
	var s := _flat(Color(0, 0, 0, 0), radius, m, false)
	return _bordered(s, _c(&"accent"), UiTokens.FOCUS_RING)


func _set_states(type: StringName, boxes: Array, radius: int, m: Variant) -> void:
	for i in _STATES.size():
		theme.set_stylebox(_STATES[i], type, _edge(boxes[i]))
	theme.set_stylebox(&"focus", type, _focus(radius, m))


func _button_colors(type: StringName, font: Color, icon: Color, disabled: Color) -> void:
	for n in _FONT_STATES:
		theme.set_color(n, type, font)
	theme.set_color(&"font_disabled_color", type, disabled)
	for n in _ICON_STATES:
		theme.set_color(n, type, icon)
	theme.set_color(&"icon_disabled_color", type, disabled)
	theme.set_constant(&"h_separation", type, UiTokens.SPACE_SM)


func _buttons() -> void:
	var text := _c(&"text")
	var text2 := _c(&"text2")
	var dis := _c(&"disabled")
	var surf := _c(&"surface")
	var hov := _c(&"surface_hover")
	var prs := _c(&"surface_pressed")

	var m := [UiTokens.SPACE_MD, 10]
	_button_colors(&"Button", text, text2, dis)
	_set_states(&"Button", [
		_flat(surf, UiTokens.RADIUS_MD, m), _flat(hov, UiTokens.RADIUS_MD, m), _flat(prs, UiTokens.RADIUS_MD, m),
		_flat(prs, UiTokens.RADIUS_MD, m), _flat(surf, UiTokens.RADIUS_MD, m)], UiTokens.RADIUS_MD, m)

	_looks(m)
	var clear := Color(surf, 0.0)
	var on := _c(&"on_accent")
	var acc := _c(&"accent")

	# Chip: pill-shaped toggles and filters.
	var cm := [10, UiTokens.SPACE_SM, UiTokens.SPACE_LG, UiTokens.SPACE_SM]
	theme.set_type_variation(&"ChipButton", &"Button")
	_button_colors(&"ChipButton", text, text2, dis)
	_set_states(&"ChipButton", [
		_flat(surf, UiTokens.RADIUS_FULL, cm), _flat(hov, UiTokens.RADIUS_FULL, cm), _flat(prs, UiTokens.RADIUS_FULL, cm),
		_flat(prs, UiTokens.RADIUS_FULL, cm), _flat(surf, UiTokens.RADIUS_FULL, cm)], UiTokens.RADIUS_FULL, cm)

	# Round icon chips: the phone top row and chat bar, as small as 40 dp.
	theme.set_type_variation(&"RoundChipButton", &"Button")
	_button_colors(&"RoundChipButton", text, text2, dis)
	_set_states(&"RoundChipButton", [
		_flat(surf, UiTokens.RADIUS_FULL, UiTokens.SPACE_SM), _flat(hov, UiTokens.RADIUS_FULL, UiTokens.SPACE_SM),
		_flat(prs, UiTokens.RADIUS_FULL, UiTokens.SPACE_SM), _flat(prs, UiTokens.RADIUS_FULL, UiTokens.SPACE_SM),
		_flat(surf, UiTokens.RADIUS_FULL, UiTokens.SPACE_SM)], UiTokens.RADIUS_FULL, UiTokens.SPACE_SM)

	# Segments: one-of-N inside a "Segmented" track; the chosen one is filled
	# with the accent.
	var sm := [UiTokens.SPACE_MD, UiTokens.SPACE_SM]
	theme.set_type_variation(&"SegmentButton", &"Button")
	_button_colors(&"SegmentButton", text2, text2, dis)
	for n: StringName in [&"font_pressed_color", &"font_hover_pressed_color"]:
		theme.set_color(n, &"SegmentButton", on)
	for n: StringName in [&"icon_pressed_color", &"icon_hover_pressed_color"]:
		theme.set_color(n, &"SegmentButton", on)
	theme.set_color(&"font_hover_color", &"SegmentButton", text)
	_set_states(&"SegmentButton", [
		_flat(clear, UiTokens.RADIUS_MD, sm, false), _flat(hov, UiTokens.RADIUS_MD, sm), _flat(acc, UiTokens.RADIUS_MD, sm),
		_flat(_c(&"accent_hover"), UiTokens.RADIUS_MD, sm), _flat(clear, UiTokens.RADIUS_MD, sm, false)], UiTokens.RADIUS_MD, sm)

	# Tabs: flat labels; TabRow draws the indicator under the chosen one.
	theme.set_type_variation(&"TabButton", &"Button")
	_button_colors(&"TabButton", text2, text2, dis)
	for n: StringName in [&"font_pressed_color", &"font_hover_pressed_color", &"font_hover_color"]:
		theme.set_color(n, &"TabButton", text)
	for n: StringName in [&"icon_pressed_color", &"icon_hover_pressed_color", &"icon_hover_color"]:
		theme.set_color(n, &"TabButton", text)
	_set_states(&"TabButton", [
		_flat(clear, UiTokens.RADIUS_SM, sm, false), _flat(hov, UiTokens.RADIUS_SM, sm), _flat(clear, UiTokens.RADIUS_SM, sm, false),
		_flat(hov, UiTokens.RADIUS_SM, sm), _flat(clear, UiTokens.RADIUS_SM, sm, false)], UiTokens.RADIUS_SM, sm)

	# Dashed: an outlined suggestion (the start page sample card).
	var dm := [UiTokens.SPACE_LG, UiTokens.SPACE_MD]
	var edge := _c(&"border_strong")
	var none := Color(_c(&"bg"), 0.0)
	theme.set_type_variation(&"DashedButton", &"Button")
	_button_colors(&"DashedButton", text, _c(&"link"), dis)
	_set_states(&"DashedButton", [
		_bordered(_flat(none, UiTokens.RADIUS_LG, dm, false), edge), _bordered(_flat(hov, UiTokens.RADIUS_LG, dm), edge),
		_bordered(_flat(prs, UiTokens.RADIUS_LG, dm), edge), _bordered(_flat(prs, UiTokens.RADIUS_LG, dm), edge),
		_bordered(_flat(none, UiTokens.RADIUS_LG, dm, false), edge)], UiTokens.RADIUS_LG, dm)

	# Tiles (TileGrid): a picture and a name on a bordered card; the chosen one
	# gets an accent ring drawn by Tile itself.
	var tm := [UiTokens.SPACE_SM, UiTokens.SPACE_MD]
	var tile_edge := _c(&"border")
	theme.set_type_variation(&"TileButton", &"Button")
	_button_colors(&"TileButton", text, text, dis)
	_set_states(&"TileButton", [
		_bordered(_flat(surf, UiTokens.RADIUS_MD, tm), tile_edge), _bordered(_flat(hov, UiTokens.RADIUS_MD, tm), tile_edge),
		_bordered(_flat(prs, UiTokens.RADIUS_MD, tm), tile_edge), _bordered(_flat(prs, UiTokens.RADIUS_MD, tm), tile_edge),
		_bordered(_flat(surf, UiTokens.RADIUS_MD, tm), tile_edge)], UiTokens.RADIUS_MD, tm)

	# CheckButton: the switch icon is drawn by Ui.switch_icon().
	for n in _FONT_STATES:
		theme.set_color(n, &"CheckButton", text)
	for n in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus"]:
		theme.set_stylebox(n, &"CheckButton", StyleBoxEmpty.new())


## Every look x tone (UiTokens.button_type), from the tones' parts.
## Filled is the tone's solid fill (neutral: the surface); tonal its soft
## fill; outline an edge in the tone; plain no fill until hovered. Text is
## the tone's text colour where there is no solid fill. Disabled filled
## buttons keep 40 % of their colour (waiting, not broken).
func _looks(m: Array) -> void:
	var surf := _c(&"surface")
	var hov := _c(&"surface_hover")
	var prs := _c(&"surface_pressed")
	var dis := _c(&"disabled")
	var clear := Color(surf, 0.0)
	var fm := UiTokens.SPACE_SM
	for tone: StringName in UiTokens.BUTTON_TONES:
		var fill := _c(UiTokens.tone_key(tone, &"fill"))
		var soft := _c(UiTokens.tone_key(tone, &"soft"))
		var ink := _c(&"text") if tone == &"neutral" else _c(UiTokens.tone_key(tone, &"text"))
		for look: StringName in UiTokens.BUTTON_LOOKS:
			var type := UiTokens.button_type(look, tone)
			if type == &"":
				continue  # filled neutral is the Button itself
			theme.set_type_variation(type, &"Button")
			match look:
				&"filled":
					var on := _c(UiTokens.tone_key(tone, &"on_fill"))
					var hi := _c(&"accent_hover") if tone == &"accent" else fill.lightened(0.1)
					var lo := _c(&"accent_pressed") if tone == &"accent" else fill.darkened(0.1)
					_button_colors(type, on, on, Color(on, 0.7))
					_set_states(type, [_flat(fill, UiTokens.RADIUS_MD, m), _flat(hi, UiTokens.RADIUS_MD, m),
						_flat(lo, UiTokens.RADIUS_MD, m), _flat(lo, UiTokens.RADIUS_MD, m),
						_flat(Color(fill, 0.4), UiTokens.RADIUS_MD, m)], UiTokens.RADIUS_MD, m)
				&"tonal":
					var on_soft := _c(UiTokens.tone_key(tone, &"on_soft"))
					var hi := soft.lerp(fill, 0.12)
					var lo := soft.lerp(fill, 0.22)
					_button_colors(type, on_soft, on_soft, dis)
					_set_states(type, [_flat(soft, UiTokens.RADIUS_MD, m), _flat(hi, UiTokens.RADIUS_MD, m),
						_flat(lo, UiTokens.RADIUS_MD, m), _flat(lo, UiTokens.RADIUS_MD, m),
						_flat(Color(soft, 0.5), UiTokens.RADIUS_MD, m)], UiTokens.RADIUS_MD, m)
				&"outline":
					var edge := _c(&"border_strong") if tone == &"neutral" else Color(fill, 0.7)
					_button_colors(type, ink, ink, dis)
					_set_states(type, [
						_bordered(_flat(clear, UiTokens.RADIUS_MD, m), edge), _bordered(_flat(hov, UiTokens.RADIUS_MD, m), edge),
						_bordered(_flat(prs, UiTokens.RADIUS_MD, m), edge), _bordered(_flat(prs, UiTokens.RADIUS_MD, m), edge),
						_bordered(_flat(clear, UiTokens.RADIUS_MD, m), Color(edge, 0.4))], UiTokens.RADIUS_MD, m)
				&"plain":
					_button_colors(type, ink, ink if tone != &"neutral" else _c(&"text2"), dis)
					_set_states(type, [
						_flat(clear, UiTokens.RADIUS_SM, fm, false), _flat(hov, UiTokens.RADIUS_SM, fm),
						_flat(prs, UiTokens.RADIUS_SM, fm), _flat(prs, UiTokens.RADIUS_SM, fm),
						_flat(clear, UiTokens.RADIUS_SM, fm, false)], UiTokens.RADIUS_SM, fm)


func _labels() -> void:
	theme.set_color(&"font_color", &"Label", _c(&"text"))
	# One variation per text role and tone (UiTokens.text_type): the role
	# sets size, weight and neutral colour, a tone its own text colour.
	for role: StringName in UiTokens.TEXT_ROLES:
		var spec: Array = UiTokens.TEXT_ROLES[role]
		for tone: StringName in UiTokens.TONES:
			var type := UiTokens.text_type(role, tone)
			if type == &"":
				continue
			var color := _c(spec[1]) if tone == &"neutral" else _c(UiTokens.tone_key(tone, &"text"))
			_label(type, color, spec[0], spec[2])
			if role == &"mono":
				theme.set_font(&"font", type, _mono)
	# Text over the 3D world: white (or the world's note blue for accent)
	# with an outline in every scheme, so it reads on any floor or sky.
	for role: StringName in UiTokens.OUTLINED_ROLES:
		for tone: StringName in UiTokens.TONES:
			var world := _c(&"world_text")
			if tone == &"accent":
				world = _c(&"world_note")
			elif tone != &"neutral":
				world = _c(UiTokens.tone_key(tone, &"fill"))
			_world_label(UiTokens.text_type(role, tone, true), world, UiTokens.TEXT_ROLES[role][0])
	# Text on a ScrimChip: white, no outline (the scrim does the work).
	_label(&"WorldChipLabel", _c(&"world_text"), UiTokens.TYPE_MUTED)
	for tone: StringName in UiTokens.TONES:  # and the number it is about (ScrimChip.value)
		_label(UiTokens.text_type(UiTokens.WORLD_VALUE, tone),
			_c(&"world_text") if tone == &"neutral" else UiTokens.readable(_c(UiTokens.tone_key(tone, &"fill")), _c(&"overlay"), _c(&"world_text")),
			UiTokens.TYPE_BODY, true)
	# Chat lines (names in colour, bold): RichTextLabel, plain and over the world.
	_rich(&"RichTextLabel", _c(&"text"))
	_rich(&"OutlinedRichText", _c(&"world_text"))
	theme.set_type_variation(&"OutlinedRichText", &"RichTextLabel")
	theme.set_color(&"font_outline_color", &"OutlinedRichText", _c(&"world_outline"))
	theme.set_constant(&"outline_size", &"OutlinedRichText", 4)
	# Phones: the same, smaller, so three lines take little of the world.
	_rich(&"OutlinedSmallRichText", _c(&"world_text"), UiTokens.TYPE_MUTED)
	theme.set_type_variation(&"OutlinedSmallRichText", &"RichTextLabel")
	theme.set_color(&"font_outline_color", &"OutlinedSmallRichText", _c(&"world_outline"))
	theme.set_constant(&"outline_size", &"OutlinedSmallRichText", 4)
	theme.set_color(&"font_color", &"TooltipLabel", _c(&"text"))
	theme.set_font_size(&"font_size", &"TooltipLabel", UiTokens.TYPE_MUTED)


func _world_label(type: StringName, color: Color, size: int) -> void:
	_label(type, color, size)
	theme.set_color(&"font_outline_color", type, _c(&"world_outline"))
	theme.set_constant(&"outline_size", type, 4)


func _rich(type: StringName, color: Color, size := UiTokens.TYPE_BODY) -> void:
	theme.set_color(&"default_color", type, color)
	theme.set_font_size(&"normal_font_size", type, size)
	theme.set_font_size(&"bold_font_size", type, size)
	theme.set_font(&"bold_font", type, _bold)
	theme.set_font_size(&"italics_font_size", type, size)
	theme.set_font(&"italics_font", type, _italic)
	theme.set_font_size(&"mono_font_size", type, UiTokens.TYPE_MONO)
	theme.set_font(&"mono_font", type, _mono)


func _label(type: StringName, color: Color, size: int, bold := false) -> void:
	theme.set_type_variation(type, &"Label")
	theme.set_color(&"font_color", type, color)
	theme.set_font_size(&"font_size", type, size)
	if bold:
		theme.set_font(&"font", type, _bold)


func _fields() -> void:
	var t := &"LineEdit"
	theme.set_color(&"font_color", t, _c(&"text"))
	theme.set_color(&"font_uneditable_color", t, _c(&"text"))  # read-only text is to be read too
	theme.set_color(&"font_placeholder_color", t, _c(&"muted"))
	theme.set_color(&"caret_color", t, _c(&"accent"))
	theme.set_color(&"selection_color", t, Color(_c(&"accent"), 1.0 / 3.0))
	theme.set_color(&"clear_button_color", t, _c(&"muted"))
	theme.set_color(&"clear_button_color_pressed", t, _c(&"text"))
	theme.set_constant(&"minimum_character_width", t, 4)
	var m := [UiTokens.SPACE_LG, UiTokens.SPACE_MD]
	var normal := _bordered(_flat(_c(&"surface"), UiTokens.RADIUS_FULL, m), _c(&"border"))
	theme.set_stylebox(&"normal", t, normal)
	theme.set_stylebox(&"focus", t, _focus(UiTokens.RADIUS_FULL, m))
	theme.set_stylebox(&"read_only", t, normal.duplicate())
	# A field with an error (TextField).
	theme.set_type_variation(&"ErrorEdit", t)
	theme.set_stylebox(&"normal", &"ErrorEdit", _bordered(_flat(_c(&"surface"), UiTokens.RADIUS_FULL, m), _c(&"danger"), UiTokens.FOCUS_RING))
	theme.set_stylebox(&"focus", &"ErrorEdit", _bordered(_flat(Color(0, 0, 0, 0), UiTokens.RADIUS_FULL, m, false), _c(&"danger"), UiTokens.FOCUS_RING))

	# Several lines (TextArea): the same field, with a card's corners.
	var e := &"TextEdit"
	for c: StringName in [&"font_color", &"font_readonly_color"]:
		theme.set_color(c, e, _c(&"text"))
	theme.set_color(&"font_placeholder_color", e, _c(&"muted"))
	theme.set_color(&"caret_color", e, _c(&"accent"))
	theme.set_color(&"selection_color", e, Color(_c(&"accent"), 1.0 / 3.0))
	var em := [UiTokens.SPACE_LG, UiTokens.SPACE_MD]
	var box := _bordered(_flat(_c(&"surface"), UiTokens.RADIUS_MD, em), _c(&"border"))
	theme.set_stylebox(&"normal", e, box)
	theme.set_stylebox(&"focus", e, _focus(UiTokens.RADIUS_MD, em))
	theme.set_stylebox(&"read_only", e, box.duplicate())

	# The address bar in the browser toolbar: compact, on the chrome colour.
	var a := &"AddressEdit"
	var am := [14, 7]
	theme.set_type_variation(a, t)
	theme.set_stylebox(&"normal", a, _edge(_flat(_c(&"bg"), UiTokens.RADIUS_FULL, am)))
	theme.set_stylebox(&"focus", a, _focus(UiTokens.RADIUS_FULL, am))


func _panels() -> void:
	var surf := _c(&"surface")
	theme.set_stylebox(&"panel", &"PanelContainer", _edge(_flat(surf, UiTokens.RADIUS_LG, UiTokens.SPACE_LG)))
	theme.set_stylebox(&"panel", &"Panel", _edge(_flat(surf, UiTokens.RADIUS_LG, 0)))
	_panel(&"Card", _edge(_flat(surf, UiTokens.RADIUS_LG, 0)))
	# A chat line's backing over the world, like a bubble's.
	var shade := _c(&"overlay")
	shade.a = 0.7
	_panel(&"ChatLineBacking", _flat(shade, UiTokens.RADIUS_SM, 0))
	_panel(&"ChipCard", _edge(_flat(surf, UiTokens.RADIUS_FULL, [UiTokens.SPACE_SM, UiTokens.SPACE_SM, UiTokens.SPACE_LG, UiTokens.SPACE_SM])))
	# Lines of small text over the world (DebugCard): corners small enough
	# that nothing in it reaches them.
	_panel(&"ReadoutPanel", _edge(_flat(surf, UiTokens.RADIUS_SM, UiTokens.SPACE_MD)))
	# The phone title pill: two lines in a 40 dp chip.
	_panel(&"PillCard", _edge(_flat(surf, UiTokens.RADIUS_FULL, [UiTokens.SPACE_MD, 2, UiTokens.SPACE_LG, 2])))
	# The phone chat history: a sheet-coloured panel on the left.
	_panel(&"HistoryPanel", _edge(_shadow(
		_flat(_c(&"sheet"), UiTokens.RADIUS_XL, [UiTokens.SPACE_LG, UiTokens.SPACE_XS, UiTokens.SPACE_XS, UiTokens.SPACE_SM]), UiTokens.SHADOW_SHEET)))
	var sheet_pad := [UiTokens.SPACE_XL, UiTokens.SPACE_LG, UiTokens.SPACE_XL, UiTokens.SPACE_XL]
	_panel(&"Sheet", _edge(_shadow(_flat(_c(&"sheet"), UiTokens.RADIUS_XL, sheet_pad), UiTokens.SHADOW_SHEET)))
	# A Sheet along the bottom edge: square where it meets the screen.
	var bottom_sheet := _edge(_shadow(_flat(_c(&"sheet"), UiTokens.RADIUS_XL, sheet_pad), UiTokens.SHADOW_SHEET))
	bottom_sheet.corner_radius_bottom_left = 0
	bottom_sheet.corner_radius_bottom_right = 0
	_panel(&"BottomSheet", bottom_sheet)
	# Dialog cards and action sheets: sheet colour, a little more padding.
	_panel(&"DialogPanel", _edge(_shadow(_flat(_c(&"sheet"), UiTokens.RADIUS_XL, UiTokens.SPACE_XXL), UiTokens.SHADOW_SHEET)))
	var action_pad := [UiTokens.SPACE_SM, UiTokens.SPACE_MD, UiTokens.SPACE_SM, UiTokens.SPACE_XL]
	var action := _edge(_shadow(_flat(_c(&"sheet"), UiTokens.RADIUS_XL, action_pad), UiTokens.SHADOW_SHEET))
	action.corner_radius_bottom_left = 0
	action.corner_radius_bottom_right = 0
	_panel(&"ActionSheet", action)
	# The action sheet of a phone held sideways (Overlay.side_when_sideways):
	# along the right edge, square where it meets the screen.
	var side_action := _edge(_shadow(_flat(_c(&"sheet"), UiTokens.RADIUS_XL, action_pad), UiTokens.SHADOW_SHEET))
	side_action.corner_radius_top_right = 0
	side_action.corner_radius_bottom_right = 0
	_panel(&"SideActionSheet", side_action)
	# Popover menus on desktop.
	_panel(&"MenuPanel", _bordered(_shadow(_flat(surf, UiTokens.RADIUS_MD, 6), UiTokens.SHADOW_MENU), _c(&"border")))
	# Popovers with any content on desktop: the site panel.
	_panel(&"PopoverPanel", _bordered(_shadow(_flat(surf, UiTokens.RADIUS_LG, UiTokens.SPACE_LG), UiTokens.SHADOW_MENU), _c(&"border")))
	# Pills over the 3D world (ScrimChip): the same dark scrim in every
	# scheme, since the world behind them is.
	var chip_pad := [UiTokens.SPACE_MD, UiTokens.SPACE_XS + 2, UiTokens.SPACE_LG - 2, UiTokens.SPACE_XS + 2]
	_panel(&"ScrimChip", _flat(Color(_c(&"overlay"), 0.86), UiTokens.RADIUS_FULL, chip_pad))
	_panel(&"ScrimChipMarked", _bordered(_flat(Color(_c(&"overlay"), 0.86), UiTokens.RADIUS_FULL, chip_pad),
		_c(&"world_text"), UiTokens.FOCUS_RING))  # ScrimChip.marked: yours
	_panel(&"ScrimBox", _flat(Color(_c(&"overlay"), 0.86), UiTokens.RADIUS_XL, chip_pad))  # WorldPanel.tall
	_panel(&"TooltipBubble", _edge(_shadow(_flat(_c(&"raised"), UiTokens.RADIUS_FULL, [18, UiTokens.SPACE_MD]), UiTokens.SHADOW_TOAST)))
	var snack_pad := [UiTokens.SPACE_LG, UiTokens.SPACE_XS, UiTokens.SPACE_XS, UiTokens.SPACE_XS]
	_panel(&"Snackbar", _edge(_shadow(_flat(_c(&"raised"), UiTokens.RADIUS_MD, snack_pad), UiTokens.SHADOW_TOAST)))
	# Banners: inline, persistent messages, one per tone (Banner + tone:
	# BannerWarn). Neutral and accent keep the raised surface with a strong
	# edge; good, warn and danger tint the surface and edge with their colour.
	# The Flat ones sit inside a card (a status line), so they keep to the
	# card's surface and cast no shadow.
	var bm := [UiTokens.SPACE_LG, UiTokens.SPACE_XS, UiTokens.SPACE_XS, UiTokens.SPACE_XS]
	var flat_m := [UiTokens.SPACE_MD, UiTokens.SPACE_SM]
	var raised := _c(&"raised")
	for tone: StringName in UiTokens.TONES:
		var plain := tone in [&"neutral", &"accent"]
		var fill := _c(UiTokens.tone_key(tone, &"fill"))
		var edge := _c(&"border_strong") if plain else fill
		var type := banner_type(tone)
		_panel(type, _bordered(_shadow(_flat(raised if plain else raised.lerp(fill, 0.14), UiTokens.RADIUS_MD, bm),
			UiTokens.SHADOW_TOAST), edge))
		_panel(StringName(String(type) + "Flat"), _bordered(_flat(surf if plain else surf.lerp(fill, 0.08),
			UiTokens.RADIUS_MD, flat_m), Color(edge, 0.6)))
	# List rows: no fill until hovered.
	var row_m := [UiTokens.SPACE_MD, UiTokens.SPACE_SM]
	_panel(&"ListRow", _flat(Color(surf, 0.0), UiTokens.RADIUS_MD, row_m, false))
	_panel(&"ListRowHover", _flat(_c(&"surface_hover"), UiTokens.RADIUS_MD, row_m))
	# The chosen row of a master list (settings sections in two panes).
	_panel(&"ListRowSelected", _flat(_c(&"surface_hover").lerp(_c(&"accent"), 0.14), UiTokens.RADIUS_MD, row_m))
	_panel(&"Page", _flat(_c(&"bg"), 0, 0))
	# A pane in a space: the page colour edge to edge.
	_panel(&"PanePanel", _flat(_c(&"bg"), 0, UiTokens.SPACE_XL))
	# Block surfaces in a pane document (`style`): no padding of their own, the
	# block's `pad` (default lg) gives it. One per tone (surface_type): neutral
	# is a plain card, the others their soft fill with an edge in the tone.
	for tone: StringName in UiTokens.TONES:
		if tone == &"neutral":
			_panel(surface_type(tone), _edge(_flat(surf, UiTokens.RADIUS_LG, 0)))
		else:
			_panel(surface_type(tone), _bordered(_flat(_c(UiTokens.tone_key(tone, &"soft")), UiTokens.RADIUS_LG, 0),
				_c(UiTokens.tone_key(tone, &"fill"))))
	# Content laid on whatever is behind it (a pane in its sheet).
	_panel(&"BarePanel", _flat(Color(surf, 0.0), 0, 0, false))
	# Suggestions in the layout (SuggestList.inline): no panel of their own.
	_panel(&"SuggestInline", _flat(Color(surf, 0.0), 0, 0, false))
	# The track behind a SegmentedControl's buttons.
	_panel(&"Segmented", _edge(_flat(surf, UiTokens.RADIUS_LG, 2)))
	# A page's header bar (PageStack).
	_panel(&"PageHeader", _flat(Color(_c(&"bg"), 0.0), 0, [UiTokens.SPACE_SM, UiTokens.SPACE_SM], false))
	var bar := _flat(surf, 0, [10, 6])
	bar.set_corner_radius_all(0)
	_panel(&"Toolbar", bar)
	# A sheet that drops from the top (the phone address sheet): the
	# toolbar's colour and padding, rounded below, with a shadow edge over
	# the dimmed page, like the bottom sheets.
	var top := _shadow(_flat(surf, UiTokens.RADIUS_XL, [10, 6, 10, UiTokens.SPACE_SM]), UiTokens.SHADOW_SHEET)
	top.corner_radius_top_left = 0
	top.corner_radius_top_right = 0
	_panel(&"TopSheet", _edge(top))
	theme.set_stylebox(&"panel", &"TooltipPanel", _edge(_flat(_c(&"raised"), UiTokens.RADIUS_SM, [10, 6])))


## The Banner variation of a tone: &"BannerNeutral", &"BannerWarn"...
static func banner_type(tone: StringName) -> StringName:
	return StringName("Banner" + String(tone).capitalize())


## A tinted block surface in a tone (pane block styles, a picked card):
## &"SurfaceNeutral", &"SurfaceAccent", &"SurfaceWarn"...
static func surface_type(tone: StringName) -> StringName:
	return StringName("Surface" + String(tone).capitalize())


func _panel(type: StringName, box: StyleBox) -> void:
	theme.set_type_variation(type, &"PanelContainer")
	theme.set_stylebox(&"panel", type, box)


func _containers() -> void:
	theme.set_constant(&"separation", &"VBoxContainer", UiTokens.SPACE_SM)
	theme.set_constant(&"separation", &"HBoxContainer", UiTokens.SPACE_SM)
	theme.set_constant(&"h_separation", &"GridContainer", UiTokens.SPACE_MD)
	theme.set_constant(&"v_separation", &"GridContainer", UiTokens.SPACE_MD)
	theme.set_constant(&"h_separation", &"HFlowContainer", 10)
	theme.set_constant(&"v_separation", &"HFlowContainer", 10)
	for step: StringName in UiTokens.STEPS:
		var d: int = UiTokens.STEPS[step]
		for kind: StringName in STEP_BOXES:
			var type := UiTokens.step_type(step, kind)
			theme.set_type_variation(type, STEP_BOXES[kind])
			match kind:
				&"Pad":
					for side in [&"margin_left", &"margin_top", &"margin_right", &"margin_bottom"]:
						theme.set_constant(side, type, d)
				&"HFlow", &"Grid":
					theme.set_constant(&"h_separation", type, d)
					theme.set_constant(&"v_separation", type, d)
				_:
					theme.set_constant(&"separation", type, d)


func _separators() -> void:
	var line := StyleBoxLine.new()
	line.color = _c(&"border")
	line.thickness = UiTokens.BORDER
	theme.set_stylebox(&"separator", &"HSeparator", line)
	theme.set_constant(&"separation", &"HSeparator", UiTokens.SPACE_SM + 1)
	var upright := line.duplicate() as StyleBoxLine
	upright.vertical = true
	theme.set_stylebox(&"separator", &"VSeparator", upright)
	theme.set_constant(&"separation", &"VSeparator", UiTokens.SPACE_SM + 1)


func _bars() -> void:
	theme.set_color(&"font_color", &"ProgressBar", _c(&"text"))
	theme.set_stylebox(&"background", &"ProgressBar", _flat(_c(&"surface_pressed"), UiTokens.RADIUS_XS, 0))
	theme.set_stylebox(&"fill", &"ProgressBar", _flat(_c(&"accent"), UiTokens.RADIUS_XS, 0))
	var track := [0, 3]
	theme.set_stylebox(&"slider", &"HSlider", _flat(_c(&"surface_pressed"), UiTokens.RADIUS_XS, track))
	theme.set_stylebox(&"grabber_area", &"HSlider", _flat(_c(&"accent"), UiTokens.RADIUS_XS, track))
	theme.set_stylebox(&"grabber_area_highlight", &"HSlider", _flat(_c(&"accent_hover"), UiTokens.RADIUS_XS, track))
	for bar: StringName in [&"HScrollBar", &"VScrollBar"]:
		theme.set_stylebox(&"scroll", bar, StyleBoxEmpty.new())
		theme.set_stylebox(&"grabber", bar, _flat(_c(&"surface_pressed"), UiTokens.RADIUS_XS, 3))
		theme.set_stylebox(&"grabber_highlight", bar, _flat(_c(&"border_strong"), UiTokens.RADIUS_XS, 3))
		theme.set_stylebox(&"grabber_pressed", bar, _flat(_c(&"muted"), UiTokens.RADIUS_XS, 3))


func _popups() -> void:
	var t := &"PopupMenu"
	theme.set_color(&"font_color", t, _c(&"text"))
	theme.set_color(&"font_hover_color", t, _c(&"text"))
	theme.set_color(&"font_disabled_color", t, _c(&"disabled"))
	theme.set_constant(&"v_separation", t, 10)
	theme.set_stylebox(&"panel", t, _bordered(_shadow(_flat(_c(&"surface"), UiTokens.RADIUS_MD, 6), UiTokens.SHADOW_MENU), _c(&"border")))
	theme.set_stylebox(&"hover", t, _flat(_c(&"surface_hover"), UiTokens.RADIUS_SM, [10, UiTokens.SPACE_SM]))


func _tabs() -> void:
	var t := &"TabBar"
	theme.set_color(&"font_selected_color", t, _c(&"text"))
	theme.set_color(&"font_unselected_color", t, _c(&"muted"))
	theme.set_color(&"font_hovered_color", t, _c(&"text2"))
	theme.set_constant(&"h_separation", t, UiTokens.SPACE_SM)
	var m := [UiTokens.SPACE_MD, UiTokens.SPACE_SM, UiTokens.SPACE_SM, UiTokens.SPACE_SM]
	theme.set_stylebox(&"tab_selected", t, _top_round(_flat(_c(&"surface"), UiTokens.RADIUS_SM, m)))
	theme.set_stylebox(&"tab_unselected", t, _top_round(_flat(Color(_c(&"chrome"), 0.0), UiTokens.RADIUS_SM, m)))
	theme.set_stylebox(&"tab_hovered", t, _top_round(_flat(Color(_c(&"surface"), 0.6), UiTokens.RADIUS_SM, m)))
	theme.set_stylebox(&"tab_focus", t, StyleBoxEmpty.new())


func _top_round(s: StyleBoxFlat) -> StyleBoxFlat:
	s.corner_radius_bottom_left = 0
	s.corner_radius_bottom_right = 0
	return s


## Saves the dark theme to `path` (tools/build.py theme), with stable
## sub-resource ids so a token change shows as a small diff.
static func save(path: String) -> Error:
	var t := for_scheme(UiTokens.Scheme.DARK)
	var body := t.default_font as FontVariation
	body.set_scene_unique_id("body")
	body.fallbacks[0].set_scene_unique_id("fallback")
	for type in t.get_type_list():
		for name in t.get_stylebox_list(type):
			t.get_stylebox(name, type).set_scene_unique_id("%s_%s" % [type, name])
		for name in t.get_font_list(type):
			var f := t.get_font(name, type)
			var id := "mono"
			if f is FontVariation:
				id = "bold" if (f as FontVariation).variation_transform == Transform2D.IDENTITY else "italic"
			f.set_scene_unique_id(id)
			for fb in f.fallbacks:
				fb.set_scene_unique_id("fallback_bold")
	return ResourceSaver.save(t, path)
