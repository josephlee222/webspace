class_name UiAudit
extends RefCounted
## Layout and accessibility checks for any screen (UI kit 2). The kit gallery
## runs them in CI at phone and desktop sizes, UI size 0.8 and 1.5, and every
## theme; tests run them on real screens. Each check returns one line per
## problem ("Settings/Body/Graphics/Option2: 40x48 dp, under 48").
##
##     var problems := UiAudit.all(screen)
##     assert_eq(problems, PackedStringArray())

## Controls a person can tap, type in or drag.
static func interactive(root: Node) -> Array[Control]:
	var out: Array[Control] = []
	_collect(root, out)
	return out


static func _collect(n: Node, out: Array[Control]) -> void:
	for c in n.get_children(true):
		if c is Control:
			var ctl := c as Control
			if not ctl.is_visible_in_tree() or ctl.has_meta(&"motion_lifted"):
				continue  # hidden, or a page on its way out (Motion.page)
			if _is_interactive(ctl):
				out.append(ctl)
		if c is Window or c is SubViewport:
			continue
		_collect(c, out)


static func _is_interactive(c: Control) -> bool:
	if c is BaseButton:
		return not (c as BaseButton).disabled
	if c is LineEdit or c is TextEdit or c is Slider:
		return c.mouse_filter != Control.MOUSE_FILTER_IGNORE
	if c is Card:
		return (c as Card).clickable
	return c is RoundButton


## Every check below that needs no picture (contrast() does).
static func all(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	out.append_array(touch_sizes(root))
	out.append_array(clipped_text(root))
	out.append_array(past_corners(root))
	out.append_array(names(root))
	out.append_array(focusable(root))
	return out


## Interactive controls smaller than Ui.MIN_TOUCH dp on either side.
static func touch_sizes(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	var min_side := Ui.dp(Ui.MIN_TOUCH) - 0.5
	for c in interactive(root):
		var s := Ui.touch_rect(c).size  # kit controls drawn small still hit at 48 dp
		if s.x < min_side or s.y < min_side:
			out.append("%s: %dx%d dp, under %d" % [_path(root, c), roundi(s.x / Ui.ui_scale), roundi(s.y / Ui.ui_scale), roundi(Ui.MIN_TOUCH)])
	return out


## Text cut off: a Label or Button whose text needs more width than it got
## (without an ellipsis or wrapping), or text and controls that run off an
## edge of the screen where nothing scrolls them back.
static func clipped_text(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	var screen := (root as Node).get_viewport().get_visible_rect() if root.is_inside_tree() else Rect2()
	_clipped(root, root, screen, out)
	return out


## `screen` is where a control may lie: it has no end along a way the
## control can be scrolled.
static func _clipped(root: Node, n: Node, screen: Rect2, out: PackedStringArray) -> void:
	for c in n.get_children():
		if c is Window or c is SubViewport or (c is CanvasLayer and not (c as CanvasLayer).visible) \
				or (c is CanvasItem and not (c as CanvasItem).visible):
			continue
		if not c is Control:
			_clipped(root, c, screen, out)  # the app's own nodes, canvas layers
			continue
		var ctl := c as Control
		if ctl.top_level:
			continue
		var needs := _text_width(ctl)
		if needs > ctl.size.x + 1.0:
			out.append("%s: text needs %d dp, has %d" % [_path(root, ctl), roundi(needs / Ui.ui_scale), roundi(ctl.size.x / Ui.ui_scale)])
		if screen.has_area() and ctl.size.x > 0.0 and (ctl is Label or ctl is BaseButton or ctl is LineEdit or ctl is Card):
			if not screen.grow(1.0).encloses(ctl.get_global_rect()):
				out.append("%s: off screen at %s" % [_path(root, ctl), ctl.get_global_rect()])
		_clipped(root, ctl, _reach(ctl, screen), out)


static func _reach(c: Control, screen: Rect2) -> Rect2:
	var far := 1e6
	if c is ListRow and (c as ListRow).is_swiped_open():  # slid aside on purpose
		return screen.grow(far)
	if c is ScrollContainer:
		var s := c as ScrollContainer
		var along := Vector2(
			far if s.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED else 0.0,
			far if s.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED else 0.0)
		return screen.grow_individual(along.x, along.y, along.x, along.y)
	return screen


## Text that sticks out of its panel's rounded corners: a pill is round by
## half its height, so one grown to several lines cuts off the first and last.
static func past_corners(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for l: Label in root.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text.strip_edges() == "":
			continue
		var p := l.get_parent()
		while p is Control and not p is PanelContainer:
			p = p.get_parent()
		if not p is PanelContainer:
			continue
		var box := (p as PanelContainer).get_theme_stylebox(&"panel") as StyleBoxFlat
		var area := (p as PanelContainer).get_global_rect()
		var ink := _ink_rect(l)
		if box == null or not box.draw_center or not area.encloses(ink):
			continue
		if not _in_rounded(area, box, ink):
			out.append("%s: text past the rounded corners of %s" % [_path(root, l), _path(root, p)])
	return out


## Where a Label's letters are: its lines, less the space over and under them.
static func _ink_rect(l: Label) -> Rect2:
	var font := l.get_theme_font(&"font")
	var font_size := l.get_theme_font_size(&"font_size")
	var wide := 0.0
	for line in l.text.split("\n"):
		wide = maxf(wide, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	wide = minf(wide, l.size.x)
	var high := minf(l.get_minimum_size().y, l.size.y)
	var r := Rect2(0.0, 0.0, wide, high)
	if l.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER:
		r.position.x = (l.size.x - wide) * 0.5
	elif l.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT:
		r.position.x = l.size.x - wide
	if l.vertical_alignment == VERTICAL_ALIGNMENT_CENTER:
		r.position.y = (l.size.y - high) * 0.5
	var spare := font.get_height(font_size) * 0.25
	return l.get_global_transform() * r.grow_individual(0.0, -spare, 0.0, -spare)


static func _in_rounded(area: Rect2, box: StyleBoxFlat, r: Rect2) -> bool:
	var half := minf(area.size.x, area.size.y) * 0.5
	for corner: Corner in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_RIGHT, CORNER_BOTTOM_LEFT]:
		var radius := minf(box.get_corner_radius(corner), half)
		var right := corner == CORNER_TOP_RIGHT or corner == CORNER_BOTTOM_RIGHT
		var low := corner == CORNER_BOTTOM_LEFT or corner == CORNER_BOTTOM_RIGHT
		var in_x := area.end.x - r.end.x if right else r.position.x - area.position.x
		var in_y := area.end.y - r.end.y if low else r.position.y - area.position.y
		if in_x < radius and in_y < radius and Vector2(radius - in_x, radius - in_y).length() > radius + 1.0:
			return false
	return true


## Width a Label's or Button's text needs on one line, or 0 when it may
## shrink (wraps, trims or clips on purpose).
static func _text_width(c: Control) -> float:
	var text := ""
	var font: Font
	var font_size := 0
	if c is Label:
		var l := c as Label
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF or l.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING or l.clip_text:
			return 0.0
		text = l.text
		font = l.get_theme_font(&"font")
		font_size = l.get_theme_font_size(&"font_size")
	elif c is Button:
		var b := c as Button
		if b.autowrap_mode != TextServer.AUTOWRAP_OFF:
			return 0.0
		# Clipped or trimmed text still counts (kit buttons never cut it),
		# unless it ends in "…" and the tooltip has it whole (browser tabs).
		if b.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING and b.tooltip_text.begins_with(b.text):
			return 0.0
		text = b.text
		font = b.get_theme_font(&"font")
		font_size = b.get_theme_font_size(&"font_size")
		if text == "":
			return 0.0
		var box := b.get_theme_stylebox(&"normal")
		var pad := box.get_margin(SIDE_LEFT) + box.get_margin(SIDE_RIGHT) if box else 0.0
		var text_w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		if b.icon and b.vertical_icon_alignment != VERTICAL_ALIGNMENT_CENTER:
			return maxf(text_w, b.icon.get_width()) + pad  # the icon over its name (IconButton.stacked)
		var icon_w := 0.0
		if b.icon:
			icon_w = b.icon.get_width() + b.get_theme_constant(&"h_separation")
		return text_w + pad + icon_w
	if text == "" or font == null:
		return 0.0
	var widest := 0.0
	for line in text.split("\n"):
		widest = maxf(widest, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	return widest


## Interactive controls a screen reader can't name: no text and no
## accessibility_name.
static func names(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for c in interactive(root):
		if str(c.accessibility_name) != "":
			continue
		if c is Button and (c as Button).text != "":
			continue
		if c is LineEdit and (c as LineEdit).placeholder_text != "":
			continue
		if c is Card and _card_text(c) != "":
			continue
		out.append("%s: no accessible name" % _path(root, c))
	return out


## Least contrast (WCAG 2.x) of text, and of an icon, with what is behind it.
const TEXT_CONTRAST := 4.5
const ICON_CONTRAST := 3.0
## contrast() looks at every this many pixels, each way.
const SAMPLE_STEP := 2


## Text and icons hard to read on what is really behind them: the theme's
## ink against the commonest colour of `picture` (the viewport as drawn,
## `root` in its top left) under the control. Skipped: what is disabled,
## faded, outlined, partly scrolled away or under something else.
static func contrast(root: Node, picture: Image) -> PackedStringArray:
	var out := PackedStringArray()
	var drawn: Array[Control] = []
	_in_draw_order(root, drawn)
	var canvas := root.get_viewport().get_visible_rect().size
	var scale := Vector2(picture.get_size()) / canvas
	for i in drawn.size():
		var c := drawn[i]
		var ink := _ink(c)
		if ink.a < 1.0 or _covered(drawn, i):
			continue
		var r := c.get_global_rect()
		if not _shown_part(c).encloses(r.grow(-1.0)):
			continue
		var behind := _commonest(picture, Rect2i(Rect2(r.position * scale, r.size * scale)))
		var got := UiTokens.contrast(ink, behind)
		var least := ICON_CONTRAST if _text_of(c) == "" else TEXT_CONTRAST
		if got < least - 0.05:
			out.append("%s: contrast %.1f, under %.1f (#%s on #%s)" % [
				_path(root, c), got, least, ink.to_html(false), behind.to_html(false)])
	return out


## Every shown Control, back to front.
static func _in_draw_order(n: Node, out: Array[Control]) -> void:
	var layers: Array[CanvasLayer] = []
	_draw_walk(n, out, layers)
	layers.sort_custom(func(a: CanvasLayer, b: CanvasLayer) -> bool: return a.layer < b.layer)
	for l in layers:
		_in_draw_order(l, out)


static func _draw_walk(n: Node, out: Array[Control], layers: Array[CanvasLayer]) -> void:
	for c in n.get_children(true):
		if c is Window or c is SubViewport:
			continue
		if c is CanvasLayer:
			if (c as CanvasLayer).visible:
				layers.append(c)
			continue
		if c is CanvasItem and not (c as CanvasItem).visible:
			continue
		if c is Control:
			out.append(c)
		_draw_walk(c, out, layers)


## The colour `c` draws its text (or its icon, without text) in; clear for
## what has neither, is disabled or is faded.
static func _ink(c: Control) -> Color:
	var none := Color(0, 0, 0, 0)
	var ink := none
	if c is Label:
		if (c as Label).text.strip_edges() == "" or c.get_theme_constant(&"outline_size") > 0:
			return none  # an outline carries text straight on the world
		ink = c.get_theme_color(&"font_color")
	elif c is LineEdit:
		var e := c as LineEdit
		if e.text == "":
			ink = e.get_theme_color(&"font_placeholder_color")
		else:
			ink = e.get_theme_color(&"font_color" if e.editable else &"font_uneditable_color")
	elif c is Button:
		var b := c as Button
		if b.disabled or (b.text == "" and b.icon == null):
			return none
		var state := "pressed_" if b.button_pressed else ("focus_" if b.has_focus() else "")
		ink = b.get_theme_color("font_%scolor" % state) if b.text != "" \
			else b.get_theme_color("icon_%scolor" % (state if state != "" else "normal_"))
	var n: Node = c
	while n is CanvasItem:
		var item := n as CanvasItem
		ink *= item.modulate * (item.self_modulate if n == c else Color.WHITE)
		n = n.get_parent()
	return ink


static func _text_of(c: Control) -> String:
	if c is LineEdit:
		return (c as LineEdit).text + (c as LineEdit).placeholder_text
	return (c as Label).text if c is Label else (c as Button).text


## True when something drawn later, not inside it, lies over control `i`.
static func _covered(drawn: Array[Control], i: int) -> bool:
	var c := drawn[i]
	var r := c.get_global_rect()
	for j in range(i + 1, drawn.size()):
		var over := drawn[j]
		if not over.get_global_rect().intersects(r) or c.is_ancestor_of(over):
			continue
		if over is ColorRect or over is TextureRect or over is Button or over is Card:
			return true
		if (over is PanelContainer or over is Panel) and not over.get_theme_stylebox(&"panel") is StyleBoxEmpty:
			return true
	return false


## The part of the screen `c` can show in, inside every clip around it.
static func _shown_part(c: Control) -> Rect2:
	var r := c.get_viewport().get_visible_rect()
	var n := c.get_parent()
	while n is CanvasItem:
		if n is Control and ((n as Control).clip_contents or n is ScrollContainer):
			r = r.intersection((n as Control).get_global_rect())
		n = n.get_parent()
	return r


static func _commonest(picture: Image, r: Rect2i) -> Color:
	r = r.intersection(Rect2i(Vector2i.ZERO, picture.get_size()))
	var count := {}
	var most := 0
	var best := Color.BLACK
	for y in range(r.position.y, r.end.y, SAMPLE_STEP):
		for x in range(r.position.x, r.end.x, SAMPLE_STEP):
			var c := picture.get_pixel(x, y)
			var k := c.to_rgba32()
			count[k] = count.get(k, 0) + 1
			if count[k] > most:
				most = count[k]
				best = c
	return best


static func _card_text(n: Node) -> String:
	for c in n.get_children():
		if c is Label and (c as Label).text != "":
			return (c as Label).text
		var t := _card_text(c)
		if t != "":
			return t
	return ""


## Interactive controls keys and gamepads can't reach.
static func focusable(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for c in interactive(root):
		if c.focus_mode != Control.FOCUS_ALL and not _in_tool_group(c):
			out.append("%s: keys and gamepads can't reach it" % _path(root, c))
	return out


## A ToolGroup's tools share one tab stop and the arrows reach the rest.
static func _in_tool_group(c: Control) -> bool:
	var g := c.get_parent().get_parent() if c.get_parent() else null
	return g is ToolGroup and (g as ToolGroup).reachable().any(
		func(b: IconButton) -> bool: return b.focus_mode == Control.FOCUS_ALL)


## Controls reachable from `start` by arrow keys / D-pad alone (focus
## neighbours in all four directions, breadth first). Each one takes focus
## in turn, so scroll containers that follow focus scroll as they would for
## a person; await it.
static func dpad_reach(start: Control) -> Array[Control]:
	var seen: Array[Control] = [start]
	var queue: Array[Control] = [start]
	var tree := start.get_tree()
	while not queue.is_empty():
		var c: Control = queue.pop_front()
		c.grab_focus()
		await tree.process_frame
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			var n := c.find_valid_focus_neighbor(side)
			if n and n not in seen:
				seen.append(n)
				queue.append(n)
	return seen


## Interactive controls in `root` that arrows / D-pad can't reach from its
## first focusable control (await it).
static func unreachable(root: Node) -> PackedStringArray:
	var out := PackedStringArray()
	var first := UiStack.first_focusable(root)
	if first == null:
		return out
	var reach: Array[Control] = await dpad_reach(first)
	for c in interactive(root):
		if c.focus_mode == Control.FOCUS_ALL and c not in reach:
			out.append("%s: not reachable with arrows / D-pad" % _path(root, c))
	return out


static func _path(root: Node, c: Node) -> String:
	return str(root.get_path_to(c)) if root.is_ancestor_of(c) else str(c.get_path())
