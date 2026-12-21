class_name Overlay
extends Control
## Base of the kit's modal overlays (UI kit 2, K1): a scrim and one panel,
## registered with UiStack so Back and Esc close the top one first. Dialog
## and Menu extend it.
##
## One API, two forms (Ui.is_compact): on phones the panel is an action
## sheet along the bottom edge, reaching under the gesture bar and out to
## both sides (its contents stay inside the safe area), or along the right
## edge on a phone held sideways where the overlay asks for it
## (side_when_sideways: the app menu, v0.3.1 X6); on desktop
## it is a centred card (place = CENTER) or a popover next to an anchor
## rectangle (place = ANCHOR).

signal closed

enum Place { CENTER, ANCHOR }

## Desktop panel width in dp (CENTER), or the smallest width (ANCHOR).
@export var desktop_width := 420.0
## Phone action sheets never grow past this share of the screen height.
const MAX_SHEET_FRACTION := 0.85
## Widest a phone action sheet gets, in dp; wider screens centre it.
const SHEET_MAX_WIDTH := 640.0
## Gap between a popover and its anchor, and the screen edge, in dp.
const POPOVER_GAP := 6.0
## The right-edge form grows past side_width for wider contents, up to
## this share of the screen.
const SIDE_MAX_FRACTION := 0.75
## However short the room, fit_scroll shows at least this much, in dp.
const MIN_SCROLL_DP := 48.0

var panel: PanelContainer
## The panel's only child: subclasses add their contents here. Pads them
## clear of the gesture bar and cutouts in the phone form.
var edge_inset: EdgeInset
var scrim: ColorRect
## Where the desktop form goes.
var place := Place.CENTER
## The anchor (global canvas rect) for Place.ANCHOR.
var anchor_rect := Rect2()
## Freed after closing (one-shot overlays); false keeps it for reuse.
var free_on_close := true
## UiStack layer (UiStack.Layer).
var layer := 3  # UiStack.Layer.DIALOG
## The phone form is in use.
var compact := false
## On a phone held sideways (Ui.is_phone_sideways) the phone form runs the
## full height of the right edge instead of along the bottom, where a long
## list would be cut short. Set by overlays whose contents can use the
## height (Menu pins its last group along the bottom there).
var side_when_sideways := false
## The right-edge phone form is in use (set on open).
var side := false
## Width of the right-edge form in dp (at most 60% of the screen).
var side_width := 420.0
## Its theme variation.
var side_style := &"SideActionSheet"
## The panel's theme variation on desktop and on phones.
var desktop_style := &"DialogPanel"
var compact_style := &"ActionSheet"
## The part that scrolls when the panel is taller than its room (a phone
## held sideways with the keyboard up), so the rest stays in view; null
## keeps the panel at its full height. Dialog sets it to its text.
var fit_scroll: ScrollContainer

var _closing := false


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim = ColorRect.new()
	scrim.name = "Scrim"
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.gui_input.connect(_on_scrim_input)
	add_child(scrim)
	panel = PanelContainer.new()
	panel.name = "Panel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(panel)
	edge_inset = EdgeInset.new()
	edge_inset.name = "Body"
	panel.add_child(edge_inset)
	panel.minimum_size_changed.connect(_queue_place)
	edge_inset.changed.connect(_queue_place)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Ui.bleed(scrim)
	scrim.color = Ui.color(&"scrim")
	resized.connect(_queue_place)
	UiStack.keyboard_changed.connect(_queue_place)  # stands on the keyboard
	Ui.scale_changed.connect(func(_s: float) -> void: _queue_place())
	UiStack.track(self, layer)


## Shows the overlay in its UiStack host (or `parent`).
func open(parent: Control = null) -> void:
	if not is_inside_tree():
		(parent if parent else UiStack.host(layer)).add_child(self)
	_closing = false
	compact = Ui.is_compact(get_viewport())
	side = compact and side_when_sideways and Ui.is_phone_sideways(get_viewport())
	panel.theme_type_variation = side_style if side else (compact_style if compact else desktop_style)
	_prepare()
	visible = true
	UiStack.raise(self)
	Motion.show(scrim, Motion.Kind.FADE, Motion.FAST)
	# Wrapped labels know their height only after a layout pass at the
	# panel's width, so the panel animates in from its final place one
	# frame later.
	# Containers lay out only visible children, so the panel stays visible
	# but transparent for that frame.
	Motion.finish_now(panel)
	panel.visible = true
	panel.modulate.a = 0.0
	_place()
	await get_tree().process_frame
	if not is_open():
		return
	_place()
	Motion.show(panel, _motion(), Motion.FAST if not compact else -1.0)
	_presented()
	_focus_first()


## Called once the panel starts to animate in (a Menu staggers its items).
func _presented() -> void:
	pass


## Opens as a popover next to `at` on desktop (an action sheet on phones).
func open_at(at: Control, parent: Control = null) -> void:
	place = Place.ANCHOR
	anchor_rect = at.get_global_rect() if at else Rect2()
	open(parent)


## Called by open() before the first layout, once `compact` is known:
## subclasses switch between their phone and desktop forms here.
func _prepare() -> void:
	pass


func close() -> void:
	if not visible or _closing:
		return
	_closing = true
	Motion.hide(scrim, Motion.Kind.FADE, Motion.FAST)
	var tween := Motion.hide(panel, _motion() if compact else Motion.Kind.FADE, Motion.FAST)
	if tween:
		tween.finished.connect(_after_close)
	else:
		_after_close()
	closed.emit()


func _motion() -> Motion.Kind:
	if side:
		return Motion.Kind.SIDE_RIGHT
	return Motion.Kind.SHEET if compact else Motion.Kind.POP


func is_open() -> bool:
	return visible and not _closing


## Back, Esc or a tap on the scrim.
func dismiss() -> void:
	close()


func _after_close() -> void:
	visible = false
	if free_on_close:
		queue_free()


func _on_scrim_input(e: InputEvent) -> void:
	if (e is InputEventMouseButton or e is InputEventScreenTouch) and e.pressed:
		accept_event()
		dismiss()


func _unhandled_key_input(event: InputEvent) -> void:
	# Overlays in UiStack's hosts sit outside main's input path, so they take
	# Esc and gamepad B themselves; only the top one answers.
	if is_open() and event.is_action_pressed(&"ui_cancel") and UiStack.top() == self:
		dismiss()
		get_viewport().set_input_as_handled()


var _place_queued := false


func _queue_place() -> void:
	if not _place_queued and visible and not Motion.is_animating(panel):
		_place_queued = true
		_place.call_deferred()


## Sizes and positions the panel for the current form.
func _place() -> void:
	_place_queued = false
	if not is_inside_tree():
		return
	var area := size
	var min_size := panel.get_combined_minimum_size()
	var kb := UiStack.keyboard_over(self)
	if side:
		_place_side(area)
		return
	if compact:
		# Along the bottom edge, and out to both sides when it spans the
		# screen (phones held upright): no strip of page beside or below.
		# With the keyboard up it stands on the keyboard instead.
		var full := area.x <= Ui.dp(SHEET_MAX_WIDTH)
		var edges := (EdgeInset.BOTTOM if kb == 0.0 else 0) | (EdgeInset.LEFT | EdgeInset.RIGHT if full else 0)
		if edge_inset.edges != edges:
			edge_inset.edges = edges
		var out := edge_inset.insets
		var w := area.x + out.x + out.z if full else Ui.dp(SHEET_MAX_WIDTH)
		var bottom := area.y + out.w if kb == 0.0 else area.y - kb
		var room := get_viewport().get_visible_rect().size.y * MAX_SHEET_FRACTION if kb == 0.0 \
			else bottom - Ui.dp(POPOVER_GAP)
		var h := _fit_height(room)
		panel.size = Vector2(w, h)
		panel.position = Vector2(-out.x if full else (area.x - w) * 0.5, bottom - h)
		return
	if edge_inset.edges != 0:
		edge_inset.edges = 0
		min_size = panel.get_combined_minimum_size()
	var width := maxf(minf(Ui.dp(desktop_width), area.x * 0.9), min_size.x)
	if place == Place.CENTER or anchor_rect.size == Vector2.ZERO:
		# Centred in what the keyboard leaves (a tablet's keyboard).
		var free := Vector2(area.x, area.y - kb)
		panel.size = Vector2(width, _fit_height(free.y - 2.0 * Ui.dp(POPOVER_GAP)))
		panel.position = ((free - panel.size) * 0.5).round()
		return
	panel.size = Vector2(width, _fit_height(area.y - 2.0 * Ui.dp(POPOVER_GAP)))
	# Popover: below the anchor, right edges aligned when it would overflow;
	# above when there is no room below.
	var a := Rect2(get_global_transform().affine_inverse() * anchor_rect.position, anchor_rect.size)
	var gap := Ui.dp(POPOVER_GAP)
	var pos := Vector2(a.position.x, a.end.y + gap)
	if pos.x + panel.size.x > area.x - gap:
		pos.x = a.end.x - panel.size.x
	if pos.y + panel.size.y > area.y - gap and a.position.y - gap - panel.size.y >= gap:
		pos.y = a.position.y - gap - panel.size.y
	pos.x = clampf(pos.x, gap, maxf(gap, area.x - panel.size.x - gap))
	pos.y = clampf(pos.y, gap, maxf(gap, area.y - panel.size.y - gap))
	panel.position = pos.round()


## The panel's height in `room`: fit_scroll gives way down to
## MIN_SCROLL_DP; without one the panel keeps its full height.
func _fit_height(room: float) -> float:
	var need := panel.get_combined_minimum_size().y
	if fit_scroll == null or fit_scroll.get_child_count() == 0:
		return need
	var full := (fit_scroll.get_child(0) as Control).get_combined_minimum_size().y
	var rest := need - fit_scroll.get_combined_minimum_size().y
	var show := clampf(room - rest, minf(full, Ui.dp(MIN_SCROLL_DP)), full)
	if not is_equal_approx(show, fit_scroll.custom_minimum_size.y):
		fit_scroll.custom_minimum_size.y = show
	return rest + show


## The widest the right-edge form gets inside the safe area, in pixels.
func side_max_width() -> float:
	var area := size if size.x > 0.0 else get_viewport_rect().size
	return area.x * SIDE_MAX_FRACTION


## The right-edge form: full height, reaching under the status bar, the
## gesture bar and the cutout on that side (contents stay inside).
func _place_side(area: Vector2) -> void:
	var edges := EdgeInset.TOP | EdgeInset.BOTTOM | EdgeInset.RIGHT
	if edge_inset.edges != edges:
		edge_inset.edges = edges
	var out := edge_inset.insets
	if fit_scroll:
		fit_scroll.custom_minimum_size.y = 0.0  # the full height: it fills what is there
	var w := clampf(panel.get_combined_minimum_size().x, minf(Ui.dp(side_width), area.x * 0.6) + out.z,
		side_max_width() + out.z)
	panel.size = Vector2(w, area.y + out.y + out.w)
	panel.position = Vector2(area.x + out.z - w, -out.y)


## Keyboard and gamepad users land on the first button.
func _focus_first() -> void:
	if is_open():
		UiStack.focus_first(panel)
