class_name Toast
extends PanelContainer
## A short message at the top ("Bookmark added", "Link copied", plan
## M6.15): slides in from the top, stays 2 s, fades out, then frees itself.
## A new toast in the same parent replaces the old one. It keeps clear of
## the app's top bar (UiStack.top_clearance, v0.3.1).

const STAY := 2.0

var label: Label


## Shows `text` at the top of `parent` (any full-rect Control).
static func say(parent: Control, text: String) -> Toast:
	for old in parent.get_children():
		if old is Toast:
			old.queue_free()
	var t := Toast.new()
	t.label.text = text
	parent.add_child(t)
	return t


func _init() -> void:
	theme_type_variation = &"Toast"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	label = Label.new()
	add_child(label)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_CENTER_TOP)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	var parent := get_parent_control()
	var top := parent.get_global_rect().position.y if parent else 0.0
	position.y = maxf(Ui.dp(16), UiStack.top_clearance - top + Ui.dp(8))
	visible = false
	Motion.show(self, Motion.Kind.DROP)
	var timer := get_tree().create_timer(STAY + Motion.STANDARD)
	timer.timeout.connect(func() -> void:
		if is_inside_tree():
			var tween := Motion.hide(self, Motion.Kind.FADE, Motion.SLOW)
			if tween:
				tween.finished.connect(queue_free)
			else:
				queue_free())
