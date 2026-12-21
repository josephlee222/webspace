class_name Sheet
extends PanelContainer
## A panel that slides in over the space (plan M6.18): a bottom sheet on
## phones (compact layout), a side panel on the right on desktop. People,
## history and the site panel use it. Put content in `content`.
##
## `edge` pins it (v0.2 M7-A): LEFT and RIGHT are side panels on every
## size (a list next to the world, which stays visible), BOTTOM is always a
## bottom sheet. Its top row is a SheetHeader (`header`). With `fit_to` a
## sheet is only as tall as its content needs: a bottom sheet up to
## `sheet_fraction`, a side panel a floating card up to the full height.
##
## A bottom sheet is attached to the screen's bottom edge: it reaches past
## the safe area to the edge (square corners there), and its contents stay
## above the gesture bar (EdgeInset).
##
## v0.3.1: AUTO is a bottom sheet only on a phone held upright; held
## sideways (or any short, wide window) it is a side panel, which has the
## height a bottom sheet lacks there. Side panels start under the app's top
## bar (UiStack.top_clearance), so the bar's buttons stay in reach. Put
## controls that must never scroll away in `footer` (pane buttons pinned to
## the bottom).

signal closed

## Where the sheet sits. AUTO: bottom on phones, right side elsewhere.
enum Edge { AUTO, BOTTOM, LEFT, RIGHT }

@export var edge := Edge.AUTO:
	set(v):
		edge = v
		if is_inside_tree():
			_place()
## Side panel width in dp (UiTokens.SIDE_SHEET for the wide left panels).
@export var side_width := 380.0
## Side panel width in dp on a phone held sideways (Ui.is_compact), where
## side_width would take half the screen; 0 keeps side_width.
@export var compact_side_width := 0.0
## Bottom sheet height on phones, as a fraction of the screen.
@export var sheet_fraction := 0.6
## Only as tall as this control needs (the list inside its scroll): a
## bottom sheet up to `sheet_fraction`, a side panel up to the full height.
## It follows the control's minimum size, which for wrapped text is only
## known once the sheet has its width.
var fit_to: Control:
	set(c):
		if fit_to and fit_to.minimum_size_changed.is_connected(refit):
			fit_to.minimum_size_changed.disconnect(refit)
		fit_to = c
		if c:
			c.minimum_size_changed.connect(refit)
## Widest a bottom sheet gets, in dp (0: the whole width); it centres.
@export var bottom_max_width := 0.0
## A dimmed layer behind the sheet that closes it on a tap (v0.3 D4): for a
## sheet over a page (history over the start page). Off for side panels
## beside the world, which stays in view.
var use_scrim := false
## Pixels kept clear at its screen edge, for a side sheet that opens beside
## a rail (the owner sets it from the rail's size).
var edge_gap := 0.0
## Pixels kept clear at the top by a side sheet under a bar its owner
## draws (the editor's top bar); below 0: UiStack.top_clearance.
var top_gap := -1.0
## The scrim (made on first open with use_scrim), or null.
var scrim: ColorRect

var header: SheetHeader
var title_label: Label
var close_button: IconButton
var content: VBoxContainer
## Under the content, never scrolled: empty and hidden until something is
## added (it shows by itself then).
var footer: VBoxContainer
## Pads the contents clear of the gesture bar while the sheet is along the
## bottom edge.
var edge_inset: EdgeInset
var _compact := false
var _closing := false  # sliding out: no longer counts as open
var _refit_queued := false
var _clear_top := -1.0  # UiStack.top_clearance at the last placing
var _rest := Rect2()  # where the last placing put it (not where a slide has it)


func _init() -> void:
	theme_type_variation = &"Sheet"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Android Back and Esc close the topmost open sheet first (plan M6.12).
	UiStack.track(self, UiStack.Layer.SHEET)
	header = _make_header()
	header.closed.connect(close)
	title_label = header.title_label
	close_button = header.close_button
	content = B.named(B.expand(B.vbox(), true), "Content")
	footer = B.named(B.vbox(), "Footer")
	footer.visible = false
	footer.child_entered_tree.connect(func(_c: Node) -> void: footer.visible = true)
	footer.child_exiting_tree.connect(func(_c: Node) -> void: _hide_empty_footer.call_deferred())
	edge_inset = EdgeInset.wrap(B.vbox(&"", [header, content, footer]))
	edge_inset.changed.connect(_place)
	add_child(edge_inset)


## The header row a sheet starts with: a SheetHeader, or a PersonHeader
## for a sheet about someone (override to choose).
func _make_header() -> SheetHeader:
	return SheetHeader.make("")


## A scrolling column for the sheet's rows, under `pinned` rows that stay
## put (a search field, tabs); the sheet is only as tall as the rows need
## (fit_to) and scrolls past that. Returns the column to fill.
func add_scroll_body(pinned: Array = []) -> VBoxContainer:
	B.add(content, pinned)
	var body := B.named(B.vbox(), "Body") as VBoxContainer
	content.add_child(B.named(B.expand(B.scroll(body), true), "Scroll"))
	fit_to = body
	return body


func _hide_empty_footer() -> void:
	footer.visible = footer.get_child_count() > 0


func _ready() -> void:
	get_viewport().size_changed.connect(_place)
	UiStack.changed.connect(_on_stack_changed)
	UiStack.keyboard_changed.connect(func() -> void:
		if is_open():
			_place())
	Ui.scale_changed.connect(func(_s: float) -> void: _place())
	visibility_changed.connect(_report_cover)
	tree_exiting.connect(UiStack.uncover.bind(self))
	_place()


var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value


## False from the moment it starts closing, so Back during the slide-out
## goes to whatever is under it.
func is_open() -> bool:
	return visible and not _closing


func open() -> void:
	_closing = false
	_place()
	if use_scrim:
		_ensure_scrim()
		Motion.show(scrim, Motion.Kind.FADE, Motion.FAST)
	elif scrim:
		scrim.visible = false
	Motion.show(self, _motion())
	_report_cover()


func close() -> void:
	if not is_open():
		return
	_closing = true
	UiStack.uncover(self)  # notices and prompts move back at once
	_hide_scrim()
	Motion.hide(self, _motion())
	closed.emit()


func _hide_scrim() -> void:
	if scrim and scrim.visible:
		Motion.hide(scrim, Motion.Kind.FADE, Motion.FAST)


## The scrim sits just under the sheet in its parent.
func _ensure_scrim() -> void:
	if scrim or get_parent() == null:
		return
	scrim = B.scrim(_tap_scrim)
	scrim.name = "%sScrim" % name
	scrim.visible = false
	get_parent().add_child(scrim)
	get_parent().move_child(scrim, get_index())


func _tap_scrim() -> void:
	if is_open():
		close()


## Drag to dismiss (DragDismiss, through TouchScroller): the way that
## closes it, or none while it is closing.
func drag_close_direction() -> Vector2:
	if not is_open():
		return Vector2.ZERO
	match current_edge():
		Edge.BOTTOM:
			return Vector2.DOWN
		Edge.LEFT:
			return Vector2.LEFT
	return Vector2.RIGHT


func drag_moved(shift: Vector2) -> void:
	if is_open():
		DragDismiss.follow(self, drag_close_direction(), shift)


func drag_released(shift: Vector2, velocity: Vector2) -> void:
	if not is_open():
		return
	var dir := drag_close_direction()
	var along := shift.dot(dir)
	var speed := velocity.dot(dir)
	var close_it := DragDismiss.closes(self, dir, along, speed)
	DragDismiss.release(self, dir, along, speed, close_it)
	if close_it:
		_closing = true
		_hide_scrim()
		closed.emit()


func toggle() -> void:
	if is_open():
		close()
	else:
		open()


func _unhandled_key_input(event: InputEvent) -> void:
	if is_open() and UiStack.cancel_pressed(self, event):
		close()


## The edge in use now: AUTO resolves by the layout (bottom only on an
## upright phone: see bottom_fits()).
func current_edge() -> Edge:
	if edge != Edge.AUTO:
		return edge
	return Edge.BOTTOM if bottom_fits(get_viewport()) else Edge.RIGHT


## True where AUTO sheets go along the bottom: phone layout and narrower
## than UiTokens.SIDE_PANEL_MIN_W. A phone held sideways is wide enough for
## a side panel and too short for a bottom sheet (v0.3.1 review B5).
static func bottom_fits(viewport: Viewport) -> bool:
	return Ui.is_compact(viewport) and not Ui.is_phone_sideways(viewport)


func _on_stack_changed() -> void:
	if not is_equal_approx(_clear_top, UiStack.top_clearance):
		_place()


func _motion() -> int:
	match current_edge():
		Edge.BOTTOM:
			return Motion.Kind.SHEET
		Edge.LEFT:
			return Motion.Kind.SIDE_LEFT
		_:
			# The AUTO desktop panel keeps its short slide; a pinned right
			# panel comes in from the edge like the left one.
			return Motion.Kind.SIDE_RIGHT if edge == Edge.RIGHT else Motion.Kind.SLIDE_UP


## Bottom-wide sheet, or a side panel inset by the margin (full height, or
## as tall as `fit_to` needs): OverlayPlacement, the engine Overlay uses.
func _place() -> void:
	_compact = Ui.is_compact(get_viewport())
	var p := placement()
	if edge_inset.edges != p.edges():
		edge_inset.edges = p.edges()
	p.out = edge_inset.insets
	# Square corners where it meets the screen's edge.
	theme_type_variation = &"BottomSheet" if p.form == OverlayPlacement.Form.BOTTOM else &"Sheet"
	p.need = get_combined_minimum_size()
	_rest = p.rect(minf(p.room(), _fitted_height()))
	p.apply(self, _rest)
	Motion.moved_rest(self)  # a slide in progress ends here, not at the old place
	_report_cover()


## Where the sheet goes now: its edge as a form of OverlayPlacement.
func placement() -> OverlayPlacement:
	var p := OverlayPlacement.new()
	p.area = get_parent_area_size() if get_parent() else Vector2(1280.0, 600.0)
	p.keyboard = UiStack.keyboard_over(self)
	p.margin = Ui.dp(UiTokens.SPACE_MD)
	_clear_top = UiStack.top_clearance
	match current_edge():
		Edge.BOTTOM:
			p.form = OverlayPlacement.Form.BOTTOM
			p.width = Ui.dp(bottom_max_width)
			p.fraction = sheet_fraction
			p.top = _clear_top
		Edge.LEFT:
			p.form = OverlayPlacement.Form.SIDE_LEFT
		_:
			p.form = OverlayPlacement.Form.SIDE_RIGHT
	if p.form != OverlayPlacement.Form.BOTTOM:
		p.width = Ui.dp(compact_side_width if compact_side_width > 0.0 and _compact else side_width)
		p.top = top_gap if top_gap >= 0.0 else _clear_top
		p.edge_gap = edge_gap
	return p


## While open, what it takes from the free area (UiStack.free_area, v0.4.0
## R.19): a side panel its width and a margin each side, a bottom sheet
## its height above the safe area's edge.
func _report_cover() -> void:
	if not is_open() or not is_visible_in_tree():  # a hidden parent (a screen put away) hides it too
		UiStack.uncover(self)
		return
	var c := placement().cover(_rest)
	UiStack.cover(self, c.x, c.y, c.z)


## The height `fit_to` asks for: the sheet's own minimum (header, padding,
## the gesture-bar inset) with the scroll around `fit_to` opened up to
## all of it. INF without `fit_to`. (A `fit_to` outside any scroll is in
## the minimum already: counting it again left a gap its height under it.)
func _fitted_height() -> float:
	if not fit_to:
		return INF
	var need := get_combined_minimum_size().y
	var n := fit_to.get_parent()
	while n and n != self:
		if n is ScrollContainer:
			return need + fit_to.get_combined_minimum_size().y - (n as Control).get_combined_minimum_size().y
		n = n.get_parent()
	return need


## Places it again once `fit_to`'s rows have their sizes (deferred, and
## once however many changes come in a frame).
func refit() -> void:
	if is_inside_tree() and fit_to and not _refit_queued:
		_refit_queued = true
		_refit.call_deferred()


func _refit() -> void:
	_refit_queued = false
	_place()
