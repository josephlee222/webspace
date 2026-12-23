class_name CreatorScreen
extends Screen
## The space editor (docs/creating.md, mockups "Main" and "PhoneEditor"): the
## top bar (CreatorTopBar), the tool rail on the left (CreatorRail), the tool's
## options over the world (CreatorToolBar for blocks and paint,
## CreatorActionBar for select, pieces, stamps and game), the grid height on
## the right, the colours along the bottom (PaletteBar; the Game tool has what
## the game needs next there, CreatorGamePill) and the inspectors
## (CreatorInspectors): docked on the right on desktop, in a sheet on a phone.
## The Pieces and Stamps sheets and the dialogs are CreatorDialogs'. The rest
## of the screen is the world, drawn by AppCreator's CreatorStage behind it.
##
## Pointer: BuildGestures sorts touches and the left button into tap, turn,
## pinch, pan and draw. On desktop the right button erases on a click and
## turns on a drag, the middle button pans, the wheel zooms towards the
## pointer and Alt+click takes a colour. Keys: CreatorKeys.
##
## Args: project (the CreatorProjects id).

const MARGIN_DP := 12.0
const GAP_DP := 8.0
const PANEL_DP := 320.0
const SLOP_DP := 10.0
const PLANE_BUTTON_DP := 40.0
## The right stick turns this many dp-pixels a second.
const STICK_TURN_DP := 360.0

var top_bar: CreatorTopBar
var rail: CreatorRail
var tool_bar: CreatorToolBar
var action_bar: CreatorActionBar
var palette: PaletteBar
var panel: PanelContainer
var inspector: CreatorInspector
var piece_inspector: CreatorPieceInspector
var inspectors: CreatorInspectors
var game_pill: CreatorGamePill
var game_labels := CreatorGameLabels.new()
var inspector_sheet: Sheet
var problems: CreatorProblems
var plane_box: PanelContainer
var plane_label: Label
var hint: Label
var box_pill: PanelContainer
var box_label: Label
var status: EmptyState
var gestures := BuildGestures.new()
var dialogs: CreatorDialogs
var publishing: CreatorPublishDialogs
var pointer: CreatorPointer
var _compact := false
var _panel_open := true
var _fitted := []  # what the palette was last fitted to (CreatorLayout.fit_palette)
var _piece := ""
var _sheets: Array[Sheet] = []  # every sheet it opens


func make_model() -> ScreenModel:
	return CreatorModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func() -> void: (model as CreatorModel).tools.pointer_left())
	focus_mode = Control.FOCUS_NONE
	var m: CreatorModel = model
	dialogs = CreatorDialogs.new(m)
	top_bar = CreatorTopBar.new()
	top_bar.back_pressed.connect(func() -> void: Router.back())
	top_bar.rename_pressed.connect(dialogs.rename)
	top_bar.undo_pressed.connect(m.tools.undo)
	top_bar.redo_pressed.connect(m.tools.redo)
	top_bar.budget_pressed.connect(_open_problems)
	top_bar.walk_pressed.connect(m.walk_here)
	publishing = CreatorPublishDialogs.new(m, _open_problems)
	publishing.connect_bar(top_bar, func() -> bool: return _compact)
	rail = CreatorRail.new()
	rail.tool_picked.connect(m.tools.set_tool)
	rail.layers_pressed.connect(_toggle_inspector)
	rail.pieces_pressed.connect(func() -> void: dialogs.tool_sheet(CreatorTools.Tool.PIECES, _compact))
	rail.game_pressed.connect(_open_game)
	rail.stamps_pressed.connect(func() -> void: dialogs.tool_sheet(CreatorTools.Tool.STAMPS, _compact))
	tool_bar = CreatorToolBar.new()
	tool_bar.shape_picked.connect(m.tools.set_shape)
	tool_bar.paint_picked.connect(m.tools.set_paint)
	tool_bar.erase_pressed.connect(m.tools.toggle_erase)
	tool_bar.mirror_pressed.connect(m.tools.cycle_mirror)
	tool_bar.pick_pressed.connect(m.tools.toggle_picking)
	action_bar = CreatorActionBar.new(m)
	action_bar.add_piece_pressed.connect(func() -> void: dialogs.open_pieces(_compact))
	action_bar.choose_stamp_pressed.connect(func() -> void: dialogs.open_stamps(_compact))
	action_bar.save_stamp_pressed.connect(dialogs.save_stamp)
	action_bar.settings_pressed.connect(_open_inspector)
	palette = B.named(PaletteBar.make(CreatorLayout.SHOWN_DESK, CreatorLayout.SWATCH_DP, true), "Palette") as PaletteBar
	palette.picked.connect(m.layers.set_colour)  # PaletteBar indexes are 1-based, like colours
	palette.more_pressed.connect(_open_inspector)
	dialogs.game_wanted.connect(_open_game)
	game_pill = CreatorGamePill.new(m)
	game_pill.try_pressed.connect(func() -> void: publishing.open(_compact, true, CreatorHints.stand_ins(m)))
	game_pill.rule_wanted.connect(func(i: int) -> void:
		inspectors.game.open_rule(i)
		_open_inspector())
	_build_inspector(m)
	_build_overlays(m)
	B.add(self, [game_labels, panel, rail, top_bar, tool_bar, action_bar, plane_box, hint, box_pill, game_pill, palette, status,
		inspector_sheet, problems])
	B.add(self, dialogs.sheets() + publishing.sheets())
	_sheets.assign([inspector_sheet, problems] + dialogs.sheets() + publishing.sheets())
	pointer = CreatorPointer.new(m, gestures)
	pointer.connect_tools()
	Bind.on(self, model.changed, refresh)
	Bind.on(self, InputMode.changed, func(_k: int) -> void: _layout())
	Bind.layout(self, _layout)
	for e: EdgeInset in [top_bar.edge, rail.edge]:
		e.changed.connect(_layout)


func _build_inspector(m: CreatorModel) -> void:
	inspectors = CreatorInspectors.new(m, dialogs)
	inspector = inspectors.layer
	piece_inspector = inspectors.piece
	inspectors.game.started.connect(func() -> void: inspector_sheet.close())  # a phone: the pill says what is next
	panel = B.named(B.card(B.scroll(B.inset(inspectors, &"lg")), &"Page"), "Panel") as PanelContainer
	inspector_sheet = Sheet.new()
	inspector_sheet.name = "InspectorSheet"
	inspector_sheet.title = tr("Layer, colour and space")
	inspector_sheet.sheet_fraction = 0.7
	inspector_sheet.add_scroll_body()
	inspector_sheet.closed.connect(func() -> void: _move_inspector(false))
	inspector_sheet.closed.connect(refresh)  # what it covered comes back (the game pill)
	problems = CreatorProblems.new()
	problems.show_me.connect(m.show_problem)


func _build_overlays(m: CreatorModel) -> void:
	var up := IconButton.make(&"chevron-up", B.shortcut_tip(tr("Raise the grid"), "Page Up"), func() -> void: m.tools.step_plane(1))
	var down := IconButton.make(&"chevron-down", B.shortcut_tip(tr("Lower the grid"), "Page Down"),
		func() -> void: m.tools.step_plane(-1))
	for b: IconButton in [up, down]:
		b.size_dp = PLANE_BUTTON_DP
	plane_label = B.data(Text.caption("")) as Label
	plane_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	plane_box = B.named(WorldPanel.around(B.vbox(&"xxs", [up, plane_label, down])), "Plane") as WorldPanel
	hint = B.named(Text.outlined("", &"caption"), "Hint") as Label
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box_label = B.data(Text.body("")) as Label
	var place := B.button(tr("Place"), &"filled", m.tools.commit_box, &"accent")
	var cancel := B.button(tr("Cancel"), &"plain", func() -> void: m.tools.cancel(), &"accent")
	box_pill = B.named(WorldPanel.around(B.hbox(&"", [box_label, cancel, place])), "BoxPill") as WorldPanel
	status = EmptyState.make(&"loader-circle", tr("Opening the space…"), "")
	status.name = "Status"


func enter(args: Dictionary) -> void:
	gestures.slop = Ui.dp(SLOP_DP)
	pointer.slop = gestures.slop
	var m: CreatorModel = model
	var id := String(args.get("project", ""))
	if id != "" and (id != m.project.id or m.project.state == CreatorProject.State.CLOSED):
		m.open(id)
	refresh()
	_layout()


func leave() -> void:
	gestures.cancel()
	for s: Sheet in _sheets:
		if s.is_open():
			s.close()
	(model as CreatorModel).close()


## Back ends Walk here, or drops a shape being drawn, before it leaves.
func back() -> bool:
	var m: CreatorModel = model
	if m.walking:
		m.stop_walking()
		return true
	return m.tools.cancel()


func refresh() -> void:
	var m: CreatorModel = model
	publishing.watch()  # the publisher arrives after build()
	top_bar.show_state(m)
	tool_bar.show_state(m)
	action_bar.show_state(m)
	_show_piece(m)
	rail.show_state(m, _inspector_showing() and inspector.visible)
	palette.set_colours(CreatorLayout.bar_colours(m))
	palette.set_selected(m.layers.colour())
	if _inspector_showing():
		inspectors.fill(m)
	game_pill.show_state(m, _compact and inspector_sheet.is_open())
	game_labels.show_state(m)
	if problems.is_open():
		problems.show_problems(m.project.problems)
	plane_label.text = tr("%s m") % Text.number(m.tools.plane_height, 3)
	hint.text = CreatorHints.text(m, InputMode.current == InputMode.Kind.TOUCH)
	hint.visible = hint.text != "" and m.is_ready()
	box_pill.visible = m.tools.has_pending_box()
	box_label.text = CreatorHints.text(m, true).get_slice(" · ", 0) if m.tools.has_pending_box() else ""
	var ready := m.is_ready()
	status.visible = not ready
	if m.project.state == CreatorProject.State.FAILED:
		status.set_content(&"triangle-alert", tr("Couldn't open the space"), m.project.error)
	tool_bar.visible = tool_bar.visible and ready
	var building := ready and m.tools.tool != CreatorTools.Tool.GAME
	plane_box.visible = building
	palette.visible = building
	if is_inside_tree():
		_place()


func _inspector_showing() -> bool:
	return inspector_sheet.is_open() if _compact else _panel_open


## Shapes the parts for a phone or desktop and docks the panel; refresh()
## then places them (their sizes change with the state).
func _layout() -> void:
	if not is_inside_tree():
		return
	_compact = AppState.compact
	top_bar.arrange(_compact)
	rail.arrange(_compact)
	tool_bar.arrange(_compact)
	action_bar.arrange(_compact)
	if not _compact and inspectors.get_parent() != panel.get_child(0).get_child(0):
		_move_inspector(false)
	panel.visible = not _compact and _panel_open
	_fitted.clear()
	refresh()


## The world area: what the bars and the docked panel leave.
func _world() -> Rect2:
	var at := CreatorLayout.bars_corner(top_bar, rail)
	var right := Ui.dp(PANEL_DP) if panel.visible else 0.0
	return Rect2(at, Vector2(size.x - at.x - right, size.y - at.y))


## Puts the floating parts where they go for their current sizes.
func _place() -> void:
	var m := Ui.dp(MARGIN_DP)
	var gap := Ui.dp(GAP_DP)
	var world := _world()
	CreatorLayout.fit_palette(palette, world.size.x - 2.0 * m, _compact, _fitted)
	CreatorLayout.place_bars(top_bar, rail)
	panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -Ui.dp(PANEL_DP) if panel.visible else 0.0
	panel.offset_top = world.position.y
	status.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	pointer.view_height = size.y
	CreatorLayout.gap_sheets(world, _sheets, dialogs.sheets())
	CreatorLayout.place_tools(world, m, [tool_bar, action_bar], plane_box)
	var pal := palette.get_combined_minimum_size()
	CreatorLayout.put(palette, Vector2(world.position.x + (world.size.x - pal.x) * 0.5, world.end.y - m - pal.y))
	var above := palette.position.y - gap if palette.visible else world.end.y - m
	if game_pill.visible:
		game_pill.fit(world.size.x - 2.0 * m)
		var need := game_pill.get_combined_minimum_size()
		CreatorLayout.put(game_pill, Vector2(world.position.x + (world.size.x - need.x) * 0.5, above - need.y))
	var pill := box_pill.get_combined_minimum_size()
	CreatorLayout.put(box_pill, Vector2(world.position.x + (world.size.x - pill.x) * 0.5, above - pill.y))
	var h := CreatorLayout.wrap(hint, world.size.x - 2.0 * m)
	CreatorLayout.put(hint, Vector2(world.position.x + (world.size.x - h.x) * 0.5, above - h.y))


## Desktop: shows or hides the docked panel. Phone: opens the sheet.
func _toggle_inspector() -> void:
	if _compact:
		inspectors.to_layers(model)
		_open_inspector()
		return
	_panel_open = not _panel_open or not inspector.visible
	inspectors.to_layers(model)
	_layout()


func _open_inspector() -> void:
	if not _compact:
		_panel_open = true
		_layout()
		return
	_move_inspector(true)
	inspector_sheet.open()
	refresh()


## The inspectors move between the docked panel and the phone's sheet.
func _move_inspector(to_sheet: bool) -> void:
	var dock: Control = panel.get_child(0).get_child(0)  # the panel's scroll's inset
	var target: Control = inspector_sheet.fit_to if to_sheet else dock  # the sheet's scroll body
	if inspectors.get_parent() != target:
		inspectors.get_parent().remove_child(inspectors)
		target.add_child(inspectors)


## The Game tool: its panel beside the world, or the sheet on a phone.
func _open_game() -> void:
	(model as CreatorModel).tools.set_tool(CreatorTools.Tool.GAME)
	_open_inspector()


## The inspector for what is picked; picking a piece on desktop shows the
## panel.
func _show_piece(m: CreatorModel) -> void:
	var piece := m.tools.selected_piece()
	inspectors.choose(m)
	inspector_sheet.title = inspectors.title
	if piece != _piece:
		_piece = piece
		if piece != "" and not _compact and not _panel_open:
			_panel_open = true
			_layout.call_deferred()


func _open_problems() -> void:
	problems.show_problems((model as CreatorModel).project.problems)
	problems.open()


func _gui_input(event: InputEvent) -> void:
	if pointer.handle(event, get_global_transform_with_canvas()):
		accept_event()


func _unhandled_input(event: InputEvent) -> void:
	var m: CreatorModel = model
	if not is_visible_in_tree() or not m.is_ready():
		return
	if CreatorKeys.handle(event, m, pointer.last if pointer.last.x >= 0.0 else size * 0.5):
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var m: CreatorModel = model
	m.tick(delta)
	if not m.is_ready():
		return
	game_labels.follow(m.cam.camera if m.cam else null, _world())
	gestures.update(Time.get_ticks_msec())
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return  # typing a name, not flying
	m.fly(CreatorKeys.fly_input(), delta)
	var look := CreatorKeys.look_input()
	if look != Vector2.ZERO:
		m.turn(look * Ui.dp(STICK_TURN_DP) * delta)
