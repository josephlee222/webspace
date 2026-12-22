class_name CreatorTopBar
extends PanelContainer
## The editor's top bar (0.4.0 M23-B, mockups "Main" and "PhoneEditor"):
## Back, the space's title (tap to rename) and whether it is saved, Undo,
## Redo, the triangle budget (tap for the problems) and Walk here. On a
## phone the title shrinks, the saved line goes and Walk here is an icon.
## M23-D: Test on server and Publish (accent); a phone shows Publish as an
## icon and tests from its sheet.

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
var row: HBoxContainer
var title_box: HBoxContainer
## Pads the row clear of the notch and status bar: the bar itself reaches
## the screen's top and side edges (CreatorLayout.place_bars).
var edge: EdgeInset
var _compact := false


func _init() -> void:
	name = "TopBar"
	theme_type_variation = &"Page"
	back = B.named(IconButton.make(&"chevron-left", tr("Back to my spaces"), func() -> void: back_pressed.emit()), "Back")
	title_button = B.named(B.data(B.button("", &"plain", func() -> void: rename_pressed.emit(), &"neutral",
		tr("Rename"))), "Title") as Button
	title_button.icon = Ui.icon(&"pencil", 16)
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
	title_box = B.expand(B.hbox(&"", [title_button, saved_label])) as HBoxContainer
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row = B.hbox(&"", [back, title_box, undo, redo, budget, walk, test, publish])
	var inner := B.inset(row, [&"sm", &"none"])
	inner.custom_minimum_size.y = Ui.dp(HEIGHT_DP)
	edge = EdgeInset.wrap(inner, EdgeInset.LEFT | EdgeInset.TOP | EdgeInset.RIGHT)
	add_child(edge)
	row.resized.connect(_fit_title)


func _build_budget() -> void:
	budget_label = B.data(Text.body("")) as Label
	budget_icon = IconImage.of(&"circle-check", 18, &"good")
	budget_bar = LinearProgress.new()
	budget_bar.custom_minimum_size.y = Ui.dp(BUDGET_BAR_DP)
	var words := B.hbox(&"xs", [B.expand(budget_label), budget_icon])
	budget = B.named(Card.new(), "Budget") as Card
	budget.theme_type_variation = &"ChipCard"
	budget.add_child(B.vbox(&"xxs", [words, budget_bar]))
	budget.pressed.connect(func() -> void: budget_pressed.emit())
	for c: Control in [words, budget_label, budget_icon, budget_bar]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE


## Phone (compact) or desktop shape.
func arrange(compact: bool) -> void:
	_compact = compact
	saved_label.visible = not compact
	walk.text = "" if compact else tr("Walk here")
	test.visible = not compact  # a phone tests from the Publish sheet: the bar has no room
	test.text = tr("Test")
	publish.text = "" if compact else tr("Publish")
	budget.custom_minimum_size.x = 0.0 if compact else Ui.dp(BUDGET_WIDTH_DP)
	# A phone held upright has 360-400 dp for seven buttons: the touch
	# targets stay, the gaps between them go.
	B.spacing(row, &"xxs" if compact else &"")
	_fit_title()


## The title takes its whole width when the row has room, else what is left
## (it trims with an ellipsis): a clipped button alone would shrink to its
## pencil.
func _fit_title() -> void:
	title_button.clip_text = false
	title_button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	title_button.custom_minimum_size.x = 0.0
	var natural := title_button.get_minimum_size().x
	title_button.clip_text = true
	title_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var gap := float(row.get_theme_constant(&"separation"))
	# From the screen's width (the bar reaches past the safe area by the
	# edge insets), not the row's: a title too wide would widen the bar and
	# so seem to fit.
	var width := get_parent_area_size().x + edge.insets.x + edge.insets.z
	var room := width - (size.x - row.size.x) - gap * (row.get_child_count() - 1)
	for c: Control in row.get_children():
		if c != title_box and c.visible:
			room -= c.get_combined_minimum_size().x
	if saved_label.visible:
		room -= saved_label.get_combined_minimum_size().x + float(title_box.get_theme_constant(&"separation"))
	title_button.custom_minimum_size.x = clampf(room, 0.0, natural)


func show_state(m: CreatorModel) -> void:
	if title_button.text != m.project.title or saved_label.text != CreatorHints.saved_text(m):
		title_button.text = m.project.title
		saved_label.text = CreatorHints.saved_text(m)
		_fit_title()
	undo.disabled = not m.tools.can_undo()
	redo.disabled = not m.tools.can_redo()
	walk.disabled = not m.is_ready()
	var busy := m.publisher != null and m.publisher.busy()
	test.disabled = not m.is_ready() or busy
	publish.disabled = not m.is_ready() or busy
	budget_label.text = CreatorHints.budget_text(m, _compact)
	var used := CreatorHints.budget_used(m)
	budget_bar.max_value = 1.0
	budget_bar.value = minf(used, 1.0)
	var problem := CreatorChecks.blocks(m.project.problems)
	var tone := &"danger" if problem else (&"warn" if not m.project.problems.is_empty() else &"good")
	budget_icon.icon_name = &"circle-alert" if not m.project.problems.is_empty() else &"circle-check"
	budget_icon.tone = tone
	budget_bar.color = Ui.tone(tone, &"fill")
	budget.tooltip_text = tr("%d problems to fix") % m.project.problems.size() if not m.project.problems.is_empty() \
		else tr("Triangles used of this space's budget")
