class_name BuildKeys
extends PanelContainer
## The build view's keys on desktops (mockup "Build view, desktop"): what the
## mouse does, then each Building action with its live key (a KeyList: a key
## changed in Settings > Controls > Building shows the new one), and where to
## change them. Its SheetHeader's × hides it for the visit.

signal hide_requested

## The card's width.
const WIDTH_DP := 300.0

var header: SheetHeader
var rows: KeyList


func _init() -> void:
	name = "Keys"
	theme_type_variation = &"Card"
	header = SheetHeader.make("Keys")
	header.close_button.tooltip_text = tr("Hide keys")
	header.close_button.name = "Hide"
	header.closed.connect(func() -> void: hide_requested.emit())
	rows = KeyList.make()
	rows.name = "Rows"
	rows.add_keys(tr("Place a block"), [tr("Click")])
	rows.add_keys(tr("Erase"), [tr("Right-click")])
	rows.add_keys(tr("Pick a colour"), ["Alt", tr("Click")])
	rows.add_keys(tr("Turn and tilt"), [tr("Middle-drag")])
	rows.add_keys(tr("Pan"), ["Shift", tr("Middle-drag")])
	rows.add_keys(tr("Zoom"), [tr("Wheel")])
	rows.add_range(tr("Colours"), "1", "0")
	rows.add_keys(tr("Turn with keys"), _move_keys())
	for action: StringName in [InputActions.BUILD_MIRROR, InputActions.BUILD_UNDO, InputActions.BUILD_REDO,
			InputActions.BUILD_COLOUR_PREV, InputActions.BUILD_COLOUR_NEXT]:
		rows.add_action(tr(InputRemap.LABELS[action]), action)
	rows.add_keys(tr("Back to walking"), ["Esc"])
	var where := Text.wrapped("Change them in Settings › Controls › Building", &"caption")
	add_child(B.pad(&"lg", B.vbox(&"", [header, rows, where])))


func _ready() -> void:
	custom_minimum_size.x = Ui.dp(WIDTH_DP)


## The walking keys, as remapped (they turn the build view).
static func _move_keys() -> Array:
	var out := []
	for a: StringName in [InputActions.MOVE_FORWARD, InputActions.MOVE_LEFT, InputActions.MOVE_BACK, InputActions.MOVE_RIGHT]:
		out.append(InputRemap.describe(InputRemap.binding(a, InputRemap.Slot.KEYS)))
	return out


## The colour a number key picks: 1 to 9, and 0 for the tenth (0: none).
static func colour_of(event: InputEvent) -> int:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or k.ctrl_pressed or k.alt_pressed:
		return 0
	var code := k.physical_keycode
	if code < KEY_0 or code > KEY_9:
		return 0
	return 10 if code == KEY_0 else code - KEY_0
