class_name SpaceSets
extends Node
## The space's prop sets in the app: many copies of a few small models at fixed
## points (a field of plots). Each item shows one of its set's models, or none,
## and may carry a floating label; the room changes items (LogicSet) and the
## visitor presses them by index.
##
## - A model is fetched once (the asset cache) and drawn with one
##   MultiMeshInstance3D per mesh part for every set that uses it, so a
##   set of 256 plots costs a few draw calls, not 256 nodes.
## - Labels: only the LABELS nearest the camera show (Label3D), picked
##   again every LABEL_EVERY seconds.
## - A set with `spin` holds things to pick up: SetSpin turns and bobs them,
##   grows them in when they come back and shrinks them away when taken.
## - Interact targets are "set#index" (key()); SpaceLogic sends the set's
##   name and the index.
##
## SpaceLogic owns it.

## Labelled items shown at once.
const LABELS := 16
const LABEL_EVERY := 0.25
const LABEL_GAP := 0.25
const LABEL_FONT := 40
const LABEL_PIXEL := 0.004
const LABEL_OUTLINE := 10
## Labels further than this fade out.
const LABEL_RANGE := 18.0
## The server's limit on a set model's file.
const MODEL_MAX_BYTES := 1024 * 1024
const MODEL_PRIORITY := 12
const SEP := "#"

var def: LogicDef
## The space's root node: items stand in its space, like logic.json's points.
var root: Node3D
## SpaceRuntime.fetch_asset / release_asset, url -> absolute url.
var fetch: Callable
var release: Callable
var resolve: Callable = func(url: String) -> String: return url
var origins: Array = []
## set -> Array of [model, label]: what each item shows now.
var items := {}
## Turns, bobs, grows and shrinks the items of sets with `spin`.
var spin := SetSpin.new()

## url -> {parts: [[Mesh, Transform3D, Material]], box: AABB}, or null (it failed).
var _models := {}
var _loading := {}
## set -> {model -> [MultiMeshInstance3D...]} (one per mesh part)
var _drawn := {}
var _order := {}  # set -> {model -> [item...]}: which item each instance is
var _dirty := {}
var _labels: Array[Label3D] = []
var _label_wait := 0.0
var _gen := 0


func _init() -> void:
	name = "Sets"


## "plots#4": the interact target of item 4 of set plots.
static func key(set_name: String, index: int) -> String:
	return "%s%s%d" % [set_name, SEP, index]


## [set, index] of a key, or ["", -1].
static func split(target: String) -> Array:
	var at := target.rfind(SEP)
	if at <= 0 or not target.substr(at + 1).is_valid_int():
		return ["", -1]
	return [target.left(at), int(target.substr(at + 1))]


## Shows `d`'s sets under `root` as logic.json starts them.
func set_def(d: LogicDef) -> void:
	_free_drawn()
	def = d
	if d == null:
		return
	reset()
	for s: String in d.sets:
		for m: String in d.sets[s].models:
			_load(String(d.sets[s].models[m]))


## A full state is coming: items go back to logic.json's start.
func reset() -> void:
	items.clear()
	if def == null:
		return
	for s: String in def.sets:
		var e: Dictionary = def.sets[s]
		var list := []
		for i in e.points.size():
			list.append([e.initial, e.labels[i] if i < e.labels.size() else ""])
		items[s] = list
		_dirty[s] = true
		if e.spin:
			spin.start(s, list)


## The room's word on set `s` (a "logic" event's sets entry): {full, items: {index: {model, label}}}.
func apply(s: String, st: Dictionary) -> void:
	if def == null or not items.has(s):
		return
	var list: Array = items[s]
	if st.get("full", false):
		for i in list.size():
			list[i] = ["", ""]
	var got: Dictionary = st.get("items", {})
	for i: int in got:
		if i >= 0 and i < list.size():
			var it: Dictionary = got[i]
			var model := String(it.get("model", ""))
			list[i] = [model if def.sets[s].models.has(model) else "", String(it.get("label", ""))]
	if def.sets[s].spin:
		if st.get("full", false):
			spin.start(s, list)
		else:
			spin.changed(s, list)
	_dirty[s] = true
	_label_wait = 0.0


## True while a model is still being fetched or read.
func loading() -> bool:
	return not _loading.is_empty()


func clear() -> void:
	_gen += 1
	_free_drawn()
	def = null
	items.clear()
	_models.clear()
	_loading.clear()


## Items you can press within reach of `at` (world): [[distance, key]...].
func in_reach(at: Vector3) -> Array:
	var out := []
	if def == null or not _rooted():
		return out
	var local := root.global_transform.affine_inverse() * at
	for s: String in items:
		var e: Dictionary = def.sets[s]
		if e.prompts.is_empty():
			continue
		var list: Array = items[s]
		for i in list.size():
			if e.prompts.get(list[i][0], "") == "":
				continue
			var d: float = local.distance_to(e.points[i])
			if d <= e.range:
				out.append([d, key(s, i)])
	return out


func can_press(target: String) -> bool:
	return prompt(target) != ""


## The prompt of the item `target` now ("" when it can't be pressed).
func prompt(target: String) -> String:
	var at := split(target)
	if def == null or not items.has(at[0]) or at[1] < 0 or at[1] >= (items[at[0]] as Array).size():
		return ""
	return String(def.sets[at[0]].prompts.get(items[at[0]][at[1]][0], ""))


## Where an item's model is (its middle), in the world.
func position_of(target: String) -> Vector3:
	var box := box_of(target)
	return box.get_center() if box.has_volume() else Vector3.ZERO


## An item's model's box in the world (empty while it loads).
func box_of(target: String) -> AABB:
	var at := split(target)
	if def == null or not items.has(at[0]) or not _rooted():
		return AABB()
	var list: Array = items[at[0]]
	if at[1] < 0 or at[1] >= list.size():
		return AABB()
	var m: Variant = _model_of(at[0], String(list[at[1]][0]))
	if m == null:
		return AABB()
	return root.global_transform * (_place(at[0], at[1]) * (m.box as AABB))


func _process(delta: float) -> void:
	if def == null or not _rooted():
		return
	for s: String in spin.step(delta):
		_dirty[s] = true  # something taken has shrunk away
	for s: String in _dirty.keys():
		_draw(s)
	_dirty.clear()
	_turn()
	_label_wait -= delta
	if _label_wait <= 0.0:
		_label_wait = LABEL_EVERY
		_show_labels()


## An item's place in root's space: its point, turned by the set's yaw.
func _place(s: String, i: int) -> Transform3D:
	var e: Dictionary = def.sets[s]
	return Transform3D(Basis(Vector3.UP, deg_to_rad(e.yaw)), e.points[i])


## Lays out set `s`'s models: each model's items go in its MultiMeshes.
func _draw(s: String) -> void:
	var e: Dictionary = def.sets[s]
	var by_model := {}
	var list: Array = items[s]
	for i in list.size():
		var shown: String = spin.model_of(s, i) if e.spin else list[i][0]
		if shown != "":
			if not by_model.has(shown):
				by_model[shown] = []
			by_model[shown].append(i)
	_order[s] = by_model
	var drawn: Dictionary = _drawn.get(s, {})
	_drawn[s] = drawn
	for m: String in e.models:
		var model: Variant = _model_of(s, m)
		if model == null:
			continue
		if not drawn.has(m):
			drawn[m] = _instances(s, m, model, list.size())
		var at: Array = by_model.get(m, [])
		var parts: Array = model.parts
		for p in parts.size():
			var mm := (drawn[m][p] as MultiMeshInstance3D).multimesh
			for n in at.size():
				var place := _place(s, at[n])
				if e.spin:
					place = spin.place(s, at[n], place)
				mm.set_instance_transform(n, place * (parts[p][1] as Transform3D))
			mm.visible_instance_count = at.size()


## Moves the spinning items near the camera to where they are this frame. The
## others keep still: nobody sees a coin turn from across the space.
func _turn() -> void:
	var cam := get_viewport().get_camera_3d() if not spin.is_empty() and is_inside_tree() else null
	if cam == null:
		return
	var eye := root.global_transform.affine_inverse() * cam.global_position
	var left := SetSpin.MOST
	for s: String in _order:
		if not def.sets[s].spin:
			continue
		var points: PackedVector3Array = def.sets[s].points
		for m: String in _order[s]:
			var model: Variant = _model_of(s, m)
			if model == null or not _drawn[s].has(m):
				continue
			var at: Array = _order[s][m]
			for n in at.size():
				if left <= 0 or points[at[n]].distance_squared_to(eye) > SetSpin.NEAR_M * SetSpin.NEAR_M:
					continue
				left -= 1
				var place := spin.place(s, at[n], _place(s, at[n]))
				for p in model.parts.size():
					(_drawn[s][m][p] as MultiMeshInstance3D).multimesh.set_instance_transform(n,
						place * (model.parts[p][1] as Transform3D))


func _instances(s: String, m: String, model: Dictionary, count: int) -> Array:
	var out := []
	for part: Array in model.parts:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part[0]
		mm.instance_count = count
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%s" % [s, m]
		mmi.multimesh = mm
		if part[2]:
			mmi.material_override = part[2]
		if def.sets[s].spin:  # else Godot measures it again at every turn
			mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF  # they move every drawn frame
			mmi.custom_aabb = _reach(s, part[0].get_aabb(), part[1])
		root.add_child(mmi)
		out.append(mmi)
	return out


## A box all of set `s`'s items stay in however they turn and bob: one part's
## box `part` at `at` in the model, round every point.
func _reach(s: String, part: AABB, at: Transform3D) -> AABB:
	var far := 0.0
	for i in 8:
		far = maxf(far, (at * part.get_endpoint(i)).length())
	var points: PackedVector3Array = def.sets[s].points
	var box := AABB(points[0], Vector3.ZERO)
	for p in points:
		box = box.expand(p)
	return box.grow(far + SetSpin.LIFT_M + SetSpin.GONE_M)


## The loaded model `m` of set `s`, or null while it loads (or if it failed).
func _model_of(s: String, m: String) -> Variant:
	if m == "" or not def.sets[s].models.has(m):
		return null
	return _models.get(resolve.call(String(def.sets[s].models[m])))


func _load(ref: String) -> void:
	var url: String = resolve.call(ref)
	if url == "" or _models.has(url) or _loading.has(url) or not fetch.is_valid():
		return
	_loading[url] = true
	var gen := _gen
	var got: Dictionary = await fetch.call(url, "", 0, MODEL_PRIORITY, origins, MODEL_MAX_BYTES)
	var model: Variant = null
	if got.get("ok", false) and gen == _gen:
		model = await _read(String(got.path))
	if got.get("ok", false) and release.is_valid():
		release.call(got.pin)
	if gen != _gen:
		return
	_loading.erase(url)
	_models[url] = model
	if model == null:
		print("webspace: set model %s: %s" % [ref, got.get("message", "not a model")])
	for s: String in items:
		_dirty[s] = true


## A .glb's mesh parts, with where each sits in the model.
static func _read(path: String) -> Variant:
	var r := await SpaceLoader.new().load_glb(path)
	if not r.ok():
		return null
	var parts := []
	var box := AABB()
	for mi: MeshInstance3D in r.root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var t := Transform3D.IDENTITY
		var n: Node = mi
		while n != r.root and n is Node3D:
			t = (n as Node3D).transform * t
			n = n.get_parent()
		parts.append([mi.mesh, t, mi.material_override])
		var b := t * mi.mesh.get_aabb()
		box = b if parts.size() == 1 else box.merge(b)
	r.root.free()
	return {parts = parts, box = box} if not parts.is_empty() else null


## The LABELS labelled items nearest the camera get a Label3D, sized to
## stay readable (WorldText).
func _show_labels() -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var near := []
	if cam:
		var eye := root.global_transform.affine_inverse() * cam.global_position
		for s: String in items:
			var list: Array = items[s]
			for i in list.size():
				if list[i][1] != "":
					near.append([eye.distance_squared_to(def.sets[s].points[i]), s, i])
		near.sort()
	while _labels.size() < mini(near.size(), LABELS):
		_labels.append(_new_label())
	for n in _labels.size():
		var l := _labels[n]
		l.visible = n < near.size()
		if l.visible:
			var s: String = near[n][1]
			var i: int = near[n][2]
			var m: Variant = _model_of(s, String(items[s][i][0]))
			var top: float = (m.box as AABB).end.y if m else 0.0
			l.text = String(items[s][i][1])
			l.position = (def.sets[s].points[i] as Vector3) + Vector3.UP * (top + LABEL_GAP)
			WorldText.fit(l, LABEL_FONT * LABEL_PIXEL, cam)  # readable near and far (v0.3.1)


func _new_label() -> Label3D:
	var l := Label3D.new()
	l.name = "SetLabel"
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.font_size = LABEL_FONT
	l.pixel_size = LABEL_PIXEL
	l.outline_size = LABEL_OUTLINE
	l.visibility_range_end = LABEL_RANGE
	l.visibility_range_end_margin = 2.0
	l.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(l)
	return l


func _rooted() -> bool:
	return root != null and is_instance_valid(root) and root.is_inside_tree()


func _free_drawn() -> void:
	for d: Dictionary in _drawn.values():
		for list: Array in d.values():
			for mmi: Node in list:
				if is_instance_valid(mmi):
					mmi.queue_free()
	_drawn.clear()
	_order.clear()
	_dirty.clear()
	spin.clear()
	for l in _labels:
		if is_instance_valid(l):
			l.queue_free()
	_labels.clear()
