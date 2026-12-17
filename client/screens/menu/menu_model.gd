class_name MenuModel
extends ScreenModel
## The app menu's data (UI structure plan, S1; v0.2 M7.12, M7.14): which
## commands it lists and how. On desktop a dropdown by ⋯ with each
## command's shortcut; on phones (and touch) an action sheet headed by the
## open space, with Share and People and no shortcuts. Quit is never
## offered on Android or iOS (apps there do not quit themselves). pick()
## emits `command`; the app runs it through the same path as the shortcut.

signal command(id: StringName)

## Desktop items, in order; &"" is a separator.
const DESKTOP_ITEMS: Array[StringName] = [&"new_tab", &"copy_link", &"bookmark", &"history", &"settings",
	&"shortcuts", &"fullscreen", &"", &"home", &"quit"]
## Phone and touch items, in order.
const TOUCH_ITEMS: Array[StringName] = [&"share", &"bookmark", &"people", &"settings", &"", &"home", &"quit"]
## Items that need an open space.
const SPACE_ITEMS: Array[StringName] = [&"copy_link", &"bookmark", &"share", &"people", &"home"]
const ICONS := {
	&"new_tab": &"plus", &"copy_link": &"external-link", &"bookmark": &"star", &"history": &"history",
	&"settings": &"settings", &"shortcuts": &"keyboard", &"fullscreen": &"monitor", &"home": &"house",
	&"quit": &"x", &"share": &"share-2", &"people": &"users",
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
## Whether the app may quit itself here (desktop only).
var can_quit := not OS.has_feature("android") and not OS.has_feature("ios")


## [{id, text, icon, shortcut}] in menu order; {separator = true} between
## groups. Separators never start or end the list or sit twice in a row.
func items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in (TOUCH_ITEMS if touch else DESKTOP_ITEMS):
		if id == &"":
			if not out.is_empty() and not out[-1].has("separator"):
				out.append({separator = true})
		elif shows(id):
			out.append({id = id, text = text_of(id), icon = ICONS.get(id, &""),
				shortcut = "" if touch else Commands.shortcut_text(id)})
	while not out.is_empty() and out[-1].has("separator"):
		out.pop_back()
	return out


func shows(id: StringName) -> bool:
	if id == &"quit" and not can_quit:
		return false
	return in_space or id not in SPACE_ITEMS


func text_of(id: StringName) -> String:
	if id == &"bookmark" and bookmarked:
		return tr("Remove bookmark")
	return Commands.label(id)


func pick(id: StringName) -> void:
	command.emit(id)
