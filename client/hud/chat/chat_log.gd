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
## The soft shade behind the lines (review B2): its strongest alpha, on the
## side the lines start from, fading out towards their ends; how far it
## reaches past the lines.
const BACKDROP_ALPHA := 0.6
## Share of the width at full strength before the fade to the end.
const BACKDROP_SOLID := 0.5
const BACKDROP_PAD_DP := float(UiTokens.SPACE_MD)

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
## How bright the world behind is, 0 (night) to 1 (day): the backdrop
## behind the lines is as strong (set_world_light).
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
## turned round by HudController): white outlined text needs the backdrop
## on a bright day and hardly at night.
func set_world_light(amount: float) -> void:
	world_light = clampf(amount, 0.0, 1.0)
	queue_redraw()


func _process(delta: float) -> void:
	if input.edit.has_focus() or not is_visible_in_tree():
		return  # typing, or hidden behind the phone's chat bar
	_idle += delta
	_set_strength(clampf(1.0 - (_idle - (FADE_AFTER_COMPACT if compact else FADE_AFTER)), 0.0, 1.0))


func _set_strength(alpha: float) -> void:
	if box.modulate.a != alpha:
		box.modulate.a = alpha
		queue_redraw()


## Draws under the lines (a container draws before its children): a shade
## from the start side, where the lines begin, fading out towards their
## ends and above the top line, so it has no edge to read as a panel.
func _draw() -> void:
	var alpha := BACKDROP_ALPHA * world_light * box.modulate.a
	if alpha <= 0.0 or box.get_child_count() == 0 or box.size.y <= 0.0:
		return
	var pad := Ui.dp(BACKDROP_PAD_DP)
	var rect := Rect2(box.position, box.size).grow(pad)
	var shade := Ui.color(&"overlay")
	shade.a = alpha
	var clear := shade
	clear.a = 0.0
	# Columns: full strength over the start share, then a fade to the end
	# (mirrored right to left); rows: a fade-in band above the top line.
	var solid := rect.size.x * BACKDROP_SOLID
	var cols := [Rect2(rect.position.x, 0, solid, 0), Rect2(rect.position.x + solid, 0, rect.size.x - solid, 0)]
	if is_layout_rtl():
		cols = [Rect2(rect.end.x - solid, 0, solid, 0), Rect2(rect.position.x, 0, rect.size.x - solid, 0)]
	var band := minf(pad * 2.0, rect.size.y)
	for row in [[rect.position.y, band, true], [rect.position.y + band, rect.size.y - band, false]]:
		var y: float = row[0]
		var h: float = row[1]
		var top: bool = row[2]
		var low := shade
		var high := clear if top else shade
		_quad(Rect2(cols[0].position.x, y, cols[0].size.x, h), [high, high, low, low])
		var fade_from := [high, clear, clear, low] if not is_layout_rtl() else [clear, high, low, clear]
		_quad(Rect2(cols[1].position.x, y, cols[1].size.x, h), fade_from)


func _quad(r: Rect2, colors: Array) -> void:
	if r.size.y <= 0.0:
		return
	var points := PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	draw_polygon(points, PackedColorArray(colors))


func _trim() -> void:
	var cap := WORLD_LINES_COMPACT if compact else MAX_LINES
	while box.get_child_count() > cap:
		var old := box.get_child(0)
		box.remove_child(old)
		old.queue_free()
