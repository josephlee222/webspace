class_name MenuModel
extends ScreenModel
## The app menu's data: which commands it lists and how. On desktop a dropdown
## by ⋯ with each command's shortcut; on phones (and touch) an action sheet
## headed by the open space, with Share, People, History and Tabs and no
## shortcuts (in one scrolling column down the right edge on a phone held
## sideways). The `tabs` page lists the open tabs for phones, which have no tab
## strip. Quit is never offered on Android or iOS (apps there do not quit
## themselves). pick() emits `command`; the app runs it through the same path
## as the shortcut.

signal command(id: StringName)

## Desktop items, in order; &"" is a separator.
const DESKTOP_ITEMS: Array[StringName] = [&"new_tab", &"space_info", &"copy_link", &"bookmark", &"history",
	&"settings", &"shortcuts", &"fullscreen", &"", &"home", &"quit"]
## Phone and touch items, in order.
const TOUCH_ITEMS: Array[StringName] = [&"space_info", &"share", &"bookmark", &"people", &"history", &"tabs",
	&"settings", &"", &"home", &"quit"]
## Items in a browser, which has the rest itself; the touch form has them all but
## the shortcuts.
const PAGE_ITEMS: Array[StringName] = [&"space_info", &"share", &"copy_link", &"people", &"fullscreen", &"settings",
	&"shortcuts"]
## The tabs page's commands, under the tabs.
const TAB_ITEMS: Array[StringName] = [&"new_tab", &"close_tab"]
## A tab's item id: TAB_PREFIX + its index (AppCommands switches to it).
const TAB_PREFIX := "tab:"
## Items that need an open space.
const SPACE_ITEMS: Array[StringName] = [&"space_info", &"copy_link", &"bookmark", &"share", &"people", &"home"]
const ICONS := {
	&"new_tab": &"plus", &"copy_link": &"external-link", &"bookmark": &"star", &"history": &"history",
	&"settings": &"settings", &"shortcuts": &"keyboard", &"fullscreen": &"monitor", &"home": &"house",
	&"quit": &"x", &"share": &"share-2", &"people": &"users", &"tabs": &"app-window", &"space_info": &"info", &"close_tab": &"x",
}

## No tint yet (the header's picture shows its fallback icon).
const NO_TINT := Color(0, 0, 0, 0)

## Whether the items that need a space are shown (set on open).
var in_space := true
## The touch form: no shortcuts, Share and People (set on open).
var touch := false
## The open space, for the phone header: title, host, picture, tint.
var space_title := ""
var space_host := ""
var space_picture: Texture2D
var space_tint := NO_TINT
## The open space is bookmarked (the item says Remove bookmark).
var bookmarked := false
## &"tabs" lists the open tabs instead of the commands.
var page := &""
## The open tabs for the tabs page: [{title, current}], in tab order.
var tab_list: Array = []
## A keyboard is at hand: always on desktop, on a phone or tablet (a mouse on a
## tablet gets the desktop menu) once a key or gamepad button was pressed.
## Keyboard shortcuts is offered only then (set on open; touch menus never list
## it).
var has_keys := not Platform.is_mobile()
## Whether the app may quit itself here (desktop only).
var can_quit := Platform.can_quit()


## [{id, text, icon, shortcut}] in menu order; {separator = true} between
## groups. Separators never start or end the list or sit twice in a row.
func items() -> Array[Dictionary]:
	if page == &"tabs":
		return tab_items()
	var out: Array[Dictionary] = []
	for id in (PAGE_ITEMS if WebPage.hosted() else TOUCH_ITEMS if touch else DESKTOP_ITEMS):
		if id == &"":
			if not out.is_empty() and not out[-1].has("separator"):
				out.append({separator = true})
		elif shows(id):
			out.append({id = id, text = text_of(id), icon = ICONS.get(id, &""),
				shortcut = "" if touch else Commands.shortcut_text(id)})
	while not out.is_empty() and out[-1].has("separator"):
		out.pop_back()
	return out


## The tabs page: each open tab (its title is data; the current one has
## the check mark), then New tab and Close tab.
func tab_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in tab_list.size():
		var t: Dictionary = tab_list[i]
		out.append({id = StringName(TAB_PREFIX + str(i)), text = t.get("title", ""), checked = t.get("current", false),
			data = true})
	out.append({separator = true})
	for id in TAB_ITEMS:
		out.append({id = id, text = text_of(id), icon = ICONS.get(id, &"")})
	return out


## The tab index an item id names, or -1.
static func tab_index(id: StringName) -> int:
	var s := String(id)
	return int(s.substr(TAB_PREFIX.length())) if s.begins_with(TAB_PREFIX) else -1


func shows(id: StringName) -> bool:
	if id == &"quit" and not can_quit:
		return false
	if id == &"shortcuts" and (not has_keys or touch) or not Commands.available(id):
		return false
	return in_space or id not in SPACE_ITEMS


func text_of(id: StringName) -> String:
	if id == &"bookmark" and bookmarked:
		return tr("Remove bookmark")
	return Commands.label(id)


func pick(id: StringName) -> void:
	command.emit(id)
