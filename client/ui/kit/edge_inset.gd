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
## The padding on each attached edge now, in UI pixels (x = left, y = top,
## z = right, w = bottom; zero on edges not attached): how far the panel
## grows past the safe area on each side.
var insets := Vector4.ZERO

var _area: SafeArea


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
	refresh()


func _exit_tree() -> void:
	if is_instance_valid(_area) and _area.changed.is_connected(refresh):
		_area.changed.disconnect(refresh)
	_area = null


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
	if now == insets:
		return
	insets = now
	_set_margins(now)
	changed.emit()


func _set_margins(m: Vector4) -> void:
	add_theme_constant_override(&"margin_left", int(m.x))
	add_theme_constant_override(&"margin_top", int(m.y))
	add_theme_constant_override(&"margin_right", int(m.z))
	add_theme_constant_override(&"margin_bottom", int(m.w))
