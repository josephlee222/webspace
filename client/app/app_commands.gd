class_name AppCommands
extends Node
## Runs commands: shortcuts (Commands.LIST), the app menu, the phone's address
## sheet chips and Esc or gamepad Start. The browser shell runs its own (Back,
## Reload...); the rest are here.

## Commands that keep a captured mouse (they don't open a screen or field).
const KEEP_POINTER: Array[StringName] = [&"fullscreen", &"next_tab", &"previous_tab", &"bookmark",
	&"copy_link", &"share", &"reload"]

var app: Node


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "Commands"


func attach() -> void:
	(Router.model(&"menu") as MenuModel).command.connect(run)
	(Router.model(&"address") as AddressModel).command.connect(run)
	(Router.model(&"site") as SiteModel).info_requested.connect(open_space_info)
	(Router.model(&"space_info") as SpaceInfoModel).share_requested.connect(share_space)
	app.shell.menu_requested.connect(open_menu)
	app.shell.site_requested.connect(open_site_panel)


## Runs a command from a shortcut, the menu or a button.
func run(id: StringName) -> void:
	if id not in KEEP_POINTER:
		app.mouse_look.release()  # screens and fields need the pointer
	if app.shell.run_command(id):
		return
	match id:
		&"home":
			app.nav.go_home()
		&"copy_link":
			var link: String = app.shell.bookmark_address()
			if link != "":
				DisplayServer.clipboard_set(link)
				Notice.say("Link copied", &"good")
		&"share":
			share_space()
		&"people":
			app.chat.people_sheet.open()
		&"shortcuts":
			Router.open(&"shortcuts")
		&"site_info":
			open_site_panel()
		&"space_info":
			open_space_info()
		&"new_tab":
			app.tabs.new_tab()
		&"close_tab":
			app.tabs.close_tab()
		&"tabs":
			open_tabs()
		&"next_tab":
			app.tabs.cycle(1)
		&"previous_tab":
			app.tabs.cycle(-1)
		&"fullscreen":
			WindowState.toggle_fullscreen()
		&"quit":
			get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
			get_tree().quit()
		_:
			if MenuModel.tab_index(id) >= 0:
				app.tabs.switch_to(MenuModel.tab_index(id))


## The app menu, dropping from the ⋯ button: keycaps on desktop, an action
## sheet headed by the open space on phones and touch screens.
func open_menu() -> void:
	app.mouse_look.release()
	var space: SpaceModel = app.shell.space
	var shell: BrowserShell = app.shell
	Router.open(&"menu", {
		in_space = app.runtime.current_root != null and not app.nav.on_start,
		anchor = shell.bar.menu_button if shell.bar.is_visible_in_tree() else null,
		touch = AppState.compact or InputMode.current == InputMode.Kind.TOUCH,
		title = space.pill_title(), host = space.host() if space.url != "" else "",
		picture = space.picture, tint = space.tint,
		bookmarked = space.is_bookmarked() if space.is_open() else false,
	})


## The open tabs as a menu (v0.3.1 X6): phones have no tab strip, so the
## app menu's Tabs item opens this list. A pick switches tabs.
func open_tabs() -> void:
	var list: Array = []
	for i in app.tabs.count():
		list.append({title = app.tabs.tab(i).title, current = i == app.tabs.current})
	var shell: BrowserShell = app.shell
	Router.open(&"menu", {
		page = &"tabs", tabs = list, touch = true,
		anchor = shell.bar.menu_button if shell.bar.is_visible_in_tree() else null,
	})


## The site panel by the address's lock: connection, server, room and who is
## here.
func open_site_panel() -> void:
	app.mouse_look.release()
	var space: SpaceModel = app.shell.space
	var chat: ChatPanel = app.chat
	Router.open(&"site", {
		anchor = app.shell.site_anchor(),
		url = space.url, file = space.file if space.is_local_file() else "",
		failed = space.phase == SpaceModel.Phase.FAILED,
		in_room = chat.model.in_room, people = chat.model.people.size(),
	})


## About this space: what it is, who made it, and making a version of it.
func open_space_info() -> void:
	if app.runtime.current_root == null or app.nav.on_start:
		return  # its shortcut, with no space open
	app.mouse_look.release()
	var space: SpaceModel = app.shell.space
	var manifest: Dictionary = app.runtime.current_manifest
	var chat: ChatPanel = app.chat
	Router.open(&"space_info", {
		url = app.runtime.current_url, title = space.pill_title(), picture = space.picture,
		description = String(manifest.get("description", "")), credits = manifest.get("credits", []),
		in_room = chat.model.in_room, people = chat.model.people.size(),
	})


## Shares the open space's https address: the system share sheet on Android,
## else the clipboard. The address opens wsd's page with an "Open in 3D
## Webspace" button, so it works with or without the app. Returns how it went:
## "sheet", "copied" or "" (nothing open).
func share_space() -> String:
	var link: String = app.shell.bookmark_address()
	if link == "":
		return ""
	var title := String(app.runtime.current_manifest.get("title", ""))
	if Platform.share_text(link, title):
		return "sheet"
	DisplayServer.clipboard_set(link)
	Notice.say("Link copied", &"good")
	return "copied"


## Shortcuts (Commands.LIST) the shell doesn't run itself.
func _unhandled_key_input(event: InputEvent) -> void:
	var id := Commands.match_event(event)
	if id != &"":
		run(id)
		get_viewport().set_input_as_handled()


## Esc or gamepad Start: close what is open, else the menu. While looking
## with a captured mouse, MouseLook takes the first Esc to free the mouse.
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(InputActions.MENU):
		return
	if UiStack.top():
		Router.back()
	else:
		open_menu()
	get_viewport().set_input_as_handled()
