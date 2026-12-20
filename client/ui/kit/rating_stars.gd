class_name RatingStars
extends HBoxContainer
## A row of 3 to 5 stars to rate something (0.4.0, the pane `rating`
## block): each star is a full touch target, pointing at one lights it and
## the ones before it, and a press sends `rated` with its number. The stars
## up to `value` are filled. Keyboard and gamepad reach each star; Enter
## or A rates.
##
##     var r := RatingStars.make(5, tr("Rate this build"))
##     r.rated.connect(func(stars: int) -> void: ...)

signal rated(stars: int)

const MIN_STARS := 3
const MAX_STARS := 5
## Each star's touch target (Ui.MIN_TOUCH) and the star drawn in it.
const TARGET_DP := 48.0
const STAR_DP := 30.0
## Outline of an empty star.
const LINE_DP := 2.0

## Stars filled (0 for none).
var value := 0
## The star a pointer or focus is on (0 for none): it and the ones before
## it light up as a preview.
var hovered := 0
var interactive := true
var stars: Array[Button] = []


## `of` stars (3 to 5); `what` names the rating for screen readers.
static func make(of: int, what := "") -> RatingStars:
	var r := RatingStars.new()
	r.accessibility_name = what
	r._build(clampi(of, MIN_STARS, MAX_STARS))
	return r


func _init() -> void:
	theme_type_variation = &"Flush"
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


## Fills `n` stars (the room's answer); `rated` fires only on a press.
func set_value(n: int) -> void:
	value = clampi(n, 0, stars.size())
	_refresh()


## On the wall a rating is a picture: it shows its stars and takes no input.
func set_interactive(on: bool) -> void:
	interactive = on
	for b in stars:
		b.mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
		b.focus_mode = Control.FOCUS_ALL if on else Control.FOCUS_NONE
		b.disabled = not on
	hovered = 0
	_refresh()


## Presses star `n` (1-based), as a tap or Enter on it does.
func press(n: int) -> void:
	if not interactive or n < 1 or n > stars.size():
		return
	set_value(n)
	rated.emit(n)


func _build(of: int) -> void:
	for i in of:
		var b := Button.new()
		b.name = "Star%d" % (i + 1)
		b.theme_type_variation = &"FlatButton"
		b.accessibility_name = tr("%d of %d stars") % [i + 1, of]
		b.pressed.connect(press.bind(i + 1))
		b.mouse_entered.connect(_hover.bind(i + 1))
		b.mouse_exited.connect(_hover.bind(0))
		b.focus_entered.connect(_hover.bind(i + 1))
		b.focus_exited.connect(_hover.bind(0))
		b.draw.connect(_draw_star.bind(b, i + 1))
		add_child(b)
		stars.append(b)


func _hover(n: int) -> void:
	hovered = n if interactive else 0
	_refresh()


func _refresh() -> void:
	var side := Ui.dp(TARGET_DP)
	for b in stars:
		b.custom_minimum_size = Vector2(side, side)
		b.queue_redraw()
	var of := stars.size()
	accessibility_description = tr("%d of %d stars") % [value, of] if value > 0 else tr("Not rated")


func _draw_star(b: Button, n: int) -> void:
	var lit := n <= (hovered if hovered > 0 else value)
	var preview := hovered > 0 and n > value
	var colour := Ui.color(&"warn") if lit else Ui.color(&"muted")
	if preview:
		colour = colour.lerp(Ui.color(&"muted"), 0.35)
	var points := star_points(b.size * 0.5, Ui.dp(STAR_DP) * 0.5)
	if lit:
		b.draw_colored_polygon(points, colour)
	else:
		var closed := points.duplicate()
		closed.append(points[0])
		b.draw_polyline(closed, colour, Ui.dp(LINE_DP), true)


## A five-pointed star around `centre`, `radius` to its points, point up.
static func star_points(centre: Vector2, radius: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 10:
		var r := radius if i % 2 == 0 else radius * 0.45
		var a := -PI / 2.0 + i * PI / 5.0
		out.append(centre + Vector2(cos(a), sin(a)) * r)
	return out
