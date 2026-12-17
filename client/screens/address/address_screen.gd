class_name AddressScreen
extends Screen
## The phone's address and menu sheet (plan M6.11; a Screen since S3): the
## title pill opens it to type an address (full width, with suggestions),
## and the ⋯ button opens it for the commands that do not fit the compact
## bar. It covers the top of the screen over a dimmed world; Cancel, Back
## or a tap outside closes it.
##
## Router.open(&"address", {address = "...", typing = true}): with typing
## the field takes focus and the keyboard comes up; from ⋯ it does not.

var field: TextField
var panel: PanelContainer
var chips: HFlowContainer
var suggest: SuggestList
var _chip_buttons := {}  # id -> IconButton


func make_model() -> ScreenModel:
	return AddressModel.new()


func build() -> void:
	show_kind = Motion.Kind.DROP
	hide_kind = Motion.Kind.DROP
	show_time = -1.0
	hide_time = -1.0
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(B.scrim(close))
	field = B.named(TextField.new(), "Address")
	field.edit_style = &"AddressEdit"
	field.leading_icon = &"search"
	field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	field.placeholder = "Type a space address"
	field.edit.accessibility_name = "Address"
	field.keyboard = TextField.KEYBOARD_URL
	field.submitted.connect(_submit)
	field.edit.focus_entered.connect(model.set_typing.bind(true))
	field.edit.focus_exited.connect(model.set_typing.bind(false))
	var cancel := B.named(B.button("Cancel", &"TextButton", close), "Cancel") as Button
	cancel.focus_mode = Control.FOCUS_ALL
	B.width(cancel, UiTokens.MIN_TOUCH)
	chips = B.named(B.flow(), "Commands")
	for c: Array in AddressModel.COMMANDS:
		var id: StringName = c[0]
		var b := IconButton.make(c[1], c[2], _run.bind(id), c[2])
		b.style = &"ChipButton"
		b.name = String(id).capitalize()
		chips.add_child(b)
		_chip_buttons[id] = b
	panel = B.card(B.vbox(&"", [B.hbox(&"", [B.expand(field), cancel]), chips]), &"Toolbar")
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE)
	suggest = SuggestList.new()
	add_child(suggest)
	suggest.attach(field.edit, AddressModel.suggest)
	suggest.chosen.connect(_submit)
	Bind.changed(self, model, _render)


func enter(args: Dictionary) -> void:
	field.text = args.get("address", "")
	if args.get("typing", false):
		field.edit.grab_focus()
		field.edit.select_all()


func leave() -> void:
	field.edit.release_focus()
	suggest.close()


func chip(id: StringName) -> IconButton:
	return _chip_buttons.get(id)


func _render() -> void:
	for id: StringName in _chip_buttons:
		(_chip_buttons[id] as IconButton).disabled = not model.is_enabled(id)


func _run(id: StringName) -> void:
	close()
	model.run(id)


func _submit(text: String) -> void:
	if text.strip_edges() == "":
		return
	close()
	model.submit(text)
