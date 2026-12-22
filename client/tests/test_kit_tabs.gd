extends GutTest
## Tab rows and the browser's tab strip: closing, widths, and the dot or
## spinner before a title.


func before_each() -> void:
	Motion.reduce_motion = true


func after_each() -> void:
	Motion.reduce_motion = false
	Ui.set_ui_scale(1.0)
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _holder(size: Vector2) -> Control:
	var h := Control.new()
	h.size = size
	add_child_autofree(h)
	return h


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


func test_closable_tabs_ask_to_close_and_keep_indices_right() -> void:
	var tabs := TabRow.make(["Plaza", "Gallery", "City"])
	tabs.closable = true
	tabs.size = Vector2(600, 48)
	_holder(Vector2(600, 100)).add_child(tabs)
	watch_signals(tabs)
	for b in tabs.buttons:
		assert_not_null(b.get_node_or_null(^"Close"), "close button on %s" % b.text)
	(tabs.buttons[2].get_node(^"Close") as IconButton).pressed.emit()
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [2])
	assert_eq(tabs.buttons.size(), 3, "the row only asks")
	tabs.current = 1
	tabs.remove_tab(0)
	assert_eq(tabs.buttons.size(), 2)
	assert_eq(tabs.current, 0, "Gallery stays chosen")
	(tabs.buttons[1].get_node(^"Close") as IconButton).pressed.emit()
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [1], 1)
	var mid := InputEventMouseButton.new()
	mid.button_index = MOUSE_BUTTON_MIDDLE
	mid.pressed = true
	tabs.buttons[0].gui_input.emit(mid)
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [0], 2)
	var del := InputEventKey.new()
	del.keycode = KEY_DELETE
	del.pressed = true
	tabs.buttons[1].gui_input.emit(del)
	assert_signal_emitted_with_parameters(tabs, "tab_close_requested", [1], 3)
	assert_eq((tabs.buttons[0].get_node(^"Close") as Control).focus_mode, Control.FOCUS_ALL, "keys reach it")
	tabs.remove_tab(0)
	assert_eq(tabs.current, 0, "closing the chosen tab picks its neighbour")
	assert_eq(tabs.buttons[0].text, "City")
	tabs.closable = false
	await wait_process_frames(1)
	assert_null(tabs.buttons[0].get_node_or_null(^"Close"))


func test_tab_row_mirrors_a_model_with_capped_widths() -> void:
	var tabs := TabRow.new()
	tabs.closable = true
	tabs.max_tab_dp = 200.0
	tabs.size = Vector2(300, 48)
	_holder(Vector2(300, 100)).add_child(tabs)
	tabs.set_tab_count(3)
	assert_eq(tabs.buttons.size(), 3)
	tabs.set_tab(1, "A very long space title that does not fit", "https://example.com/a")
	var b := tabs.buttons[1]
	assert_eq(b.text, "A very long space title that does not fit")
	assert_eq(b.tooltip_text, "A very long space title that does not fit\nhttps://example.com/a", "whole title, then the address")
	assert_eq(b.custom_minimum_size.x, Ui.dp(200.0), "fixed width")
	assert_eq(b.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)
	assert_string_contains((b.get_node(^"Close") as IconButton).accessibility_name, "A very long")
	tabs.set_tab_count(1)
	assert_eq(tabs.buttons.size(), 1)
	assert_eq(String(tabs.buttons[0].name), "Tab0")


func test_tab_lead_shows_a_dot_or_a_spinner_before_the_title() -> void:
	var tabs := TabRow.make(["Plaza", "City"])
	tabs.size = Vector2(400, 48)
	_root().add_child(tabs)
	await wait_process_frames(1)
	tabs.set_tab_lead(0, &"dot", Color.RED)
	tabs.set_tab_lead(1, &"loading")
	await wait_process_frames(1)
	assert_eq(tabs.tab_lead(0), &"dot")
	assert_not_null(tabs.buttons[0].get_node_or_null(^"Lead"))
	assert_true(tabs.buttons[1].get_node(^"Lead") is Spinner)
	assert_not_null(tabs.buttons[0].icon, "room kept for the lead")
	tabs.set_tab_lead(1, &"")
	await wait_process_frames(1)
	assert_null(tabs.buttons[1].get_node_or_null(^"Lead"), "loaded: gone")
	tabs.remove_tab(0)
	assert_eq(tabs.tab_lead(0), &"", "leads move with their tabs")
