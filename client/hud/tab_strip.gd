class_name TabStrip
extends HBoxContainer
## The row of tabs on larger screens (plan M6.3; the full desktop toolbar
## comes with M6.13): one tab per place, a close button on each, + for a
## new tab. Phones reach tabs from the menu instead (M6.11). A kit TabRow
## (U2): closable tabs, middle-click or Delete closes, scrolls when full.
## Drawn on the solid chrome colour, like the toolbar band under it
## (HudLayout), and it keeps clicks from reaching the space. Each tab leads
## with its space's colour, or a spinner while it loads (v0.2 M7.21).

const MAX_TAB_DP := 220.0

var tabs: Tabs
var row: TabRow
var add_button: IconButton


func _init() -> void:
	name = "TabStrip"
	mouse_filter = Control.MOUSE_FILTER_STOP
	row = TabRow.new()
	row.data_titles = true
	row.name = "Row"
	row.closable = true
	row.max_tab_dp = MAX_TAB_DP
	row.show_rule = false  # drawn below across the whole strip (review D3)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(row)
	add_button = IconButton.make(&"plus", Commands.tooltip(&"new_tab"))
	add_button.name = "NewTab"
	add_child(add_button)


func _ready() -> void:
	Ui.colors_changed.connect(queue_redraw)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Ui.color(&"chrome"))
	var rule := Ui.dp(TabRow.RULE_DP)
	draw_rect(Rect2(0, size.y - rule, size.x, rule), Ui.color(&"border"))


func attach(t: Tabs) -> void:
	tabs = t
	t.changed.connect(refresh)
	row.tab_changed.connect(func(i: int) -> void: tabs.switch_to(i))
	row.tab_close_requested.connect(func(i: int) -> void: tabs.close_tab(i))
	add_button.pressed.connect(func() -> void: tabs.new_tab())
	refresh()


## Mirrors the Tabs model: one TabRow tab per place, titled, with the
## address as tooltip, and the current one chosen (without re-emitting).
func refresh() -> void:
	if tabs == null:
		return
	row.set_tab_count(tabs.count())
	for i in tabs.count():
		var t := tabs.tab(i)
		row.set_tab(i, t.title if t.title != "" else tr("New tab"), t.address)
		# The space's colour as a dot, a spinner while it loads (review D8).
		if t.loading:
			row.set_tab_lead(i, &"loading")
		elif t.address != "":
			row.set_tab_lead(i, &"dot", t.color)
		else:
			row.set_tab_lead(i, &"")
	if tabs.current >= 0:
		row.set_block_signals(true)
		row.current = tabs.current
		row.set_block_signals(false)
