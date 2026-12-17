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
##
## With `closable` (browser tabs) each tab has a close button, a middle
## click or Delete on a focused tab closes it too, and `max_tab_dp` caps the tab width: long titles end
## in "…" and show in full as the tooltip. The row only asks to close
## (`tab_close_requested`); the owner calls remove_tab().
##
## set_tab_lead() puts a status in front of a tab's title (v0.2 M7-A): a
## coloured dot (the space's colour, unread) or a spinner while it loads.

signal tab_changed(index: int)
signal tab_close_requested(index: int)

const INDICATOR_DP := 3.0
## The line under the row.
const RULE_DP := 1.0
## The lead slot's size, and the dot's diameter, in dp.
const LEAD_DP := 16.0
const DOT_DP := 8.0

var buttons: Array[Button] = []
var _scroll: ScrollContainer
var _row: HBoxContainer
var _group := ButtonGroup.new()
var _icons: Array[StringName] = []
var _leads: Array[Dictionary] = []  # per tab: {kind, color}
## Close buttons on every tab (browser tabs).
var closable := false:
	set(v):
		closable = v
		for b in buttons:
			_set_close_button(b)
		_refresh()
## Tab titles are data (page titles), shown as they are rather than
## translated (B.data); labels such as section names are translated.
var data_titles := false:
	set(v):
		data_titles = v
		for b in buttons:
			_set_translation(b)
## The thin line under the row. Off when the owner draws one across a
## wider band (the browser tab strip, so it reaches past the + button).
var show_rule := true:
	set(v):
		show_rule = v
		queue_redraw()
## Widest a tab may grow, in dp; 0 = no cap (tabs share the width).
var max_tab_dp := 0.0:
	set(v):
		max_tab_dp = v
		_refresh()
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
	_row.sort_children.connect(_on_row_sorted)  # tabs laid out late (a hidden panel)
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
	_set_translation(b)
	b.focus_entered.connect(func() -> void: _scroll.ensure_control_visible(b))
	b.accessibility_name = text if text != "" else tip
	b.pressed.connect(func() -> void:
		Haptics.tap()
		_place_bar(true)
		_scroll.ensure_control_visible(b)
		tab_changed.emit(buttons.find(b)))
	b.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if closable and mb and mb.button_index == MOUSE_BUTTON_MIDDLE and mb.pressed:
			b.accept_event()
			tab_close_requested.emit(buttons.find(b))
		elif closable and e is InputEventKey and e.is_pressed() and (e as InputEventKey).keycode == KEY_DELETE:
			b.accept_event()  # Delete on a focused tab closes it
			tab_close_requested.emit(buttons.find(b)))
	_row.add_child(b)
	buttons.append(b)
	_icons.append(StringName(icon_name))
	_leads.append({})
	_set_close_button(b)
	if buttons.size() == 1:
		b.button_pressed = true
	_refresh()
	return b


## Changes a tab's text and tooltip in place. Capped tabs (max_tab_dp)
## put the whole text first in the tooltip, since it may end in "…".
func set_tab(i: int, text: String, tip := "") -> void:
	var b := buttons[i]
	b.text = text
	b.tooltip_text = tip
	if max_tab_dp > 0.0 and text != "" and not tip.begins_with(text):
		b.tooltip_text = text + ("\n" + tip if tip != "" else "")
	b.accessibility_name = text if text != "" else tip
	var close := b.get_node_or_null(^"Close") as IconButton
	if close:
		close.tooltip_text = tr("Close %s") % text if text != "" else tr("Close tab")
		close.accessibility_name = close.tooltip_text
	_refresh()
	_place_bar.call_deferred(false)


## Removes a tab. The chosen tab stays chosen when it is another one; when
## it is this one, the next tab (or the previous, at the end) is chosen,
## without emitting tab_changed (the owner decides what is shown).
func remove_tab(i: int) -> void:
	if i < 0 or i >= buttons.size():
		return
	var was := current
	var b := buttons[i]
	buttons.remove_at(i)
	_icons.remove_at(i)
	_leads.remove_at(i)
	_row.remove_child(b)
	b.queue_free()
	for k in range(i, buttons.size()):
		buttons[k].name = "Tab%d" % k
	if buttons.size() > 0 and was == i:
		set_block_signals(true)
		current = mini(i, buttons.size() - 1)
		set_block_signals(false)
	_place_bar.call_deferred(false)


## Makes the row hold `count` tabs, adding or removing at the end; the
## owner then names them with set_tab(). Used by lists that mirror a model.
func set_tab_count(count: int) -> void:
	while buttons.size() > count:
		remove_tab(buttons.size() - 1)
	while buttons.size() < count:
		add_tab("")


func _set_translation(b: Button) -> void:
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED if data_titles else Node.AUTO_TRANSLATE_MODE_INHERIT


func _set_close_button(b: Button) -> void:
	var close := b.get_node_or_null(^"Close") as IconButton
	if closable and close == null:
		close = IconButton.make(&"x", "Close tab")
		close.name = "Close"
		close.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_ALWAYS  # also under a data title
		close.icon_size = 16.0
		close.focus_mode = Control.FOCUS_ALL  # Right from a tab reaches its close button
		close.pressed.connect(func() -> void: tab_close_requested.emit(buttons.find(b)))
		b.add_child(close)
	elif not closable and close:
		close.queue_free()


## A status before tab `i`'s title: &"dot" (in `color`, or the accent),
## &"loading" (a spinner) or &"" for none. It takes the icon's place.
func set_tab_lead(i: int, kind: StringName, color := Color(0, 0, 0, 0)) -> void:
	if i < 0 or i >= buttons.size():
		return
	_leads[i] = {} if kind == &"" else {kind = kind, color = color}
	var b := buttons[i]
	var old := b.get_node_or_null(^"Lead")
	if old and (kind == &"" or old.get_meta(&"kind", &"") != kind):
		b.remove_child(old)
		old.queue_free()
		old = null
	if kind != &"" and old == null:
		var lead: Control
		if kind == &"loading":
			var sp := Spinner.new()
			sp.size_dp = LEAD_DP
			lead = sp
		else:
			lead = Control.new()
			lead.draw.connect(_draw_dot.bind(lead))
		lead.name = "Lead"
		lead.set_meta(&"kind", kind)
		lead.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(lead)
	var now := b.get_node_or_null(^"Lead") as Control
	if now:
		now.queue_redraw()
	_refresh()


## The lead kind of tab `i` (&"" for none).
func tab_lead(i: int) -> StringName:
	return _leads[i].get("kind", &"") if i >= 0 and i < _leads.size() else &""


func _draw_dot(lead: Control) -> void:
	var i := buttons.find(lead.get_parent())
	if i < 0:
		return
	var c: Color = _leads[i].get("color", Color(0, 0, 0, 0))
	lead.draw_circle(lead.size * 0.5, Ui.dp(DOT_DP) * 0.5, c if c.a > 0.0 else Ui.color(&"accent"), true, -1.0, true)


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


func _on_row_sorted() -> void:
	if _tween == null or not _tween.is_running():
		_place_bar(false)


func _set_bar_x(v: float) -> void:
	_bar_x = v
	_row.queue_redraw()


func _set_bar_w(v: float) -> void:
	_bar_w = v
	_row.queue_redraw()


## The line under the whole row.
func _draw() -> void:
	if show_rule:
		draw_rect(Rect2(0, size.y - Ui.dp(RULE_DP), size.x, Ui.dp(RULE_DP)), Ui.color(&"border"))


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
	var touch := Ui.dp(Ui.MIN_TOUCH)
	for i in buttons.size():
		var b := buttons[i]
		b.custom_minimum_size = Vector2(touch, touch)
		var lead := b.get_node_or_null(^"Lead") as Control
		if lead:
			b.icon = Ui.blank_icon(LEAD_DP)  # room for the lead, drawn over it
		else:
			b.icon = Ui.icon(_icons[i], 18) if _icons[i] != &"" else null
		b.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if b.text != "" else HORIZONTAL_ALIGNMENT_CENTER
		if max_tab_dp > 0.0:
			# Fixed width, title cut with "…" (the tooltip has it whole).
			b.size_flags_horizontal = Control.SIZE_FILL
			b.clip_text = true
			b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			b.custom_minimum_size.x = Ui.dp(max_tab_dp)
			if not b.tooltip_text.begins_with(b.text):
				b.tooltip_text = b.text + ("\n" + b.tooltip_text if b.tooltip_text != "" else "")
		else:
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.clip_text = false
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT if closable else HORIZONTAL_ALIGNMENT_CENTER
		var close := b.get_node_or_null(^"Close") as IconButton
		for state in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus", &"disabled"]:
			b.remove_theme_stylebox_override(state)
		if lead:
			# Where the icon goes: the style's left margin, centred.
			var left := b.get_theme_stylebox(&"normal").get_margin(SIDE_LEFT) if b.has_theme_stylebox(&"normal") else 0.0
			var side := Ui.dp(LEAD_DP)
			lead.set_anchors_preset(Control.PRESET_CENTER_LEFT)
			lead.offset_left = left
			lead.offset_right = left + side
			lead.offset_top = -side * 0.5
			lead.offset_bottom = side * 0.5
		if close:
			close.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
			close.offset_left = -touch
			close.offset_right = 0
			# Keep the title clear of the close button.
			for state in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus", &"disabled"]:
				if b.has_theme_stylebox(state):
					var box := b.get_theme_stylebox(state).duplicate() as StyleBox
					box.content_margin_right = maxf(box.content_margin_right, 0.0) + touch - Ui.dp(UiTokens.SPACE_SM)
					b.add_theme_stylebox_override(state, box)
	queue_redraw()
	_row.queue_redraw()
