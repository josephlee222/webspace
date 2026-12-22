class_name B
extends RefCounted
## Layout helpers: screens build their trees with these instead of
## `VBoxContainer.new()` and friends, so gaps and padding always come from the
## spacing steps (UiTokens.STEPS: none, xxs, xs, sm, md, lg, xl, 2xl, 3xl, 4xl)
## and a view reads like its layout:
##
##     B.card(B.pad(&"xl", B.hbox(&"3xl", [left, right])))
##
## Every helper takes the children to add and returns the new node.

## A column. `gap` is a spacing step (&"xs", &"lg"...) or &"" for the
## default sm (8 dp).
static func vbox(gap := &"", children: Array = []) -> VBoxContainer:
	return add(spacing(VBoxContainer.new(), gap), children)


## A row; `gap` as in vbox().
static func hbox(gap := &"", children: Array = []) -> HBoxContainer:
	return add(spacing(HBoxContainer.new(), gap), children)


## Wrapping rows; `gap` as in vbox().
static func flow(gap := &"", children: Array = []) -> HFlowContainer:
	return add(spacing(HFlowContainer.new(), gap), children)


## A row that wraps when its children don't fit (WrapRow), shared like
## an hbox() while they do; `gap` as in vbox().
static func wrap_row(gap := &"", children: Array = []) -> WrapRow:
	return add(spacing(WrapRow.new(), gap), children)


## Sets the gap of a box (VBox, HBox, HFlow, WrapRow) or the padding of a
## MarginContainer to spacing step `step`, for boxes a class makes itself; &""
## is the theme's default. Returns `c`.
static func spacing(c: Control, step: StringName) -> Control:
	if step == &"":
		c.theme_type_variation = &""
		return c
	var kind := &"HBox"  # rows, WrapRow, and a BoxContainer that may turn
	if c is MarginContainer:
		kind = &"Pad"
	elif c is HFlowContainer:
		kind = &"HFlow"
	elif c is GridContainer:
		kind = &"Grid"
	elif c is VBoxContainer:
		kind = &"VBox"
	elif not (c is BoxContainer or c is WrapRow):
		push_error("B.spacing: %s is not a box, grid or MarginContainer" % c.get_class())
	c.theme_type_variation = UiTokens.step_type(step, kind)
	return c


## A grid of `columns` columns (theme separations).
static func grid(columns: int, children: Array = []) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	return add(g, children)


## Padding on all sides of one spacing step (&"lg").
static func pad(step: StringName, child: Control = null) -> MarginContainer:
	return add(spacing(MarginContainer.new(), step), [child] if child else [])


## A raised panel (theme variation &"Card", or `style`).
static func card(child: Control = null, style := &"Card") -> PanelContainer:
	return add(look(PanelContainer.new(), style), [child] if child else [])


## Gives a panel one of the theme's looks (&"Page", &"ChipCard"). A name the
## theme doesn't have is an error; set on the control it would just show the
## plain panel.
static func look(c: Control, variation: StringName) -> Control:
	if ThemeDB.get_project_theme().get_type_variation_base(variation) == &"":
		push_error("B.look: the theme has no variation %s (ThemeBuilder)" % variation)
	c.theme_type_variation = variation
	return c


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


## The dimmed backdrop behind a menu, dialog or sheet, past the safe area
## and in the palette's scrim colour (also after a theme change); `on_tap`
## runs on a click or tap on it, which goes no further.
static func scrim(on_tap := Callable()) -> ColorRect:
	var dim := ColorRect.new()
	dim.name = "Scrim"
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	var recolor := func() -> void: dim.color = Ui.color(&"scrim")
	recolor.call()
	dim.tree_entered.connect(recolor)
	Bind.on(dim, Ui.colors_changed, recolor)
	if on_tap.is_valid():
		dim.gui_input.connect(func(e: InputEvent) -> void:
			if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.is_pressed():
				dim.accept_event()
				on_tap.call())
	Ui.bleed(dim)
	return dim


## A text button, at least MIN_TOUCH tall, in a look and tone: looks filled,
## tonal, outline, plain (UiTokens.BUTTON_LOOKS) or a shape (chip, round_chip,
## dashed); tones neutral, accent or danger.
##
##     B.button("Open", &"filled", open, &"accent")    # the main action
##     B.button("Delete", &"plain", ask, &"danger")
static func button(text: String, look := &"filled", action := Callable(), tone := &"neutral", tip := "") -> Button:
	var b := Button.new()
	b.text = text
	look_of(b, look, tone)
	b.tooltip_text = tip
	height(b, UiTokens.MIN_TOUCH)
	if action.is_valid():
		b.pressed.connect(action)
	return b


## Gives button `b` a look and tone (UiTokens.button_type) and returns it.
static func look_of(b: Button, look: StringName, tone := &"neutral") -> Button:
	if b is IconButton:
		(b as IconButton).set_look(look, tone)
	else:
		b.theme_type_variation = UiTokens.button_type(look, tone)
	return b


## A group of rows under a small caption title ("Appearance", "Today"):
## settings groups, the site panel's parts. The title is a SectionHeader in the
## caption role, so a group can take a count line or an action
## (`box.get_child(0)`); it is translated; pass "" for none.
static func section(title: String, children: Array = []) -> VBoxContainer:
	var box := vbox(&"xs")
	if title != "":
		var head := SectionHeader.make(title, "", "", Callable(), &"caption")
		head.title_label.name = "SectionTitle"
		box.add_child(head)
	return add(box, children)


## Padding per side from spacing steps: `spec` is a step name (&"lg") or 1 to 4
## names in CSS order ([&"sm", &"lg"]); UiTokens.STEPS.
static func inset(child: Control, spec: Variant) -> Inset:
	return Inset.of(child, spec)


## Centres `child` in a column capped at a named width: &"page" 960, &"form"
## 680, &"narrow" 480 dp, with size-class gutters.
static func column(child: Control, width_name := &"page") -> ContentColumn:
	return ContentColumn.of(child, width_name)


## Places `c` inside its slot instead of filling it: `h` and `v` are &"start",
## &"center", &"end" or &"fill". Works in boxes, grids, Stack and the kit
## containers.
static func align(c: Control, h := &"center", v := &"center") -> Control:
	c.size_flags_horizontal = _align_flags(h, c.size_flags_horizontal)
	c.size_flags_vertical = _align_flags(v, c.size_flags_vertical)
	return c


static func _align_flags(where: StringName, old: int) -> int:
	var keep := old & Control.SIZE_EXPAND
	match where:
		&"start":
			return keep | Control.SIZE_SHRINK_BEGIN
		&"center":
			return keep | Control.SIZE_SHRINK_CENTER
		&"end":
			return keep | Control.SIZE_SHRINK_END
		&"fill":
			return keep | Control.SIZE_FILL
	push_error("B.align: %s is not start, center, end or fill" % where)
	return old


## Empty space that takes what is left in a row or column, pushing what follows
## to the far end.
static func spacer() -> Control:
	var c := Control.new()
	c.name = "Spacer"
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


## A fixed gap of one spacing step (UiTokens.STEPS), across and down, for the
## one place a box's own gap isn't right.
static func gap(step := &"md") -> Control:
	var c := Control.new()
	c.name = "Gap"
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not UiTokens.STEPS.has(step):
		push_error("B.gap: no spacing step %s (UiTokens.STEPS)" % step)
	return size(c, UiTokens.STEPS.get(step, 0), UiTokens.STEPS.get(step, 0))


## Children on top of each other (Stack).
static func stack(children: Array = []) -> Stack:
	return add(Stack.new(), children)


## Keeps `child` at width / height `ratio` (16.0 / 9.0 for a picture), as large
## as fits and centred.
static func aspect(child: Control, ratio: float) -> AspectRatioContainer:
	var a := AspectRatioContainer.new()
	a.ratio = ratio
	a.stretch_mode = AspectRatioContainer.STRETCH_FIT
	a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add(a, [child] if child else [])


## Two parts side by side when the split is wide enough, stacked when not
## (Split); `share` is the first part's share of the width.
static func split(first: Control, second: Control, share := 0.5) -> Split:
	return Split.of(first, second, share)


## One child per size class, the others hidden (SizeSwitch); a missing medium
## or expanded one falls back to the smaller one.
static func by_size(compact: Control, medium: Control = null, expanded: Control = null) -> SizeSwitch:
	return SizeSwitch.of(compact, medium, expanded)


## Takes the free width (and height with `both`).
static func expand(c: Control, both := false) -> Control:
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if both:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return c


## A minimum width in dp (a token or a screen's named constant) that follows
## the UI size, like height(), size() and icon() (Follow).
static func width(c: Control, dp: float) -> Control:
	Follow.size(c, dp, Follow.KEEP)
	return c


static func height(c: Control, dp: float) -> Control:
	Follow.size(c, Follow.KEEP, dp)
	return c


static func size(c: Control, w_dp: float, h_dp: float) -> Control:
	Follow.size(c, w_dp, h_dp)
	return c


## A Lucide icon at `dp` on a Button or a TextureRect; &"" for none.
static func icon(c: Control, icon_name: StringName, dp := 20.0) -> Control:
	Follow.icon(c, icon_name, dp)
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
