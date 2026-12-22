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
## Each line's backing (v0.4.0 R.26, mockup board 6): a dark rounded card
## behind its words like a speech bubble's (the theme's ChatLineBacking,
## 70%), a little lighter at night (BACKING_NIGHT of it), padded this
## much (dp).
const BACKING_NIGHT := 0.7
const BACKING_PAD := Vector2(UiTokens.SPACE_SM, 2.0)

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
## How bright the world behind is, 0 (night) to 1 (day): the backing
## behind the lines is a little lighter at night (set_world_light).
var world_light := 1.0

var _idle := 0.0


func _init() -> void:
	name = "ChatLog"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	box = B.named(B.vbox(), "Log")
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.resized.connect(queue_redraw)
	add_child(box)
	# Enter sends through the field's action (an empty line closes it).
	input = B.named(TextField.new(), "Input")
	input.placeholder = "Say something (Enter to send, Esc to close)"
	input.edit.accessibility_name = "Chat message"
	input.edit.max_length = Contract.MAX_CHAT_RUNES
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
	queue_redraw()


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
	_set_strength(1.0)


## The world behind got brighter or darker (SpaceEnvironment's darkness,
## turned round by HudController): the backing is strongest on a bright
## day.
func set_world_light(amount: float) -> void:
	world_light = clampf(amount, 0.0, 1.0)
	_fit_backing()


func _process(delta: float) -> void:
	if input.edit.has_focus() or not is_visible_in_tree():
		return  # typing, or hidden behind the phone's chat bar
	_idle += delta
	_set_strength(clampf(1.0 - (_idle - (FADE_AFTER_COMPACT if compact else FADE_AFTER)), 0.0, 1.0))


func _set_strength(alpha: float) -> void:
	if box.modulate.a != alpha:
		box.modulate.a = alpha
		_fit_backing()


## The backings' strength follows the light and the lines' fade. Set here,
## never in _draw: a change there asks for another draw, over and over.
func _fit_backing() -> void:
	self_modulate.a = lerpf(BACKING_NIGHT, 1.0, world_light) * box.modulate.a  # only what this draws
	queue_redraw()


## Draws under the lines (a container draws before its children): each
## line on its own backing, as wide as its words.
func _draw() -> void:
	if self_modulate.a <= 0.0:
		return
	var backing := get_theme_stylebox(&"panel", &"ChatLineBacking")
	var pad := Vector2(Ui.dp(BACKING_PAD.x), Ui.dp(BACKING_PAD.y))
	for l: Node in box.get_children():
		var line := l as Control
		if line == null or not line.visible or line.size.y <= 0.0:
			continue
		var w := minf(_words_width(line), line.size.x)
		var x := line.position.x + (line.size.x - w if is_layout_rtl() else 0.0)
		draw_style_box(backing, Rect2(box.position + Vector2(x, line.position.y), Vector2(w, line.size.y)).grow_individual(
			pad.x, pad.y, pad.x, pad.y))


## How wide a line's words are (its first row, when it wraps, is the widest).
static func _words_width(line: Control) -> float:
	if line is RichTextLabel:
		return (line as RichTextLabel).get_content_width()
	if line is Label:
		var l := line as Label
		var font := l.get_theme_font(&"font")
		return font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
	return line.size.x


func _trim() -> void:
	var cap := WORLD_LINES_COMPACT if compact else MAX_LINES
	while box.get_child_count() > cap:
		var old := box.get_child(0)
		box.remove_child(old)
		old.queue_free()
