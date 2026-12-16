class_name Banner
extends PanelContainer
## An inline, persistent message with an icon and an action (K2): it stays
## until the problem goes away, unlike a Snackbar. Used for the reconnect
## notice (RoomNotice), offline and download prompts.
##
##     var b := Banner.make(Banner.Kind.WARNING, "Connection lost", "Retry")
##     b.action_pressed.connect(retry)

signal action_pressed
signal dismissed

enum Kind { INFO, WARNING, ERROR }

const STYLES := [&"Banner", &"BannerWarning", &"BannerError"]
const COLORS := [&"accent", &"warn", &"danger"]

var kind := Kind.INFO:
	set(v):
		kind = v
		_restyle()
var text := "":
	set(v):
		text = v
		label.text = v
var icon_rect: TextureRect
var label: Label
var action_button: Button
var close_button: IconButton


static func make(k: Kind, message: String, action := "", dismissible := false) -> Banner:
	var b := Banner.new()
	b.kind = k
	b.text = message
	b.set_action(action)
	b.close_button.visible = dismissible
	return b


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.theme_type_variation = &"SnugHBox"
	add_child(row)
	icon_rect = TextureRect.new()
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	row.add_child(icon_rect)
	label = Label.new()
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	action_button = Button.new()
	action_button.name = "Action"
	action_button.theme_type_variation = &"TextButton"
	action_button.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	action_button.visible = false
	action_button.pressed.connect(func() -> void: action_pressed.emit())
	row.add_child(action_button)
	close_button = IconButton.make(&"x", "Dismiss", func() -> void:
		Motion.hide(self)
		dismissed.emit())
	close_button.visible = false
	row.add_child(close_button)
	_restyle()


func _ready() -> void:
	Ui.colors_changed.connect(_restyle)
	Ui.scale_changed.connect(func(_s: float) -> void: _restyle())


func set_action(action_text: String) -> void:
	action_button.text = action_text
	action_button.visible = action_text != ""


func _restyle() -> void:
	theme_type_variation = STYLES[kind]
	match kind:
		Kind.WARNING:
			icon_rect.texture = Ui.icon(&"triangle-alert", 20)
		Kind.ERROR:
			icon_rect.texture = Ui.icon(&"circle-alert", 20)
		_:
			icon_rect.texture = Ui.icon(&"info", 20)
	icon_rect.modulate = Ui.color(COLORS[kind])
