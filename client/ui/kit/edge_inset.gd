class_name EdgeInset
extends MarginContainer
## The inside of a panel that is attached to screen edges (bottom sheets,
## the phone address sheet): the panel reaches past the safe area to the
## edge itself, so there is no gap and no floating corner there, and this
## pads its contents by the safe-area insets on those edges, so nothing
## sits under a notch, a rounded corner or the gesture bar.
##
##     inset = EdgeInset.wrap(column, EdgeInset.TOP | EdgeInset.LEFT | EdgeInset.RIGHT)
##     inset.changed.connect(_place)  # then grow the panel by inset.insets
##
## The insets come from the SafeArea the panel sits in, at any depth, and
## follow it when the phone turns. Outside one (desktop) they are zero.
## Padding the panel's own style already gives counts towards them, so the
## contents end up as far from the screen edge as the larger of the two,
## not the sum (no wide blank strip above the gesture bar).

## The insets moved: the owner places the panel again.
signal changed

const LEFT := 1
const TOP := 2
const RIGHT := 4
const BOTTOM := 8

## The edges the panel touches (LEFT | TOP | RIGHT | BOTTOM).
var edges := 0:
	set(v):
		edges = v
		refresh()
## The safe-area inset on each attached edge now, in UI pixels (x = left,
## y = top, z = right, w = bottom; zero on edges not attached): how far the
## panel grows past the safe area on each side.
var insets := Vector4.ZERO

var _area: SafeArea
var _panel: Control  # the panel around it, whose style pads it already


static func wrap(content: Control, attached := 0) -> EdgeInset:
	var e := EdgeInset.new()
	e.name = "EdgeInset"
	e.add_child(content)
	e.edges = attached
	return e


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_set_margins(Vector4.ZERO)


func _enter_tree() -> void:
	_area = SafeArea.around(self)
	if _area and not _area.changed.is_connected(refresh):
		_area.changed.connect(refresh)
	_panel = get_parent() as Control
	if _panel and not _panel.theme_changed.is_connected(refresh):
		_panel.theme_changed.connect(refresh)  # a new style pads differently
	refresh()


func _exit_tree() -> void:
	if is_instance_valid(_area) and _area.changed.is_connected(refresh):
		_area.changed.disconnect(refresh)
	if is_instance_valid(_panel) and _panel.theme_changed.is_connected(refresh):
		_panel.theme_changed.disconnect(refresh)
	_area = null
	_panel = null


## Reads the insets again (they also update by themselves when the
## SafeArea moves). Emits `changed` when they differ.
func refresh() -> void:
	var m := _area.margins if is_instance_valid(_area) else Vector4.ZERO
	# Whole pixels: theme margins are integers, and the panel grows by
	# exactly what its contents are padded by.
	var now := Vector4(
		m.x if edges & LEFT else 0.0,
		m.y if edges & TOP else 0.0,
		m.z if edges & RIGHT else 0.0,
		m.w if edges & BOTTOM else 0.0
	).round()
	var pad := _inside()
	_set_margins(Vector4(
		maxf(now.x - pad.x, 0.0), maxf(now.y - pad.y, 0.0),
		maxf(now.z - pad.z, 0.0), maxf(now.w - pad.w, 0.0)).round())
	if now == insets:
		return
	insets = now
	changed.emit()


## The padding the panel's style gives on each side (left, top, right,
## bottom), or zero when it is not in a panel.
func _inside() -> Vector4:
	var box := _panel.get_theme_stylebox(&"panel") if _panel is PanelContainer else null
	if box == null:
		return Vector4.ZERO
	return Vector4(box.get_margin(SIDE_LEFT), box.get_margin(SIDE_TOP),
		box.get_margin(SIDE_RIGHT), box.get_margin(SIDE_BOTTOM))


func _set_margins(m: Vector4) -> void:
	add_theme_constant_override(&"margin_left", int(m.x))
	add_theme_constant_override(&"margin_top", int(m.y))
	add_theme_constant_override(&"margin_right", int(m.z))
	add_theme_constant_override(&"margin_bottom", int(m.w))
