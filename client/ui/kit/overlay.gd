class_name Overlay
extends Control
## Base of the kit's modal overlays (UI kit 2, K1): a scrim and one panel,
## registered with UiStack so Back and Esc close the top one first. Dialog
## and Menu extend it.
##
## One API, two forms (Ui.is_compact): on phones the panel is an action
## sheet along the bottom edge, reaching under the gesture bar; on desktop
## it is a centred card (place = CENTER) or a popover next to an anchor
## rectangle (place = ANCHOR).

signal closed

enum Place { CENTER, ANCHOR }

## Desktop panel width in dp (CENTER), or the smallest width (ANCHOR).
@export var desktop_width := 420.0
## Phone action sheets never grow past this share of the screen height.
const MAX_SHEET_FRACTION := 0.85
## Gap between a popover and its anchor, and the screen edge, in dp.
const POPOVER_GAP := 6.0

var panel: PanelContainer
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
## The panel's theme variation on desktop and on phones.
var desktop_style := &"DialogPanel"
var compact_style := &"ActionSheet"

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
	panel.minimum_size_changed.connect(_queue_place)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Ui.bleed(scrim)
	scrim.color = Ui.color(&"scrim")
	resized.connect(_queue_place)
	Ui.scale_changed.connect(func(_s: float) -> void: _queue_place())
	UiStack.track(self, layer)


## Shows the overlay in its UiStack host (or `parent`).
func open(parent: Control = null) -> void:
	if not is_inside_tree():
		(parent if parent else UiStack.host(layer)).add_child(self)
	_closing = false
	compact = Ui.is_compact(get_viewport())
	panel.theme_type_variation = compact_style if compact else desktop_style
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
	Motion.show(panel, Motion.Kind.SHEET if compact else Motion.Kind.POP, Motion.FAST if not compact else -1.0)
	_focus_first()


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
	var tween := Motion.hide(panel, Motion.Kind.SHEET if compact else Motion.Kind.FADE, Motion.FAST)
	if tween:
		tween.finished.connect(_after_close)
	else:
		_after_close()
	closed.emit()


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
	if compact:
		var under := _bottom_inset()
		var w := minf(area.x, Ui.dp(640))
		var h := minf(min_size.y + under, get_viewport().get_visible_rect().size.y * MAX_SHEET_FRACTION)
		panel.size = Vector2(w, h)
		panel.position = Vector2((area.x - w) * 0.5, area.y + under - h)
		_set_bottom_pad(under)
		return
	_set_bottom_pad(0.0)
	var width := maxf(minf(Ui.dp(desktop_width), area.x * 0.9), min_size.x)
	panel.size = Vector2(width, min_size.y)
	if place == Place.CENTER or anchor_rect.size == Vector2.ZERO:
		panel.position = ((area - panel.size) * 0.5).round()
		return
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


## The safe-area inset under the host (the gesture bar), so the sheet's
## colour reaches the screen edge while its contents stay clear of it.
func _bottom_inset() -> float:
	var sa := get_parent() as SafeArea
	return sa.margins.w if sa else 0.0


var _pad: Control


## Extra space at the bottom of the panel's content (the gesture bar).
func _set_bottom_pad(h: float) -> void:
	if _pad == null:
		var box := _content_box()
		if box == null:
			return
		_pad = Control.new()
		_pad.name = "BottomPad"
		_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(_pad)
	_pad.get_parent().move_child(_pad, -1)
	_pad.custom_minimum_size.y = h
	_pad.visible = h > 0.0


## The panel's main column (subclasses fill it).
func _content_box() -> VBoxContainer:
	return panel.get_child(0) as VBoxContainer if panel.get_child_count() > 0 else null


## Keyboard and gamepad users land on the first button.
func _focus_first() -> void:
	if not is_open():
		return
	var first := _first_focusable(panel)
	if first:
		first.grab_focus()


func _first_focusable(n: Node) -> Control:
	for c in n.get_children():
		if c is Control and (c as Control).focus_mode == Control.FOCUS_ALL and (c as Control).is_visible_in_tree():
			return c
		var deeper := _first_focusable(c)
		if deeper:
			return deeper
	return null
