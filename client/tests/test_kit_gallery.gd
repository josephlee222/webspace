extends GutTest
## 0.4.0 M26.31: the gallery shows every kit control. Each script in
## res://ui/kit that makes a Control must have an instance in the gallery,
## or open from one of its buttons (overlays). No list to keep: helpers
## that are not Controls (B's static builders, engines, models) are
## skipped by their type, and a new control fails here until the gallery
## shows it.

const KIT := "res://ui/kit"


func after_each() -> void:
	_close_all()


func _close_all() -> void:
	Snackbar.clear_all()
	while UiStack.close_top():
		pass
	for n in get_tree().root.get_children():
		if n is Sheet or n is TransitionCurtain:
			n.queue_free()
	for layer: int in UiStack.Layer.values():
		for c in UiStack.host(layer).get_children():
			c.queue_free()


## The kit's Control classes by name.
static func kit_controls() -> Array[StringName]:
	var out: Array[StringName] = []
	for f in DirAccess.get_files_at(KIT):
		if not f.ends_with(".gd"):
			continue
		var s := load("%s/%s" % [KIT, f]) as Script
		var cls := s.get_global_name()
		if cls != &"" and ClassDB.is_parent_class(s.get_instance_base_type(), &"Control"):
			out.append(cls)
	return out


## Every kit class an instance under `root` is, counting what it extends
## (a Snackbar shows MessageCard too).
static func shown_in(root: Node, into: Dictionary) -> void:
	var s := root.get_script() as Script
	while s:
		if s.get_global_name() != &"":
			into[s.get_global_name()] = true
		s = s.get_base_script()
	for c in root.get_children(true):
		shown_in(c, into)


func test_every_kit_control_is_in_the_gallery() -> void:
	var g := KitGallery.new()
	g.size = Vector2(1280, 4000)
	add_child_autofree(g)
	await wait_process_frames(2)
	var shown := {}
	shown_in(g, shown)
	# Overlays and messages open from the gallery's buttons.
	for b in (g.sections["Overlays"] as Node).find_children("*", "Button", true, false):
		if not (b as Button).pressed.get_connections().is_empty():
			(b as Button).pressed.emit()
			await wait_process_frames(1)
			shown_in(get_tree().root, shown)  # hosts, and sheets put on the root
			_close_all()
	var missing: Array[StringName] = []
	for cls in kit_controls():
		if not shown.has(cls):
			missing.append(cls)
	assert_eq(missing, [] as Array[StringName], "kit controls the gallery does not show: %s" % ", ".join(missing))
