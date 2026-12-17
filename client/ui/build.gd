class_name B
extends RefCounted
## Layout helpers (UI structure plan, S1): screens build their trees with
## these instead of `VBoxContainer.new()` and friends, so gaps and padding
## always come from the theme variations (ThemeBuilder.GAPS and PADS) and a
## view reads like its layout:
##
##     B.card(B.pad(&"Pad20", B.hbox(&"Wide", [left, right])))
##
## Every helper takes the children to add and returns the new node.

## A column. `gap` is a ThemeBuilder.GAPS name (&"Tight", &"Snug", ...) or
## &"" for the default 8 dp.
static func vbox(gap := &"", children: Array = []) -> VBoxContainer:
	var box := VBoxContainer.new()
	if gap != &"":
		box.theme_type_variation = StringName(String(gap) + "VBox")
	return add(box, children)


## A row; `gap` as in vbox().
static func hbox(gap := &"", children: Array = []) -> HBoxContainer:
	var box := HBoxContainer.new()
	if gap != &"":
		box.theme_type_variation = StringName(String(gap) + "HBox")
	return add(box, children)


## Wrapping rows; `gap` as in vbox().
static func flow(gap := &"", children: Array = []) -> HFlowContainer:
	var box := HFlowContainer.new()
	if gap != &"":
		box.theme_type_variation = StringName(String(gap) + "HFlow")
	return add(box, children)


## A grid of `columns` columns (theme separations).
static func grid(columns: int, children: Array = []) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	return add(g, children)


## Padding on all sides: `pad` is a ThemeBuilder.PADS name (&"Pad16").
static func pad(pad_name: StringName, child: Control = null) -> MarginContainer:
	var m := MarginContainer.new()
	m.theme_type_variation = pad_name
	return add(m, [child] if child else [])


## A raised panel (theme variation &"Card", or `style`).
static func card(child: Control = null, style := &"Card") -> PanelContainer:
	var p := PanelContainer.new()
	p.theme_type_variation = style
	return add(p, [child] if child else [])


## Centres `child` in the whole parent; clicks go through the empty space.
static func center(child: Control = null) -> CenterContainer:
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add(c, [child] if child else [])


## Vertical scrolling that fills the space left in a column.
static func scroll(child: Control = null) -> ScrollContainer:
	var s := ScrollContainer.new()
	s.follow_focus = true
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if child:
		child.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return add(s, [child] if child else [])


## The dimmed backdrop behind a menu or dialog, past the safe area;
## `on_tap` runs on a click or tap on it.
static func scrim(on_tap := Callable()) -> ColorRect:
	var dim := ColorRect.new()
	dim.name = "Scrim"
	dim.color = Ui.color(&"scrim")
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	if on_tap.is_valid():
		dim.gui_input.connect(func(e: InputEvent) -> void:
			if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
				on_tap.call())
	Ui.bleed(dim)
	return dim


## A text button with a theme variation (&"TextButton", &"FlatDangerButton"...),
## at least MIN_TOUCH tall.
static func button(text: String, style: StringName, action := Callable(), tip := "") -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = style
	b.tooltip_text = tip
	b.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH)
	if action.is_valid():
		b.pressed.connect(action)
	return b


## A group of rows under a small caption title ("Appearance", "Today"):
## settings groups, the site panel's parts (v0.2 M7-A). The title is
## translated; pass "" for none.
static func section(title: String, children: Array = []) -> VBoxContainer:
	var box := vbox(&"Snug")
	if title != "":
		var head := Text.caption(title)
		head.name = "SectionTitle"
		box.add_child(head)
	return add(box, children)


## Takes the free width (and height with `both`).
static func expand(c: Control, both := false) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if both:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


## A minimum width in dp (a token or a screen's named constant).
static func width(c: Control, dp: float) -> Control:
	c.custom_minimum_size.x = Ui.dp(dp)
	return c


## A tooltip with its shortcut, "Close (Esc)": the text translated, the
## keys as they are. Touch screens show only the text (the kit cuts the
## tooltip at " ("). App shortcuts come from Commands.tooltip().
static func shortcut_tip(text: String, keys: String) -> String:
	return "%s (%s)" % [TranslationServer.translate(text), keys]


## Shows its text as is (data, or text the code already translated) rather
## than translating it when drawn. Marks `c` as showing data (a space's title, an address, a person's
## name, typed text, key names) and returns it: Godot translates the text of every
## other Control when it draws it, and a catalogue must never "translate" a
## space called Settings (docs/ui.md, Text and translation).
static func data(c: Control) -> Control:
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return c


## Names `c` (tests and UiAudit find nodes by name) and returns it.
static func named(c: Node, node_name: String) -> Node:
	c.name = node_name
	return c


## Adds `children` (nulls skipped) to `parent` and returns it.
static func add(parent: Node, children: Array) -> Node:
	for c: Node in children:
		if c:
			parent.add_child(c)
	return parent
