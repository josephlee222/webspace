class_name ChatPanel
extends Control
## Text chat and people for the room (plans M4.9, M6.12, P1; split in S4).
## It puts the chat views together over a ChatModel and decides what is
## open; HudController registers its parts with the HudLayout:
##
##   log_root     ChatLog: recent lines, fading after 10 s -> Slot.LOG
##   chat_button  round button with an unread badge        -> Slot.THUMB
##   people_button, people_chip ("3 here")                  -> THUMB, TOP_END
##
## On larger screens Enter (or the chat button) opens the ChatLog's input
## line. On phones the chat button opens a ChatComposer on top of the
## on-screen keyboard with the last three lines above it, so the space stays
## in view; its history button swaps it for the ChatHistory panel on the
## left. Back, Close or a tap on the world closes them. Phones show the
## people count as a badge on People instead of the chip. PeopleSheet lists
## who is here; its rows and names in the history open PersonCard.

signal typing_changed(typing: bool)  # typing suspends movement

## The phone history panel: at most this wide (or HISTORY_SHARE of the
## screen, at least HISTORY_MIN_DP), below the top row, above the keyboard.
const HISTORY_W_DP := 440.0
const HISTORY_MIN_DP := 280.0
const HISTORY_SHARE := 0.55
const HISTORY_TOP_DP := 56.0
## The lines over the phone chat bar are at most this wide.
const RECENT_W_DP := 640.0
## The thumb buttons, drawn smaller on phones (P1).
const BUTTON_DP := 56.0
const BUTTON_COMPACT_DP := 48.0

## A PresenceSync (set before adding, or attach()).
var presence: Object
var model := ChatModel.new()
var compact := false
## Screen pixels covered by the on-screen keyboard; tests swap it.
var keyboard_source: Callable = Platform.keyboard_height

var log_view: ChatLog
## The over-world log (HudLayout's Slot.LOG) and its lines.
var log_root: ChatLog:
	get:
		return log_view
var log_box: VBoxContainer
var chat_button: RoundButton
var people_button: RoundButton
var people_chip: Button
var people_sheet: PeopleSheet
var people_list: VBoxContainer
var person_card: PersonCard
## Phones: the bar on the keyboard, the history panel and the catcher
## behind them.
var composer: ChatComposer
var history: ChatHistory
var chat_sheet: ChatHistory:
	get:
		return history
var sheet_scroll: ListView
var close_catcher: Control

var _sheet_open := false  # phones: the composer or the history is open
var _room_ui := false  # the room's controls are showing (_show_room_ui)
var _history := false  # phones: the history panel rather than the composer


## Settings > Display > Chat over the world, and NPC lines in chat.
func bind_settings() -> void:
	Settings.on(self, UserSettings.CHAT_OVERLAY, func(v: Variant) -> void: model.overlay = String(v))
	Settings.on(self, UserSettings.NPC_CHAT, func(v: Variant) -> void: model.npc_lines = bool(v))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_view = ChatLog.new()
	log_box = log_view.box
	log_view.send.connect(_on_submit)
	log_view.close_requested.connect(close_input)
	log_view.typing_changed.connect(func(on: bool) -> void:
		model.reading = on or _sheet_open
		typing_changed.emit(on))
	add_child(log_view)
	_build_buttons()
	people_sheet = PeopleSheet.new()
	people_list = people_sheet.list
	add_child(people_sheet)
	person_card = PersonCard.new(model, people_sheet)
	model.person_requested.connect(func(_id: int) -> void: people_sheet.close())
	add_child(person_card)
	# A tap on the world above the bar closes it (and the keyboard).
	close_catcher = B.named(Control.new(), "ChatCatcher")
	close_catcher.visible = false
	close_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	Ui.bleed(close_catcher)
	close_catcher.gui_input.connect(func(e: InputEvent) -> void:
		if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
			close_input())
	add_child(close_catcher)
	history = ChatHistory.new()
	sheet_scroll = history.list
	history.send.connect(_on_submit)
	history.close_requested.connect(close_input)
	history.person_tapped.connect(model.request_person_by_key)
	add_child(history)
	composer = ChatComposer.new()
	composer.visible = false
	composer.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	composer.send.connect(_on_submit)
	composer.history_requested.connect(show_history)
	composer.close_requested.connect(close_input)
	add_child(composer)
	model.line_added.connect(_on_line)
	model.room_changed.connect(_on_room)
	model.people_changed.connect(_refresh_people)
	model.unread_changed.connect(func(n: int) -> void: chat_button.badge = n)
	model.cleared.connect(_on_cleared)
	_refresh_people()
	_show_room_ui(false)  # until a room is joined
	set_compact(AppState.compact)
	Bind.on(self, AppState.compact_changed, set_compact)
	Bind.on(self, InputMode.changed, _on_input_mode)
	if presence:
		attach(presence)


func attach(p: Object) -> void:
	presence = p
	if is_node_ready():
		model.attach(p)


## Phones use the composer and history panel; larger screens the inline
## input. Phones also get smaller buttons and lines (P1).
func set_compact(on: bool) -> void:
	if compact == on:
		return
	var was_open := is_typing()
	close_input()
	compact = on
	chat_button.diameter = BUTTON_COMPACT_DP if on else BUTTON_DP
	people_button.diameter = chat_button.diameter
	log_view.set_compact(on)
	_show_room_ui(model.in_room)
	if was_open:
		open_input()


func is_typing() -> bool:
	return log_view.is_typing() or history.is_typing() or composer.field.edit.has_focus() or is_sheet_open()


## Phones: the history panel is showing (inside an open chat).
func is_history_open() -> bool:
	return _sheet_open and _history


## Open, or opening (not while it slides away).
func is_sheet_open() -> bool:
	return _sheet_open


## For UiStack: Android Back and Esc close the open chat first.
func is_open() -> bool:
	return is_sheet_open() or log_view.input.visible


func close() -> void:
	close_input()


func open_input() -> void:
	UiStack.raise(self)
	log_view.wake()
	model.unread = 0
	if compact:
		var was := _sheet_open
		if not _sheet_open:  # also re-opens one still sliding away
			_sheet_open = true
			model.reading = true
			log_view.visible = false  # the bar shows the last lines
			_sync_thumbs()
			Motion.show(close_catcher, Motion.Kind.FADE)
		if _history:
			_history = false
			Motion.hide(history, Motion.Kind.FADE)
		Motion.show(composer, Motion.Kind.SHEET)
		composer.field.edit.grab_focus()
		_place_sheet()
		if not was:
			typing_changed.emit(true)
	else:
		log_view.open_input()


func close_input() -> void:
	log_view.close_input()
	if _sheet_open:
		_sheet_open = false
		_history = false
		model.reading = false
		log_view.visible = _room_ui
		_sync_thumbs()
		history.input.edit.release_focus()
		composer.field.edit.release_focus()
		Motion.hide(composer, Motion.Kind.SHEET)
		if history.visible:
			Motion.hide(history, Motion.Kind.FADE)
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
	Motion.show(history, Motion.Kind.FADE)
	history.show_lines(model.lines)
	_place_sheet()
	history.scroll_to_end.call_deferred()


## Adds a line (ChatModel.add_line): `who` "" is a note from the app.
func add_line(who: String, text: String, key := "", mention := false) -> void:
	model.add_line(who, text, key, mention)


func _on_line(line: Dictionary) -> void:
	history.show_lines(model.lines)
	if model.shows_over_world(line):
		composer.add_recent(ChatLine.make(line, true, compact))
		Motion.show(log_view.add(ChatLine.make(line, true, compact)), Motion.Kind.NUDGE)
	log_view.wake()


func _on_cleared() -> void:
	log_view.clear()
	history.show_lines([])
	composer.clear_recent()


func _process(_delta: float) -> void:
	if _sheet_open:
		_place_sheet()


## Phones: keeps the bar (or the history panel's bottom edge) on top of the
## on-screen keyboard, and the history panel below the top row.
func _place_sheet() -> void:
	var kb := Ui.screen_to_canvas(float(keyboard_source.call()))
	var safe_bottom := SafeArea.insets_of(self).w
	var lift := maxf(kb - safe_bottom, 0.0)
	var m := Ui.dp(HudLayout.MARGIN)
	var gap := Ui.dp(HudLayout.GAP)
	# The bar: full width, its bottom a gap above the keyboard (or the
	# margin above the screen's edge); the last lines sit over it.
	var bottom := -lift - (gap if lift > 0.0 else m)
	var h := composer.get_combined_minimum_size().y
	composer.offset_left = m
	composer.offset_right = -m
	composer.offset_bottom = bottom
	composer.offset_top = bottom - h
	# Wide enough that a cut-short line (ChatLine.WORLD_CHARS_COMPACT) fits on one row.
	composer.recent.custom_minimum_size.x = minf(Ui.dp(RECENT_W_DP), maxf(size.x - 2.0 * m, 0.0))
	# The history: a panel on the left, so the world stays in view on the
	# right. Phones held sideways are 360 to 411 dp tall and the keyboard
	# takes half: the log gives way down to two lines, never past the top.
	var w := minf(Ui.dp(HISTORY_W_DP), maxf(size.x * HISTORY_SHARE, Ui.dp(HISTORY_MIN_DP)))
	history.offset_left = m
	history.offset_right = m + w
	var need := history.get_combined_minimum_size().y
	history.offset_top = minf(Ui.dp(HISTORY_TOP_DP), maxf(size.y + bottom - need, 0.0))
	history.offset_bottom = bottom


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or not model.in_room:
		return
	if k.keycode in [KEY_ENTER, KEY_KP_ENTER] and not is_typing():
		open_input()
		get_viewport().set_input_as_handled()


func _build_buttons() -> void:
	chat_button = RoundButton.make(&"message-circle", "Chat (Enter)", BUTTON_DP, func() -> void:
		if is_typing():
			close_input()
		else:
			open_input())
	chat_button.name = "ChatButton"
	people_button = RoundButton.make(&"users", "People here", BUTTON_DP, func() -> void: people_sheet.toggle())
	people_button.name = "PeopleButton"
	people_button.badge_tone = &"neutral"  # a count, not news
	people_button.badge_view().noun = "here"
	people_chip = B.named(B.button("", &"chip", func() -> void: people_sheet.toggle(), &"neutral", "People here"), "PeopleChip")
	people_chip.focus_mode = Control.FOCUS_ALL
	B.add(self, [chat_button, people_button, people_chip])


func _on_submit(text: String) -> void:
	log_view.input.text = ""
	if not model.send(text) and not compact:
		close_input()


func _on_room(in_room: bool) -> void:
	_show_room_ui(in_room)
	if not in_room:
		close_input()
		people_sheet.close()
		person_card.close()


func _show_room_ui(on: bool) -> void:
	_room_ui = on
	visible = on
	log_view.visible = on and not _sheet_open
	_sync_thumbs()
	# Phones: the count is a badge on the People button instead (P1).
	people_chip.visible = on and not compact
	people_button.badge = model.people.size() if compact else 0


func _on_input_mode(_kind: InputMode.Kind) -> void:
	_sync_thumbs()


## While the phone composer is up, the thumb buttons would sit on its Send
## end (review M4): they come back when it closes.
func _sync_thumbs() -> void:
	# Desktop with a mouse: the docked bar replaces both discs (review D5);
	# the people count stays on the toolbar chip.
	var docked := not compact and InputMode.current != InputMode.Kind.TOUCH
	log_view.docked = docked and _room_ui
	for c: Control in [chat_button, people_button]:
		c.visible = _room_ui and not docked and not (compact and _sheet_open)


func _refresh_people() -> void:
	var n := model.people.size()
	people_chip.text = tr("● %d here") % n
	people_button.badge = n if compact else 0
	people_sheet.render(model)
