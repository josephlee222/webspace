class_name AddressScreen
extends Screen
## The phone's address and menu sheet (plan M6.11; a Screen since S3): the
## title pill opens it to type an address (full width, with suggestions),
## and the ⋯ button opens it for the commands that do not fit the compact
## bar. It covers the top of the screen over a dimmed world, attached to
## the top edge and both sides (past the safe area, its contents inside
## it); the close (x) button, Back or a tap outside closes it.
##
## Kept short so the world stays in view (v0.3, the user's pick of the
## compact mockups): the commands are icon buttons beside the address on
## a wide sheet (a phone held sideways), one row, and a row of their own
## under the address (and its suggestions) on a narrow one.
##
## Router.open(&"address", {address = "...", typing = true}): with typing
## the field takes focus and the keyboard comes up; from ⋯ it does not.

var field: TextField
var panel: PanelContainer
## The commands as icon buttons (names in their tooltips); ones that can't
## run now are left out rather than greyed.
var chips: HBoxContainer
var close_button: IconButton
var suggest: SuggestList
## Keeps the rows clear of the notch and rounded corners.
var edge_inset: EdgeInset
var _chip_buttons := {}  # id -> IconButton
var _top_row: HBoxContainer
var _rows: VBoxContainer

## From this sheet width (dp) the commands sit beside the address.
const INLINE_MIN_DP := UiTokens.SPLIT_MIN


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
	field.placeholder_short = "Go to address"
	# One x on the sheet, the close button: opening selects the whole address,
	# so typing replaces it without a clear button.
	field.clearable = false
	field.edit.accessibility_name = "Address"
	field.keyboard = TextField.KEYBOARD_URL
	# The open space's lock is the site button here too (v0.2 M7.15).
	field.set_leading_action(Commands.label(&"site_info"), _run.bind(&"site_info"))
	field.submitted.connect(_submit)
	field.edit.focus_entered.connect(model.set_typing.bind(true))
	field.edit.focus_exited.connect(model.set_typing.bind(false))
	close_button = B.named(IconButton.make(&"x", "Close", close), "Close") as IconButton
	close_button.focus_mode = Control.FOCUS_ALL
	chips = B.named(B.hbox(&"Snug"), "Commands")
	for c: Array in AddressModel.COMMANDS:
		var id: StringName = c[0]
		var b := IconButton.make(c[1], c[2], _run.bind(id))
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
	_top_row = B.hbox(&"", [B.expand(field), close_button])
	_rows = B.vbox(&"", [_top_row, suggest])
	_place_chips()
	edge_inset = EdgeInset.wrap(_rows, EdgeInset.LEFT | EdgeInset.TOP | EdgeInset.RIGHT)
	panel = B.card(edge_inset, &"TopSheet")
	add_child(panel)
	panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	panel.minimum_size_changed.connect(_fit_panel)
	resized.connect(_place_chips)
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


## True when the commands sit beside the address (a wide sheet).
func chips_inline() -> bool:
	return chips.get_parent() == _top_row


## Beside the address when the sheet is wide enough, else in a row of
## their own under the address and its suggestions.
func _place_chips() -> void:
	var inline := size.x >= Ui.dp(INLINE_MIN_DP)
	var parent: BoxContainer = _top_row if inline else _rows
	if chips.get_parent() == parent:
		return
	if chips.get_parent():
		chips.get_parent().remove_child(chips)
	parent.add_child(chips)
	if inline:
		_top_row.move_child(chips, close_button.get_index())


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
