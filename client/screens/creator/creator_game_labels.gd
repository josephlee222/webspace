class_name CreatorGameLabels
extends Control
## The names over the game's pieces while the Game tool is in use ("Red
## start", "Hold zone"), as rules call them. Chips are kept and moved; one that
## would cover a nearer one stacks above it, and one that leaves the world's
## area is left out. A chip stands in for its piece's marker.

const MOST := 32
const LIFT_M := 0.4
const FAR_M := 80.0
## One that would cover a nearer one goes above it, at most this often.
const STACK := 3
const STACK_GAP_DP := 2.0

var _chips: Array[ScrimChip] = []
var _items: Array[Dictionary] = []  # {at: Vector3, chip, view}


func _init() -> void:
	name = "GameLabels"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


## The game's pieces changed, or the tool did.
func show_state(m: CreatorModel) -> void:
	visible = m.is_ready() and m.tools.tool == CreatorTools.Tool.GAME and m.tools.game.is_on() and not m.walking
	var before := _items.duplicate()
	_items.clear()
	if visible:
		_list(m)
	for it in before:
		if is_instance_valid(it.view) and not _items.any(func(o: Dictionary) -> bool: return o.view == it.view):
			(it.view as CreatorPieceView).set_labelled(false)
	for i in range(_items.size(), _chips.size()):
		_chips[i].visible = false


func _list(m: CreatorModel) -> void:
	var pieces := m.tools.pieces
	var used := {}
	for r: Dictionary in m.tools.game.rules():
		for l in pieces.rule_lines(r):
			for f: Dictionary in l.def.get("fields", []):
				if f.type == "piece":
					used[l.line.get(f.name)] = true
	for it in pieces.items():
		var t := pieces.lib.template(it.kind)
		if it.fixed or not (t.get("category") == "games" or used.has(it.name)) or _items.size() >= MOST:
			continue
		var i := _items.size()
		if i >= _chips.size():
			_chips.append(ScrimChip.make("").as_data())
			add_child(_chips[i])
		var chip := _chips[i]
		chip.text = pieces.label(it.name)
		chip.icon_name = CreatorLibrary.icon_of(t)
		var team := CreatorPieces.team_number(String(pieces.settings(it.name).get("team", "")))
		var known := team > 0 and team <= pieces.teams().size()
		chip.icon_colour = Color.html(String(pieces.teams()[team - 1].colour)) if known else ScrimChip.PLAIN
		var view := m.stage.markers.view(it.name) if m.stage else null
		var box := view.world_bounds() if view else pieces.box_of(it.name)
		_items.append({at = Vector3(box.get_center().x, box.end.y + LIFT_M, box.get_center().z), chip = chip, view = view})


## Each frame: puts the chips over their pieces inside `world`.
func follow(camera: Camera3D, world: Rect2) -> void:
	if not visible or camera == null:
		return
	var eye := camera.global_position
	_items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return eye.distance_squared_to(a.at) < eye.distance_squared_to(b.at))
	var taken: Array[Rect2] = []
	for it in _items:
		var chip: ScrimChip = it.chip
		var s := chip.get_combined_minimum_size()
		var r := Rect2(camera.unproject_position(it.at) - Vector2(s.x * 0.5, s.y), s)
		var under := taken.find_custom(func(o: Rect2) -> bool: return o.intersects(r))
		for i in STACK:
			if under < 0:
				break
			r.position.y = taken[under].position.y - s.y - Ui.dp(STACK_GAP_DP)
			under = taken.find_custom(func(o: Rect2) -> bool: return o.intersects(r))
		chip.visible = under < 0 and not camera.is_position_behind(it.at) and eye.distance_to(it.at) < FAR_M and world.encloses(r)
		if is_instance_valid(it.view):
			(it.view as CreatorPieceView).set_labelled(chip.visible)
		if chip.visible:
			taken.append(r)
			chip.size = s
			chip.position = r.position.round()
