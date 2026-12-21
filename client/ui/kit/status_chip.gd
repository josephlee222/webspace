class_name StatusChip
extends Control
## A short status on a tinted pill (U1): "Not secure" on the address bar,
## "Offline", "Another server" on the portal card. The tone picks a theme
## colour (never a hard-coded one), so it follows dark, light and high
## contrast and a space's accent.
##
##     var chip := StatusChip.make("Not secure", &"lock-open", &"warn")

## Tone (UiTokens.TONES): neutral, accent, good, warn or danger; the pill
## is its soft fill, the text and icon its on_soft colour.
var tone := &"neutral":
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

## The small size (v0.2 M7-A): tags on tiles and list rows ("Default",
## "Custom", "Imported").
var small := false:
	set(v):
		small = v
		update_minimum_size()
		queue_redraw()

const HEIGHT_DP := 24.0
const ICON_DP := 14.0
const PAD_DP := 10.0
const SMALL_HEIGHT_DP := 18.0
const SMALL_ICON_DP := 12.0
const SMALL_PAD_DP := 6.0


static func make(text_: String, icon := &"", tone_ := &"neutral") -> StatusChip:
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		update_minimum_size()
		queue_redraw()


func _height() -> float:
	return Ui.dp(SMALL_HEIGHT_DP if small else HEIGHT_DP)


func _icon_dp() -> float:
	return SMALL_ICON_DP if small else ICON_DP


func _pad() -> float:
	return Ui.dp(SMALL_PAD_DP if small else PAD_DP)


func _font() -> Font:
	return get_theme_font(&"font", &"Label")


func _font_size() -> int:
	return get_theme_font_size(&"font_size", &"CaptionLabel")


## The text as shown: translated, unless the chip shows data (B.data()).
func _shown() -> String:
	return atr(text)


func _text_width() -> float:
	return _font().get_string_size(_shown(), HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x if text != "" else 0.0


func _get_minimum_size() -> Vector2:
	var w := _pad() * 2.0 + _text_width()
	if icon_name != &"":
		w += Ui.dp(_icon_dp()) + (Ui.dp(UiTokens.SPACE_XS) if text != "" else 0.0)
	return Vector2(w, _height())


func _draw() -> void:
	var c := Ui.tone(tone, &"on_soft")
	var h := _height()
	var y0 := (size.y - h) * 0.5
	var pill := StyleBoxFlat.new()
	pill.bg_color = Ui.tone(tone, &"soft")
	pill.set_corner_radius_all(roundi(h * 0.5))
	draw_style_box(pill, Rect2(0, y0, size.x, h))
	var x := _pad()
	if icon_name != &"":
		var icon := Ui.icon(icon_name, _icon_dp())
		if icon:
			draw_texture(icon, Vector2(x, y0 + (h - icon.get_size().y) * 0.5).round(), c)
			x += Ui.dp(_icon_dp() + UiTokens.SPACE_XS)
	if text != "":
		var font := _font()
		var fs := _font_size()
		var base := y0 + (h - font.get_height(fs)) * 0.5 + font.get_ascent(fs)
		draw_string(font, Vector2(x, base).round(), _shown(), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
