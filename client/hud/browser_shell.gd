class_name BrowserShell
extends Control
## The browser chrome over a space: the top row (SpaceToolbar, with the phone's
## TitlePill), address suggestions, the LoadingCard and the PortalCard. It owns
## the SpaceModel the views read and runs the browser's commands; the error
## page is a screen of its own (screens/error), opened by AppNavigation.

## The person is typing in an address field (true) or stopped (false).
signal typing_changed(typing: bool)
## Home: back to the start page.
signal home_requested
## Ctrl+H or the history entry: open the history sheet.
signal history_requested
## The Settings command (⋯ menu on phones; Ctrl+comma). `section` is a
## settings section to open at ("storage"), or "".
signal settings_requested(section: String)
## ⋯: the app menu (MenuScreen), a dropdown or a phone action sheet.
signal menu_requested
## The site button (the address's lock): the site panel.
signal site_requested

## The open space as the views show it; the app attaches the runtime to it
## and to portal_card.model.
var space := SpaceModel.new()
## The top row, and its address field.
var bar: SpaceToolbar
var address: TextField
var suggest: SuggestList
var loading: LoadingCard
var portal_card := PortalCard.new()
## The phone's address sheet (a Screen, opened through the Router).
var address_sheet: AddressScreen:
	get:
		return Router.screen(&"address")
var compact := false

var _sheet_model: AddressModel


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar = SpaceToolbar.new(space)
	add_child(bar)
	address = bar.address
	bar.submitted.connect(_on_submit)
	bar.typing_changed.connect(typing_changed.emit)
	bar.home_pressed.connect(home_requested.emit)
	bar.star_pressed.connect(toggle_bookmark)
	bar.pill_pressed.connect(func() -> void:
		if WebPage.hosted():  # nothing to type there: the browser has the address
			site_requested.emit()
		else:
			open_address_sheet(true))
	bar.menu_pressed.connect(menu_requested.emit)
	bar.site_pressed.connect(site_requested.emit)
	suggest = SuggestList.new()
	add_child(suggest)
	suggest.attach(address.edit, AddressModel.suggest)
	suggest.chosen.connect(func(a: String) -> void:
		address.edit.release_focus()
		open_typed(a))
	# The sheet's commands go to the app like shortcuts (AppCommands);
	# typed addresses come back here.
	_sheet_model = Router.model(&"address")
	_sheet_model.submitted.connect(open_typed)
	_sheet_model.typing_changed.connect(typing_changed.emit)
	loading = LoadingCard.new()
	add_child(loading)
	add_child(portal_card)
	Bind.changed(self, space, _render)
	# The phone layout comes from AppState (HudLayout decides it).
	set_compact(AppState.compact)
	Bind.on(self, AppState.compact_changed, set_compact)


## What the site panel drops from: the address's lock on larger screens,
## the title pill on phones.
func site_anchor() -> Control:
	if compact or WebPage.hosted():
		return bar.pill if bar.pill.is_visible_in_tree() else null
	return address.leading_button if address.leading_button and address.leading_button.is_visible_in_tree() else null


## Fills the address without navigating (deep link, start-up).
func show_address(url: String) -> void:
	space.show_address(url)


## Phones: the address sheet, to type (`typing`, the keyboard comes up) or
## for the commands (⋯).
func open_address_sheet(typing: bool, text := address.text) -> void:
	Router.open(&"address", {address = text, typing = typing,
		site_icon = space.site_icon() if text == space.shown_address() else &"search", site_tone = space.site_tone()})


## Opens what was typed in an address field: an about: page, else a space.
func open_typed(text: String) -> void:
	space.open_typed(text)


## Phone layout: Back, the title pill and ⋯; the rest moves to the sheet.
func set_compact(on: bool) -> void:
	compact = on
	bar.set_compact(on)
	if not on:
		Router.close(&"address")


## The address to bookmark (SpaceModel.bookmark_address, with what the
## field shows).
func bookmark_address() -> String:
	return space.bookmark_address(address.text)


## Ctrl+D and the star: adds or removes the open space's bookmark.
func toggle_bookmark() -> void:
	var a := bookmark_address()
	if a == "":
		return
	var t := space.manifest_title()
	if space.toggle_bookmark(address.text):
		Snackbar.say("Bookmark added", "", Callable(), Snackbar.SHORT, true)
	else:
		Snackbar.say("Bookmark removed", "Undo", space.restore_bookmark.bind(a, t), Snackbar.LONG, true)


func _unhandled_key_input(event: InputEvent) -> void:
	if run_command(Commands.match_event(event)):
		get_viewport().set_input_as_handled()


## Runs one of the browser's commands (Commands.LIST); false if `id` isn't
## one of them (AppCommands runs the rest).
func run_command(id: StringName) -> bool:
	match id:
		&"back":
			space.back()
		&"forward":
			space.forward()
		&"reload":
			space.reload()
		&"focus_address":
			edit_address(address.text)
		&"bookmark":
			toggle_bookmark()
		&"history":
			history_requested.emit()
		&"settings":
			settings_requested.emit("")
		_:
			return false
	return true


## Puts `text` in the address field to fix: the sheet on phones, the bar
## otherwise.
func edit_address(text: String) -> void:
	address.text = text
	if compact:
		open_address_sheet(true, text)
	else:
		address.edit.grab_focus()
		address.edit.select_all()


func _on_submit(text: String) -> void:
	address.edit.release_focus()
	if text.strip_edges() != "":
		open_typed(text)


## A start page card's picture flies into the loading card's once the card
## has its place (Motion.hero_from / hero_to).
func _land_hero() -> void:
	if loading.panel.visible:
		Motion.hero_to(loading.picture)


## The loading card pops in when a space starts opening and goes when it
## is in or failed; the address sheet's commands follow the space.
func _render() -> void:
	var card := loading.panel
	if space.is_loading():
		loading.render(space)
		if not card.visible:
			Motion.show(card, Motion.Kind.POP, Motion.STANDARD)
			_land_hero.call_deferred()
	else:
		card.visible = false
	var open := space.is_open()
	_sheet_model.set_enabled(&"forward", space.can_forward())
	for id: StringName in [&"reload", &"bookmark", &"share"]:
		_sheet_model.set_enabled(id, open)
