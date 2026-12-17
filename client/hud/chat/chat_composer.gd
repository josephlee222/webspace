class_name ChatComposer
extends VBoxContainer
## The phone chat bar (plan P1): one row that rides on top of the on-screen
## keyboard (history, the message field with Send, close) and the last few
## lines above it as see-through text over the world, so typing leaves the
## space in view. ChatPanel places it and feeds it lines; the full history
## is the ChatHistory panel.

signal send(text: String)
signal history_requested
signal close_requested

## Lines kept above the bar.
const RECENT_LINES := 3
## The bar and its lines stay under this height, dp (P1: was a 227 dp sheet).
const MAX_DP := 120.0

var recent: VBoxContainer
var field: TextField
var history_button: IconButton
var close_button: IconButton


func _init() -> void:
	name = "ChatComposer"
	theme_type_variation = &"SnugVBox"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGNMENT_END
	recent = B.named(B.vbox(&"Tight"), "Recent")
	recent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	recent.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(recent)
	var row := B.named(B.hbox(), "Row") as HBoxContainer
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	history_button = IconButton.make(&"history", "Chat history", func() -> void: history_requested.emit())
	history_button.name = "History"
	history_button.style = &"RoundChipButton"
	row.add_child(history_button)
	# The keyboard stays up after a send; Send (and Enter) waits for text.
	field = TextField.new()
	field.name = "Field"
	field.placeholder = "Say something"
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	field.edit.accessibility_name = "Chat message"
	field.edit.max_length = ChatModel.MAX_CHARS
	field.edit.keep_editing_on_text_submit = true
	field.clearable = false  # Close sits right beside it
	field.set_action(&"send", "Send", func() -> void:
		send.emit(field.text)
		field.text = "", true)
	row.add_child(field)
	close_button = IconButton.make(&"x", "Close chat", func() -> void: close_requested.emit())
	close_button.name = "Close"
	close_button.style = &"RoundChipButton"
	row.add_child(close_button)


## Adds a line (made by ChatLine.make) above the bar, keeping the
## last RECENT_LINES.
func add_recent(line: Control) -> void:
	recent.add_child(line)
	while recent.get_child_count() > RECENT_LINES:
		var old := recent.get_child(0)
		recent.remove_child(old)
		old.queue_free()


func clear_recent() -> void:
	for c in recent.get_children():
		recent.remove_child(c)
		c.queue_free()
