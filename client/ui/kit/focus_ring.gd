class_name FocusRing
extends Control
## The keyboard focus outline for controls whose theme has no "focus"
## style box (Card, ListRow, rows): an accent edge just outside the
## target's panel, drawn only while it has focus from keys or a gamepad.
##
##     FocusRing.attach(card)

var _target: Control


static func attach(target: Control) -> FocusRing:
	var r := FocusRing.new()
	r.name = "FocusRing"
	r._target = target
	target.add_child(r, false, Node.INTERNAL_MODE_BACK)
	return r


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	focus_mode = Control.FOCUS_NONE
	top_level = true  # containers leave it out of their layout
	set_process(false)


func _ready() -> void:
	_target.focus_entered.connect(_sync)
	_target.focus_exited.connect(_sync)



func _sync() -> void:
	visible = _target.has_focus() and UiStack.keyboard_nav
	set_process(visible)
	_follow()


## Follows the target while shown (it may scroll or move with its parent).
func _process(_delta: float) -> void:
	_follow()


func _follow() -> void:
	if global_position != _target.global_position or size != _target.size:
		global_position = _target.global_position
		size = _target.size
		queue_redraw()


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.draw_center = false
	box.border_color = Ui.color(&"accent")
	box.set_border_width_all(roundi(Ui.dp(UiTokens.FOCUS_RING)))
	var panel := _target.get_theme_stylebox(&"panel") as StyleBoxFlat
	var r := panel.corner_radius_top_left if panel else roundi(Ui.dp(UiTokens.RADIUS_MD))
	box.set_corner_radius_all(r)
	draw_style_box(box, Rect2(Vector2.ZERO, size))
