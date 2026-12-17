class_name TabRow
extends Control
## A row of tabs with an indicator under the chosen one (UI kit 2, K3):
## sections of a panel, filters over a list. Tabs have text, an icon or
## both, and can carry a Badge. The indicator slides to the chosen tab
## (or jumps, with Reduce motion). Left / Right move between tabs when one
## has keyboard or gamepad focus. Tabs share the width when they fit and
## scroll sideways when they don't, so their text is never cut.
##
##     var tabs := TabRow.make(["Chat", "People"])
##     tabs.tab_changed.connect(func(i: int) -> void: ...)
##     tabs.set_badge(0, 2)

signal tab_changed(index: int)

const INDICATOR_DP := 3.0

var buttons: Array[Button] = []
var _scroll: ScrollContainer
var _row: HBoxContainer
var _group := ButtonGroup.new()
var _icons: Array[StringName] = []
## Indicator rect, animated (canvas units, local).
var _bar_x := 0.0
var _bar_w := 0.0
var _tween: Tween


static func make(tabs: Array, index := 0) -> TabRow:
	var t := TabRow.new()
	for o: Variant in tabs:
		if o is Dictionary:
			t.add_tab(str(o.get("text", "")), o.get("icon", &""), str(o.get("tip", "")))
		else:
			t.add_tab(str(o))
	t.current = index
	return t


func _init() -> void:
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_scroll)
	_row = HBoxContainer.new()
	_row.theme_type_variation = &"FlushHBox"
	_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_row)
	_row.resized.connect(_place_bar.bind(false))
	_row.minimum_size_changed.connect(update_minimum_size)
	_row.draw.connect(_draw_bar)


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale_changed)
	Ui.colors_changed.connect(_on_colors_changed)
	_refresh()
	_place_bar.call_deferred(false)


## As tall as the tabs; any width (they scroll when narrow).
func _get_minimum_size() -> Vector2:
	return Vector2(Ui.dp(Ui.MIN_TOUCH), _row.get_combined_minimum_size().y) if _row else Vector2.ZERO


func add_tab(text: String, icon_name := &"", tip := "") -> Button:
	var b := Button.new()
	b.name = "Tab%d" % buttons.size()
	b.theme_type_variation = &"TabButton"
	b.text = text
	b.toggle_mode = true
	b.button_group = _group
	b.focus_mode = Control.FOCUS_ALL
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.tooltip_text = tip
	b.focus_entered.connect(func() -> void: _scroll.ensure_control_visible(b))
	b.accessibility_name = text if text != "" else tip
	var i := buttons.size()
	b.pressed.connect(func() -> void:
		Haptics.tap()
		_place_bar(true)
		_scroll.ensure_control_visible(b)
		tab_changed.emit(i))
	_row.add_child(b)
	buttons.append(b)
	_icons.append(StringName(icon_name))
	if buttons.size() == 1:
		b.button_pressed = true
	_refresh()
	return b


func set_badge(i: int, count: int, dot := false) -> Badge:
	var b := buttons[i]
	var badge := b.get_node_or_null(^"Badge") as Badge
	if badge == null:
		badge = Badge.attach(b)
	badge.dot = dot
	badge.count = count
	return badge


var current: int:
	get:
		for i in buttons.size():
			if buttons[i].button_pressed:
				return i
		return -1
	set(i):
		if i >= 0 and i < buttons.size():
			buttons[i].button_pressed = true
			_place_bar(false)


## Where the indicator is (tests): x and width in local canvas units.
func indicator() -> Vector2:
	return Vector2(_bar_x, _bar_w)


func _place_bar(animate: bool) -> void:
	var i := current
	if i < 0 or not is_inside_tree():
		return
	var b := buttons[i]
	var inset := Ui.dp(UiTokens.SPACE_MD)
	var x := b.position.x + inset
	var w := maxf(b.size.x - inset * 2.0, Ui.dp(16))
	if _tween:
		_tween.kill()
	if animate and not Motion.reduce_motion and is_visible_in_tree():
		_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT).set_parallel()
		_tween.tween_method(_set_bar_x, _bar_x, x, Motion.FAST)
		_tween.tween_method(_set_bar_w, _bar_w, w, Motion.FAST)
	else:
		_bar_x = x
		_bar_w = w
		_row.queue_redraw()


func _set_bar_x(v: float) -> void:
	_bar_x = v
	_row.queue_redraw()


func _set_bar_w(v: float) -> void:
	_bar_w = v
	_row.queue_redraw()


## The line under the whole row.
func _draw() -> void:
	draw_rect(Rect2(0, size.y - Ui.dp(1), size.x, Ui.dp(1)), Ui.color(&"border"))


## The indicator, drawn in the (scrolling) row under the chosen tab.
func _draw_bar() -> void:
	if _bar_w <= 0.0:
		return
	var h := Ui.dp(INDICATOR_DP)
	var bar := StyleBoxFlat.new()
	bar.bg_color = Ui.color(&"accent")
	bar.set_corner_radius_all(roundi(h))
	_row.draw_style_box(bar, Rect2(_bar_x, _row.size.y - h, _bar_w, h))


func _on_colors_changed() -> void:
	queue_redraw()
	_row.queue_redraw()


func _on_scale_changed(_s: float) -> void:
	_refresh()
	_place_bar(false)


func _refresh() -> void:
	if not is_inside_tree():
		return
	for i in buttons.size():
		var b := buttons[i]
		b.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
		b.icon = Ui.icon(_icons[i], 18) if _icons[i] != &"" else null
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if b.text != "" else HORIZONTAL_ALIGNMENT_CENTER
	queue_redraw()
	_row.queue_redraw()
