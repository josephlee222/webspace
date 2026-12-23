class_name TonePill
extends Container
## A sentence on a soft tinted pill that hugs its words and wraps when the
## room is too narrow for them: the If and Then lines of a game's rule.
## StatusChip is the one for a word or two on a single line.
##
##     TonePill.make("Give that team 1 point", &"good")
##
## The tone (UiTokens.TONES) is the pill's soft fill; the text its on_soft
## colour, so it follows every scheme.

const PAD_X_DP := 12.0
const PAD_Y_DP := 6.0

var label: Label
var tone := &"neutral":
	set(v):
		tone = v
		_restyle()
var text: String:
	get:
		return label.text
	set(v):
		label.text = v
		update_minimum_size()
		queue_sort()


static func make(text_: String, tone_ := &"neutral") -> TonePill:
	var p := TonePill.new()
	p.tone = tone_
	p.text = text_
	return p


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label = Text.wrapped("", &"small")
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)


func _ready() -> void:
	Ui.colors_changed.connect(_restyle)
	Ui.scale_changed.connect(func(_s: float) -> void:
		update_minimum_size()
		queue_sort())
	label.minimum_size_changed.connect(update_minimum_size)
	_restyle()


func _restyle() -> void:
	if label:
		label.add_theme_color_override(&"font_color", Ui.tone(tone, &"on_soft"))
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		var pad := _pad()
		fit_child_in_rect(label, Rect2(pad, Vector2(_words_width(), size.y - pad.y * 2.0)))
		update_minimum_size()  # a new width can change the line count
		queue_redraw()


static func _pad() -> Vector2:
	return Vector2(Ui.dp(PAD_X_DP), Ui.dp(PAD_Y_DP))


## The label's width: its longest line, or the room there is.
func _words_width() -> float:
	var font := label.get_theme_font(&"font")
	var one := font.get_string_size(label.atr(label.text), HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size(&"font_size")).x
	return minf(ceilf(one) + 1.0, maxf(size.x - _pad().x * 2.0, 1.0))


func _get_minimum_size() -> Vector2:
	return Vector2(0.0, label.get_combined_minimum_size().y + _pad().y * 2.0)


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Ui.tone(tone, &"soft")
	box.set_corner_radius_all(roundi(Ui.dp(UiTokens.RADIUS_LG)))
	draw_style_box(box, Rect2(Vector2.ZERO, Vector2(_words_width() + _pad().x * 2.0, size.y)))
