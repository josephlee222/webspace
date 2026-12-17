class_name MenuScreen
extends Screen
## The desktop menu (plan M6.13; a Screen since S1): Esc, gamepad Start or
## ⋯ open it. Its items, with their shortcuts, sit beside the list of
## controls when the window is wide enough (EXPANDED); narrower windows show
## the items alone. Back, Esc or a click outside picks Resume.

## Column widths in dp.
const ITEMS_WIDTH := 280.0
const CONTROLS_WIDTH := 330.0
const HOW_WIDTH := 150.0

var items: MenuList
var controls_column: VBoxContainer
var controls_list: VBoxContainer


func make_model() -> ScreenModel:
	return MenuModel.new()


func build() -> void:
	show_kind = Motion.Kind.POP
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(B.scrim(dismiss))
	items = B.named(MenuList.new(), "Items")
	items.picked.connect(pick)
	for item: Dictionary in model.items():
		items.add_item(item.id, item.text, &"", item.shortcut)
	controls_list = B.named(B.vbox(&"Tight"), "Controls")
	controls_column = B.width(B.vbox(&"", [Text.title("Controls"), controls_list]), CONTROLS_WIDTH)
	var card := B.named(B.card(B.pad(&"Pad20", B.hbox(&"Wide", [
		B.width(B.vbox(&"", [Text.title("Menu"), items]), ITEMS_WIDTH),
		controls_column,
	]))), "Card")
	add_child(B.center(card))
	resized.connect(_fit)


func enter(args: Dictionary) -> void:
	model.in_space = args.get("in_space", AppState.in_space)
	for id: StringName in MenuModel.ITEMS:
		items.item(id).visible = model.shows(id)
	_fill_controls()
	_fit()
	items.item(&"resume").grab_focus.call_deferred()


func button(id: StringName) -> Button:
	return items.item(id)


func pick(id: StringName) -> void:
	close()
	model.pick(id)


## Back, Esc, Start or a click outside: Resume (UiStack calls this).
func dismiss() -> void:
	pick(&"resume")


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and (event.is_action_pressed(InputActions.MENU) or event.is_action_pressed(&"ui_cancel")):
		dismiss()
		get_viewport().set_input_as_handled()


## The controls column only where it fits beside the items.
func _fit() -> void:
	if controls_column:
		controls_column.visible = size_class() == UiTokens.SizeClass.EXPANDED


func _fill_controls() -> void:
	for c in controls_list.get_children():
		controls_list.remove_child(c)
		c.queue_free()
	for pair: PackedStringArray in model.controls():
		var how := B.data(Text.muted(pair[1])) as Label  # keys, translated by the model
		how.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		controls_list.add_child(B.hbox(&"", [B.expand(Text.body(pair[0])), B.width(how, HOW_WIDTH)]))
