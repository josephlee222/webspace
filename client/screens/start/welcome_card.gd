class_name WelcomeCard
extends VBoxContainer
## The start page's welcome on first launch: a name, a pick of the built-in
## avatars, then Done or Skip; either way it doesn't come back (Settings > You
## changes both later). Data from StartModel.welcome().

var who: WhoFields
var name_field: TextField
var avatars: TileGrid
var done_button: Button
var skip_button: Button

var _model: StartModel


func _init(model: StartModel) -> void:
	_model = model
	name = "Welcome"
	visible = false
	var title := Text.wrapped("Welcome to Webspace", &"title")
	var intro := Text.wrapped("Pick a name and a look. People see them in every space you visit.", &"small")
	who = WhoFields.new()
	name_field = who.name_field
	avatars = who.avatars
	skip_button = B.named(B.button("Skip", &"plain", model.skip_welcome), "Skip")
	done_button = B.named(B.button("Done", &"filled", finish, &"accent"), "Done")
	for b: Button in [skip_button, done_button]:
		b.focus_mode = Control.FOCUS_ALL
	var buttons := B.hbox(&"xs", [B.spacer(), skip_button, done_button])
	add_child(B.card(B.inset(B.vbox(&"", [B.vbox(&"xxs", [title, intro]), who, buttons]), &"md")))


func render() -> void:
	var w := _model.welcome()
	visible = not w.is_empty()
	if w.is_empty():
		return
	who.fill(w)


func finish() -> void:
	_model.finish_welcome(name_field.text, avatars.selected_id)
