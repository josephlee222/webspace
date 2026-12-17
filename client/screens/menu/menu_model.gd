class_name MenuModel
extends ScreenModel
## The app menu's data (UI structure plan, S1; was AppMenu, plan M6.13):
## its items with their shortcuts, and the controls as they are bound now
## (a remapped key shows as remapped). pick() emits `command`; main runs it
## through the same path as the shortcut.

signal command(id: StringName)

const ITEMS: Array[StringName] = [&"resume", &"copy_link", &"bookmark", &"settings", &"home", &"quit"]
## Items that need an open space.
const SPACE_ITEMS: Array[StringName] = [&"copy_link", &"bookmark", &"home"]
## Shortcuts listed under Controls besides the remappable actions.
const SHORTCUTS: Array[StringName] = [&"new_tab", &"close_tab", &"next_tab", &"history", &"fullscreen"]

## Whether the items that need a space are shown (set on open).
var in_space := true


## [{id, text, shortcut}] in menu order.
func items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in ITEMS:
		if id == &"resume":
			out.append({id = id, text = "Resume", shortcut = "Esc"})
		else:
			out.append({id = id, text = Commands.label(id), shortcut = Commands.shortcut_text(id)})
	return out


func shows(id: StringName) -> bool:
	return in_space or id not in SPACE_ITEMS


## [[what, how]] for the Controls column.
func controls() -> Array[PackedStringArray]:
	var out: Array[PackedStringArray] = []
	out.append(PackedStringArray(["Look", tr("Click, then move the mouse · or hold %s")
		% InputRemap.describe(InputRemap.binding(InputActions.LOOK_DRAG, InputRemap.Slot.KEYS))]))
	for action: StringName in InputRemap.REMAPPABLE:
		var keys := InputRemap.describe(InputRemap.binding(action, InputRemap.Slot.KEYS))
		var pad := InputRemap.binding(action, InputRemap.Slot.PAD)
		out.append(PackedStringArray([InputRemap.LABELS.get(action, String(action)),
			"%s  ·  %s" % [keys, InputRemap.describe(pad)] if pad else keys]))
	out.append(PackedStringArray(["Zoom", tr("Mouse wheel")]))
	for id in SHORTCUTS:
		out.append(PackedStringArray([Commands.label(id), Commands.shortcut_text(id)]))
	return out


func pick(id: StringName) -> void:
	command.emit(id)
