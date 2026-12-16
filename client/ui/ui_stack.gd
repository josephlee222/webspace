extends Node
## The overlay manager (UI kit 2, K1), registered as the `UiStack` autoload.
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

signal changed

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

var _entries: Array[Dictionary] = []  # {node, layer, seq, closable}
var _seq := 0
var _hosts := {}  # Layer -> SafeArea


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


func untrack(node: Node) -> void:
	for i in range(_entries.size() - 1, -1, -1):
		if _entries[i].node == node:
			_entries.remove_at(i)
	changed.emit()


func is_tracked(node: Node) -> bool:
	return _entries.any(func(e: Dictionary) -> bool: return e.node == node)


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


func _next() -> int:
	_seq += 1
	return _seq


func _on_visibility(node: Node) -> void:
	if node is CanvasItem and (node as CanvasItem).visible:
		raise(node)
	else:
		changed.emit()
