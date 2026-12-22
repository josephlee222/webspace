class_name ShortcutsModel
extends ScreenModel
## The keyboard shortcuts sheet's data: moving, from the live bindings (a
## remapped key shows as remapped), and every app command with a shortcut, from
## the Commands table, so a new command lists itself.


## [[label, action]] for moving: the action's keyboard binding is shown.
func moving() -> Array[Array]:
	var out: Array[Array] = []
	for action: StringName in InputRemap.REMAPPABLE:
		out.append([InputRemap.LABELS.get(action, String(action)), action])
	return out


## [[label, how]] for the mouse, which has no keycaps: looking (click to
## capture, Esc lets go, or hold the look-drag button) and zooming.
func pointer() -> Array[Array]:
	var drag := InputRemap.describe(InputRemap.binding(InputActions.LOOK_DRAG, InputRemap.Slot.KEYS))
	return [
		[tr("Look"), tr("Click, then move the mouse (Esc lets go) · or hold %s") % drag],
		[tr("Zoom"), tr("Mouse wheel")],
	]


## [[label, "Ctrl+T"]] for every command with a shortcut, in table order.
func commands() -> Array[Array]:
	var out: Array[Array] = []
	for id: StringName in Commands.LIST:
		var keys := Commands.shortcut_text(id)
		if keys != "" and Commands.available(id):
			out.append([Commands.label(id), keys])
	return out
