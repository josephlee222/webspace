class_name ChatPanel
extends Control
## Text chat and people for the room (plans M4.9, M6.12). Talks only to a
## PresenceSync; main.gd registers its parts with the HudLayout:
##
##   log_root     recent lines that fade after 10 s      -> Slot.LOG
##   chat_button  round button with an unread badge      -> Slot.THUMB
##   people_button, people_chip ("3 here")                -> THUMB, TOP_END
##
## On larger screens Enter (or the chat button) opens an input line under
## the log. On phones the chat button opens a bottom sheet that rides on
## top of the on-screen keyboard as it rises; Back, the Close chat button or
## a tap on the world closes it. The people list is a Sheet on both, with a
## mute toggle per person. Typing suspends movement through typing_changed.

signal typing_changed(typing: bool)

const MAX_LINES := 50
## Phones keep fewer lines over the world; the chat sheet has the rest.
const WORLD_LINES_COMPACT := 5
const SHEET_LINES := 30
## Height of the chat sheet's log, and the least it shrinks to (two lines)
## when the keyboard leaves little room.
const SHEET_LOG_DP := 96.0
const SHEET_LOG_MIN_DP := 44.0
const MAX_CHARS := 500  # server limit
const FADE_AFTER := 10.0  # seconds without activity before the log fades

var presence: PresenceSync
var compact := false
## Screen pixels covered by the on-screen keyboard; tests swap it.
var keyboard_source: Callable = Platform.keyboard_height

var log_root: VBoxContainer
var log_box: VBoxContainer
var input: LineEdit
var chat_button: RoundButton
var people_button: RoundButton
var people_chip: Button
var people_sheet: Sheet
var people_list: VBoxContainer
## Phones: the chat sheet and what sits behind it.
var chat_sheet: PanelContainer
var sheet_log: VBoxContainer
var sheet_input: LineEdit
var sheet_scroll: ScrollContainer
var close_catcher: Control
var unread := 0:
	set(value):
		unread = value
		if chat_button:
			chat_button.badge = value

var _idle := 0.0
var _sheet_open := false
var _in_room := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStack.track(self, UiStack.Layer.SHEET)
	_build_log()
	_build_buttons()
	_build_people()
	_build_sheet()
	_refresh_people()
	_show_room_ui(false)  # until a room is joined
	if presence:
		attach(presence)


func attach(p: PresenceSync) -> void:
	presence = p
	if not is_node_ready():
		return
	p.room_state_changed.connect(_on_room_state)
	p.chat_received.connect(_on_chat)
	p.users_changed.connect(_refresh_people)


## Phones use the chat sheet; larger screens the inline input.
func set_compact(on: bool) -> void:
	if compact == on:
		return
	var was_open := is_typing()
	close_input()
	compact = on
	_trim()
	if was_open:
		open_input()


func is_typing() -> bool:
	return input.has_focus() or sheet_input.has_focus() or is_sheet_open()


## Open, or opening (not while it slides away).
func is_sheet_open() -> bool:
	return _sheet_open


## For UiStack: Android Back and Esc close the open chat first.
func is_open() -> bool:
	return is_sheet_open() or input.visible


func close() -> void:
	close_input()


func open_input() -> void:
	UiStack.raise(self)
	_wake()
	unread = 0
	if compact:
		if not _sheet_open:  # also re-opens one still sliding away
			_sheet_open = true
			log_root.visible = false  # the sheet shows the same lines
			Motion.show(close_catcher, Motion.Kind.FADE)
			Motion.show(chat_sheet, Motion.Kind.SHEET)
		sheet_input.grab_focus()
		_place_sheet()
		_scroll_sheet_to_end.call_deferred()
		typing_changed.emit(true)
	else:
		input.visible = true
		input.grab_focus()


func close_input() -> void:
	input.release_focus()
	input.visible = false
	if _sheet_open:
		_sheet_open = false
		log_root.visible = _in_room
		sheet_input.release_focus()
		Motion.hide(chat_sheet, Motion.Kind.SHEET)
		Motion.hide(close_catcher, Motion.Kind.FADE)
		typing_changed.emit(false)


## Adds a line to both logs. `who` "" is a note from the app; `key` (the
## sender's identity key) picks the name's colour; `mention` makes the line
## bold (someone wrote your name).
func add_line(who: String, text: String, key := "", mention := false) -> void:
	for box: VBoxContainer in [log_box, sheet_log]:
		var world := box == log_box
		var l: Control
		if who == "":
			l = Text.wrapped(text)
			if world:
				l.theme_type_variation = &"OutlinedNoteLabel"
			else:
				l.theme_type_variation = &"LinkLabel"
		else:
			l = chat_line(who, text, key if key != "" else who, world, mention)
		if world:
			l.visible = false
			box.add_child(l)
			Motion.show(l, Motion.Kind.NUDGE)
		else:
			box.add_child(l)
	_trim()
	if chat_sheet.visible:
		_scroll_sheet_to_end.call_deferred()
	_wake()


## One person's line: the name bold in their colour (PersonChip's colour,
## lightened on dark backgrounds), then the text. BBCode in names and text
## is shown as typed.
static func chat_line(who: String, text: String, key: String, over_world: bool, mention := false) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # taps go to the world
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if over_world:
		l.theme_type_variation = &"OutlinedRichText"
	var c := name_color(key, over_world or Ui.color(&"text").get_luminance() > 0.5)
	var body := _escape(text)
	if mention:
		body = "[b]%s[/b]" % body
	l.text = "[b][color=#%s]%s[/color][/b]: %s" % [c.to_html(false), _escape(who), body]
	l.set_meta(&"plain", "%s: %s" % [who, text])
	return l


## A person's name colour; `light` for dark backgrounds and the outlined
## text over the world.
static func name_color(key: String, light: bool) -> Color:
	var c := PersonChip.color_for(key)
	return c.lightened(0.35) if light else c.darkened(0.1)


## The text of a log line as typed, for tests and copy.
static func line_text(line: Control) -> String:
	if line is Label:
		return (line as Label).text
	return str(line.get_meta(&"plain", (line as RichTextLabel).get_parsed_text()))


## True when `text` has `name` as a whole word (any case). The default
## "Guest" never counts: everyone starts with it.
static func mentions(text: String, name: String) -> bool:
	name = name.strip_edges()
	if name.length() < 2 or name == UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME]:
		return false
	var re := RegEx.create_from_string("(?i)(?<![\\p{L}\\p{N}_])" + _regex_escape(name) + "(?![\\p{L}\\p{N}_])")
	return re != null and re.search(text) != null


static func _escape(s: String) -> String:
	return s.replace("[", "[lb]")


static func _regex_escape(s: String) -> String:
	var out := ""
	for ch in s:
		out += ("\\" + ch) if ch in "\\.^$|?*+()[]{}-/" else ch
	return out


func _trim() -> void:
	if log_box == null:
		return
	for box: VBoxContainer in [log_box, sheet_log]:
		var cap := SHEET_LINES
		if box == log_box:
			cap = WORLD_LINES_COMPACT if compact else MAX_LINES
		while box.get_child_count() > cap:
			var old := box.get_child(0)
			box.remove_child(old)
			old.queue_free()


func _process(delta: float) -> void:
	if chat_sheet.visible:
		_place_sheet()
	if input.has_focus() or chat_sheet.visible:
		return
	_idle += delta
	log_box.modulate.a = clampf(1.0 - (_idle - FADE_AFTER), 0.0, 1.0)


## Keeps the sheet's bottom edge on top of the on-screen keyboard.
func _place_sheet() -> void:
	var kb := Ui.screen_to_canvas(float(keyboard_source.call()))
	var safe_bottom := 0.0
	var sa := get_parent() as SafeArea
	if sa:
		safe_bottom = sa.margins.w
	var lift := maxf(kb - safe_bottom, 0.0)
	# Phones held sideways are 360 to 411 dp tall, and the keyboard takes
	# half: shrink the log down to two lines before the sheet would leave the
	# screen, and never let its top go past the safe area (review B4).
	var room := maxf(size.y - lift, 0.0)
	sheet_scroll.custom_minimum_size.y = Ui.dp(SHEET_LOG_DP)
	var h := chat_sheet.get_combined_minimum_size().y
	if h > room:
		sheet_scroll.custom_minimum_size.y = maxf(Ui.dp(SHEET_LOG_MIN_DP), Ui.dp(SHEET_LOG_DP) - (h - room))
		h = chat_sheet.get_combined_minimum_size().y
	h = minf(h, room)
	chat_sheet.offset_bottom = -lift
	chat_sheet.offset_top = -lift - h


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or not _in_room:
		return
	if k.keycode in [KEY_ENTER, KEY_KP_ENTER] and not is_typing():
		open_input()
		get_viewport().set_input_as_handled()


func _wake() -> void:
	_idle = 0.0
	log_box.modulate.a = 1.0


func _build_log() -> void:
	log_root = VBoxContainer.new()
	log_root.name = "ChatLog"
	log_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(log_root)
	log_box = VBoxContainer.new()
	log_box.name = "Log"
	log_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_root.add_child(log_box)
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
	log_root.add_child(input)


func _build_buttons() -> void:
	chat_button = RoundButton.make(&"message-circle", "Chat (Enter)", 56.0, func() -> void:
		if is_typing():
			close_input()
		else:
			open_input())
	chat_button.name = "ChatButton"
	add_child(chat_button)
	people_button = RoundButton.make(&"users", "People here", 56.0, func() -> void: people_sheet.toggle())
	people_button.name = "PeopleButton"
	add_child(people_button)
	people_chip = Button.new()
	people_chip.name = "PeopleChip"
	people_chip.theme_type_variation = &"ChipButton"
	people_chip.focus_mode = Control.FOCUS_ALL
	people_chip.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	people_chip.pressed.connect(func() -> void: people_sheet.toggle())
	add_child(people_chip)


func _build_people() -> void:
	people_sheet = Sheet.new()
	people_sheet.name = "People"
	people_sheet.title = "People here"
	add_child(people_sheet)
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	people_sheet.content.add_child(scroll)
	people_list = VBoxContainer.new()
	people_list.theme_type_variation = &"TightVBox"
	people_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(people_list)


func _build_sheet() -> void:
	# A tap on the world above the sheet closes it (and the keyboard).
	close_catcher = Control.new()
	close_catcher.name = "ChatCatcher"
	close_catcher.visible = false
	close_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	Ui.bleed(close_catcher)
	close_catcher.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
			close_input())
	add_child(close_catcher)

	chat_sheet = PanelContainer.new()
	chat_sheet.name = "ChatSheet"
	chat_sheet.theme_type_variation = &"Sheet"
	chat_sheet.visible = false
	chat_sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	chat_sheet.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	chat_sheet.offset_left = Ui.dp(12)
	chat_sheet.offset_right = -Ui.dp(12)
	add_child(chat_sheet)
	var box := VBoxContainer.new()
	chat_sheet.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Text.title("Chat")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	var close_button := IconButton.make(&"x", "Close chat", close_input)
	close_button.name = "CloseChat"
	head.add_child(close_button)
	sheet_scroll = ScrollContainer.new()
	sheet_scroll.custom_minimum_size.y = Ui.dp(SHEET_LOG_DP)
	sheet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(sheet_scroll)
	sheet_log = VBoxContainer.new()
	sheet_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sheet_scroll.add_child(sheet_log)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	box.add_child(row)
	sheet_input = LineEdit.new()
	sheet_input.name = "SheetInput"
	sheet_input.theme_type_variation = &"AddressEdit"
	sheet_input.placeholder_text = "Say something"
	sheet_input.max_length = MAX_CHARS
	sheet_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sheet_input.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	sheet_input.keep_editing_on_text_submit = true
	sheet_input.text_submitted.connect(func(t: String) -> void:
		_on_submit(t)
		sheet_input.clear())
	row.add_child(sheet_input)
	var send := IconButton.make(&"send", "Send", func() -> void:
		_on_submit(sheet_input.text)
		sheet_input.clear())
	send.name = "Send"
	send.style = &"AccentButton"
	row.add_child(send)


func _scroll_sheet_to_end() -> void:
	sheet_scroll.scroll_vertical = int(sheet_scroll.get_v_scroll_bar().max_value)


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	input.clear()
	if text == "":
		if not compact:
			close_input()
		return
	if presence:
		# Not added here: the room echoes every message to everyone, the
		# sender included, so it shows once, and only if it was delivered.
		presence.send_chat(text)


func _on_chat(id: int, user_name: String, text: String) -> void:
	var own := presence != null and id == presence.your_id
	var mention := not own and presence != null and mentions(text, presence.display_name)
	add_line(user_name, text, presence.user_key(id) if presence else "", mention)
	if mention:
		Haptics.mention()
	if not own and not is_sheet_open() and not input.has_focus():
		unread += 1


func _on_room_state(state: String, _message: String) -> void:
	match state:
		"joined":
			_show_room_ui(true)
		"idle":
			if presence and presence.room != null:
				return  # between retries, not left
			_show_room_ui(false)
			close_input()
			people_sheet.close()
			unread = 0
			for box: VBoxContainer in [log_box, sheet_log]:
				for c in box.get_children():
					box.remove_child(c)
					c.queue_free()
	_refresh_people()


func _show_room_ui(on: bool) -> void:
	_in_room = on
	visible = on
	for c: Control in [log_root, chat_button, people_button, people_chip]:
		c.visible = on


func _refresh_people() -> void:
	var list := presence.users() if presence else []
	people_chip.text = "● %d here" % list.size()
	people_chip.tooltip_text = "People here"
	for c in people_list.get_children():
		people_list.remove_child(c)
		c.queue_free()
	for u: Dictionary in list:
		var you: bool = presence != null and u.id == presence.your_id
		var row := ListRow.make(u.name, "You" if you else "")
		row.name = "Person%d" % u.id
		row.set_leading(PersonChip.initial(u.name, str(u.get("key", ""))))
		if you:
			row.clickable = false
		else:
			row.add_value("Mute")
			var sw := row.add_switch(presence.is_muted(u.id) if presence else false)
			var id: int = u.id
			sw.toggled.connect(func(on: bool) -> void: presence.mute(id, on))
		people_list.add_child(row)
	if list.size() <= 1:
		var alone := EmptyState.make(&"users", "Just you here", "People who open this space join you. Share its address to invite someone.")
		alone.name = "Alone"
		people_list.add_child(alone)
