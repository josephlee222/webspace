class_name BuildKeys
extends PanelContainer
## The build view's keys on desktops (0.4.0 M20.24, mockup "Build view,
## desktop"): what the mouse does, then each Building action with its live
## key (KeyCap.for_action, so a key changed in Settings > Controls >
## Building shows the new one), and where to change them. A close button
## hides it for the visit.

signal hide_requested

## The card's width.
const WIDTH_DP := 300.0

var rows: VBoxContainer


func _init() -> void:
	name = "Keys"
	theme_type_variation = &"Card"
	var title := B.expand(Text.heading("Keys")) as Label
	var close := IconButton.make(&"x", tr("Hide keys"), func() -> void: hide_requested.emit())
	close.name = "Hide"
	rows = B.vbox(&"Snug")
	rows.name = "Rows"
	for pair: Array in [
		[tr("Place a block"), [tr("Click")]], [tr("Erase"), [tr("Right-click")]],
		[tr("Pick a colour"), ["Alt", tr("Click")]], [tr("Turn and tilt"), [tr("Middle-drag")]],
		[tr("Pan"), ["Shift", tr("Middle-drag")]], [tr("Zoom"), [tr("Wheel")]], [tr("Colours"), ["1", "…", "0"]],
		[tr("Turn with keys"), _move_keys()]]:
		rows.add_child(_row(pair[0], KeyCap.make(pair[1])))
	for action: StringName in [InputActions.BUILD_MIRROR, InputActions.BUILD_UNDO, InputActions.BUILD_REDO,
			InputActions.BUILD_COLOUR_PREV, InputActions.BUILD_COLOUR_NEXT]:
		rows.add_child(_row(tr(InputRemap.LABELS[action]), KeyCap.for_action(action)))
	rows.add_child(_row(tr("Back to walking"), KeyCap.make(["Esc"])))
	var where := Text.line("Change them in Settings › Controls › Building", &"CaptionLabel")
	where.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(B.pad(&"Pad16", B.vbox(&"", [B.hbox(&"", [title, close]), rows, where])))


func _ready() -> void:
	custom_minimum_size.x = Ui.dp(WIDTH_DP)


## The walking keys, as remapped (they turn the build view).
static func _move_keys() -> Array:
	var out := []
	for a: StringName in [InputActions.MOVE_FORWARD, InputActions.MOVE_LEFT, InputActions.MOVE_BACK, InputActions.MOVE_RIGHT]:
		out.append(InputRemap.describe(InputRemap.binding(a, InputRemap.Slot.KEYS)))
	return out


func _row(label: String, keys: Control) -> Control:
	var l := B.expand(Text.line(label)) as Label
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return B.hbox(&"", [l, keys])
