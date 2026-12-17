class_name EmptyState
extends VBoxContainer
## Icon, title, one line and an optional action (K2), for lists with
## nothing in them yet: no history, no bookmarks, alone in a room.

signal action_pressed

## The line wraps at no less than this (dp). Without a floor, the first
## layout measures it one word wide and very tall, and a sheet holding it
## grows past the screen and never shrinks back.
const LINE_MIN_DP := 200.0

var icon_rect: TextureRect
var title_label: Label
var line_label: Label
var action_button: Button
var _icon := &""


static func make(icon: StringName, title: String, line := "", action := "") -> EmptyState:
	var e := EmptyState.new()
	e.set_content(icon, title, line, action)
	return e


func _init() -> void:
	alignment = BoxContainer.ALIGNMENT_CENTER
	theme_type_variation = &"SnugVBox"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	icon_rect = TextureRect.new()
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon_rect.modulate = Ui.color(&"muted")
	add_child(icon_rect)
	title_label = Text.heading("")
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(title_label)
	line_label = Text.wrapped("", &"MutedLabel")
	line_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line_label.custom_minimum_size.x = Ui.dp(LINE_MIN_DP)
	add_child(line_label)
	action_button = Button.new()
	action_button.name = "Action"
	action_button.theme_type_variation = &"TextButton"
	action_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	action_button.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	action_button.pressed.connect(func() -> void: action_pressed.emit())
	add_child(action_button)


func _ready() -> void:
	Ui.colors_changed.connect(_on_colors_changed)
	Ui.scale_changed.connect(func(_s: float) -> void:
		line_label.custom_minimum_size.x = Ui.dp(LINE_MIN_DP)
		_refresh_icon())
	_refresh_icon()


## Changes what it says; "" hides the line or the action.
func set_content(icon: StringName, title: String, line := "", action := "") -> void:
	_icon = icon
	title_label.text = title
	line_label.text = line
	line_label.visible = line != ""
	action_button.text = action
	action_button.visible = action != ""
	_refresh_icon()


func _refresh_icon() -> void:
	icon_rect.texture = Ui.icon(_icon, 40) if _icon != &"" else null
	icon_rect.visible = _icon != &""


func _on_colors_changed() -> void:
	icon_rect.modulate = Ui.color(&"muted")
