class_name Dialog
extends Overlay
## A question with up to three answers (UI kit 2, K1): a centred card on
## desktop, a bottom sheet on phones. Optional text field (rename, room
## password). Replaces Godot's ConfirmationDialog, which is small on phones
## and ignores the kit theme.
##
##     var d := Dialog.make("Remove from history?", "It will not show in Recent.")
##     d.add_action(&"cancel", "Cancel")
##     d.add_action(&"remove", "Remove", &"danger")
##     d.chosen.connect(func(id: StringName) -> void: ...)
##     d.open()
##
## Back, Esc and a tap outside choose CANCEL. Enter in the field chooses the
## primary action (the last accent or danger one). The text above the
## answers scrolls when the screen is short (a phone held sideways with the
## keyboard up); the answers stay in view.

## An action was chosen; the dialog closes. `text` is the field's text.
signal chosen(id: StringName, text: String)

const CANCEL := &"cancel"
## The button of each action tone.
const ACTION_LOOKS := {&"neutral": &"", &"accent": &"AccentButton", &"danger": &"DangerButton"}
const MAX_ACTIONS := 3

var title_label: Label
var body_label: Label
var field: TextField
var actions: BoxContainer
var _ids: Array[StringName] = []
var _primary := &""
var _column: VBoxContainer
var _text: VBoxContainer  # title, body, field and added content, in fit_scroll


static func make(title: String, body := "") -> Dialog:
	var d := Dialog.new()
	d.title_label.text = title
	d.body_label.text = body
	d.body_label.visible = body != ""
	return d


## A dialog with Cancel and one confirming action: the usual "are you sure".
static func confirm(title: String, body: String, action: String, tone := &"accent") -> Dialog:
	var d := make(title, body)
	d.add_action(CANCEL, "Cancel")
	d.add_action(&"ok", action, tone)
	return d


func _init() -> void:
	super()
	name = "Dialog"
	_column = VBoxContainer.new()
	B.spacing(_column, &"lg")
	edge_inset.add_child(_column)
	_text = VBoxContainer.new()
	B.spacing(_text, &"lg")
	fit_scroll = B.scroll(_text)
	fit_scroll.size_flags_vertical = Control.SIZE_FILL
	_column.add_child(fit_scroll)
	title_label = Text.title("")
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.add_child(title_label)
	body_label = Text.body("")
	body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Text.style(body_label, &"small")
	_text.add_child(body_label)
	actions = HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_END
	_column.add_child(actions)


## Adds any control above the answers (a SheetHeader, a list); returns it.
func add_content(c: Control) -> Control:
	_text.add_child(c)
	return c


## Adds an answer button in a tone: neutral (the default), accent or
## danger. Up to MAX_ACTIONS; the last accent or danger action is the
## primary one (Enter in the field).
func add_action(id: StringName, text: String, tone := &"neutral") -> Button:
	if _ids.size() >= MAX_ACTIONS:
		push_error("Dialog: at most %d actions" % MAX_ACTIONS)
		return null
	var b := Button.new()
	b.name = String(id)
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(Ui.dp(96), Ui.dp(UiTokens.MIN_TOUCH))
	b.theme_type_variation = ACTION_LOOKS.get(tone, &"")
	b.pressed.connect(choose.bind(id))
	actions.add_child(b)
	_ids.append(id)
	if tone != &"neutral":
		_primary = id
	return b


func action(id: StringName) -> Button:
	return actions.get_node_or_null(String(id)) as Button


## Adds a text field above the actions (one per dialog).
func add_field(label := "", text := "", placeholder := "", secret := false) -> TextField:
	if field == null:
		field = TextField.new()
		field.name = "Field"
		_text.add_child(field)
		field.submitted.connect(func(_t: String) -> void:
			if _primary != &"":
				choose(_primary))
	field.label_text = label
	field.text = text
	field.placeholder = placeholder
	field.secret = secret
	return field


## Picks `id` and closes.
func choose(id: StringName) -> void:
	if not is_open():
		return
	var text := field.text if field else ""
	close()
	chosen.emit(id, text)


func dismiss() -> void:
	choose(CANCEL)


func _prepare() -> void:
	_arrange_actions()


## Phones: full-width buttons, primary on top. Desktop, and a phone held
## sideways (wide, but short once the keyboard is up): a right-aligned row,
## primary last.
func _arrange_actions() -> void:
	var want_vertical := compact and not Ui.is_phone_sideways(get_viewport())
	if want_vertical != (actions is VBoxContainer):
		var box: BoxContainer = VBoxContainer.new() if want_vertical else HBoxContainer.new()
		box.name = "Actions"
		box.alignment = BoxContainer.ALIGNMENT_END
		var at := actions.get_index()
		for b in actions.get_children():
			actions.remove_child(b)
			box.add_child(b)
		_column.remove_child(actions)
		actions.free()
		_column.add_child(box)
		_column.move_child(box, at)
		actions = box
	var order := _ids.duplicate()
	if want_vertical:
		order.reverse()
	for i in order.size():
		var b := action(order[i])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if want_vertical else Control.SIZE_SHRINK_END
		actions.move_child(b, i)


func _focus_first() -> void:
	if not is_open():
		return
	if field:
		field.edit.grab_focus()
		field.edit.select_all()
	elif not UiStack.keyboard_nav:
		return  # a tap opened it: no focus ring on the buttons
	elif _primary != &"" and action(_primary):
		action(_primary).grab_focus()
	else:
		super()
