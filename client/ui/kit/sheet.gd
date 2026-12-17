class_name Sheet
extends PanelContainer
## A panel that slides in over the space (plan M6.18): a bottom sheet on
## phones (compact layout), a side panel on the right on desktop. People,
## history and the site panel use it. Put content in `content`.
##
## `edge` pins it (v0.2 M7-A): LEFT and RIGHT are full-height side panels
## on every size (a list next to the world, which stays visible), BOTTOM is
## always a bottom sheet. Its top row is a SheetHeader (`header`).

signal closed

## Where the sheet sits. AUTO: bottom on phones, right side elsewhere.
enum Edge { AUTO, BOTTOM, LEFT, RIGHT }

@export var edge := Edge.AUTO:
	set(v):
		edge = v
		if is_inside_tree():
			_place()
## Side panel width in dp (UiTokens.SIDE_SHEET for the wide left panels).
@export var side_width := 380.0
## Bottom sheet height on phones, as a fraction of the screen.
@export var sheet_fraction := 0.6

var header: SheetHeader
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
	header = SheetHeader.make("")
	header.closed.connect(close)
	title_label = header.title_label
	close_button = header.close_button
	content = B.named(B.expand(B.vbox(), true), "Content")
	add_child(B.vbox(&"", [header, content]))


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
	Motion.show(self, _motion())


func close() -> void:
	if not is_open():
		return
	_closing = true
	Motion.hide(self, _motion())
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


## The edge in use now: AUTO resolves by the layout.
func current_edge() -> Edge:
	if edge != Edge.AUTO:
		return edge
	return Edge.BOTTOM if Ui.is_compact(get_viewport()) else Edge.RIGHT


func _motion() -> int:
	match current_edge():
		Edge.BOTTOM:
			return Motion.Kind.SHEET
		Edge.LEFT:
			return Motion.Kind.SIDE_LEFT
		_:
			# The AUTO desktop panel keeps its short slide; a pinned right
			# panel comes in from the edge like the left one.
			return Motion.Kind.SIDE_RIGHT if edge == Edge.RIGHT else Motion.Kind.SLIDE_UP


## Bottom-wide sheet, or a full-height side panel inset by the margin.
func _place() -> void:
	_compact = Ui.is_compact(get_viewport())
	var m := Ui.dp(UiTokens.SPACE_MD)
	match current_edge():
		Edge.BOTTOM:
			set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
			var h := (get_parent_area_size().y if get_parent() else 600.0) * sheet_fraction
			offset_left = 0
			offset_right = 0
			offset_top = -h
			offset_bottom = 0
		Edge.LEFT:
			set_anchors_preset(Control.PRESET_LEFT_WIDE)
			offset_left = m
			offset_right = m + _side_px()
			offset_top = m
			offset_bottom = -m
		_:
			set_anchors_preset(Control.PRESET_RIGHT_WIDE)
			offset_left = -_side_px() - m
			offset_right = -m
			offset_top = m
			offset_bottom = -m


## Side width in pixels, never wider than the screen less a margin each side.
func _side_px() -> float:
	var room := (get_parent_area_size().x if get_parent() else 1280.0) - Ui.dp(UiTokens.SPACE_MD) * 2.0
	return minf(Ui.dp(side_width), room)
