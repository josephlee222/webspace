class_name ChatLog
extends VBoxContainer
## The chat over the world (plans M4.9, P1; split from ChatPanel in S4): the
## last lines as outlined text that fade after a while without news, and on
## larger screens the input line under them (Enter opens it). Phones keep
## WORLD_LINES_COMPACT shorter, smaller lines; their typing happens in the
## ChatComposer. HudLayout places it (Slot.LOG).

## Esc in the input line.
signal close_requested
signal send(text: String)
signal typing_changed(typing: bool)

const MAX_LINES := 50
const WORLD_LINES_COMPACT := 3
## Seconds without news before the lines fade.
const FADE_AFTER := 10.0
const FADE_AFTER_COMPACT := 6.0

var box: VBoxContainer
var input: TextField
var compact := false
## The docked chat bar (v0.2 M7.16, desktop with a mouse): the input stays
## under the lines as "Press Enter to chat" with an Enter keycap, so no
## chat or People disc is needed.
var docked := false:
	set(v):
		docked = v
		_sync_input()
## The Enter keycap shown in the docked bar at rest.
var enter_cap: KeyCap

var _idle := 0.0


func _init() -> void:
	name = "ChatLog"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	box = B.named(B.vbox(), "Log")
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	# Enter sends through the field's action (an empty line closes it).
	input = B.named(TextField.new(), "Input")
	input.placeholder = "Say something (Enter to send, Esc to close)"
	input.edit.accessibility_name = "Chat message"
	input.edit.max_length = ChatModel.MAX_CHARS
	input.visible = false
	input.set_action(&"send", "Send", func() -> void: send.emit(input.text))
	input.edit.focus_entered.connect(func() -> void:
		_sync_input()
		typing_changed.emit(true))
	input.edit.focus_exited.connect(func() -> void:
		_sync_input()
		typing_changed.emit(false))
	enter_cap = B.named(KeyCap.make(["Enter"]), "EnterKey")
	enter_cap.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	enter_cap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	enter_cap.grow_vertical = Control.GROW_DIRECTION_BOTH
	enter_cap.visible = false
	input.edit.add_child(enter_cap)
	input.edit.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
			close_requested.emit()
			accept_event())
	add_child(input)


## Adds a line's label (ChatLine.make) at the bottom; returns it hidden for
## the caller to animate in.
func add(label: Control) -> Control:
	label.visible = false
	box.add_child(label)
	_trim()
	wake()
	return label


func clear() -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func set_compact(on: bool) -> void:
	compact = on
	for l in box.get_children():
		if l is RichTextLabel:
			l.theme_type_variation = ChatLine.world_style(on)
	_trim()


func is_typing() -> bool:
	return input.edit.has_focus()


## Shows the input line and puts the keyboard focus in it.
func open_input() -> void:
	input.visible = true
	input.edit.grab_focus()
	wake()


func close_input() -> void:
	input.edit.release_focus()
	input.visible = docked
	_sync_input()


## Docked and at rest: an inviting placeholder and the Enter keycap where
## Send goes; typing: the usual hint and Send.
func _sync_input() -> void:
	var resting := docked and not input.edit.has_focus()
	if not input.edit.has_focus():
		input.visible = docked
	input.placeholder = "Press Enter to chat" if resting else "Say something (Enter to send, Esc to close)"
	enter_cap.visible = resting
	enter_cap.offset_right = -Ui.dp(UiTokens.SPACE_MD)
	if input.action:
		input.action.visible = not resting


## Full strength again; fades after FADE_AFTER without news.
func wake() -> void:
	_idle = 0.0
	box.modulate.a = 1.0


func _process(delta: float) -> void:
	if input.edit.has_focus() or not is_visible_in_tree():
		return  # typing, or hidden behind the phone's chat bar
	_idle += delta
	box.modulate.a = clampf(1.0 - (_idle - (FADE_AFTER_COMPACT if compact else FADE_AFTER)), 0.0, 1.0)


func _trim() -> void:
	var cap := WORLD_LINES_COMPACT if compact else MAX_LINES
	while box.get_child_count() > cap:
		var old := box.get_child(0)
		box.remove_child(old)
		old.queue_free()
