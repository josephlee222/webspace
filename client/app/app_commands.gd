class_name AppCommands
extends Node
## Runs commands (UI structure plan, S4; was main.gd): shortcuts
## (Commands.LIST), the app menu, the phone's address sheet chips and Esc
## or gamepad Start. The browser shell runs its own (Back, Reload...); the
## rest are here.

## Commands that keep a captured mouse (they don't open a screen or field).
const KEEP_POINTER: Array[StringName] = [&"resume", &"fullscreen", &"next_tab", &"previous_tab", &"bookmark",
	&"copy_link", &"share", &"reload"]

var app: Node
var _recapture := false  # the menu was opened from captured look


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "Commands"


func attach() -> void:
	(Router.model(&"menu") as MenuModel).command.connect(run)
	(Router.model(&"address") as AddressModel).command.connect(run)
	app.shell.menu_requested.connect(open_menu)
	app.mouse_look.released_by_menu.connect(func() -> void:
		Router.open(&"menu", {in_space = true})
		_recapture = true)


## Runs a command from a shortcut, the menu or a button.
func run(id: StringName) -> void:
	if id not in KEEP_POINTER:
		app.mouse_look.release()  # screens and fields need the pointer
	if app.shell.run_command(id):
		return
	match id:
		&"resume":
			if _recapture:
				app.mouse_look.capture()
		&"home":
			app.nav.go_home()
		&"copy_link":
			var link: String = app.shell.bookmark_address()
			if link != "":
				DisplayServer.clipboard_set(link)
				Toast.say(app.ui, "Link copied")
		&"share":
			share_space()
		&"new_tab":
			app.tabs.new_tab()
		&"close_tab":
			app.tabs.close_tab()
		&"next_tab":
			app.tabs.cycle(1)
		&"previous_tab":
			app.tabs.cycle(-1)
		&"fullscreen":
			WindowState.toggle_fullscreen()
		&"quit":
			get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
			get_tree().quit()


func open_menu() -> void:
	_recapture = app.mouse_look.captured
	app.mouse_look.release()
	Router.open(&"menu", {in_space = app.runtime.current_root != null and not app.nav.on_start})


## Shares the open space's https address (review U11): the system share
## sheet on Android, else the clipboard. The address opens wsd's page with
## an "Open in 3D Webspace" button, so it works with or without the app.
## Returns how it went: "sheet", "copied" or "" (nothing open).
func share_space() -> String:
	var link: String = app.shell.bookmark_address()
	if link == "":
		return ""
	var title := String(app.runtime.current_manifest.get("title", ""))
	if Platform.share_text(link, title):
		return "sheet"
	DisplayServer.clipboard_set(link)
	Toast.say(app.ui, "Link copied")
	return "copied"


## Shortcuts (Commands.LIST) the shell doesn't run itself.
func _unhandled_key_input(event: InputEvent) -> void:
	var id := Commands.match_event(event)
	if id != &"":
		run(id)
		get_viewport().set_input_as_handled()


## Esc or gamepad Start: close what is open, else the menu (desktop).
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(InputActions.MENU):
		return
	if UiStack.top():
		Router.back()
	else:
		open_menu()
	get_viewport().set_input_as_handled()
