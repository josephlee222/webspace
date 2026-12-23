class_name NewSpaceDetails
extends VBoxContainer
## What New space says about the picked template: its picture, what it is, who
## it is for, how to make it yours, and the new space's title. It sits beside
## the templates in a wide window and in a sheet on a phone (NewSpaceScreen).

signal create_pressed(title: String)
signal remove_pressed(name: String, title: String)

const PICTURE_RATIO := 16.0 / 9.0
const ICON_DP := 20.0

var picture: Thumbnail
var name_label: Label
var about: Label
var facts: VBoxContainer
var yours: VBoxContainer
var title_field: TextField
var remove_button: Button
var _shown := ""


func _init() -> void:
	name = "Details"
	B.spacing(self, &"lg")
	picture = B.named(Thumbnail.make(), "Picture") as Thumbnail
	picture.ratio = PICTURE_RATIO
	name_label = B.named(B.data(Text.wrapped("", &"title")), "Title") as Label
	about = B.named(Text.wrapped("", &"small"), "About") as Label
	facts = B.named(B.vbox(&"sm"), "Facts") as VBoxContainer
	yours = B.named(B.vbox(&"xs"), "Yours") as VBoxContainer
	title_field = B.named(TextField.new(), "TitleField") as TextField
	title_field.label_text = tr("Title")
	title_field.edit.max_length = CreatorProjects.TITLE_MAX
	title_field.submitted.connect(func(t: String) -> void: create_pressed.emit(t))
	remove_button = B.named(B.button(tr("Delete this template"), &"plain",
		func() -> void: remove_pressed.emit(_shown, name_label.text), &"danger"), "Remove") as Button
	remove_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	B.add(self, [picture, B.vbox(&"xs", [name_label, about]), facts, yours, title_field, remove_button])


## Fills in template `t` with its picture. The typed title stays while the
## same one is shown.
func show_template(t: Dictionary, tex: Texture2D) -> void:
	if t.is_empty():
		_shown = ""
		return
	var saved: bool = t.kind == "mine"
	picture.tint = NewSpaceModel.tint(t)
	picture.initial = t.title
	picture.texture = tex
	name_label.text = t.title if saved else tr(String(t.title))
	about.text = _about(t)
	_fill_facts(t)
	_fill_yours(t.get("yours", []))
	title_field.placeholder = NewSpaceModel.default_title(t)
	remove_button.visible = saved
	if t.name != _shown:
		title_field.text = ""
	_shown = t.name


func _about(t: Dictionary) -> String:
	if t.kind == "mine":
		return tr("Your own template, saved on this device %s.") % NewSpaceModel.when(t)
	return tr(String(t.get("about", t.get("line", ""))))


func _fill_facts(t: Dictionary) -> void:
	_clear(facts)
	if t.get("players") is Array:
		facts.add_child(_fact(&"users", tr("%d to %d players") % [int(t.players[0]), int(t.players[1])]
			if t.kind == "game" else tr_n("Room for %d person", "Room for %d people", int(t.players[1])) % int(t.players[1])))
	if t.has("seconds"):
		var minutes := roundi(float(t.seconds) / 60.0)
		facts.add_child(_fact(&"timer", tr_n("%d minute rounds", "%d minute rounds", minutes) % minutes))
	if int(t.get("pieces", 0)) > 0:
		var n := int(t.pieces)
		facts.add_child(_fact(&"puzzle", tr_n("%d piece, yours to change", "%d pieces, all yours to change", n) % n))
	facts.visible = facts.get_child_count() > 0


static func _fact(icon_name: StringName, text: String) -> Control:
	var icon := B.align(IconImage.of(icon_name, ICON_DP), &"start", &"center")
	var words := B.data(Text.wrapped(text, &"small")) as Label
	return B.hbox(&"sm", [icon, B.expand(words)])


func _fill_yours(lines: Array) -> void:
	_clear(yours)
	yours.visible = not lines.is_empty()
	if lines.is_empty():
		return
	yours.add_child(Text.heading(tr("Make it yours")))
	for i in lines.size():
		yours.add_child(B.data(Text.wrapped("%d. %s" % [i + 1, tr(String(lines[i].text))], &"small")))


static func _clear(box: Container) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
