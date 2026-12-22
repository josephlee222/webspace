extends GutTest
## Keycaps and the chip over the world: shortcuts split into caps that
## follow remaps and the gamepad.

var _mode: InputMode.Kind


func before_each() -> void:
	Motion.reduce_motion = true
	_mode = InputMode.current


func after_each() -> void:
	Motion.reduce_motion = false
	InputMode.current = _mode


## A full-screen root on a layer above the test runner's own UI.
func _root() -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child_autofree(layer)
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	return root


func test_keycap_splits_shortcuts_into_caps() -> void:
	assert_eq(KeyCap.split("Ctrl+Shift+C"), PackedStringArray(["Ctrl", "Shift", "C"]))
	assert_eq(KeyCap.split("Ctrl++"), PackedStringArray(["Ctrl", "+"]), "a plus key stays a key")
	assert_eq(KeyCap.split(""), PackedStringArray())
	var k := KeyCap.parse("Ctrl+T")
	_root().add_child(k)
	await wait_process_frames(1)
	assert_eq(k.accessibility_name, "Ctrl+T")
	assert_eq(k.auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "key names are data")
	var one := KeyCap.make(["T"]).get_combined_minimum_size()
	assert_gt(k.get_combined_minimum_size().x, one.x * 1.5, "two caps are wider than one")
	assert_eq(one.y, Ui.dp(KeyCap.HEIGHT_DP))


func test_keycap_for_action_follows_remaps_and_gamepad() -> void:
	InputActions.ensure_registered()
	var k := KeyCap.for_action(InputActions.JUMP)
	_root().add_child(k)
	await wait_process_frames(1)
	var keys := InputRemap.describe(InputRemap.binding(InputActions.JUMP, InputRemap.Slot.KEYS))
	assert_eq("+".join(k.keys), keys, "shows the keyboard binding")
	var pad := InputRemap.binding(InputActions.JUMP, InputRemap.Slot.PAD)
	if pad:
		InputMode.current = InputMode.Kind.PAD
		InputMode.changed.emit(InputMode.Kind.PAD)
		assert_eq("+".join(k.keys), InputRemap.describe(pad), "gamepad players see the pad button")


func test_scrim_chip_shows_text_icon_and_keys() -> void:
	var c := ScrimChip.make("3 people here", &"users")
	_root().add_child(c)
	await wait_process_frames(1)
	assert_eq(c.theme_type_variation, &"ScrimChip")
	assert_eq(c.text, "3 people here")
	assert_true(c.icon_rect.visible)
	assert_false(c.key_cap.visible, "no keys until asked")
	c.set_keys(["E"])
	assert_true(c.key_cap.visible)
	assert_true(c.key_cap.over_world, "world colours over the scrim")
	assert_eq(c.key_cap.keys, PackedStringArray(["E"]))
