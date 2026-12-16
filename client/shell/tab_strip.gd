class_name TabStrip
extends HBoxContainer
## The row of tabs on larger screens (plan M6.3; the full desktop toolbar
## comes with M6.13): one tab per place, a close button on each, + for a
## new tab. Phones reach tabs from the menu instead (M6.11).

var tabs: Tabs
var bar: TabBar
var add_button: IconButton


func _init() -> void:
	name = "TabStrip"
	bar = TabBar.new()
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.tab_close_display_policy = TabBar.CLOSE_BUTTON_SHOW_ALWAYS
	bar.max_tab_width = 220
	bar.clip_tabs = true
	bar.focus_mode = Control.FOCUS_NONE
	add_child(bar)
	add_button = IconButton.make(&"plus", "New tab (Ctrl+T)")
	add_child(add_button)


func attach(t: Tabs) -> void:
	tabs = t
	t.changed.connect(refresh)
	bar.tab_clicked.connect(func(i: int) -> void: tabs.switch_to(i))
	bar.tab_close_pressed.connect(func(i: int) -> void: tabs.close_tab(i))
	add_button.pressed.connect(func() -> void: tabs.new_tab())
	refresh()


func refresh() -> void:
	if tabs == null:
		return
	bar.tab_count = tabs.count()
	for i in tabs.count():
		var t := tabs.tab(i)
		bar.set_tab_title(i, t.title)
		bar.set_tab_tooltip(i, t.address)
	if tabs.current >= 0:
		bar.set_block_signals(true)
		bar.current_tab = tabs.current
		bar.set_block_signals(false)
