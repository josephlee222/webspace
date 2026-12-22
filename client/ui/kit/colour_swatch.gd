class_name ColourSwatch
extends Button
## One colour to pick (0.4.0, the build view's palette): a rounded square
## of the colour, a ring round it when it is the one in use and, on
## desktops, its number key in the corner. A full touch target however
## small it is drawn. A clear colour is an empty slot: an outline only.

## Drawn side in dp; taps reach Ui.MIN_TOUCH.
const RING_DP := 3.0
const GAP_DP := 2.0
const CORNER_DP := float(UiTokens.RADIUS_SM)
## An empty slot's outline.
const EMPTY_BORDER_DP := 1.5

var colour := Color.WHITE:
	set(v):
		colour = v
		queue_redraw()
var selected := false:
	set(v):
		selected = v
		queue_redraw()
## Shown in the corner ("1" to "0"), "" for none.
var number := "":
	set(v):
		number = v
		queue_redraw()
var size_dp := 36.0:
	set(v):
		size_dp = v
		_fit()

var _box := StyleBoxFlat.new()
var _ring := StyleBoxFlat.new()


## A swatch of `c`; `what` names it for screen readers ("Colour 3").
static func make(c: Color, side_dp: float, what := "") -> ColourSwatch:
	var s := ColourSwatch.new()
	s.colour = c
	s.size_dp = side_dp
	s.accessibility_name = what
	return s


func _init() -> void:
	B.look_of(self, &"plain")
	focus_mode = Control.FOCUS_ALL
	toggle_mode = false
	_ring.draw_center = false


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _fit())
	_fit()


func _fit() -> void:
	custom_minimum_size = Vector2.ONE * Ui.dp(size_dp)
	queue_redraw()


## How far its hit area reaches past what is drawn (to Ui.MIN_TOUCH), for
## taps and for the screen audit (Ui.touch_rect).
func touch_pad() -> Vector2:
	return Ui.touch_pad(size)


func _has_point(point: Vector2) -> bool:
	var p := touch_pad()
	return Rect2(-p, size + 2.0 * p).has_point(point)


func _draw() -> void:
	var corner := int(Ui.dp(CORNER_DP))
	var inset := Ui.dp(RING_DP + GAP_DP) if selected else 0.0
	var empty := colour.a <= 0.0
	_box.bg_color = colour
	_box.set_corner_radius_all(corner)
	_box.border_color = Color(get_theme_color(&"muted", &"Palette"), 0.6) if empty else Color(0, 0, 0, 0.25)
	_box.set_border_width_all(maxi(1, int(Ui.dp(EMPTY_BORDER_DP))) if empty else 1)
	draw_style_box(_box, Rect2(Vector2.ONE * inset, size - Vector2.ONE * inset * 2.0))
	if selected:
		_ring.border_color = get_theme_color(&"text", &"Palette")
		_ring.set_border_width_all(int(Ui.dp(RING_DP)))
		_ring.set_corner_radius_all(corner + int(Ui.dp(GAP_DP)))
		draw_style_box(_ring, Rect2(Vector2.ZERO, size))
	if number != "":
		var font := get_theme_font(&"font")
		var px := int(Ui.dp(10.0))
		var ink := get_theme_color(&"muted", &"Palette") if empty else (Color.BLACK if colour.get_luminance() > 0.5 else Color.WHITE)
		var w := font.get_string_size(number, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		draw_string(font, Vector2(size.x - w - Ui.dp(4.0) - inset, size.y - Ui.dp(4.0) - inset), number,
			HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(ink, 0.75))
