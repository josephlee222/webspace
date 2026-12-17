class_name Bind
extends RefCounted
## Ties a view to a model (UI structure plan, S1). The connection lasts as
## long as the view is in the tree, so a view freed by Router.trim() or a
## test never gets a call on a freed node.
##
##     Bind.changed(self, model, _render)  # renders now and on every change


## Calls `refresh` now and whenever `model.changed` fires, while `view` is
## in the tree.
static func changed(view: Node, model: Object, refresh: Callable) -> void:
	on(view, model.changed, refresh)
	refresh.call()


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
