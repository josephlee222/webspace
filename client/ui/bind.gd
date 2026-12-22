class_name Bind
extends RefCounted
## Ties a view to a model. The connection lasts as long as the view is in the
## tree, so a view freed by Router.trim() or a test never gets a call on a
## freed node.
##
##     Bind.changed(self, model, _render)  # renders now and on every change


## Calls `refresh` now and whenever `model.changed` fires, while `view` is
## in the tree.
static func changed(view: Node, model: Object, refresh: Callable) -> void:
	on(view, model.changed, refresh)
	refresh.call()


## Runs `place` (a method without arguments) when `view` is resized and when the
## UI size changes: whatever it measured has another size then.
static func layout(view: Control, place: Callable) -> void:
	view.resized.connect(place)
	rescaled(view, place)


## Runs `place` when the UI size changes, and again a frame later, when wrapped
## texts know their height and containers have shrunk back.
static func rescaled(view: Control, place: Callable) -> void:
	on(view, Ui.scale_changed, func(_s: float) -> void:
		place.call()
		next_frame(view, place))


## Runs `place` once on the next frame, however often it is asked for.
static func next_frame(view: Node, place: Callable) -> void:
	var frame := view.get_tree().process_frame
	if not frame.is_connected(place):
		frame.connect(place, CONNECT_ONE_SHOT)


## Connects `sig` to `callable` while `view` is in the tree (connected
## again if the view comes back).
static func on(view: Node, sig: Signal, callable: Callable) -> void:
	if view.is_inside_tree() and not sig.is_connected(callable):
		sig.connect(callable)
	view.tree_entered.connect(func() -> void:
		if not sig.is_connected(callable):
			sig.connect(callable))
	view.tree_exiting.connect(func() -> void:
		if sig.is_connected(callable):
			sig.disconnect(callable))
