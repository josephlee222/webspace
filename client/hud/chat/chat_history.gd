class_name ChatHistory
extends PanelContainer
## The phone's full chat history (plan P1; split from ChatPanel in S4): a
## panel on the left with the last HISTORY_LINES lines in full, newest at
## the bottom, and a message field; the world stays in view on the right.
## The lines are a ListView, so a new line builds one row. ChatPanel places
## it above the keyboard.

signal send(text: String)
signal close_requested
## A name was tapped: open the card of whoever has `key`.
signal person_tapped(key: String)

const HISTORY_LINES := 30
## The log keeps at least this much height (two lines), dp.
const LOG_MIN_DP := 44.0
const CLOSE_DP := 40.0

var list: ListView
var input: TextField
var close_button: IconButton


func _init() -> void:
	name = "ChatSheet"
	theme_type_variation = &"HistoryPanel"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 0.0
	anchor_right = 0.0
	anchor_top = 0.0
	anchor_bottom = 1.0
	var title := B.expand(Text.heading("Chat")) as Label
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	close_button = B.named(IconButton.make(&"x", "Close chat", close_requested.emit), "CloseChat")
	close_button.size_dp = CLOSE_DP
	list = B.named(ListView.new(), "Scroll")
	list.key = &"seq"
	list.row_builder = func(line: Dictionary) -> Control: return ChatLine.make(line, false, false, person_tapped.emit)
	list.rows.theme_type_variation = &""
	list.rows.size_flags_vertical = Control.SIZE_SHRINK_END | Control.SIZE_EXPAND  # newest at the bottom
	# The keyboard stays up after a send; Send (and Enter) waits for text.
	input = B.named(TextField.new(), "SheetInput")
	input.placeholder = "Say something"
	input.edit.accessibility_name = "Chat message"
	input.edit.max_length = Contract.MAX_CHAT_RUNES
	input.edit.keep_editing_on_text_submit = true
	input.set_action(&"send", "Send", func() -> void:
		send.emit(input.text)
		input.text = "", true)
	add_child(B.vbox(&"xs", [B.hbox(&"", [title, close_button]), list, input]))
	_size_log()


func _ready() -> void:
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _size_log())


## Shows `lines` (ChatModel lines, oldest first); only new ones are built.
func show_lines(lines: Array) -> void:
	list.set_items(lines.slice(maxi(lines.size() - HISTORY_LINES, 0)))
	if visible:
		scroll_to_end.call_deferred()


func scroll_to_end() -> void:
	list.scroll_vertical = int(list.get_v_scroll_bar().max_value)


func is_typing() -> bool:
	return input.edit.has_focus()


func _size_log() -> void:
	list.custom_minimum_size.y = Ui.dp(LOG_MIN_DP)
