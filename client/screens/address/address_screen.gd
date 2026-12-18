class_name AddressScreen
extends Screen
## The phone's address and menu sheet (plan M6.11; a Screen since S3): the
## title pill opens it to type an address (full width, with suggestions),
## and the ⋯ button opens it for the commands that do not fit the compact
## bar. It covers the top of the screen over a dimmed world, attached to
## the top edge and both sides (past the safe area, its contents inside
## it); Cancel, Back or a tap outside closes it.
##
## Router.open(&"address", {address = "...", typing = true}): with typing
## the field takes focus and the keyboard comes up; from ⋯ it does not.

var field: TextField
var panel: PanelContainer
## The commands as a grid of icon tiles, three a row (P1); ones that can't
## run now are left out rather than greyed.
var chips: GridContainer
var suggest: SuggestList
## Keeps the rows clear of the notch and rounded corners.
var edge_inset: EdgeInset
var _chip_buttons := {}  # id -> IconButton

const TILE_COLUMNS := 3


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
	# The open space's lock is the site button here too (v0.2 M7.15).
	field.set_leading_action(Commands.label(&"site_info"), _run.bind(&"site_info"))
	field.submitted.connect(_submit)
	field.edit.focus_entered.connect(model.set_typing.bind(true))
	field.edit.focus_exited.connect(model.set_typing.bind(false))
	var cancel := B.named(B.button("Cancel", &"TextButton", close), "Cancel") as Button
	cancel.focus_mode = Control.FOCUS_ALL
	B.width(cancel, UiTokens.MIN_TOUCH)
	chips = B.named(B.grid(TILE_COLUMNS), "Commands")
	for c: Array in AddressModel.COMMANDS:
		var id: StringName = c[0]
		var b := IconButton.make(c[1], c[2], _run.bind(id), c[2])
		b.style = &"ChipButton"
		b.stacked = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.name = String(id).capitalize()
		chips.add_child(b)
		_chip_buttons[id] = b
	# Suggestions sit between the field and the chips and push the chips
	# down (review M1); they open only once the address is edited, and
	# never offer the address already open.
	suggest = B.named(SuggestList.new(), "Suggest")
	suggest.inline = true
	suggest.wait_for_edit = true
	suggest.load_thumb = AddressModel.load_thumb
	suggest.attach(field.edit, AddressModel.suggest)
	suggest.chosen.connect(_submit)
	var rows := B.vbox(&"", [B.hbox(&"", [B.expand(field), cancel]), suggest, chips])
	edge_inset = EdgeInset.wrap(rows, EdgeInset.LEFT | EdgeInset.TOP | EdgeInset.RIGHT)
	panel = B.card(edge_inset, &"TopSheet")
	add_child(panel)
	panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	panel.minimum_size_changed.connect(_fit_panel)
	edge_inset.changed.connect(_fit_panel)
	_fit_panel()
	Bind.changed(self, model, _render)


func enter(args: Dictionary) -> void:
	field.text = args.get("address", "")
	suggest.exclude = field.text
	field.leading_icon = args.get("site_icon", &"search")
	field.leading_tone = args.get("site_tone", &"muted")
	field.leading_button.disabled = field.leading_icon == &"search"
	if args.get("typing", false):
		field.edit.grab_focus()
		field.edit.select_all()


func leave() -> void:
	field.edit.release_focus()
	suggest.close()


## Out to the screen's top and side edges, past the safe area (the
## contents are padded back inside it). A Control grows with its minimum
## but never shrinks back by itself: keep the sheet as tall as its rows,
## so it closes up with the list.
func _fit_panel() -> void:
	var out := edge_inset.insets
	panel.offset_left = -out.x
	panel.offset_right = out.z
	panel.offset_top = -out.y
	panel.offset_bottom = panel.offset_top + panel.get_combined_minimum_size().y


func chip(id: StringName) -> IconButton:
	return _chip_buttons.get(id)


func _render() -> void:
	for id: StringName in _chip_buttons:
		var on: bool = model.is_enabled(id)
		(_chip_buttons[id] as IconButton).disabled = not on
		(_chip_buttons[id] as IconButton).visible = on


func _run(id: StringName) -> void:
	close()
	model.run(id)


func _submit(text: String) -> void:
	if text.strip_edges() == "":
		return
	close()
	model.submit(text)
