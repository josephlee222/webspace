class_name CreatorTopBar
extends PanelContainer
## The editor's top bar (mockups "Main" and "PhoneEditor"): Back, the space's
## title (tap to rename) and whether it is saved, Undo, Redo, the triangle
## budget (tap for the problems) and Walk here. On a phone the title shrinks,
## the saved line goes and Walk here is an icon. Test on server and Publish
## (accent); a phone shows Publish as an icon and tests from its sheet. What
## a phone held upright has no room for is behind More.

signal back_pressed
signal rename_pressed
signal undo_pressed
signal redo_pressed
signal budget_pressed
signal walk_pressed
signal test_pressed
signal publish_pressed

const HEIGHT_DP := 56.0
const BUDGET_BAR_DP := 4.0
const BUDGET_WIDTH_DP := 168.0
## The title gets at least this much, or all it needs, before Undo, Redo,
## the budget and Walk here take their places in the bar.
const MOST_TITLE_DP := 120.0
const PENCIL_DP := 16.0

var back: IconButton
var title_button: Button
var saved_label: Label
var undo: IconButton
var redo: IconButton
var budget: Card
var budget_label: Label
var budget_icon: IconImage
var budget_bar: LinearProgress
var walk: IconButton
var test: IconButton
var publish: IconButton
## The parts a narrow phone has no room for (Rename, Undo, Redo, Walk here,
## the budget), with a dot while there are problems to fix among them.
var more: IconButton
var more_dot: Badge
var more_menu: Menu
## How many people ask to remix the space: the answers are in Publish.
var asks: Badge
var row: HBoxContainer
var title_box: HBoxContainer
## Pads the row clear of the notch and status bar: the bar itself reaches
## the screen's top and side edges (CreatorLayout.place_bars).
var edge: EdgeInset
var _compact := false
var _budget_text := ""
var _problems := 0


func _init() -> void:
	name = "TopBar"
	B.look(self, &"Page")
	back = B.named(IconButton.make(&"chevron-left", tr("Back to my spaces"), func() -> void: back_pressed.emit()), "Back")
	title_button = B.named(B.data(B.button("", &"plain", func() -> void: rename_pressed.emit(), &"neutral",
		tr("Rename"))), "Title") as Button
	title_button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_button.clip_text = true
	saved_label = B.named(Text.caption(""), "Saved") as Label
	undo = B.named(IconButton.make(&"undo-2", B.shortcut_tip(tr("Undo"), "Ctrl+Z"), func() -> void: undo_pressed.emit()),
		"Undo")
	redo = B.named(IconButton.make(&"redo-2", B.shortcut_tip(tr("Redo"), "Ctrl+Y"), func() -> void: redo_pressed.emit()),
		"Redo")
	_build_budget()
	walk = B.named(IconButton.make(&"footprints", tr("Walk here"), func() -> void: walk_pressed.emit(), tr("Walk here")),
		"Walk")
	walk.set_look(&"outline")
	test = B.named(IconButton.make(&"flask-conical", tr("Test on server"), func() -> void: test_pressed.emit(),
		tr("Test")), "Test")
	test.set_look(&"outline")
	publish = B.named(IconButton.make(&"upload", tr("Publish"), func() -> void: publish_pressed.emit(), tr("Publish")),
		"Publish")
	publish.set_look(&"filled", &"accent")
	asks = Badge.attach(publish)
	asks.noun = tr("ask to remix")
	title_box = B.expand(B.hbox(&"", [title_button, saved_label])) as HBoxContainer
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	more = B.named(IconButton.make(&"ellipsis", tr("More"), _open_more), "More")
	more_dot = Badge.attach(more)
	row = B.hbox(&"", [back, title_box, undo, redo, budget, walk, test, more, publish])
	var inner := B.inset(row, [&"sm", &"xs"])
	B.height(inner, HEIGHT_DP)
	edge = EdgeInset.wrap(inner, EdgeInset.LEFT | EdgeInset.TOP | EdgeInset.RIGHT)
	add_child(edge)
	row.resized.connect(_fit)


func _build_budget() -> void:
	budget_label = B.data(Text.body("")) as Label
	budget_icon = IconImage.of(&"circle-check", 18, &"good")
	budget_bar = LinearProgress.new()
	B.height(budget_bar, BUDGET_BAR_DP)
	var words := B.hbox(&"xs", [B.expand(budget_label), budget_icon])
	budget = B.named(Card.new(), "Budget") as Card
	B.look(budget, &"ChipCard")
	budget.add_child(B.vbox(&"xxs", [words, budget_bar]))
	budget.pressed.connect(func() -> void: budget_pressed.emit())
	for c: Control in [words, budget_label, budget_icon, budget_bar]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Phone (compact) or desktop shape.
func arrange(compact: bool) -> void:
	_compact = compact
	saved_label.visible = not compact
	walk.label_shown = not compact
	test.visible = not compact  # a phone tests from the Publish sheet: the bar has no room
	publish.label_shown = not compact
	budget.custom_minimum_size.x = 0.0 if compact else Ui.dp(BUDGET_WIDTH_DP)
	# A phone held upright has 360-400 dp for seven buttons: the touch
	# targets stay, the gaps between them go.
	B.spacing(row, &"xxs" if compact else &"")
	_fit()


## What a phone's bar has no room for goes behind More, least needed first,
## until the title fits.
func _fit() -> void:
	var spare: Array[Control] = [walk, redo, undo, budget]
	for c in spare:
		c.visible = true
	more.visible = false
	B.icon(title_button, &"pencil", PENCIL_DP)
	var wanted := minf(_natural_title(), Ui.dp(MOST_TITLE_DP))
	if _room() < wanted:
		more.visible = true
		B.icon(title_button, &"", PENCIL_DP)  # Rename is in More too
		wanted = minf(_natural_title(), Ui.dp(MOST_TITLE_DP))
		for c in spare:
			if _room() >= wanted:
				break
			c.visible = false
	title_button.custom_minimum_size.x = clampf(_room(), 0.0, _natural_title())
	more_dot.dot = more.visible and not budget.visible and _problems > 0


## The title button's width with all its words. (It trims with an ellipsis
## in less: a clipped button alone would shrink to nothing.)
func _natural_title() -> float:
	title_button.clip_text = false
	title_button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	title_button.custom_minimum_size.x = 0.0
	var natural := title_button.get_minimum_size().x
	title_button.clip_text = true
	title_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return natural


## What the row's other parts leave for the title.
func _room() -> float:
	var gap := float(row.get_theme_constant(&"separation"))
	# From the screen's width (the bar reaches past the safe area by the
	# edge insets), not the row's: a title too wide would widen the bar and
	# so seem to fit.
	var room := get_parent_area_size().x + edge.insets.x + edge.insets.z - (size.x - row.size.x) + gap
	for c: Control in row.get_children():
		if c.visible:
			room -= gap + (0.0 if c == title_box else c.get_combined_minimum_size().x)
	if saved_label.visible:
		room -= saved_label.get_combined_minimum_size().x + float(title_box.get_theme_constant(&"separation"))
	return room


## The parts _fit() hid, as a menu.
func _open_more() -> void:
	var items := [{id = &"rename", text = "Rename", icon = &"pencil"}]
	if not undo.visible:
		items.append({id = &"undo", text = "Undo", icon = &"undo-2", disabled = undo.disabled})
	if not redo.visible:
		items.append({id = &"redo", text = "Redo", icon = &"redo-2", disabled = redo.disabled})
	if not walk.visible:
		items.append({id = &"walk", text = "Walk here", icon = &"footprints", disabled = walk.disabled})
	if not budget.visible:
		items.append({id = &"budget", text = _budget_text, icon = budget_icon.icon_name})
	more_menu = Menu.make(items, title_button.text)
	more_menu.picked.connect(func(id: StringName) -> void:
		var by_id := {&"rename": rename_pressed, &"undo": undo_pressed, &"redo": redo_pressed, &"walk": walk_pressed,
			&"budget": budget_pressed}
		(by_id[id] as Signal).emit())
	more_menu.open_at(more)


func show_state(m: CreatorModel) -> void:
	var changed := false
	if title_button.text != m.project.title or saved_label.text != CreatorHints.saved_text(m):
		title_button.text = m.project.title
		title_button.tooltip_text = "%s · %s" % [m.project.title, tr("Rename")]
		saved_label.text = CreatorHints.saved_text(m)
		changed = true
	undo.disabled = not m.tools.can_undo()
	redo.disabled = not m.tools.can_redo()
	walk.disabled = not m.is_ready()
	var busy := m.publisher != null and m.publisher.busy()
	test.disabled = not m.is_ready() or busy
	publish.disabled = not m.is_ready() or busy
	asks.count = m.publisher.remix.asks().size() if m.publisher else 0
	_budget_text = CreatorHints.budget_text(m, false)
	budget_label.text = CreatorHints.budget_text(m, _compact)
	var used := CreatorHints.budget_used(m)
	budget_bar.max_value = 1.0
	budget_bar.value = minf(used, 1.0)
	var problem := CreatorChecks.blocks(m.project.problems)
	var tone := &"danger" if problem else (&"warn" if not m.project.problems.is_empty() else &"good")
	budget_icon.icon_name = &"circle-alert" if not m.project.problems.is_empty() else &"circle-check"
	budget_icon.tone = tone
	# The bar is about triangles only; the icon is about everything.
	budget_bar.color = Ui.tone(CreatorChecks.budget_tone(m.project.problems), &"fill")
	budget.tooltip_text = tr("%d problems to fix") % m.project.problems.size() if not m.project.problems.is_empty() \
		else tr("Triangles used of this space's budget")
	changed = changed or _problems != m.project.problems.size()
	_problems = m.project.problems.size()
	if changed:
		_fit()
