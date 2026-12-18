class_name ChoiceButton
extends Card
## One answer of a multiple-choice question (v0.2 M11-A, pane quizzes): a
## coloured shape with a letter, the answer, and after the reveal a tick
## or a cross. Each of the four has its own colour (theme choice_1..4),
## shape (circle, triangle, square, diamond) and letter, so colour is never
## the only cue; the state shows as a ring, an icon and in the screen
## reader's name.
##
##     var b := ChoiceButton.make(0, "Paris")   # A, circle, choice_1
##     b.chosen.connect(func(i: int) -> void: ...)
##     b.state = ChoiceButton.State.RIGHT
##
## `key_hint` shows the key that picks it ("1".."4"); the owner handles the
## key (PaneSheet), since only it knows which answers are on screen.

signal chosen(index: int)

enum State { NORMAL, CHOSEN, RIGHT, WRONG, DIMMED }
enum Shape { CIRCLE, TRIANGLE, SQUARE, DIAMOND }

const COUNT := 4
const LETTERS := ["A", "B", "C", "D"]
const DISC_DP := 36.0
const ROW_DP := 56.0
const ICON_DP := 20.0
const RING_DP := 2.0
const RING_RIGHT_DP := 3.0
const DIMMED_ALPHA := 0.45
const TONES: Array[StringName] = [&"choice_1", &"choice_2", &"choice_3", &"choice_4"]
## Per state: ring colour and trailing icon ("" for none).
const LOOKS := {
	State.CHOSEN: {"ring": &"accent", "icon": &"check"},
	State.RIGHT: {"ring": &"good", "icon": &"circle-check"},
	State.WRONG: {"ring": &"danger", "icon": &"circle-x"},
}

var index := 0
var label: Label
var disc: Control
var key_cap: KeyCap
var state_icon: TextureRect
var state := State.NORMAL:
	set(v):
		var won := v == State.RIGHT and state == State.CHOSEN
		state = v
		_restyle()
		if won:
			_celebrate()
var key_hint := false:
	set(v):
		key_hint = v
		if key_cap:
			key_cap.visible = v
var _ring: StyleBoxFlat


static func make(i: int, text: String) -> ChoiceButton:
	var b := ChoiceButton.new()
	b.index = clampi(i, 0, COUNT - 1)
	b.name = "Choice%s" % LETTERS[b.index]
	b.label.text = text
	b.key_cap.keys = PackedStringArray([str(b.index + 1)])
	b._restyle()
	return b


func _init() -> void:
	super()
	custom_minimum_size.y = Ui.dp(ROW_DP)
	disc = _Disc.new()
	disc.name = "Disc"
	label = Text.wrapped("")
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # the space's words
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	key_cap = KeyCap.make([])
	key_cap.visible = false
	key_cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	state_icon = TextureRect.new()
	state_icon.name = "State"
	state_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	state_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var box := B.hbox(&"", [disc, label, key_cap, state_icon])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad := B.pad(&"Pad12", box)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(pad)
	pressed.connect(_on_pressed)


func _ready() -> void:
	Ui.colors_changed.connect(_restyle)
	Ui.scale_changed.connect(_on_scale)
	_restyle()


func _on_scale(_s: float) -> void:
	custom_minimum_size.y = Ui.dp(ROW_DP)
	_restyle()


## The answer this person picked was right: a burst of dots over it. Only
## on the screen itself (a pane drawn into the world has its own viewport).
func _celebrate() -> void:
	if is_visible_in_tree() and get_viewport() == get_tree().root:
		Motion.burst(get_global_rect().get_center())


## The shape of answer `i`.
static func shape_of(i: int) -> Shape:
	return (clampi(i, 0, COUNT - 1)) as Shape


func _on_pressed() -> void:
	if clickable and state != State.DIMMED:
		chosen.emit(index)


func _restyle() -> void:
	if label == null:
		return
	var look: Dictionary = LOOKS.get(state, {})
	state_icon.texture = Ui.icon(look.icon, ICON_DP, Ui.color(look.ring)) if look else null
	state_icon.visible = look.size() > 0
	modulate.a = DIMMED_ALPHA if state == State.DIMMED else 1.0
	accessibility_name = "%s: %s%s" % [LETTERS[index], label.text, _state_words()]
	disc.queue_redraw()
	queue_redraw()


func _state_words() -> String:
	match state:
		State.CHOSEN:
			return ", " + tr("chosen")
		State.RIGHT:
			return ", " + tr("right answer")
		State.WRONG:
			return ", " + tr("wrong")
	return ""


func _draw() -> void:
	var look: Dictionary = LOOKS.get(state, {})
	if look.is_empty():
		return
	if _ring == null:
		var panel := get_theme_stylebox(&"panel") as StyleBoxFlat
		_ring = panel.duplicate() if panel else StyleBoxFlat.new()
		_ring.draw_center = false
		_ring.shadow_size = 0
	var w := roundi(Ui.dp(RING_RIGHT_DP if state == State.RIGHT else RING_DP))
	_ring.set_border_width_all(w)
	_ring.border_color = Ui.color(look.ring)
	draw_style_box(_ring, Rect2(Vector2.ZERO, size))


## The coloured shape with the letter.
class _Disc:
	extends Control

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_vertical = Control.SIZE_SHRINK_CENTER

	func _get_minimum_size() -> Vector2:
		return Vector2.ONE * Ui.dp(ChoiceButton.DISC_DP)

	func _draw() -> void:
		var owner_button := get_parent().get_parent().get_parent() as ChoiceButton
		if owner_button == null:
			return
		var i := owner_button.index
		var fill := Ui.color(ChoiceButton.TONES[i])
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5
		match ChoiceButton.shape_of(i):
			ChoiceButton.Shape.CIRCLE:
				draw_circle(c, r, fill, true, -1.0, true)
			ChoiceButton.Shape.TRIANGLE:
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(0, -r), c + Vector2(r, r * 0.8), c + Vector2(-r, r * 0.8)]), fill)
			ChoiceButton.Shape.SQUARE:
				var s := r * 0.86
				draw_rect(Rect2(c - Vector2(s, s), Vector2(s, s) * 2.0), fill)
			ChoiceButton.Shape.DIAMOND:
				draw_colored_polygon(PackedVector2Array([
					c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)]), fill)
		var font := get_theme_font(&"font", &"HeadingLabel")
		var font_size := get_theme_font_size(&"font_size", &"HeadingLabel")
		var letter: String = ChoiceButton.LETTERS[i]
		var text_size := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		# The triangle's middle sits low: so does its letter.
		var dy := r * 0.22 if ChoiceButton.shape_of(i) == ChoiceButton.Shape.TRIANGLE else 0.0
		var at := Vector2(c.x - text_size.x * 0.5, c.y + dy + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5)
		draw_string(font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Ui.color(&"on_choice"))
