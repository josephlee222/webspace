class_name WelcomeCard
extends VBoxContainer
## The start page's welcome on first launch (v0.3 M15.14): a name, a pick
## of the built-in avatars, then Done or Skip; either way it doesn't come
## back (Settings > You changes both later). Data from StartModel.welcome().

var name_field: TextField
var avatars: TileGrid
var done_button: Button
var skip_button: Button

var _model: StartModel


func _init(model: StartModel) -> void:
	_model = model
	name = "Welcome"
	visible = false
	var title := Text.title("Welcome to Webspace")
	var intro := Text.wrapped("Pick a name and a look. People see them in every space you visit.", &"MutedLabel")
	name_field = B.named(TextField.new(), "Name")
	name_field.label_text = "Your name"
	name_field.placeholder = "Guest"
	name_field.edit.max_length = StartModel.WELCOME_NAME_CHARS
	name_field.edit.accessibility_name = "Your name"
	avatars = B.named(TileGrid.new(), "Avatars") as TileGrid
	skip_button = B.named(B.button("Skip", &"FlatButton", model.skip_welcome), "Skip")
	done_button = B.named(B.button("Done", &"AccentButton", finish), "Done")
	for b: Button in [skip_button, done_button]:
		b.focus_mode = Control.FOCUS_ALL
	var buttons := B.hbox(&"Snug", [B.spacer(), skip_button, done_button])
	add_child(B.card(B.inset(B.vbox(&"", [B.vbox(&"Tight", [title, intro]), name_field, avatars, buttons]), &"md")))


func _ready() -> void:
	Bind.on(self, Ui.scale_changed, _size_buttons)
	_size_buttons(Ui.ui_scale)


## A touch target at any UI size (B.button sized them for the scale then).
func _size_buttons(_s: float) -> void:
	for b: Button in [skip_button, done_button]:
		b.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH)


func render() -> void:
	var w := _model.welcome()
	visible = not w.is_empty()
	if w.is_empty():
		return
	if not name_field.edit.has_focus():
		name_field.text = w.name
	if avatars.tiles().is_empty():
		for a: Dictionary in w.avatars:
			avatars.add_tile(B.data(Tile.make(a.id, a.name, "", a.portrait)) as Tile)
	if avatars.selected_id == &"":
		avatars.selected_id = w.avatar


func finish() -> void:
	_model.finish_welcome(name_field.text, avatars.selected_id)
