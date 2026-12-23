class_name Commands
extends RefCounted
## Every app command with a keyboard shortcut, in one table. main.run_command()
## carries them out; the menu, tooltips and the controls list read their labels
## and shortcut text from here, so a shortcut is changed in one place.
##
## To add a command: a row here and a branch in main.run_command().

## id -> [label, keycode, ctrl, shift, alt]. Ctrl means Cmd on macOS;
## KEY_NONE for a command without a shortcut.
const LIST := {
	&"back": ["Back", KEY_LEFT, false, false, true],
	&"forward": ["Forward", KEY_RIGHT, false, false, true],
	&"reload": ["Reload", KEY_F5, false, false, false],
	&"home": ["Leave to start page", KEY_HOME, false, false, true],
	&"focus_address": ["Edit address", KEY_L, true, false, false],
	&"bookmark": ["Bookmark", KEY_D, true, false, false],
	&"history": ["History", KEY_H, true, false, false],
	&"settings": ["Settings", KEY_COMMA, true, false, false],
	&"copy_link": ["Copy link", KEY_C, true, true, false],
	&"share": ["Share", KEY_NONE, false, false, false],
	&"people": ["People here", KEY_NONE, false, false, false],
	&"site_info": ["Site information", KEY_NONE, false, false, false],
	&"space_info": ["About this space", KEY_I, true, false, false],
	&"shortcuts": ["Keyboard shortcuts", KEY_SLASH, true, false, false],
	&"new_tab": ["New tab", KEY_T, true, false, false],
	&"close_tab": ["Close tab", KEY_W, true, false, false],
	&"tabs": ["Tabs", KEY_NONE, false, false, false],
	&"next_tab": ["Next tab", KEY_TAB, true, false, false],
	&"previous_tab": ["Previous tab", KEY_TAB, true, true, false],
	&"fullscreen": ["Full screen", KEY_F11, false, false, false],
	&"quit": ["Quit", KEY_Q, true, false, false],
}


## What a browser does itself: it has the tabs, the address, Back and bookmarks.
const BROWSERS_OWN: Array[StringName] = [&"back", &"forward", &"reload", &"home", &"focus_address", &"bookmark",
	&"history", &"new_tab", &"close_tab", &"tabs", &"next_tab", &"previous_tab", &"quit"]


## Whether the app has `id` where it runs.
static func available(id: StringName) -> bool:
	if not WebPage.hosted():
		return true
	return id not in BROWSERS_OWN and (id != &"fullscreen" or WebPage.can_fill_screen())


## The command `event` triggers, or &"".
static func match_event(event: InputEvent) -> StringName:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return &""
	var ctrl := k.ctrl_pressed or k.meta_pressed
	for id: StringName in LIST:
		var row: Array = LIST[id]
		if row[1] == KEY_NONE or not available(id):
			continue  # no shortcut (Share)
		if k.keycode == row[1] and ctrl == row[2] and k.shift_pressed == row[3] and k.alt_pressed == row[4]:
			return id
	return &""


static func label(id: StringName) -> String:
	return LIST[id][0] if LIST.has(id) else String(id)


## "Ctrl+Shift+C" (Cmd on macOS).
static func shortcut_text(id: StringName) -> String:
	if not LIST.has(id) or LIST[id][1] == KEY_NONE:
		return ""
	var row: Array = LIST[id]
	var parts := PackedStringArray()
	if row[2]:
		parts.append("Cmd" if Platform.has_mac_keys() else "Ctrl")
	if row[4]:
		parts.append("Option" if Platform.has_mac_keys() else "Alt")
	if row[3]:
		parts.append("Shift")
	parts.append({KEY_COMMA: ",", KEY_SLASH: "/"}.get(row[1], OS.get_keycode_string(row[1])))
	return "+".join(parts)


## "Label (Shortcut)" for tooltips, translated (the kit cuts the
## shortcut off at " (" on touch screens).
static func tooltip(id: StringName) -> String:
	var keys := shortcut_text(id)
	return B.shortcut_tip(label(id), keys) if keys != "" else TranslationServer.translate(label(id))


## An InputEventKey for `id`'s shortcut (tests, and showing it).
static func event(id: StringName) -> InputEventKey:
	var row: Array = LIST[id]
	var e := InputEventKey.new()
	e.keycode = row[1]
	e.ctrl_pressed = row[2]
	e.shift_pressed = row[3]
	e.alt_pressed = row[4]
	e.pressed = true
	return e
