class_name CreateSection
extends VBoxContainer
## The start page's Create section (0.4.0 M23.6, mockup "StartCreate"): My
## spaces, each a card that opens the editor (its menu renames or deletes
## it), and New space, which opens the NewSpaceSheet. Spaces live on this
## device until they are published (M23-D).

const PICTURE_DP := 72.0

var list: VBoxContainer
var empty: EmptyState
var new_button: Button
var sheet: NewSpaceSheet
var menu: Menu
var _model: StartModel


func _init(m: StartModel) -> void:
	_model = m
	name = "Create"
	theme_type_variation = &"RoomyVBox"
	new_button = B.named(B.button(tr("New space"), &"AccentButton", open_new), "New") as Button
	new_button.icon = Ui.icon(&"plus", 20)
	new_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	var head := Text.heading(tr("My spaces"))
	head.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	list = B.named(B.vbox(&""), "List") as VBoxContainer
	empty = EmptyState.make(&"box", tr("Make your first space"),
		tr("Start from a lawn, a garden, an island or a room, then build it with blocks."), tr("New space"))
	empty.action_button.pressed.connect(open_new)
	B.add(self, [B.hbox(&"", [B.expand(head), new_button]), list, empty])
	sheet = NewSpaceSheet.new()
	sheet.create_pressed.connect(func(title: String, template: String) -> void:
		sheet.close()
		_model.create_space(title, template))


## A sheet never attached goes with the section.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(sheet) and sheet.get_parent() == null:
		sheet.free()


## The sheet goes into the screen's top level, over the page.
func attach_sheet(host: Control) -> void:
	if sheet.get_parent() == null:
		host.add_child(sheet)


func render() -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	var spaces := _model.my_spaces()
	empty.visible = spaces.is_empty()
	new_button.visible = not spaces.is_empty()
	new_button.disabled = _model.creating()
	for s: Dictionary in spaces:
		list.add_child(_card(s))


func open_new() -> void:
	sheet.show_templates(StartModel.templates())
	sheet.open()


func _card(s: Dictionary) -> ListRow:
	var row := B.data(ListRow.make(s.title, s.when)) as ListRow
	row.name = "Space_%s" % s.id
	var pic := Thumbnail.make(s.tint)
	pic.initial = s.title
	pic.custom_minimum_size = Vector2(Ui.dp(PICTURE_DP), Ui.dp(PICTURE_DP) * 0.75)
	pic.texture = s.picture
	row.set_leading(pic)
	var id: String = s.id
	var more := IconButton.make(&"ellipsis", tr("More for %s") % s.title, func() -> void: _open_menu(row, id, s.title))
	row.add_trailing(more)
	row.pressed.connect(func() -> void: _model.open_project(id))
	row.long_pressed.connect(func() -> void: _open_menu(row, id, s.title))
	return row


func _open_menu(at: Control, id: String, title: String) -> void:
	menu = Menu.make([
		{id = &"open", text = "Open in the editor", icon = &"pencil"},
		{id = &"rename", text = "Rename", icon = &"pencil"},
		{id = &"delete", text = "Delete", icon = &"trash-2", destructive = true},
	], title)
	menu.picked.connect(_on_menu.bind(id, title))
	menu.open_at(at)


func _on_menu(what: StringName, id: String, title: String) -> void:
	match what:
		&"open":
			_model.open_project(id)
		&"rename":
			_rename(id, title)
		&"delete":
			_delete(id, title)


func _rename(id: String, current: String) -> void:
	var d := Dialog.make(tr("Rename the space"))
	d.add_field("", current, tr("Title"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), Dialog.Style.ACCENT)
	d.chosen.connect(func(what: StringName, text: String) -> void:
		if what == &"save":
			_model.rename_project(id, text))
	d.open()


func _delete(id: String, title: String) -> void:
	var d := Dialog.confirm(tr("Delete %s?") % title,
		tr("It goes from this device. A copy published to a server stays there."), tr("Delete"), Dialog.Style.DANGER)
	d.chosen.connect(func(what: StringName, _t: String) -> void:
		if what != Dialog.CANCEL:
			_model.remove_project(id))
	d.open()
