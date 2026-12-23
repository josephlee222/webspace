class_name CreatorChecks
extends RefCounted
## The editor's own checks (docs/creating.md): quick local versions of what
## wsd's build and validate refuse, so a creator sees a problem while building,
## not after an upload. Test on server runs the real ones. Each problem says
## what to do and, where it has a place, gives a box for Show me.
##
## Problems stop a publish; warnings don't.

## Creator spaces fit in this many metres across (the plan's limit).
const MAX_SPAN_M := 128.0
## Warn when the build is this share of its budget.
const NEAR_BUDGET := 0.9
## A spawn this far over the nearest cube below is floating.
const FLOAT_M := 3.0

enum Level { PROBLEM, WARNING }


## The triangle budget `doc` sets.
static func budget(doc: Dictionary) -> int:
	var b: Variant = doc.get("budget", {})
	if b is Dictionary and (b as Dictionary).has("triangles"):
		return maxi(int(b.triangles), 1)
	return Contract.DEFAULT_SPACE_TRIANGLES


## Everything wrong with the source: [{id, level, text, where: AABB or
## null}], problems first. `triangles` is the stage's count.
static func run(doc: Dictionary, world: WebspaceVoxelWorld, triangles: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var whole: Variant = space_box(world)
	var cubes := 0
	for i in world.layer_count():
		cubes += world.layer_cubes(i)
	if cubes == 0:
		out.append(_item(&"empty", Level.PROBLEM, translate("The space has no cubes yet. Place some to make a floor."), null))
	var max_tris := budget(doc)
	if triangles > max_tris:
		out.append(_item(&"budget", Level.PROBLEM, translate("%s triangles is over the budget of %s. Remove cubes, or make big flat areas one colour.")
			% [String.num_int64(triangles), String.num_int64(max_tris)], whole))
	elif triangles > max_tris * NEAR_BUDGET:
		out.append(_item(&"budget_near", Level.WARNING, translate("%s of %s triangles used.")
			% [String.num_int64(triangles), String.num_int64(max_tris)], whole))
	if whole != null:
		var w: AABB = whole
		if w.size.x > MAX_SPAN_M + 0.001 or w.size.z > MAX_SPAN_M + 0.001:
			out.append(_item(&"too_wide", Level.PROBLEM, translate("The space is %d × %d m; spaces fit in %d × %d m. Remove cubes at the far edges.")
				% [ceili(w.size.x), ceili(w.size.z), int(MAX_SPAN_M), int(MAX_SPAN_M)], w))
	var pieces := CreatorPieces.new(doc)
	_check_spawns(pieces.spawn_points(), world, out)
	for p in pieces.problems():
		out.append(_item(&"piece", Level.PROBLEM, p.text, pieces.box_of(p.name) if p.name != "" else null))
	var game := CreatorGame.new()
	game.reset(pieces, null)
	for p in CreatorGameCheck.problems(game):
		out.append(_item(&"game", Level.PROBLEM, translate("Rule %d: %s") % [p.rule + 1, p.text] if p.rule >= 0 else p.text, null))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.level) < int(b.level))
	return out


## Whether any item stops a publish.
static func blocks(items: Array[Dictionary]) -> bool:
	for p in items:
		if p.level == Level.PROBLEM:
			return true
	return false


## How the triangles stand: over the budget, near it or fine.
static func budget_tone(items: Array[Dictionary]) -> StringName:
	for p in items:
		if p.id == &"budget":
			return &"danger"
		if p.id == &"budget_near":
			return &"warn"
	return &"good"


## The box round every layer's cubes, metres; null when there are none.
static func space_box(world: WebspaceVoxelWorld) -> Variant:
	var out: Variant = null
	for i in world.layer_count():
		var e: Dictionary = world.layer_extent(i)
		if e.is_empty():
			continue
		var v := world.layer_voxel(i)
		var o := world.layer_origin(i)
		var lo: Vector3i = e.lo
		var hi: Vector3i = e.hi
		var box := AABB(o + Vector3(lo) * v, Vector3(hi - lo + Vector3i.ONE) * v)
		out = box if out == null else (out as AABB).merge(box)
	return out


static func _check_spawns(spawns: Array[Dictionary], world: WebspaceVoxelWorld, out: Array[Dictionary]) -> void:
	if spawns.is_empty():
		out.append(_item(&"no_spawn", Level.PROBLEM, translate("The space needs a spawn point, where visitors arrive. Add one from Pieces."), null))
		return
	var solid := PackedInt32Array()
	for i in world.layer_count():
		solid.append(i)
	for s in spawns:
		var at: Vector3 = s.position
		var name: String = s.title
		var here := AABB(at - Vector3(0.4, 0.0, 0.4), Vector3(0.8, 1.8, 0.8))
		# Feet inside a cube: pick up from just below the feet.
		var inside: Dictionary = world.pick(solid, at + Vector3(0, 0.05, 0), Vector3.UP, 1.6)
		if inside.get("hit", false):
			out.append(_item(&"spawn_blocked", Level.PROBLEM, translate("Spawn “%s” is inside cubes. Move it or clear the cubes round it.") % name, here))
			continue
		var below: Dictionary = world.pick(solid, at + Vector3(0, 0.05, 0), Vector3.DOWN, FLOAT_M)
		if not below.get("hit", false):
			out.append(_item(&"spawn_floating", Level.WARNING, translate("Spawn “%s” has no floor under it: visitors will fall.") % name, here))


static func _item(id: StringName, level: Level, text: String, where: Variant) -> Dictionary:
	return {id = id, level = level, text = text, where = where}



## Text for people, in their language (static code has no tr()).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
