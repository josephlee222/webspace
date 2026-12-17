class_name RoundButton
extends Control
## A round on-screen button for the thumb cluster (plan M6.11): jump, chat
## and people. Unlike Button it takes any finger, so it works while another
## finger holds the move stick (Godot only turns the first finger into mouse
## clicks). It can hold an input action down while pressed (jump) and show
## an unread badge (chat).

signal pressed

## Icon name in res://ui/icons.
@export var icon_name := &"":
	set(value):
		icon_name = value
		_refresh()
## Drawn diameter in dp. Taps count over at least Ui.MIN_TOUCH (and
## touch_dp) around its centre, so it can look smaller than it is to hit.
@export var diameter := 56.0:
	set(value):
		diameter = value
		_refresh()
## Touch area in dp when it should be larger than the drawn disc (the
## phone jump button: 68 dp drawn, 80 dp to hit); 0: as drawn.
@export var touch_dp := 0.0
## Held down while the button is (e.g. InputActions.JUMP); empty: none.
## Sent as a real InputEventAction, so both Input.is_action_pressed() and
## event handlers (_unhandled_input's is_action_pressed) see the press.
@export var action := &""
## Number on the badge; 0 hides it.
var badge := 0:
	set(value):
		badge = maxi(value, 0)
		if _badge:
			_badge.count = badge
## The badge's colour: &"accent" for news (unread chat), &"text" for a
## plain count (people here).
var badge_tone := &"accent":
	set(value):
		badge_tone = value
		if _badge:
			_badge.tone = value

var _fingers := {}  # touch index (or -2 for the mouse) -> true
var _icon: Texture2D
var _badge: Badge

const _MOUSE := -2
const _KEYS := -3


static func make(name: StringName, tip: String, size_dp := 56.0, on_press := Callable()) -> RoundButton:
	var b := RoundButton.new()
	b.icon_name = name
	b.diameter = size_dp
	b.tooltip_text = tip
	var cut := tip.find(" (")
	b.accessibility_name = tip.left(cut) if cut > 0 else tip
	if on_press.is_valid():
		b.pressed.connect(on_press)
	return b


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	_badge = Badge.attach(self)
	_badge.tone = badge_tone


func _ready() -> void:
	Ui.colors_changed.connect(queue_redraw)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


## The badge, to set its words (Badge.noun).
func badge_view() -> Badge:
	return _badge


func is_held() -> bool:
	return not _fingers.is_empty()


func _refresh() -> void:
	if not is_inside_tree():
		return
	var side := Ui.dp(diameter)
	custom_minimum_size = Vector2(side, side)
	size = custom_minimum_size
	_icon = Ui.icon(icon_name, diameter * 0.42) if icon_name != &"" else null
	queue_redraw()


## Taps this far past each edge still count (see diameter, touch_dp).
func touch_pad() -> Vector2:
	return Ui.touch_pad(size, maxf(touch_dp, diameter))


func _has_point(point: Vector2) -> bool:
	var p := touch_pad()
	return Rect2(-p, size + 2.0 * p).has_point(point)


func _gui_input(event: InputEvent) -> void:
	if (event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction) and event.is_action(&"ui_accept"):
		if not event.is_echo():
			_press(_KEYS, event.is_pressed())
		accept_event()
		return
	var t := event as InputEventScreenTouch
	if t:
		_press(t.index, t.pressed)
		accept_event()
		return
	var m := event as InputEventMouseButton
	# Mouse clicks made up from the first finger arrive as well: the touch
	# above already counted them.
	if m and m.button_index == MOUSE_BUTTON_LEFT and m.device != InputEvent.DEVICE_ID_EMULATION:
		_press(_MOUSE, m.pressed)
		accept_event()


func _press(finger: int, down: bool) -> void:
	if down:
		if _fingers.has(finger):
			return
		var first := _fingers.is_empty()
		_fingers[finger] = true
		if first:
			_send_action(true)
			Motion.press(self)
			Haptics.tap()
			pressed.emit()
			queue_redraw()
	elif _fingers.erase(finger) and _fingers.is_empty():
		_send_action(false)
		queue_redraw()


## Input.action_press() only sets the held state; it sends no event, so
## handlers waiting for a press (the jump) never heard it.
func _send_action(down: bool) -> void:
	if action == &"":
		return
	var e := InputEventAction.new()
	e.action = action
	e.pressed = down
	e.strength = 1.0 if down else 0.0
	Input.parse_input_event(e)


func _notification(what: int) -> void:
	# A hidden or removed button must not leave its action held.
	if what in [NOTIFICATION_VISIBILITY_CHANGED, NOTIFICATION_EXIT_TREE] and not is_visible_in_tree():
		if not _fingers.is_empty():
			_fingers.clear()
			_send_action(false)
			queue_redraw()


func _draw() -> void:
	var r := size.x * 0.5
	var c := size * 0.5
	var fill := Ui.color(&"overlay")
	fill.a = 0.82 if not is_held() else 0.95
	draw_circle(c, r, fill, true, -1.0, true)
	draw_arc(c, r - 0.5, 0, TAU, 48, Color(1, 1, 1, 0.14), 1.0, true)
	if _icon:
		draw_texture(_icon, c - _icon.get_size() * 0.5)
	if has_focus() and UiStack.keyboard_nav:
		draw_arc(c, r - Ui.dp(UiTokens.FOCUS_RING) * 0.5, 0, TAU, 48, Ui.color(&"accent"), Ui.dp(UiTokens.FOCUS_RING), true)

