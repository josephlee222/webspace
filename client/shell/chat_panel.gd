class_name ChatPanel
extends Control
## Text chat for the room (plan M4.9): a fading message list, an input line,
## who is here with a mute toggle, and the password prompt for protected
## spaces. Talks only to a PresenceSync.
##
## Enter (or the chat button on touch screens) opens the input; Enter sends,
## Escape closes. Typing suspends avatar movement through typing_changed.

signal typing_changed(typing: bool)

const MAX_LINES := 50
const MAX_CHARS := 500  # server limit
const FADE_AFTER := 10.0  # seconds without activity before the log fades
const STATUS_LINE := 48.0  # height kept free for the HUD status line
const PEOPLE_ROW := 40.0
const PEOPLE_MAX_HEIGHT := 260.0

var presence: PresenceSync

var log_box: VBoxContainer
var input: LineEdit
var chat_button: Button
var people_button: Button
var people_panel: PanelContainer
var people_list: VBoxContainer
var status_label: Label
var password_panel: PanelContainer
var password_input: LineEdit
var password_hint: Label

var _idle := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_log()
	_build_people()
	_build_password()
	_refresh_people()
	visible = false  # until a room is joined
	if presence:
		attach(presence)


func attach(p: PresenceSync) -> void:
	presence = p
	if not is_node_ready():
		return
	p.room_state_changed.connect(_on_room_state)
	p.chat_received.connect(_on_chat)
	p.users_changed.connect(_refresh_people)
	p.password_needed.connect(_on_password_needed)
	p.kicked.connect(func(msg: String) -> void: add_line("", "Removed from the room: %s" % msg))


func open_input() -> void:
	visible = true
	input.visible = true
	input.grab_focus()
	_wake()


func close_input() -> void:
	input.release_focus()
	input.visible = false


func add_line(who: String, text: String) -> void:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text = "%s: %s" % [who, text] if who != "" else text
	if who == "":
		l.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	l.add_theme_constant_override("outline_size", 4)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.visible = false
	log_box.add_child(l)
	Motion.show(l, Motion.Kind.NUDGE)
	while log_box.get_child_count() > MAX_LINES:
		var old := log_box.get_child(0)
		log_box.remove_child(old)
		old.queue_free()
	_wake()


func _process(delta: float) -> void:
	if input.has_focus():
		return
	_idle += delta
	log_box.modulate.a = clampf(1.0 - (_idle - FADE_AFTER), 0.0, 1.0)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or not visible:
		return
	if k.keycode in [KEY_ENTER, KEY_KP_ENTER] and not input.has_focus():
		open_input()
		get_viewport().set_input_as_handled()


func _wake() -> void:
	_idle = 0.0
	log_box.modulate.a = 1.0


func _build_log() -> void:
	var box := VBoxContainer.new()
	box.name = "Chat"
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	box.offset_bottom = -STATUS_LINE  # keep the status line below readable
	box.offset_top = -STATUS_LINE
	box.custom_minimum_size = Vector2(380, 0)
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	log_box = VBoxContainer.new()
	log_box.name = "Log"
	log_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(log_box)
	var row := HBoxContainer.new()
	box.add_child(row)
	chat_button = Button.new()
	chat_button.name = "ChatButton"
	chat_button.text = "Chat"
	chat_button.focus_mode = Control.FOCUS_NONE
	chat_button.pressed.connect(func() -> void:
		if input.has_focus():
			close_input()
		else:
			open_input())
	row.add_child(chat_button)
	people_button = Button.new()
	people_button.name = "PeopleButton"
	people_button.focus_mode = Control.FOCUS_NONE
	people_button.pressed.connect(func() -> void: people_panel.visible = not people_panel.visible)
	row.add_child(people_button)
	status_label = Label.new()
	status_label.name = "RoomStatus"
	row.add_child(status_label)
	input = LineEdit.new()
	input.name = "Input"
	input.placeholder_text = "Say something (Enter to send, Esc to close)"
	input.max_length = MAX_CHARS
	input.visible = false
	input.text_submitted.connect(_on_submit)
	input.focus_entered.connect(func() -> void: typing_changed.emit(true))
	input.focus_exited.connect(func() -> void: typing_changed.emit(false))
	input.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and e.keycode == KEY_ESCAPE:
			close_input()
			accept_event())
	box.add_child(input)


func _build_people() -> void:
	people_panel = PanelContainer.new()
	people_panel.name = "People"
	# Top right, under the address bar: clear of the jump button and the
	# look area at the bottom right.
	people_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	people_panel.offset_top = 64
	people_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	people_panel.custom_minimum_size = Vector2(240, 0)
	people_panel.visible = false
	add_child(people_panel)
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	people_panel.add_child(scroll)
	people_list = VBoxContainer.new()
	people_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(people_list)


func _build_password() -> void:
	var center := CenterContainer.new()
	center.name = "PasswordCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	password_panel = PanelContainer.new()
	password_panel.name = "Password"
	password_panel.visible = false
	center.add_child(password_panel)
	var box := VBoxContainer.new()
	password_panel.add_child(box)
	var title := Label.new()
	title.text = "This room needs a password"
	box.add_child(title)
	password_hint = Label.new()
	password_hint.add_theme_color_override("font_color", Color(1.0, 0.6, 0.5))
	box.add_child(password_hint)
	password_input = LineEdit.new()
	password_input.secret = true
	password_input.custom_minimum_size = Vector2(260, 0)
	password_input.text_submitted.connect(_on_password)
	password_input.focus_entered.connect(func() -> void: typing_changed.emit(true))
	password_input.focus_exited.connect(func() -> void: typing_changed.emit(false))
	box.add_child(password_input)
	var row := HBoxContainer.new()
	box.add_child(row)
	var ok := Button.new()
	ok.text = "Join"
	ok.pressed.connect(func() -> void: _on_password(password_input.text))
	row.add_child(ok)
	var cancel := Button.new()
	cancel.text = "Stay single-player"
	cancel.pressed.connect(func() -> void:
		password_panel.visible = false
		password_input.release_focus()
		if presence:
			presence.leave())
	row.add_child(cancel)


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	input.clear()
	if text == "":
		close_input()
		return
	if presence:
		# Not added here: the room echoes every message to everyone, the
		# sender included, so it shows once, and only if it was delivered.
		presence.send_chat(text)


func _on_password(text: String) -> void:
	if text == "" or presence == null:
		return
	password_panel.visible = false
	password_input.release_focus()
	password_input.clear()
	presence.submit_password(text)


func _on_chat(_id: int, user_name: String, text: String) -> void:
	add_line(user_name, text)


func _on_password_needed(wrong: bool) -> void:
	visible = true
	password_hint.text = "Wrong password, try again." if wrong else ""
	password_hint.visible = wrong
	password_panel.visible = true
	password_input.grab_focus()


func _on_room_state(state: String, message: String) -> void:
	match state:
		"joined":
			visible = true
			status_label.text = ""
		"authenticating", "connecting", "joining":
			status_label.text = "Connecting..."
		"waiting":
			status_label.text = "Reconnecting..."
		"stopped":
			status_label.text = "Offline"
			if message != "":
				add_line("", message)
		"idle":
			if presence and presence.room != null:
				return  # between retries, not left
			visible = false
			password_panel.visible = false
			for c in log_box.get_children():
				c.queue_free()
	_refresh_people()


func _refresh_people() -> void:
	var list := presence.users() if presence else []
	people_button.text = "People %d" % list.size()
	for c in people_list.get_children():
		c.queue_free()
	for u: Dictionary in list:
		var row := HBoxContainer.new()
		var name_label := Label.new()
		name_label.text = u.name + (" (you)" if presence and u.id == presence.your_id else "")
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		if presence and u.id != presence.your_id:
			var mute := CheckButton.new()
			mute.text = "Mute"
			mute.focus_mode = Control.FOCUS_NONE
			mute.button_pressed = presence.is_muted(u.id)
			var id: int = u.id
			mute.toggled.connect(func(on: bool) -> void: presence.mute(id, on))
			row.add_child(mute)
		people_list.add_child(row)
	# As tall as the list, up to a cap; scrolls beyond it.
	var scroll := people_list.get_parent() as ScrollContainer
	scroll.custom_minimum_size.y = minf(list.size() * PEOPLE_ROW, PEOPLE_MAX_HEIGHT)
