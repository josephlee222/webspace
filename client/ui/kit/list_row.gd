class_name ListRow
extends Card
## One row of a list (UI kit 2, K1): a leading icon, avatar or thumbnail,
## a title with an optional subtitle, and a trailing chevron, value, switch
## or button. Tap emits `pressed`; a 500 ms hold or right click emits
## `long_pressed` (the row's menu). History, people, settings and licences
## use it.
##
##     var row := ListRow.make("Plaza", "webspace.cat2.link · 2 min ago", &"history")
##     row.add_chevron()
##     row.pressed.connect(...)

const ICON_DP := 20.0

var leading: Control
var title_label: Label
var subtitle_label: Label
var trailing: HBoxContainer
var _box: HBoxContainer
var _icon_name := &""


static func make(title: String, subtitle := "", icon_name := &"") -> ListRow:
	var r := ListRow.new()
	r.title = title
	r.subtitle = subtitle
	if icon_name != &"":
		r.set_icon(icon_name)
	return r


func _init() -> void:
	super()
	theme_type_variation = &"ListRow"
	_box = HBoxContainer.new()
	_box.theme_type_variation = &"LooseHBox"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	var text := VBoxContainer.new()
	text.name = "Text"
	text.theme_type_variation = &"TightVBox"
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(text)
	title_label = Text.line("")
	text.add_child(title_label)
	subtitle_label = Text.line("", &"CaptionLabel")
	subtitle_label.visible = false
	text.add_child(subtitle_label)
	trailing = HBoxContainer.new()
	trailing.name = "Trailing"
	trailing.mouse_filter = Control.MOUSE_FILTER_PASS
	_box.add_child(trailing)
	mouse_entered.connect(func() -> void: theme_type_variation = &"ListRowHover" if clickable else &"ListRow")
	mouse_exited.connect(func() -> void: theme_type_variation = &"ListRow")


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value
		accessibility_name = value

var subtitle: String:
	get:
		return subtitle_label.text
	set(value):
		subtitle_label.text = value
		subtitle_label.visible = value != ""
		_refresh()


## A leading icon from res://ui/icons.
func set_icon(icon_name: StringName) -> void:
	_icon_name = icon_name
	var t := TextureRect.new()
	t.name = "Icon"
	t.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	t.modulate = Ui.color(&"text2")
	set_leading(t)
	_refresh()


## Any leading control (an avatar dot, a thumbnail).
func set_leading(c: Control) -> void:
	if leading:
		leading.queue_free()
	leading = c
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(c)
	_box.move_child(c, 0)


## A control at the end of the row (a switch, a button). Buttons keep
## their own taps; the rest of the row still opens.
func add_trailing(c: Control) -> Control:
	trailing.add_child(c)
	return c


## Muted text at the end ("2 min ago", "Off").
func add_value(text: String) -> Label:
	var l := Text.muted(text)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add_trailing(l) as Label


## A switch at the end; a tap anywhere on the row flips it.
func add_switch(on := false) -> KitSwitch:
	var sw := KitSwitch.new(on)
	sw.name = "Switch"
	add_trailing(sw)
	pressed.connect(func() -> void: sw.button_pressed = not sw.button_pressed)
	return sw


## A chevron: the row opens another screen.
func add_chevron() -> TextureRect:
	var t := TextureRect.new()
	t.name = "Chevron"
	t.texture = Ui.icon(&"chevron-right", 18)
	t.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	t.modulate = Ui.color(&"muted")
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add_trailing(t) as TextureRect


func _refresh() -> void:
	if not is_inside_tree():
		return
	custom_minimum_size.y = Ui.dp(64 if subtitle_label.visible else UiTokens.MIN_TOUCH + 4)
	if _icon_name != &"" and leading is TextureRect:
		(leading as TextureRect).texture = Ui.icon(_icon_name, ICON_DP)
		leading.custom_minimum_size = Vector2(Ui.dp(24), 0)
