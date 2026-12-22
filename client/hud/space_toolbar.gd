class_name SpaceToolbar
extends HBoxContainer
## The in-space top row. Larger screens: Back, Forward, Reload, Home, the
## address field (its lock or warning is the site button), the bookmark star
## and ⋯. Phones: Back, the TitlePill and ⋯ on their own discs; the rest is in
## the address sheet. In a browser, which has all of that, the title pill and ⋯
## on every screen; the pill then opens the site panel. render() fills it from a SpaceModel; the buttons only ask
## (signals and the SpaceModel's actions), BrowserShell decides.

## The person is typing in the address field (true) or stopped (false).
signal typing_changed(typing: bool)
signal home_pressed
signal star_pressed
## ⋯: the app menu.
signal menu_pressed
## The lock (or warning, or file) at the start of the address: the site panel.
signal site_pressed
## The title pill (phones): open the address sheet to type.
signal pill_pressed
## Enter in the address field.
signal submitted(text: String)

var space: SpaceModel
var compact := false
var back_button: IconButton
var forward_button: IconButton
var reload_button: IconButton
var home_button: IconButton
var address: TextField
var star_button: IconButton
var pill: TitlePill
var menu_button: IconButton


func _init(model: SpaceModel = null) -> void:
	space = model
	name = "Bar"
	B.spacing(self, &"xs")
	set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 8)
	back_button = IconButton.make(&"chevron-left", Commands.tooltip(&"back"), func() -> void: space.back())
	forward_button = IconButton.make(&"chevron-right", Commands.tooltip(&"forward"), func() -> void: space.forward())
	reload_button = IconButton.make(&"rotate-cw", Commands.tooltip(&"reload"), func() -> void: space.reload())
	home_button = IconButton.make(&"house", Commands.tooltip(&"home"), home_pressed.emit)
	address = B.named(TextField.new(), "Address")
	address.edit_style = &"AddressEdit"
	address.leading_icon = &"search"
	address.placeholder = "Type a space address, e.g. 192.168.1.20:8080/plaza"
	address.placeholder_short = "Type a space address"
	address.edit.accessibility_name = "Address"
	address.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	address.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	address.keyboard = TextField.KEYBOARD_URL
	address.clear_while_editing = true  # no × on an address at rest
	address.set_leading_action(Commands.label(&"site_info"), site_pressed.emit)
	address.submitted.connect(submitted.emit)
	address.edit.focus_entered.connect(typing_changed.emit.bind(true))
	address.edit.focus_exited.connect(typing_changed.emit.bind(false))
	star_button = IconButton.make(&"star", _star_tip(false), star_pressed.emit)
	star_button.selected_look = &"tonal"  # on, but not a tool
	pill = TitlePill.new()
	pill.pressed.connect(pill_pressed.emit)
	menu_button = B.named(IconButton.make(&"ellipsis", B.shortcut_tip("Menu", "Esc"), menu_pressed.emit), "Menu")
	menu_button.set_look(&"chip")
	B.add(self, [back_button, forward_button, reload_button, home_button, pill, address,
		star_button, menu_button])
	set_compact(false)


func _ready() -> void:
	resized.connect(pill.fit)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: pill.refit())
	if space:
		Bind.changed(self, space, render)


## Phone layout: Back, the title pill and ⋯, drawn smaller on their own
## discs over the world (touch areas stay Ui.MIN_TOUCH, so the row spaces
## them a little further apart).
func set_compact(on: bool) -> void:
	compact = on
	var page := WebPage.hosted()
	for c: Control in [forward_button, reload_button, home_button, star_button, address]:
		c.visible = not on and not page
	back_button.visible = not page
	pill.visible = on or page
	on = on or page
	var side := TitlePill.HEIGHT_DP if on else Ui.MIN_TOUCH
	for b: IconButton in [back_button, menu_button]:
		b.set_look(&"round_chip" if on else &"plain")
		b.size_dp = side
	B.spacing(self, &"" if on else &"xs")
	if space:
		render()


## Fills the row from the SpaceModel.
func render() -> void:
	var url := space.url
	if not address.edit.has_focus():  # never under the person's typing
		address.text = space.shown_address()
	# One site button says it all: lock, open lock (warn), file, or a warning
	# when the space failed; a magnifier before anything opens.
	address.leading_icon = space.site_icon()
	address.leading_tone = space.site_tone()
	address.leading_button.disabled = url == "" and not space.is_local_file()
	address.leading_button.tooltip_text = space.site_summary()
	back_button.disabled = not space.can_back()
	forward_button.disabled = not space.can_forward()
	reload_button.disabled = not space.is_open()
	pill.show_space(space.pill_title(), space.pill_subtitle(), space.site_icon(), space.site_tone())
	_paint_star()


## The address field's text, as typed (it may differ from the space's).
func shown_address() -> String:
	return address.text


func _paint_star() -> void:
	if space == null:
		return
	var shown := address.text
	star_button.disabled = space.bookmark_address(shown) == ""
	var on := space.is_bookmarked(shown)
	star_button.selected = on
	star_button.tooltip_text = _star_tip(on)


func _star_tip(on: bool) -> String:
	return B.shortcut_tip("Remove bookmark" if on else "Bookmark this space", Commands.shortcut_text(&"bookmark"))
