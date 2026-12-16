class_name KitSwitch
extends CheckButton
## An on/off switch in the kit's colours (accent track when on), 48 dp
## square, restyled when the UI size or colour scheme changes. ToggleRow
## and ListRow use it.


func _init(on := false) -> void:
	button_pressed = on
	focus_mode = Control.FOCUS_NONE


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _restyle())
	Ui.colors_changed.connect(_restyle)
	_restyle()


func _restyle() -> void:
	custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
	for state: StringName in [&"checked", &"checked_disabled"]:
		add_theme_icon_override(state, Ui.switch_icon(true))
	for state: StringName in [&"unchecked", &"unchecked_disabled"]:
		add_theme_icon_override(state, Ui.switch_icon(false))
