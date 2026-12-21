class_name SheetHeader
extends HBoxContainer
## The top row of a sheet, side panel or popover (v0.2 M7-A): an optional
## Back arrow, a small eyebrow line over the title, text actions on the
## right ("Clear all", "Save") and a Close ×. Sheet uses one; Popover and
## screens drop one in their column.
##
##     var head := SheetHeader.make("Avatar", "Settings", true)
##     head.back.connect(pages.pop)
##     head.add_action("Import", _import)

## The Back arrow was pressed.
signal back
## The × was pressed.
signal closed

var back_button: IconButton
var eyebrow_label: Label
var title_label: Label
var close_button: IconButton
## Holds the text actions, left of the ×.
var actions: HBoxContainer


## `eyebrow` is a small caption over the title ("" hides it); `with_back`
## and `with_close` show the arrow and the ×.
static func make(title_text: String, eyebrow := "", with_back := false, with_close := true) -> SheetHeader:
	var h := SheetHeader.new()
	h.title = title_text
	h.eyebrow = eyebrow
	h.back_button.visible = with_back
	h.close_button.visible = with_close
	return h


func _init() -> void:
	name = "Header"
	back_button = B.named(IconButton.make(&"chevron-left", "Back", back.emit), "Back")
	back_button.visible = false
	eyebrow_label = B.named(Text.line("", &"caption"), "Eyebrow")
	eyebrow_label.visible = false
	title_label = B.named(Text.line("", &"title"), "Title")
	var lines := B.expand(B.vbox(&"none", [eyebrow_label, title_label]))
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	actions = B.named(B.hbox(&"xxs"), "Actions")
	close_button = B.named(IconButton.make(&"x", B.shortcut_tip("Close", "Esc"), closed.emit), "Close")
	B.add(self, [back_button, lines, actions, close_button])


var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value

var eyebrow: String:
	get:
		return eyebrow_label.text
	set(value):
		eyebrow_label.text = value
		eyebrow_label.visible = value != ""


## Shows the title as data (a space's or person's name), not translated.
func title_is_data(on := true) -> void:
	title_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if on else Node.AUTO_TRANSLATE_MODE_INHERIT


## Adds a text action (plain, in the accent: a link) left of the × and
## returns its button.
func add_action(text: String, action: Callable) -> Button:
	var b := B.button(text, &"plain", action, &"accent")
	b.name = text.validate_node_name().replace(" ", "")
	actions.add_child(b)
	return b
