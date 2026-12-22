class_name RadialMenu
extends Control
## A ring of choices around a point: the emote wheel. Each item is a stacked
## IconButton (icon over its label) on a circle; the first sits at the top and
## the rest follow clockwise.
##
## Three ways to pick:
## - hold and slide: the owner opens it under a held button and feeds the
##   finger or pointer to point_at(); release() picks the item under it, or
##   leaves the ring open when the finger is still in the middle;
## - tap or click an item;
## - arrows / D-pad go straight to the item that way, Enter / A picks.
## A tap outside, Back, Esc or B closes it. Its owner opens it (open_at)
## and tracks it in UiStack (MENU layer).
##
##     var ring := RadialMenu.make([{icon = &"hand", label = "Wave"}, ...])
##     ring.picked.connect(func(i: int) -> void: ...)
##     ring.open_at(button.get_global_rect().get_center())

signal picked(index: int)
signal closed

## Distance from the centre to each item's centre, and an item's width.
const RADIUS_DP := 92.0
const ITEM_DP := 76.0  # both ways; more when an icon and its label need it
## Within this distance of the centre nothing is under the finger.
const DEAD_ZONE_DP := 28.0
const ICON_DP := 24.0
## Kept clear between the items and the screen's edges.
const EDGE_DP := float(UiTokens.SPACE_LG)

var items: Array = []  # {icon: StringName, label: String}
var buttons: Array[IconButton] = []
## The item under the finger or picked by keys (-1 none).
var highlighted := -1
## The ring's centre, in this control's coordinates.
var center := Vector2.ZERO

var _ring: Control
var _closing := false
var _asked := Vector2.ZERO  # where open_at() wanted the centre
var _pointed := false  # the highlight follows a finger or pointer


static func make(list: Array) -> RadialMenu:
	var r := RadialMenu.new()
	r.set_items(list)
	return r


func _init() -> void:
	name = "RadialMenu"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP  # a tap outside the items closes it
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_ring = B.named(Control.new(), "Ring")
	_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_ring)
	Bind.layout(self, _place_again)


func set_items(list: Array) -> void:
	items = list
	for b in buttons:
		b.queue_free()
	buttons.clear()
	for i in list.size():
		var item: Dictionary = list[i]
		var b := IconButton.make(item.icon, item.label, picked_now.bind(i), item.label)
		b.set_look(&"round_chip")
		b.stacked = true
		b.icon_size = ICON_DP
		b.name = "Item%d" % i
		b.focus_entered.connect(_set_highlight.bind(i))
		buttons.append(b)
		_ring.add_child(b)
	_link_focus()


## Shows the ring around `global_center`, moved in so every item is on
## screen.
func open_at(global_center: Vector2) -> void:
	_closing = false
	highlighted = -1
	_pointed = false
	visible = true
	_asked = global_center - get_global_rect().position
	_place(_asked)
	for b in buttons:
		b.button_pressed = false
	Motion.show(_ring, Motion.Kind.POP, Motion.FAST)
	Motion.stagger(buttons, Motion.Kind.POP)


func is_open() -> bool:
	return visible and not _closing


func close() -> void:
	if not is_open():
		return
	_closing = true
	var tween := Motion.hide(_ring, Motion.Kind.FADE, Motion.FAST)
	if tween:
		tween.finished.connect(_after_close)
	else:
		_after_close()
	closed.emit()


## Back, Esc or a tap outside.
func dismiss() -> void:
	close()


## Highlights the item towards `global_pos` from the centre (the held
## finger); -1 in the middle.
func point_at(global_pos: Vector2) -> int:
	var v := global_pos - get_global_rect().position - center
	_pointed = true
	if v.length() < Ui.dp(DEAD_ZONE_DP) or items.is_empty():
		_set_highlight(-1)
		return -1
	_set_highlight(index_towards(v, items.size()))
	return highlighted


## The finger came up: picks the item under it, or keeps the ring open for
## a tap or keys when nothing is (a key hold never points).
func release() -> bool:
	if not _pointed or highlighted < 0:
		return false
	picked_now(highlighted)
	return true


## Picks item `i` and closes.
func picked_now(i: int) -> void:
	if not is_open():
		return
	picked.emit(i)
	close()


## The item whose direction is nearest `v` (y down) for `count` items, the
## first at the top and the rest clockwise.
static func index_towards(v: Vector2, count: int) -> int:
	var angle := fposmod(atan2(v.x, -v.y), TAU)  # 0 at the top, clockwise
	return int(roundf(angle / (TAU / count))) % count


## Item `i`'s offset from the centre (y down).
static func offset_of(i: int, count: int, radius: float) -> Vector2:
	var angle := TAU * i / count
	return Vector2(sin(angle), -cos(angle)) * radius


## The screen turned or the UI size changed while the ring is open.
func _place_again() -> void:
	if is_open():
		_place(_asked)


func _place(want: Vector2) -> void:
	var side := Ui.dp(ITEM_DP)
	for b in buttons:  # round: as wide as tall, all alike
		b.custom_minimum_size = Vector2.ZERO
		var need := b.get_combined_minimum_size()
		side = maxf(side, maxf(need.x, need.y))
	for b in buttons:
		b.custom_minimum_size = Vector2(side, side)
		b.size = Vector2(side, side)
	var half := Vector2(side, side) * 0.5
	# A phone held sideways at a large UI size has no height for the whole
	# ring: it draws closer, to the edges if it must.
	var short := minf(size.x, size.y) * 0.5 - half.y
	var radius := minf(Ui.dp(RADIUS_DP), short)
	var edge := minf(Ui.dp(EDGE_DP), short - radius)
	var reach := Vector2.ONE * (radius + edge) + half
	center = Vector2(clampf(want.x, reach.x, maxf(reach.x, size.x - reach.x)),
		clampf(want.y, reach.y, maxf(reach.y, size.y - reach.y)))
	_ring.position = Vector2.ZERO
	_ring.size = size
	_ring.pivot_offset = center
	for i in buttons.size():
		var b := buttons[i]
		b.position = center + offset_of(i, buttons.size(), radius) - b.size * 0.5


func _set_highlight(i: int) -> void:
	highlighted = i
	for j in buttons.size():
		buttons[j].button_pressed = j == i
	if i >= 0 and UiStack.keyboard_nav and not buttons[i].has_focus():
		buttons[i].grab_focus()


## Arrows / D-pad go to the item that way, from any item.
func _link_focus() -> void:
	var n := buttons.size()
	if n == 0:
		return
	var ways := {SIDE_TOP: Vector2.UP, SIDE_RIGHT: Vector2.RIGHT, SIDE_BOTTOM: Vector2.DOWN, SIDE_LEFT: Vector2.LEFT}
	for side: int in ways:
		var target := buttons[index_towards(ways[side], n)]
		for b in buttons:
			b.set_focus_neighbor(side, NodePath("../%s" % target.name))  # siblings in the ring
	for b in buttons:
		b.toggle_mode = true  # shows the highlight as the pressed look


func _gui_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton or event is InputEventScreenTouch) and event.is_pressed():
		accept_event()
		dismiss()


func _unhandled_key_input(event: InputEvent) -> void:
	if is_open() and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		dismiss()
		get_viewport().set_input_as_handled()


func _after_close() -> void:
	visible = false
