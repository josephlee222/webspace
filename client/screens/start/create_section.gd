class_name CreateSection
extends VBoxContainer
## The start page's Create section: My spaces, each a card that opens the
## editor (its menu renames it, keeps it as a template or deletes it), and New
## space, which opens the New space page. Spaces live on this device until
## they are published.

const PICTURE_DP := 72.0

var list: VBoxContainer
var empty: EmptyState
var new_button: Button
var menu: Menu
var _model: StartModel


func _init(m: StartModel) -> void:
	_model = m
	name = "Create"
	B.spacing(self, &"2xl")
	new_button = B.named(B.button(tr("New space"), &"filled", _model.new_space, &"accent"), "New") as Button
	B.icon(new_button, &"plus", 20)
	new_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	var head := SectionHeader.make(tr("My spaces"))
	head.add_trailing(new_button)
	list = B.named(B.vbox(&""), "List") as VBoxContainer
	empty = EmptyState.make(&"box", tr("Make your first space"),
		tr("Start from a finished game or place, or from blank ground, and change what you like."), tr("New space"))
	empty.action_button.pressed.connect(_model.new_space)
	B.add(self, [head, list, empty])


func render() -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	var spaces := _model.my_spaces()
	empty.visible = spaces.is_empty()
	new_button.visible = not spaces.is_empty()
	for s: Dictionary in spaces:
		list.add_child(_card(s))


func _card(s: Dictionary) -> ListRow:
	var row := B.data(ListRow.make(s.title, s.when)) as ListRow
	row.name = "Space_%s" % s.id
	var pic := Thumbnail.make(s.tint)
	pic.initial = s.title
	B.size(pic, PICTURE_DP, PICTURE_DP * 0.75)
	pic.texture = s.picture
	row.set_leading(pic)
	var id: String = s.id
	if s.asks > 0:
		row.subtitle = tr_n("%d person asks to remix it", "%d people ask to remix it", s.asks) % s.asks
		Text.style(row.subtitle_label, &"caption", &"accent")
	var more := IconButton.make(&"ellipsis", tr("More for %s") % s.title, func() -> void: _open_menu(row, id, s.title))
	row.add_trailing(more)
	row.pressed.connect(func() -> void: _model.open_project(id))
	row.long_pressed.connect(func() -> void: _open_menu(row, id, s.title))
	return row


func _open_menu(at: Control, id: String, title: String) -> void:
	menu = Menu.make([
		{id = &"open", text = "Open in the editor", icon = &"pencil"},
		{id = &"rename", text = "Rename", icon = &"pencil"},
		{id = &"template", text = "Save as template", icon = &"copy"},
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
		&"template":
			_save_template(id, title)
		&"delete":
			_delete(id, title)


func _rename(id: String, current: String) -> void:
	var d := Dialog.make(tr("Rename the space"))
	d.add_field("", current, tr("Title"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), &"accent")
	d.chosen.connect(func(what: StringName, text: String) -> void:
		if what == &"save":
			_model.rename_project(id, text))
	d.open()


func _save_template(id: String, current: String) -> void:
	var d := Dialog.make(tr("Save as template"), tr("Keeps a copy to start new spaces from, on this device."))
	d.add_field("", current, tr("Name"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), &"accent")
	d.chosen.connect(func(what: StringName, text: String) -> void:
		if what == &"save":
			_model.save_template(id, text if text.strip_edges() != "" else current))
	d.open()


func _delete(id: String, title: String) -> void:
	var d := Dialog.confirm(tr("Delete %s?") % title,
		tr("It goes from this device. A copy published to a server stays there."), tr("Delete"), &"danger")
	d.chosen.connect(func(what: StringName, _t: String) -> void:
		if what != Dialog.CANCEL:
			_model.remove_project(id))
	d.open()
