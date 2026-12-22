class_name Banner
extends PanelContainer
## An inline, persistent message with an icon and an action: it stays until the
## problem goes away, unlike a Snackbar. Used for the reconnect notice
## (RoomNotice), offline and download prompts. `flat` is for one inside a card
## (Settings > Identity's backup status): no shadow, the card's surface tinted.
##
##     var b := Banner.make(&"warn", "Connection lost", "Retry")
##     b.action_pressed.connect(retry)

signal action_pressed
signal dismissed

## The icon of each tone (UiTokens.TONES): accent and neutral are news,
## warn a problem that may pass, danger one that won't, good a success.
const ICONS := {
	&"neutral": &"info", &"accent": &"info", &"warn": &"triangle-alert", &"danger": &"circle-alert",
	&"good": &"circle-check",
}

## Tone: the icon, and for good, warn and danger the tint.
var tone := &"accent":
	set(v):
		tone = v
		_restyle()
## Inside a card: no shadow (theme variations ending in Flat).
var flat := false:
	set(v):
		flat = v
		_restyle()
var text := "":
	set(v):
		text = v
		label.text = v
var icon_rect: TextureRect
var label: Label
var action_button: Button
var close_button: IconButton
## Holds the action under the text when the banner is narrow.
var _below: HBoxContainer
var _row: HBoxContainer


static func make(tone_: StringName, message: String, action := "", dismissible := false) -> Banner:
	var b := Banner.new()
	b.tone = tone_
	b.text = message
	b.set_action(action)
	b.close_button.visible = dismissible
	return b


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var col := VBoxContainer.new()
	B.spacing(col, &"none")
	add_child(col)
	var row := HBoxContainer.new()
	B.spacing(row, &"xs")
	col.add_child(row)
	_row = row
	icon_rect = TextureRect.new()
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	row.add_child(icon_rect)
	label = Label.new()
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # long messages wrap on phones
	row.add_child(label)
	action_button = Button.new()
	action_button.name = "Action"
	action_button.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	action_button.visible = false
	action_button.pressed.connect(func() -> void: action_pressed.emit())
	row.add_child(action_button)
	close_button = IconButton.make(&"x", "Dismiss", func() -> void:
		Motion.hide(self)
		dismissed.emit())
	close_button.visible = false
	row.add_child(close_button)
	_below = HBoxContainer.new()
	_below.name = "Below"
	_below.alignment = BoxContainer.ALIGNMENT_END
	_below.visible = false
	col.add_child(_below)
	_restyle()


func _ready() -> void:
	Ui.colors_changed.connect(_restyle)
	Ui.scale_changed.connect(func(_s: float) -> void: _restyle())
	resized.connect(_fit)


## Narrow banners (phones at a large UI size) put the action under the
## text, so the message keeps a readable width.
func _fit() -> void:
	var others := action_button.get_combined_minimum_size().x if action_button.visible else 0.0
	var room := size.x - others - icon_rect.get_combined_minimum_size().x - (close_button.size.x if close_button.visible else 0.0)
	var below := action_button.visible and room < Ui.dp(200)
	if below == (action_button.get_parent() == _below):
		return
	action_button.reparent(_below if below else _row, false)
	if not below:
		_row.move_child(action_button, label.get_index() + 1)
	_below.visible = below


func set_action(action_text: String) -> void:
	action_button.text = action_text
	action_button.visible = action_text != ""
	if is_inside_tree():
		_fit.call_deferred()


func _restyle() -> void:
	theme_type_variation = StringName(String(ThemeBuilder.banner_type(tone)) + ("Flat" if flat else ""))
	icon_rect.texture = Ui.icon(ICONS.get(tone, &"info"), 20)
	icon_rect.modulate = Ui.tone(tone, &"fill")
	# Link blue does not read on every tint (4.3:1 on light danger).
	if tone in [&"neutral", &"accent"]:
		B.look_of(action_button, &"plain", &"accent")
	else:
		B.look_of(action_button, &"filled", &"neutral")
