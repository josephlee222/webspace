class_name Routes
extends RefCounted
## Every screen the router can open: route id -> screen script, model script
## and UiStack layer name. `self_tracked` screens register their own overlay
## with UiStack (a screen that wraps a Sheet or Dialog); the router tracks the
## rest at `layer`, closable on Back unless `closable` is false (the start
## page: Back there leaves). `host` names the Router.mount() host to use
## instead of the main one. `closes_on_open` screens pick somewhere to go (the
## history, a server's spaces, the site panel): they close once a space starts
## opening (Router.close_pickers), so the new space isn't left under them.
##
## `python tools/build.py new-screen <name>` adds a line here.

const ROUTES := {
	&"address": {
		screen = "res://screens/address/address_screen.gd",
		model = "res://screens/address/address_model.gd",
		layer = &"SHEET",
	},
	&"debug": {
		screen = "res://screens/debug/debug_screen.gd",
		model = "res://screens/debug/debug_model.gd",
		layer = &"SHEET",
	},
	&"download": {
		screen = "res://screens/download/download_screen.gd",
		model = "res://screens/download/download_model.gd",
		layer = &"DIALOG",
		self_tracked = true,
	},
	&"error": {
		screen = "res://screens/error/error_screen.gd",
		model = "res://screens/error/error_model.gd",
		layer = &"HUD",
		closable = false,
		host = &"under_hud",
	},
	&"history": {
		screen = "res://screens/history/history_screen.gd",
		model = "res://screens/history/history_model.gd",
		layer = &"SHEET",
		self_tracked = true,
		closes_on_open = true,
	},
	&"menu": {
		screen = "res://screens/menu/menu_screen.gd",
		model = "res://screens/menu/menu_model.gd",
		layer = &"MENU",
		self_tracked = true,
	},
	&"settings": {
		screen = "res://screens/settings/settings_screen.gd",
		model = "res://screens/settings/settings_model.gd",
		layer = &"PAGE",
	},
	&"start": {
		screen = "res://screens/start/start_screen.gd",
		model = "res://screens/start/start_model.gd",
		layer = &"HUD",
		closable = false,
	},
	&"shortcuts": {
		screen = "res://screens/shortcuts/shortcuts_screen.gd",
		model = "res://screens/shortcuts/shortcuts_model.gd",
		layer = &"DIALOG",
		self_tracked = true,
	},
	&"site": {
		screen = "res://screens/site/site_screen.gd",
		model = "res://screens/site/site_model.gd",
		layer = &"MENU",
		self_tracked = true,
		closes_on_open = true,
	},
	&"avatar_import": {
		screen = "res://screens/avatar_import/avatar_import_screen.gd",
		model = "res://screens/avatar_import/avatar_import_model.gd",
		layer = &"PAGE",
	},
	&"identity": {
		screen = "res://screens/identity/identity_screen.gd",
		model = "res://screens/identity/identity_model.gd",
		layer = &"PAGE",
	},
	&"spaces": {
		screen = "res://screens/spaces/spaces_screen.gd",
		model = "res://screens/spaces/spaces_model.gd",
		layer = &"SHEET",
		closes_on_open = true,
	},
	&"build": {
		screen = "res://screens/build/build_screen.gd",
		model = "res://screens/build/build_model.gd",
		layer = &"HUD",
	},
	&"creator": {
		screen = "res://screens/creator/creator_screen.gd",
		model = "res://screens/creator/creator_model.gd",
		layer = &"HUD",
	},
	&"visit": {
		screen = "res://screens/visit/visit_screen.gd",
		model = "res://screens/visit/visit_model.gd",
		layer = &"PAGE",
		closable = false,
	},
	&"app_code": {
		screen = "res://screens/app_code/app_code_screen.gd",
		model = "res://screens/app_code/app_code_model.gd",
		layer = &"DIALOG",
		self_tracked = true,
	},
	&"new_space": {
		screen = "res://screens/new_space/new_space_screen.gd",
		model = "res://screens/new_space/new_space_model.gd",
		layer = &"PAGE",
	},
	&"space_info": {
		screen = "res://screens/space_info/space_info_screen.gd",
		model = "res://screens/space_info/space_info_model.gd",
		layer = &"SHEET",
		closes_on_open = true,
	},
	# new-screen adds routes above this line
}

## about: pages that can be typed in an address field (Router.open_uri):
## name -> route, and the argument key that the part after "/" fills
## (about:settings/display opens Settings at Display).
const ABOUT := {
	"history": {route = &"history"},
	"menu": {route = &"menu"},
	"settings": {route = &"settings", arg = "section"},
}
