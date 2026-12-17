class_name SegmentedControl
extends PanelContainer
## One-of-N buttons in a rounded track (UI kit 2, K3), e.g. graphics tier
## Low / Medium / High or a list filter. Each option is text, an icon or
## both, and can carry a Badge. Keyboard and gamepad move between the
## options with Left / Right; Enter or A picks one.
##
##     var seg := SegmentedControl.make(["Low", "Medium", "High"], 1)
##     seg.selected.connect(func(i: int) -> void: ...)
##     var filter := SegmentedControl.make([
##         {text = "All"}, {text = "Unread", icon = &"message-circle"}])
##     filter.set_badge(1, 3)

signal selected(index: int)

var buttons: Array[Button] = []
var _row: BoxContainer
var _group := ButtonGroup.new()
var _icons: Array[StringName] = []


## `options`: Strings, or Dictionaries with `text`, `icon` (a UiIcons
## name) and `tip` (the accessible name of an icon-only option).
static func make(options: Array, index := 0) -> SegmentedControl:
	var s := SegmentedControl.new()
	for o: Variant in options:
		if o is Dictionary:
			s.add_option(str(o.get("text", "")), o.get("icon", &""), str(o.get("tip", "")))
		else:
			s.add_option(str(o))
	s.index = index
	return s


func _init() -> void:
	theme_type_variation = &"Segmented"
	_row = BoxContainer.new()
	_row.theme_type_variation = &"FlushHBox"
	add_child(_row)


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale_changed)
	resized.connect(_fit)
	_refresh()


## True while the options are stacked (too narrow for one row).
func is_stacked() -> bool:
	return _row.vertical


func _fit() -> void:
	# Equal widths when the widest option fits that way; else each option
	# gets room in proportion to its text (v0.2 M7.17: "Dark · Light · High
	# contrast" stays one row on a phone); stacked only when even that
	# does not fit.
	var needs: Array[float] = []
	var widest := 0.0
	var total := 0.0
	for b in buttons:
		var w := _text_need(b)
		needs.append(w)
		widest = maxf(widest, w)
		total += w
	var gaps := _row.get_theme_constant(&"separation") * maxi(buttons.size() - 1, 0)
	var box := get_theme_stylebox(&"panel")
	var room := size.x - (box.get_margin(SIDE_LEFT) + box.get_margin(SIDE_RIGHT) if box else 0.0) - gaps
	var equal := widest * buttons.size() <= room + 0.5
	var stack := total > room + 0.5
	for i in buttons.size():
		buttons[i].size_flags_stretch_ratio = 1.0 if equal or stack else needs[i] / maxf(widest, 1.0)
	if _row.vertical != stack:
		_row.vertical = stack


## Width option `b` needs to show its text and icon uncut.
static func _text_need(b: Button) -> float:
	var font := b.get_theme_font(&"font")
	var w := font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size(&"font_size")).x if b.text != "" else 0.0
	if b.icon:
		w += b.icon.get_width() + (b.get_theme_constant(&"h_separation") if b.text != "" else 0)
	var box := b.get_theme_stylebox(&"normal")
	if box:
		w += box.get_margin(SIDE_LEFT) + box.get_margin(SIDE_RIGHT)
	return maxf(w, b.custom_minimum_size.x)


func add_option(text: String, icon_name := &"", tip := "") -> Button:
	var b := Button.new()
	b.name = "Option%d" % buttons.size()
	b.theme_type_variation = &"SegmentButton"
	b.text = text
	b.toggle_mode = true
	b.button_group = _group
	b.focus_mode = Control.FOCUS_ALL
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.tooltip_text = tip
	b.accessibility_name = text if text != "" else tip
	var i := buttons.size()
	b.pressed.connect(func() -> void:
		Haptics.tap()
		selected.emit(i))
	_row.add_child(b)
	buttons.append(b)
	_icons.append(StringName(icon_name))
	if buttons.size() == 1:
		b.button_pressed = true
	_refresh()
	return b


## A count (0 hides it) or, with `dot`, a dot on option `i`.
func set_badge(i: int, count: int, dot := false) -> Badge:
	var b := buttons[i]
	var badge := b.get_node_or_null(^"Badge") as Badge
	if badge == null:
		badge = Badge.attach(b)
	badge.dot = dot
	badge.count = count
	return badge


var index: int:
	get:
		for i in buttons.size():
			if buttons[i].button_pressed:
				return i
		return -1
	set(i):
		if i >= 0 and i < buttons.size():
			buttons[i].button_pressed = true


func _on_scale_changed(_s: float) -> void:
	_refresh()


func _refresh() -> void:
	if not is_inside_tree():
		return
	for i in buttons.size():
		var b := buttons[i]
		b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		b.custom_minimum_size.x = Ui.dp(Ui.MIN_TOUCH)
		b.icon = Ui.icon(_icons[i], 18) if _icons[i] != &"" else null
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if b.text != "" else HORIZONTAL_ALIGNMENT_CENTER
	_fit.call_deferred()
