class_name InteractHud
extends Control
## Interacting with a space's logic (v0.2 M10.12, M10.13): a view over
## InteractModel.
##
## - Desktop with the mouse captured: a small dot in the middle of the view,
##   and under it the prompt as a ScrimChip with the interact key: "E · Press".
## - Desktop otherwise, and gamepads: the same chip, low in the middle.
## - Touch screens: `button`, a 56 dp Interact pill with the thing's prompt,
##   which the HUD puts above Jump (HudController); tapping the thing in the
##   world does the same (TouchControls.tapped).
## - The chip keeps to the free area (UiStack.free_area, v0.4.0 R.19).
## - When the room can't hear a press (offline, an old server, paused) the
##   chip says why ("Interactive parts need a connection") in place of the
##   prompt, and there is no button to press in vain.
##
## The root fills the HUD and lets every tap through; only its parts show.

## Interact pill height (dp): a thumb-sized target above Jump.
const BUTTON_DP := 56.0
## Centre dot diameter and the gap from it to the chip (dp).
const DOT_DP := 6.0
const DOT_GAP_DP := 24.0
## Desktop chip without the mouse captured: this far above the bottom (dp).
const LOW_DP := 140.0
## The same on short (landscape phone) screens: just above the bottom row,
## so the prompt stays off the avatar.
const LOW_DP_COMPACT := 72.0
## The Interact pill's icon (a table, so the icon check sees it).
const BUTTON := {"icon": &"pointer"}

var model := InteractModel.new()
var chip: ScrimChip
var dot: Control
## The Interact pill; the owner places it (HudLayout.register_above_thumb).
var button: RoundButton
## Touch controls are showing (HudController.update_touch).
var touch_mode := false


func _ready() -> void:
	name = "InteractHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dot = B.named(Control.new(), "Dot")
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.draw.connect(_draw_dot)
	add_child(dot)
	chip = B.named(ScrimChip.make(""), "Prompt")
	chip.as_data()  # the space's own words
	add_child(chip)
	button = B.named(RoundButton.pill(BUTTON.icon, "Interact", BUTTON_DP, model.press), "Interact")
	button.visible = false
	model.changed.connect(_render)
	model.pressed.connect(_on_pressed)
	resized.connect(_place)
	chip.resized.connect(_place)
	UiStack.changed.connect(_place)  # a side panel or sheet came or went
	_render()


## Touch controls came or went (the owner decides, as for Jump).
func set_touch_mode(on: bool) -> void:
	touch_mode = on
	_render()


func _process(delta: float) -> void:
	model.tick(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(InputActions.INTERACT) and not event.is_echo() and model.active:
		if model.press() or model.target != "":
			get_viewport().set_input_as_handled()


func _render() -> void:
	set_process(model.logic != null)
	var has := model.target != ""
	var blocked := model.note != ""
	dot.visible = model.aiming
	button.visible = has and not blocked and touch_mode
	if has:
		button.text = model.prompt
	chip.visible = has and (blocked or not touch_mode)
	if blocked:
		chip.set_keys([])
		chip.icon_name = &"wifi-off"
		chip.text = tr(model.note)
	elif has:
		chip.icon_name = &""
		chip.set_key(InputActions.INTERACT)
		chip.text = model.prompt
	_place()


func _place() -> void:
	var side := Ui.dp(DOT_DP)
	dot.size = Vector2(side, side)
	dot.position = (size - dot.size) * 0.5
	var s := chip.get_combined_minimum_size()
	chip.size = s
	if model.aiming:  # under the dot in the middle of the view
		chip.position = Vector2((size.x - s.x) * 0.5, size.y * 0.5 + Ui.dp(DOT_GAP_DP)).round()
		return
	# Low in the middle of the free area (v0.4.0 R.19): beside an open side
	# panel, above a bottom sheet, never half under either.
	var free := UiStack.free_area(size)
	var low := LOW_DP_COMPACT if Ui.is_compact(get_viewport()) else LOW_DP
	var x := clampf(free.position.x + (free.size.x - s.x) * 0.5, 0.0, maxf(size.x - s.x, 0.0))
	chip.position = Vector2(x, minf(free.end.y, size.y) - Ui.dp(low) - s.y).round()


func _on_pressed() -> void:
	if button.visible:
		Motion.press(button)
	elif chip.visible:
		Motion.press(chip)


func _draw_dot() -> void:
	var c := dot.size * 0.5
	var r := dot.size.x * 0.5
	dot.draw_circle(c, r + 1.0, Ui.color(&"overlay"), true, -1.0, true)
	dot.draw_circle(c, r, Ui.color(&"world_text"), true, -1.0, true)
