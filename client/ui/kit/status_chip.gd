class_name StatusChip
extends Control
## A short status on a tinted pill (U1): "Not secure" on the address bar,
## "Offline", "Another server" on the portal card. The tone picks a theme
## colour (never a hard-coded one), so it follows dark, light and high
## contrast and a space's accent.
##
##     var chip := StatusChip.make("Not secure", &"lock-open", &"warn")

## Palette colour: &"warn", &"danger", &"accent" or &"muted".
var tone := &"muted":
	set(v):
		tone = v
		queue_redraw()
var text := "":
	set(v):
		text = v
		accessibility_name = v
		tooltip_text = v
		update_minimum_size()
		queue_redraw()
## Icon (res://ui/icons) before the text; empty for none.
var icon_name := &"":
	set(v):
		icon_name = v
		update_minimum_size()
		queue_redraw()

const HEIGHT_DP := 24.0
const ICON_DP := 14.0
const FILL_ALPHA := 0.16


static func make(text_: String, icon := &"", tone_ := &"muted") -> StatusChip:
	var c := StatusChip.new()
	c.text = text_
	c.icon_name = icon
	c.tone = tone_
	return c


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS  # tooltip on hover
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: update_minimum_size())
	Ui.colors_changed.connect(queue_redraw)


func _font() -> Font:
	return get_theme_font(&"font", &"Label")


func _font_size() -> int:
	return get_theme_font_size(&"font_size", &"CaptionLabel")


func _text_width() -> float:
	return _font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x if text != "" else 0.0


func _get_minimum_size() -> Vector2:
	var pad := Ui.dp(UiTokens.SPACE_SM + 2)
	var w := pad * 2.0 + _text_width()
	if icon_name != &"":
		w += Ui.dp(ICON_DP) + (Ui.dp(UiTokens.SPACE_XS) if text != "" else 0.0)
	return Vector2(w, Ui.dp(HEIGHT_DP))


func _draw() -> void:
	var c := Ui.color(tone)
	var h := Ui.dp(HEIGHT_DP)
	var y0 := (size.y - h) * 0.5
	var pill := StyleBoxFlat.new()
	pill.bg_color = Color(c, FILL_ALPHA)
	pill.set_corner_radius_all(roundi(h * 0.5))
	draw_style_box(pill, Rect2(0, y0, size.x, h))
	var x := Ui.dp(UiTokens.SPACE_SM + 2)
	if icon_name != &"":
		var icon := Ui.icon(icon_name, ICON_DP)
		if icon:
			draw_texture(icon, Vector2(x, y0 + (h - icon.get_size().y) * 0.5).round(), c)
			x += Ui.dp(ICON_DP + UiTokens.SPACE_XS)
	if text != "":
		var font := _font()
		var fs := _font_size()
		var base := y0 + (h - font.get_height(fs)) * 0.5 + font.get_ascent(fs)
		draw_string(font, Vector2(x, base).round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
