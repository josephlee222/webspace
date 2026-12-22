extends Node
## The overlay manager (UI kit 2), registered as the `UiStack` autoload.
##
## Every sheet, page, dialog and menu registers here with its layer. The
## stack knows which one is on top (highest layer, then the one opened
## last), so Android Back, Esc and gamepad B close the top layer first,
## whichever screen opened it. Kit overlays (Dialog, Menu, Snackbar) live in
## one CanvasLayer per layer (host()), above the HUD and the space, inset by
## the safe area.
##
## A tracked node needs is_open() and close() (or dismiss(), which wins: an
## overlay whose "close" means a choice, like the menu's Resume).
##
## Focus: keyboard and gamepad users move with the arrows / D-pad and pick with
## Enter / A. An overlay that opens while they are using keys takes focus on
## its first control, and focus goes back where it was when it closes. A tap or
## click never leaves a focus ring behind (only text fields keep focus from a
## pointer), so Space and A still jump in a space.

signal changed
## A sheet, page, dialog or menu opened or closed (Sfx plays a sound).
signal opened(node: Node)
signal closed(node: Node)
## The on-screen keyboard came up, went away or changed height (keyboard).
signal keyboard_changed

enum Layer { HUD, SHEET, PAGE, DIALOG, MENU, SNACKBAR }

## CanvasLayer index of the first host (Layer.HUD); the rest follow. Above
## main's HUD (1) and the debug panel (10).
const FIRST_CANVAS_LAYER := 20

## Height kept clear at the bottom for the HUD's thumb cluster (set by
## HudLayout), so snackbars sit above it.
var bottom_clearance := 0.0:
	set(value):
		if not is_equal_approx(value, bottom_clearance):
			bottom_clearance = value
			changed.emit()

## Height kept clear at the top for the app's top bar (set by HudLayout:
## the toolbar band on larger screens, the floating top row on phones), so
## side panels open under it instead of over the star, ⋯ and people chip
## (v0.3.1).
var top_clearance := 0.0:
	set(value):
		if not is_equal_approx(value, top_clearance):
			top_clearance = value
			changed.emit()

## Where the top bar's row of buttons sits (set by HudLayout), also while a
## full-screen tool hides the bar: the build view puts its own row there, so
## the space's stat chips stay just under it.
var bar_row := Rect2():
	set(value):
		if value != bar_row:
			bar_row = value
			changed.emit()

## Where notices start (set by HudLayout): the top of the phone's top row, so a
## notice can sit beside the bar's buttons, or under the toolbar band on larger
## screens. Below 0: top_clearance.
var notice_top := -1.0:
	set(value):
		if not is_equal_approx(value, notice_top):
			notice_top = value
			changed.emit()

## What notices keep clear of in the top lane (set by HudLayout): the
## bar's buttons, the people chip, a game's stat chips, the reconnect
## banner. Rects in the same canvas units as top_clearance.
var notice_blockers: Array[Rect2] = []:
	set(value):
		if value != notice_blockers:
			notice_blockers = value
			changed.emit()

## Drag to scroll for every ScrollContainer on touch screens.
var scroller: TouchScroller

## How much of the screen the on-screen keyboard covers, from the bottom
## edge, in canvas units (0 when it is hidden). Dialogs and sheets move up
## above it (keyboard_over); `keyboard_changed` says when it moves.
var keyboard := 0.0
## Screen pixels the keyboard covers; tests swap it.
var keyboard_source: Callable = Platform.keyboard_height

## True after a key or gamepad press, false after a tap or click.
var keyboard_nav := false

var _entries: Array[Dictionary] = []  # {node, layer, seq, closable}
var _covers := {}  # node id -> [WeakRef, Vector3(left, right, bottom)]: screen edges an open sheet takes
var _seq := 0
var _hosts := {}  # Layer -> SafeArea
var _pointer_frame := -1
## A control that took focus from a tap or click: it lets go once the
## finger or button comes up (see _on_focus_changed).
var _drop_focus: WeakRef
var _return_focus := {}  # overlay instance id -> id of the Control focused before it


func _ready() -> void:
	get_viewport().gui_focus_changed.connect(_on_focus_changed)
	scroller = TouchScroller.new()
	add_child(scroller)


## Asks for the keyboard's height only while a text field has focus or
## the keyboard is still up: the OS call is not free on every frame.
func _process(_delta: float) -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if keyboard == 0.0 and not (focus is LineEdit or focus is TextEdit):
		return
	var now := Ui.screen_to_canvas(float(keyboard_source.call()))
	if is_equal_approx(now, keyboard):
		return
	keyboard = now
	keyboard_changed.emit()
	if focus and now > 0.0:
		_reveal.call_deferred(focus)


## How far the keyboard reaches above the bottom of `c`'s safe area (it
## starts at the screen's edge, under the gesture bar), in canvas units.
func keyboard_over(c: Control) -> float:
	return maxf(keyboard - SafeArea.insets_of(c).w, 0.0) if keyboard > 0.0 else 0.0


## Once panels have moved up for the keyboard, scrolls the field being
## typed in back into view.
func _reveal(focus: Control) -> void:
	await get_tree().process_frame
	if not is_instance_valid(focus) or not focus.is_visible_in_tree():
		return
	var n := focus.get_parent()
	while n:
		if n is ScrollContainer:
			(n as ScrollContainer).ensure_control_visible(focus)
			return
		n = n.get_parent()


func _input(event: InputEvent) -> void:
	if event is InputEventKey or event is InputEventJoypadButton:
		if event.is_pressed():
			keyboard_nav = true
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > 0.5:
			keyboard_nav = true
	elif event is InputEventMouseButton or event is InputEventScreenTouch:
		if event.is_pressed():
			keyboard_nav = false
			_pointer_frame = Engine.get_process_frames()
		elif _drop_focus:
			# Deferred: the GUI handles this release first, so the button
			# under it is pressed before it loses focus.
			var c := _drop_focus.get_ref() as Control
			_drop_focus = null
			if c and c.has_focus():
				c.release_focus.call_deferred()


## Gamepad B (and any ui_cancel no overlay took as a key) closes the top
## overlay. Keys reach the overlays' own handlers first.
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel") and close_top():
		get_viewport().set_input_as_handled()


## Gives focus to the first focusable control in `node` when the person is
## using keys or a gamepad (or `always`).
func focus_first(node: Node, always := false) -> void:
	if not (keyboard_nav or always) or node == null:
		return
	var first := first_focusable(node)
	if first:
		_grab_later.call_deferred(first.get_instance_id())


## Focus goes at the end of the frame; by then the control may be freed,
## hidden or in a page that slid away, and takes none.
func _grab_later(id: int) -> void:
	var c := instance_from_id(id) as Control
	if c and c.is_visible_in_tree() and c.get_focus_mode_with_override() != Control.FOCUS_NONE:
		c.grab_focus()


## The first visible, enabled control in `node` that takes keyboard focus.
static func first_focusable(node: Node) -> Control:
	for c in node.get_children():
		if c is Control:
			var ctl := c as Control
			if not ctl.is_visible_in_tree():
				continue
			if ctl.focus_mode == Control.FOCUS_ALL and not (ctl is BaseButton and (ctl as BaseButton).disabled):
				return ctl
		var deeper := first_focusable(c)
		if deeper:
			return deeper
	return null


func _on_focus_changed(c: Control) -> void:
	# Focus from a tap or click: drop it when the finger lifts, except in
	# text fields, so no ring is left on a button and keys keep driving the
	# space. Not at once: a button that loses focus while held cancels its
	# press, and every tap and click would do nothing.
	if Engine.get_process_frames() == _pointer_frame and not (c is LineEdit or c is TextEdit):
		_drop_focus = weakref(c)


## The free area (docs/ui.md "The free area"): the part of a screen of `area`
## size that no bar, side panel or bottom sheet covers, where notices, prompts
## and pills go so they never hide under a panel. Its top is under the top bar
## (top_clearance). Only sheets that are in the tree and shown count, so one
## freed or put away without closing takes nothing.
func free_area(area: Vector2) -> Rect2:
	var edges := Vector3.ZERO
	for id: int in _covers.keys():
		var node := (_covers[id][0] as WeakRef).get_ref() as Node
		if node == null:
			_covers.erase(id)
		elif node.is_inside_tree() and (not node is CanvasItem or (node as CanvasItem).is_visible_in_tree()):
			edges = edges.max(_covers[id][1])
	var left := minf(edges.x, area.x)
	var right := minf(edges.y, area.x - left)
	var top := minf(top_clearance, area.y)
	return Rect2(left, top, area.x - left - right, maxf(area.y - top - edges.z, 0.0))


## An open sheet takes `left` or `right` (a side panel and its margins) or
## `bottom` (a bottom sheet) from the free area, until uncover(). Calling
## it again replaces what `node` takes.
func cover(node: Node, left := 0.0, right := 0.0, bottom := 0.0) -> void:
	var c := Vector3(maxf(left, 0.0), maxf(right, 0.0), maxf(bottom, 0.0))
	var id := node.get_instance_id()
	if _covers.has(id) and _covers[id][1] == c:
		return
	_covers[id] = [weakref(node), c]
	changed.emit()


## `node` takes nothing from the free area any more.
func uncover(node: Node) -> void:
	if _covers.erase(node.get_instance_id()):
		changed.emit()


## Registers `node` (a Control or CanvasLayer) in `layer`. Closable nodes
## close on Back; snackbars and the HUD don't. Safe to call twice.
func track(node: Node, layer: Layer, closable := true) -> void:
	for e in _entries:
		if e.node == node:
			e.layer = layer
			e.closable = closable
			return
	_entries.append({node = node, layer = layer, seq = _next(), closable = closable})
	if node.has_signal(&"visibility_changed"):
		node.visibility_changed.connect(_on_visibility.bind(node))
	node.tree_exiting.connect(changed.emit, CONNECT_DEFERRED)


## Marks `node` as the most recently opened in its layer. Visibility changes
## do this by themselves; call it for overlays that open without one.
func raise(node: Node) -> void:
	for e in _entries:
		if e.node == node:
			e.seq = _next()
	changed.emit()


## The open, closable overlay on top, or null.
func top() -> Node:
	var best: Dictionary = {}
	for e in _live():
		if e.closable and _open(e.node) and (best.is_empty() or _above(e, best)):
			best = e
	return null if best.is_empty() else best.node


## Esc or gamepad B on `node`, the top one: true once handled (overlays
## in the hosts sit outside main's input path, so they ask here from
## _unhandled_key_input).
func cancel_pressed(node: Node, event: InputEvent) -> bool:
	if not event.is_action_pressed(&"ui_cancel") or top() != node:
		return false
	node.get_viewport().set_input_as_handled()
	return true


## Closes the top overlay. False when nothing was open.
func close_top() -> bool:
	var n := top()
	if n == null:
		return false
	if n.has_method(&"dismiss"):
		n.dismiss()
	else:
		n.close()
	return true


## True when any closable overlay at or above `min_layer` is open.
func any_open(min_layer := Layer.SHEET) -> bool:
	for e in _live():
		if e.closable and e.layer >= min_layer and _open(e.node):
			return true
	return false


## The open overlays, bottom to top (tests and the debug panel).
func open_stack() -> Array[Node]:
	var open := _live().filter(func(e: Dictionary) -> bool: return _open(e.node))
	open.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _above(b, a))
	var out: Array[Node] = []
	for e in open:
		out.append(e.node)
	return out


## A full-screen, safe-area-inset parent for overlays of `layer`, drawn
## above lower layers and the HUD.
func host(layer: Layer) -> Control:
	if _hosts.has(layer) and is_instance_valid(_hosts[layer]):
		return _hosts[layer]
	var canvas := CanvasLayer.new()
	canvas.name = "UiStack%s" % Layer.keys()[layer].capitalize()
	canvas.layer = FIRST_CANVAS_LAYER + layer
	add_child(canvas)
	var area := SafeArea.new()
	area.name = "SafeArea"
	canvas.add_child(area)
	_hosts[layer] = area
	return area


func _live() -> Array[Dictionary]:
	var live: Array[Dictionary] = []
	for e in _entries:
		if is_instance_valid(e.node):
			live.append(e)
	if live.size() != _entries.size():
		_entries = live
	return live


func _open(n: Node) -> bool:
	if not n.is_inside_tree():
		return false
	if n.has_method(&"is_open"):
		return n.is_open()
	return n is CanvasItem and (n as CanvasItem).is_visible_in_tree()


func _above(a: Dictionary, b: Dictionary) -> bool:
	return a.layer > b.layer or (a.layer == b.layer and a.seq > b.seq)


func _layer_of(node: Node) -> int:
	for e in _entries:
		if e.node == node:
			return e.layer
	return -1


func _next() -> int:
	_seq += 1
	return _seq


func _on_visibility(node: Node) -> void:
	var shown := node is CanvasItem and (node as CanvasItem).visible
	if _layer_of(node) in [Layer.SHEET, Layer.PAGE, Layer.DIALOG, Layer.MENU]:
		(opened if shown else closed).emit(node)
	if shown:
		var owner_ := get_viewport().gui_get_focus_owner()
		if owner_ and not node.is_ancestor_of(owner_):
			_return_focus[node.get_instance_id()] = owner_.get_instance_id()
		raise(node)
		focus_first(node)
	else:
		changed.emit()
		_restore_focus(node)


## When an overlay closes with focus inside it, focus returns to where it
## was before, or to the overlay now on top.
func _restore_focus(node: Node) -> void:
	var id := node.get_instance_id()
	# Ids, not references: the old focus owner may be freed meanwhile.
	var back := instance_from_id(_return_focus.get(id, 0)) as Control
	_return_focus.erase(id)
	if not keyboard_nav:
		return
	var owner_ := get_viewport().gui_get_focus_owner()
	if owner_ and owner_.is_visible_in_tree() and not node.is_ancestor_of(owner_):
		return
	if back and back.is_visible_in_tree():
		_grab_later.call_deferred(back.get_instance_id())
	elif top():
		focus_first(top())
