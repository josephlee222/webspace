class_name Sheet
extends PanelContainer
## A panel that slides in over the space (plan M6.18): a bottom sheet on
## phones (compact layout), a side panel on the right on desktop. Chat,
## people, history and settings use it. Put content in `content`.

signal closed

## Side panel width on desktop, in dp.
@export var side_width := 380.0
## Bottom sheet height on phones, as a fraction of the screen.
@export var sheet_fraction := 0.6

var title_label: Label
var close_button: IconButton
var content: VBoxContainer
var _compact := false
var _closing := false  # sliding out: no longer counts as open


func _init() -> void:
	theme_type_variation = &"Sheet"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Android Back and Esc close the topmost open sheet first (plan M6.12).
	UiStack.track(self, UiStack.Layer.SHEET)
	var box := VBoxContainer.new()
	add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	title_label = Label.new()
	title_label.theme_type_variation = &"TitleLabel"
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title_label)
	close_button = IconButton.make(&"x", B.shortcut_tip("Close", "Esc"), close)
	head.add_child(close_button)
	content = VBoxContainer.new()
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(content)


func _ready() -> void:
	get_viewport().size_changed.connect(_place)
	Ui.scale_changed.connect(func(_s: float) -> void: _place())
	_place()


var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value


## False from the moment it starts closing, so Back during the slide-out
## goes to whatever is under it.
func is_open() -> bool:
	return visible and not _closing


func open() -> void:
	_closing = false
	_place()
	Motion.show(self, Motion.Kind.SHEET if _compact else Motion.Kind.SLIDE_UP)


func close() -> void:
	if not is_open():
		return
	_closing = true
	Motion.hide(self, Motion.Kind.SHEET if _compact else Motion.Kind.SLIDE_UP)
	closed.emit()


func toggle() -> void:
	if is_open():
		close()
	else:
		open()


func _unhandled_key_input(event: InputEvent) -> void:
	if is_open() and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		close()
		get_viewport().set_input_as_handled()


## Bottom-wide on phones, right-side full height on desktop.
func _place() -> void:
	_compact = Ui.is_compact(get_viewport())
	if _compact:
		set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		var h := (get_parent_area_size().y if get_parent() else 600.0) * sheet_fraction
		offset_left = 0
		offset_right = 0
		offset_top = -h
		offset_bottom = 0
	else:
		set_anchors_preset(Control.PRESET_RIGHT_WIDE)
		var m := Ui.dp(12)
		offset_left = -Ui.dp(side_width) - m
		offset_right = -m
		offset_top = m
		offset_bottom = -m
