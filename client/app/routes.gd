class_name Routes
extends RefCounted
## Every screen the router can open (UI structure plan, S1): route id ->
## screen script, model script and UiStack layer name. `self_tracked`
## screens register their own overlay with UiStack (a screen that wraps a
## Sheet); the router tracks the rest at `layer`.
##
## `python tools/build.py new-screen <name>` adds a line here.

const ROUTES := {
	&"history": {
		screen = "res://screens/history/history_screen.gd",
		model = "res://screens/history/history_model.gd",
		layer = &"SHEET",
		self_tracked = true,
	},
	&"menu": {
		screen = "res://screens/menu/menu_screen.gd",
		model = "res://screens/menu/menu_model.gd",
		layer = &"MENU",
	},
	&"settings": {
		screen = "res://screens/settings/settings_screen.gd",
		model = "res://screens/settings/settings_model.gd",
		layer = &"PAGE",
	},
	# new-screen adds routes above this line
}
