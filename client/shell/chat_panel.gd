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
## the log. On phones (plan P1) the chat button opens a ChatComposer: one
## bar on top of the on-screen keyboard with the last three lines above it,
## so the space stays in view; its history button opens the full log as a
## panel on the left. Back, Close or a tap on the world closes them. Phones
## show fewer, smaller lines over the world and the people count as a badge
## on the People button instead of the chip. The people list is a Sheet on
## both, with a mute toggle per person. Typing suspends movement through
## typing_changed.

signal typing_changed(typing: bool)

const MAX_LINES := 50
## Phones keep fewer, shorter lines over the world (P1); the history panel
## has the rest, in full.
const WORLD_LINES_COMPACT := 3
const WORLD_CHARS_COMPACT := 90
const SHEET_LINES := 30
## The phone history panel: at most this wide (or HISTORY_SHARE of the
## screen), below the top row, above the keyboard; its log keeps at least
## SHEET_LOG_MIN_DP (two lines).
const HISTORY_W_DP := 440.0
const HISTORY_SHARE := 0.55
const HISTORY_TOP_DP := 56.0
## The lines over the phone chat bar are at most this wide.
const RECENT_W_DP := 640.0
## The phone chat bar and its lines stay under this height (P1: was a
## 227 dp sheet).
const COMPOSER_MAX_DP := 120.0
const SHEET_LOG_MIN_DP := 44.0
const MAX_CHARS := 500  # server limit
const FADE_AFTER := 10.0  # seconds without activity before the log fades
const FADE_AFTER_COMPACT := 6.0
## What shows over the world (Settings > Display > Chat over the world).
const OVERLAY_ALL := "all"
const OVERLAY_MENTIONS := "mentions"
const OVERLAY_OFF := "off"

var presence: PresenceSync
var compact := false
## OVERLAY_ALL, OVERLAY_MENTIONS or OVERLAY_OFF; unread counts everything.
var overlay := OVERLAY_ALL
## Screen pixels covered by the on-screen keyboard; tests swap it.
var keyboard_source: Callable = Platform.keyboard_height

var log_root: VBoxContainer
var log_box: VBoxContainer
var input: TextField
var chat_button: RoundButton
var people_button: RoundButton
var people_chip: Button
var people_sheet: Sheet
var people_list: VBoxContainer
## Phones: the bar on the keyboard, the history panel (chat_sheet) and the
## catcher behind them.
var composer: ChatComposer
var chat_sheet: PanelContainer
var sheet_log: VBoxContainer
var sheet_input: TextField
var sheet_scroll: ScrollContainer
var close_catcher: Control
var unread := 0:
	set(value):
		unread = value
		if chat_button:
			chat_button.badge = value

var _idle := 0.0
var _sheet_open := false  # phones: the composer or the history is open
var _history := false  # phones: the history panel rather than the composer
var _in_room := false
var _people := 0


## Settings > Display > Chat over the world.
func bind_settings() -> void:
	Settings.on(UserSettings.CHAT_OVERLAY, func(v: Variant) -> void: overlay = String(v))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStack.track(self, UiStack.Layer.SHEET)
	_build_log()
	_build_buttons()
	_build_people()
	_build_sheet()
	_build_composer()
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


## Phones use the composer and history panel; larger screens the inline
## input. Phones also get smaller buttons and lines (P1).
func set_compact(on: bool) -> void:
	if compact == on:
		return
	var was_open := is_typing()
	close_input()
	compact = on
	var d := 48.0 if on else 56.0
	chat_button.diameter = d
	people_button.diameter = d
	for l in log_box.get_children():
		if l is RichTextLabel:
			l.theme_type_variation = _world_style()
	_show_room_ui(_in_room)
	_trim()
	if was_open:
		open_input()


func is_typing() -> bool:
	return input.edit.has_focus() or sheet_input.edit.has_focus() or composer.field.edit.has_focus() or is_sheet_open()


## Phones: the history panel is showing (inside an open chat).
func is_history_open() -> bool:
	return _sheet_open and _history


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
		var was := _sheet_open
		if not _sheet_open:  # also re-opens one still sliding away
			_sheet_open = true
			log_root.visible = false  # the bar shows the last lines
			Motion.show(close_catcher, Motion.Kind.FADE)
		if _history:
			_history = false
			Motion.hide(chat_sheet, Motion.Kind.FADE)
		Motion.show(composer, Motion.Kind.SHEET)
		composer.field.edit.grab_focus()
		_place_sheet()
		if not was:
			typing_changed.emit(true)
	else:
		input.visible = true
		input.edit.grab_focus()


func close_input() -> void:
	input.edit.release_focus()
	input.visible = false
	if _sheet_open:
		_sheet_open = false
		_history = false
		log_root.visible = _in_room
		sheet_input.edit.release_focus()
		composer.field.edit.release_focus()
		Motion.hide(composer, Motion.Kind.SHEET)
		if chat_sheet.visible:
			Motion.hide(chat_sheet, Motion.Kind.FADE)
		Motion.hide(close_catcher, Motion.Kind.FADE)
		typing_changed.emit(false)


## Phones: swaps the bar for the full history on the left; the keyboard
## goes down until the person taps its field.
func show_history() -> void:
	if not compact:
		return
	if not _sheet_open:
		open_input()
	_history = true
	composer.field.edit.release_focus()
	Motion.hide(composer, Motion.Kind.SHEET)
	Motion.show(chat_sheet, Motion.Kind.FADE)
	_place_sheet()
	_scroll_sheet_to_end.call_deferred()


## Adds a line to both logs. `who` "" is a note from the app; `key` (the
## sender's identity key) picks the name's colour; `mention` makes the line
## bold (someone wrote your name).
func add_line(who: String, text: String, key := "", mention := false) -> void:
	var shown := overlay == OVERLAY_ALL or (overlay == OVERLAY_MENTIONS and (mention or who == ""))
	for box: VBoxContainer in [log_box, sheet_log, composer.recent]:
		var world := box != sheet_log
		if world and not shown:
			continue
		var l: Control
		if who == "":
			l = Text.wrapped(text)
			if world:
				l.theme_type_variation = &"OutlinedNoteLabel"
			else:
				l.theme_type_variation = &"LinkLabel"
		else:
			var short := WORLD_CHARS_COMPACT if world and compact else 0
			l = chat_line(who, text, key if key != "" else who, world, mention, short)
			if world:
				l.theme_type_variation = _world_style()
		if box == composer.recent:
			composer.add_recent(l)
		elif world:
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
static func chat_line(who: String, text: String, key: String, over_world: bool, mention := false, max_chars := 0) -> RichTextLabel:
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
	var shown := text
	if max_chars > 0 and text.length() > max_chars:
		shown = text.left(max_chars).strip_edges() + "…"  # the history has it whole
	var body := _escape(shown)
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
	if _sheet_open:
		_place_sheet()
	if input.edit.has_focus() or _sheet_open:
		return
	_idle += delta
	log_box.modulate.a = clampf(1.0 - (_idle - (FADE_AFTER_COMPACT if compact else FADE_AFTER)), 0.0, 1.0)


## Over-world lines: smaller on phones.
func _world_style() -> StringName:
	return &"OutlinedSmallRichText" if compact else &"OutlinedRichText"


## Phones: keeps the bar (or the history panel's bottom edge) on top of the
## on-screen keyboard, and the history panel below the top row.
func _place_sheet() -> void:
	var kb := Ui.screen_to_canvas(float(keyboard_source.call()))
	var safe_bottom := 0.0
	var sa := get_parent() as SafeArea
	if sa:
		safe_bottom = sa.margins.w
	var lift := maxf(kb - safe_bottom, 0.0)
	var m := Ui.dp(HudLayout.MARGIN)
	var gap := Ui.dp(HudLayout.GAP)
	# The bar: full width, its bottom a gap above the keyboard (or the
	# margin above the screen's edge); the last lines sit over it.
	var h := composer.get_combined_minimum_size().y
	composer.offset_left = m
	composer.offset_right = -m
	composer.offset_bottom = -lift - (gap if lift > 0.0 else m)
	composer.offset_top = composer.offset_bottom - h
	# Wide enough that a cut-short line (WORLD_CHARS_COMPACT) fits on one row.
	composer.recent.custom_minimum_size.x = minf(Ui.dp(RECENT_W_DP), maxf(size.x - 2.0 * m, 0.0))
	# The history: a panel on the left, so the world stays in view on the
	# right. Phones held sideways are 360 to 411 dp tall and the keyboard
	# takes half: the log gives way down to two lines, never past the top.
	var w := minf(Ui.dp(HISTORY_W_DP), maxf(size.x * HISTORY_SHARE, Ui.dp(280)))
	chat_sheet.offset_left = m
	chat_sheet.offset_right = m + w
	var bottom := -lift - (gap if lift > 0.0 else m)
	var top := Ui.dp(HISTORY_TOP_DP)
	sheet_scroll.custom_minimum_size.y = Ui.dp(SHEET_LOG_MIN_DP)
	var need := chat_sheet.get_combined_minimum_size().y
	top = minf(top, maxf(size.y + bottom - need, 0.0))
	chat_sheet.offset_top = top
	chat_sheet.offset_bottom = bottom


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
	# Enter sends through the field's action (an empty line closes it).
	input = TextField.new()
	input.name = "Input"
	input.placeholder = "Say something (Enter to send, Esc to close)"
	input.edit.accessibility_name = "Chat message"
	input.edit.max_length = MAX_CHARS
	input.visible = false
	input.set_action(&"send", "Send", func() -> void: _on_submit(input.text))
	input.edit.focus_entered.connect(func() -> void: typing_changed.emit(true))
	input.edit.focus_exited.connect(func() -> void: typing_changed.emit(false))
	input.edit.gui_input.connect(func(e: InputEvent) -> void:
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
	people_button.badge_tone = &"text"  # a count, not news: the light neutral
	people_button.badge_view().noun = "here"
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
	chat_sheet.theme_type_variation = &"HistoryPanel"
	chat_sheet.visible = false
	chat_sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	chat_sheet.anchor_left = 0.0
	chat_sheet.anchor_right = 0.0
	chat_sheet.anchor_top = 0.0
	chat_sheet.anchor_bottom = 1.0
	add_child(chat_sheet)
	var box := VBoxContainer.new()
	box.theme_type_variation = &"SnugVBox"
	chat_sheet.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Text.heading("Chat")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	var close_button := IconButton.make(&"x", "Close chat", close_input)
	close_button.name = "CloseChat"
	close_button.size_dp = 40.0
	head.add_child(close_button)
	sheet_scroll = ScrollContainer.new()
	sheet_scroll.custom_minimum_size.y = Ui.dp(SHEET_LOG_MIN_DP)
	sheet_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sheet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(sheet_scroll)
	sheet_log = VBoxContainer.new()
	sheet_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sheet_log.size_flags_vertical = Control.SIZE_SHRINK_END | Control.SIZE_EXPAND
	sheet_scroll.add_child(sheet_log)
	# The keyboard stays up after a send; Send (and Enter) waits for text.
	sheet_input = TextField.new()
	sheet_input.name = "SheetInput"
	sheet_input.placeholder = "Say something"
	sheet_input.edit.accessibility_name = "Chat message"
	sheet_input.edit.max_length = MAX_CHARS
	sheet_input.edit.keep_editing_on_text_submit = true
	sheet_input.set_action(&"send", "Send", func() -> void:
		_on_submit(sheet_input.text)
		sheet_input.text = "", true)
	box.add_child(sheet_input)


func _build_composer() -> void:
	composer = ChatComposer.new()
	composer.visible = false
	composer.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	add_child(composer)
	composer.send.connect(_on_submit)
	composer.history_requested.connect(show_history)
	composer.close_requested.connect(close_input)


func _scroll_sheet_to_end() -> void:
	sheet_scroll.scroll_vertical = int(sheet_scroll.get_v_scroll_bar().max_value)


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	input.text = ""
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
	if not own and not is_sheet_open() and not input.edit.has_focus():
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
			composer.clear_recent()
	_refresh_people()


func _show_room_ui(on: bool) -> void:
	_in_room = on
	visible = on
	for c: Control in [log_root, chat_button, people_button, people_chip]:
		c.visible = on
	# Phones: the count is a badge on the People button instead (P1).
	people_chip.visible = on and not compact
	people_button.badge = _people if compact else 0


func _refresh_people() -> void:
	var list := presence.users() if presence else []
	_people = list.size()
	people_chip.text = "● %d here" % _people
	people_button.badge = _people if compact else 0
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
