class_name TextArea
extends VBoxContainer
## A few lines of text to write (UI kit 2): a box that wraps its words, for a
## message of up to `max_chars` characters. It is one paragraph: Enter emits
## `submitted`, Tab goes on to the next control, and what is pasted loses its
## line breaks. Near the limit it shows how many characters are left. For one
## short value use TextField.
##
##     var note := TextArea.make(tr("What would you make?"), 200)

signal submitted(text: String)
signal text_changed(text: String)

## The count shows from this share of the limit on.
const COUNT_FROM := 0.75

var edit: TextEdit
var count: Label
var max_chars := 0
## Lines it is tall; longer text scrolls inside.
var lines := 3:
	set(v):
		lines = v
		if is_inside_tree():
			_fit()
var text: String:
	get:
		return edit.text
	set(value):
		edit.text = _clean(value)
		_show_count()
## Shown but not to be changed (while it is sent).
var read_only: bool:
	get:
		return not edit.editable
	set(value):
		edit.editable = not value


static func make(placeholder: String, limit := 0) -> TextArea:
	var a := TextArea.new()
	a.edit.placeholder_text = placeholder
	a.max_chars = limit
	a.edit.accessibility_name = placeholder
	return a


func _init() -> void:
	B.spacing(self, &"xs")
	edit = TextEdit.new()
	edit.name = "Edit"
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	edit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	edit.text_changed.connect(_on_changed)
	edit.gui_input.connect(_on_input)
	B.data(edit)
	add_child(edit)
	count = Text.caption("")
	count.name = "Count"
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.visible = false
	add_child(count)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _fit())
	_fit()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and edit and is_inside_tree():
		_fit()


func _fit() -> void:
	edit.custom_minimum_size.y = edit.get_line_height() * lines \
		+ edit.get_theme_stylebox(&"normal").get_minimum_size().y


func _on_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_text_newline") or event.is_action_pressed(&"ui_text_submit"):
		edit.accept_event()
		if edit.editable:
			submitted.emit(text)
	elif event.is_action_pressed(&"ui_focus_next") or event.is_action_pressed(&"ui_focus_prev"):
		edit.accept_event()
		var to := edit.find_prev_valid_focus() if event.is_action_pressed(&"ui_focus_prev") else edit.find_next_valid_focus()
		if to:
			to.grab_focus()


func _on_changed() -> void:
	var cleaned := _clean(edit.text)
	if cleaned != edit.text:
		var at := edit.get_caret_column()
		for i in edit.get_caret_line():
			at += edit.get_line(i).length() + 1
		edit.text = cleaned
		edit.set_caret_column(mini(at, cleaned.length()))
	_show_count()
	text_changed.emit(edit.text)


func _clean(t: String) -> String:
	t = t.replace("\r\n", " ").replace("\n", " ").replace("\r", " ").replace("\t", " ")
	return t.left(max_chars) if max_chars > 0 else t


func _show_count() -> void:
	count.visible = max_chars > 0 and edit.text.length() >= int(max_chars * COUNT_FROM)
	if count.visible:
		var left := max_chars - edit.text.length()
		count.text = tr_n("%d character left", "%d characters left", left) % left
