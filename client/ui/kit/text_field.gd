class_name TextField
extends VBoxContainer
## A labelled text input (UI kit 2, K1): optional label above, a LineEdit
## with a leading icon and clear button, help or error text below, a
## show/hide button for passwords, the right on-screen keyboard, and
## `submitted` on Enter. Used for the room password, display name and
## dialog fields.

signal submitted(text: String)
signal text_changed(text: String)

## Keyboard types (LineEdit.VirtualKeyboardType) by purpose.
const KEYBOARD_URL := LineEdit.KEYBOARD_TYPE_URL
const KEYBOARD_PASSWORD := LineEdit.KEYBOARD_TYPE_PASSWORD
const KEYBOARD_TEXT := LineEdit.KEYBOARD_TYPE_DEFAULT

var label: Label
var edit: LineEdit
var help: Label
var reveal: IconButton
var _icon: TextureRect
var _help_text := ""
var _error := ""
var _leading := &""


func _init() -> void:
	theme_type_variation = &"SnugVBox"
	label = Text.heading("")
	label.visible = false
	add_child(label)
	edit = LineEdit.new()
	edit.name = "Edit"
	edit.clear_button_enabled = true
	edit.select_all_on_focus = true
	edit.focus_mode = Control.FOCUS_ALL
	edit.text_submitted.connect(func(t: String) -> void: submitted.emit(t))
	edit.text_changed.connect(func(t: String) -> void:
		if _error != "":
			error = ""  # typing clears the error
		text_changed.emit(t))
	add_child(edit)
	help = Text.caption("")
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.visible = false
	add_child(help)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	Ui.colors_changed.connect(_refresh)
	_refresh()


var text: String:
	get:
		return edit.text
	set(value):
		edit.text = value

var placeholder: String:
	get:
		return edit.placeholder_text
	set(value):
		edit.placeholder_text = value

## Shown above the field; empty hides it.
var label_text: String:
	get:
		return label.text
	set(value):
		label.text = value
		label.visible = value != ""
		edit.accessibility_name = value

## One line under the field; an error replaces it while set.
var help_text: String:
	get:
		return _help_text
	set(value):
		_help_text = value
		_update_help()

## An error under the field (red outline and text). Empty clears it.
var error: String:
	get:
		return _error
	set(value):
		_error = value
		edit.theme_type_variation = &"ErrorEdit" if value != "" else &""
		_update_help()
		_refresh()

## Hides the text behind dots, with a show/hide button.
var secret: bool:
	get:
		return edit.secret
	set(value):
		edit.secret = value
		if value:
			edit.virtual_keyboard_type = KEYBOARD_PASSWORD
		_update_reveal()

var keyboard: LineEdit.VirtualKeyboardType:
	get:
		return edit.virtual_keyboard_type
	set(value):
		edit.virtual_keyboard_type = value

## Icon name (res://ui/icons) at the start of the field.
var leading_icon: StringName:
	get:
		return _leading
	set(value):
		_leading = value
		_refresh()


func _update_help() -> void:
	var shown := _error if _error != "" else _help_text
	help.text = shown
	help.visible = shown != ""
	help.theme_type_variation = &"DangerLabel" if _error != "" else &"CaptionLabel"


func _update_reveal() -> void:
	if edit.secret and reveal == null:
		reveal = IconButton.make(&"eye", "Show password", func() -> void:
			edit.secret = not edit.secret
			if edit.secret:
				reveal.icon_name = &"eye"
			else:
				reveal.icon_name = &"eye-off"
			reveal.tooltip_text = "Show password" if edit.secret else "Hide password"
			reveal.accessibility_name = reveal.tooltip_text)
		reveal.name = "Reveal"
		reveal.focus_mode = Control.FOCUS_ALL
		edit.add_child(reveal)
	if reveal:
		reveal.visible = edit.secret or reveal.icon_name == &"eye-off"
	_refresh()


## Places the leading icon and the reveal button inside the field, and
## widens the field's padding for them.
func _refresh() -> void:
	if not is_inside_tree():
		return
	edit.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH)
	if _leading != &"" and _icon == null:
		_icon = TextureRect.new()
		_icon.name = "Leading"
		_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		_icon.modulate = Ui.color(&"muted")
		edit.add_child(_icon)
	if _icon:
		_icon.modulate = Ui.color(&"muted")
		_icon.visible = _leading != &""
		if _leading != &"":
			_icon.texture = Ui.icon(_leading, 18)
			_icon.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
			_icon.offset_left = Ui.dp(14)
			_icon.offset_right = Ui.dp(14 + 18)
	if reveal:
		reveal.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
		reveal.offset_left = -Ui.dp(UiTokens.MIN_TOUCH)
		reveal.offset_right = 0
	# Room for the icons: padding overrides on this field only, from the
	# theme's own padding.
	for state in [&"normal", &"focus", &"read_only"]:
		edit.remove_theme_stylebox_override(state)
	var lead := Ui.dp(UiTokens.SPACE_LG + 18) if _leading != &"" else 0.0
	var trail := Ui.dp(UiTokens.MIN_TOUCH - UiTokens.SPACE_SM) if reveal and reveal.visible else 0.0
	if lead > 0.0 or trail > 0.0:
		for state in [&"normal", &"focus", &"read_only"]:
			var box := edit.get_theme_stylebox(state).duplicate() as StyleBox
			box.content_margin_left += lead
			box.content_margin_right += trail
			edit.add_theme_stylebox_override(state, box)
	edit.clear_button_enabled = not edit.secret
