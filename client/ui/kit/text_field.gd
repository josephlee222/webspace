class_name TextField
extends VBoxContainer
## A labelled text input (UI kit 2, K1): optional label above, a LineEdit
## with a leading icon and clear button, help or error text below, a
## show/hide button for passwords, the right on-screen keyboard, and
## `submitted` on Enter. Used for the room password, display name and
## dialog fields, and (with a trailing action and no label) for bars: the
## address bar and the chat input.
##
##     var chat := TextField.new()
##     chat.placeholder = "Say something"
##     chat.set_action(&"send", "Send", func() -> void: send(chat.text), true)

signal submitted(text: String)
signal text_changed(text: String)

## Keyboard types (LineEdit.VirtualKeyboardType) by purpose.
const KEYBOARD_URL := LineEdit.KEYBOARD_TYPE_URL
const KEYBOARD_PASSWORD := LineEdit.KEYBOARD_TYPE_PASSWORD
const KEYBOARD_TEXT := LineEdit.KEYBOARD_TYPE_DEFAULT
## The leading icon's size and its inset from the field's start, in dp.
const LEADING_ICON_DP := 18.0
const LEADING_INSET_DP := 14.0

var label: Label
var edit: LineEdit
var help: Label
var reveal: IconButton
## The trailing action button (send, go), or null; see set_action().
var action: IconButton
var _action_needs_text := false
var _on_press := Callable()  # set_action's callback
var _icon: TextureRect
var _help_text := ""
var _error := ""
var _leading := &""
var _style := &""
## Shows the built-in clear (x) button while there is text. Bars with
## their own Close beside the field turn it off.
var clearable := true:
	set(v):
		clearable = v
		_update_clear()
## Shows the clear (x) button only while the field has focus (v0.2 M7.15):
## an address bar at rest shows no ×.
var clear_while_editing := false:
	set(v):
		clear_while_editing = v
		_update_clear()
## The leading icon's tone (&"warn" for an open lock).
var leading_tone := &"neutral":
	set(v):
		leading_tone = v
		_refresh()
## The leading icon as a button (set_leading_action), or null.
var leading_button: IconButton
## Shown, selectable and copyable but not editable (v0.2 M7-A): a space's
## address in the site panel, a generated key. No clear button.
var read_only := false:
	set(v):
		read_only = v
		edit.editable = not v
		edit.select_all_on_focus = true
		_update_clear()


func _init() -> void:
	B.spacing(self, &"xs")
	label = Text.heading("")
	label.visible = false
	add_child(label)
	edit = LineEdit.new()
	edit.name = "Edit"
	edit.clear_button_enabled = true
	edit.select_all_on_focus = true
	edit.focus_mode = Control.FOCUS_ALL
	edit.text_submitted.connect(func(t: String) -> void: _submit(t))
	edit.focus_entered.connect(_update_clear)
	edit.focus_exited.connect(_update_clear)
	edit.text_changed.connect(func(t: String) -> void:
		if _error != "":
			error = ""  # typing clears the error
		_update_action()
		text_changed.emit(t))
	add_child(edit)
	help = Text.caption("")
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.visible = false
	add_child(help)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	Ui.colors_changed.connect(_refresh)
	edit.resized.connect(_fit_placeholder)
	_refresh()


## The placeholder, or the short one when the long one (translated) is
## wider than the room for text in the field.
func _fit_placeholder() -> void:
	var shown := _placeholder
	if placeholder_short != "" and edit.is_inside_tree():
		var font := edit.get_theme_font(&"font")
		var px := edit.get_theme_font_size(&"font_size")
		var room := edit.size.x - edit.get_theme_stylebox(&"normal").get_minimum_size().x
		if font.get_string_size(edit.tr(_placeholder), HORIZONTAL_ALIGNMENT_LEFT, -1, px).x > room:
			shown = placeholder_short
	edit.placeholder_text = shown


var text: String:
	get:
		return edit.text
	set(value):
		edit.text = value
		_update_action()

var placeholder: String:
	get:
		return _placeholder
	set(value):
		_placeholder = value
		_fit_placeholder()

## Shown instead of `placeholder` when that doesn't fit the field (a big UI
## size or a narrow window, v0.3.1): "Go to address" for "Type a space
## address". Empty: the placeholder is cut as it is.
var placeholder_short := "":
	set(value):
		placeholder_short = value
		_fit_placeholder()

var _placeholder := ""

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
		edit.theme_type_variation = &"ErrorEdit" if value != "" else _style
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

## The field's look: "" (a pill, for forms and search) or "AddressEdit"
## (compact, on the toolbar colour: address bars).
var edit_style: StringName:
	get:
		return _style
	set(value):
		_style = value
		if _error == "":
			edit.theme_type_variation = value
		_refresh()

## Icon name (res://ui/icons) at the start of the field.
var leading_icon: StringName:
	get:
		return _leading
	set(value):
		_leading = value
		_refresh()


## Makes the leading icon a button (the address bar's site button: lock or
## warning, v0.2 M7.15). `tip` names it; `on_press` runs on a tap or click.
func set_leading_action(tip: String, on_press: Callable) -> IconButton:
	if leading_button == null:
		leading_button = IconButton.make(_leading, tip, on_press)
		leading_button.name = "LeadingButton"
		leading_button.icon_size = LEADING_ICON_DP
		edit.add_child(leading_button)
	else:
		leading_button.tooltip_text = tip
		leading_button.accessibility_name = tip
	_refresh()
	return leading_button


## Puts an action button at the end of the field (send, go), pressed by a
## tap or by Enter. With `needs_text` it is disabled while the field is
## empty, and Enter does nothing then. Calling it again changes the icon,
## label or callback. Returns the button.
##
## One submit path (0.4.0 M26.16): a tap and Enter both go through
## _submit(), which emits `submitted` and then runs `on_press`, once. Wire
## `on_press` or `submitted`, not both: both would run.
func set_action(icon_name: StringName, label_text_: String, on_press: Callable, needs_text := false) -> IconButton:
	if action == null:
		action = IconButton.make(icon_name, label_text_)
		action.name = "Action"
		action.focus_mode = Control.FOCUS_ALL
		action.pressed.connect(_submit)
		edit.add_child(action)
	action.icon_name = icon_name
	action.tooltip_text = label_text_
	action.accessibility_name = label_text_
	_on_press = on_press
	if on_press.is_valid() and not submitted.get_connections().is_empty():
		push_error("TextField: wire set_action's on_press or submitted, not both (B1: Enter would run twice)")
	_action_needs_text = needs_text
	_update_action()
	_refresh()
	return action


## Enter (with the text it sent) or the action (null: the field's text):
## `submitted`, then the action's callback, once; nothing while the action
## is disabled (an empty field that needs text).
func _submit(sent: Variant = null) -> void:
	var has_action := action != null and action.visible
	if has_action and action.disabled:
		return
	if has_action and _on_press.is_valid() and not submitted.get_connections().is_empty():
		push_error("TextField: wire set_action's on_press or submitted, not both (B1: Enter would run twice)")
	submitted.emit(edit.text if sent == null else String(sent))
	if has_action and _on_press.is_valid():
		_on_press.call()


## Removes the trailing action.
func clear_action() -> void:
	if action:
		action.queue_free()
		action = null
	_on_press = Callable()
	_refresh()


func _update_action() -> void:
	if action:
		action.disabled = _action_needs_text and edit.text.strip_edges() == ""


func _update_help() -> void:
	var shown := _error if _error != "" else _help_text
	help.text = shown
	help.visible = shown != ""
	Text.style(help, &"small" if _error != "" else &"caption", &"danger" if _error != "" else &"neutral")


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
		_icon.modulate = Ui.tone(leading_tone, &"fill")
		_icon.visible = _leading != &"" and leading_button == null
		if _leading != &"":
			_icon.texture = Ui.icon(_leading, LEADING_ICON_DP)
			_icon.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
			_icon.offset_left = Ui.dp(LEADING_INSET_DP)
			_icon.offset_right = Ui.dp(LEADING_INSET_DP + LEADING_ICON_DP)
	if leading_button:
		leading_button.icon_name = _leading
		leading_button.visible = _leading != &""
		leading_button.modulate = Ui.tone(leading_tone, &"fill")
		leading_button.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
		leading_button.offset_left = 0
		leading_button.offset_right = Ui.dp(UiTokens.MIN_TOUCH)
	var right := 0.0  # taken from the field's right end by buttons
	if action:
		action.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
		action.offset_left = -Ui.dp(UiTokens.MIN_TOUCH)
		action.offset_right = 0
		right += Ui.dp(UiTokens.MIN_TOUCH)
	if reveal:
		reveal.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
		reveal.offset_left = -right - Ui.dp(UiTokens.MIN_TOUCH)
		reveal.offset_right = -right
		if reveal.visible:
			right += Ui.dp(UiTokens.MIN_TOUCH)
	# Room for the icons: padding overrides on this field only, from the
	# theme's own padding.
	for state in [&"normal", &"focus", &"read_only"]:
		edit.remove_theme_stylebox_override(state)
	var lead := Ui.dp(UiTokens.SPACE_LG + LEADING_ICON_DP) if _leading != &"" else 0.0
	var trail := right - Ui.dp(UiTokens.SPACE_SM) if right > 0.0 else 0.0
	if lead > 0.0 or trail > 0.0:
		for state in [&"normal", &"focus", &"read_only"]:
			var box := edit.get_theme_stylebox(state).duplicate() as StyleBox
			box.content_margin_left += lead
			box.content_margin_right += trail
			edit.add_theme_stylebox_override(state, box)
	_update_clear()


func _update_clear() -> void:
	var editing := edit.has_focus() or not clear_while_editing
	edit.clear_button_enabled = clearable and not edit.secret and not read_only and editing
