class_name LogicScene
extends Node
## Draws space logic's state into the space's scene (v0.2 M10.11): things
## shown, hidden, moved (tweened by the room's clock) and animated, light
## groups switched through SpaceLights. It changes the scene only; it never
## runs author code and never decides anything (the room does).
##
## Nodes are found by their glTF names (Godot's import cleans a name the
## way String.validate_node_name() does) in the space's root and in each
## streamed chunk as it arrives.

## Server-clock seconds now (PresenceSync.now_unix, or the device clock).
const PULSE_SCALE := 0.9
const PULSE_SECONDS := 0.18

var clock: Callable = func() -> float: return Time.get_unix_time_from_system()
var lights: SpaceLights

class Thing:
	var nodes: Array[Node3D] = []
	## Each node's global position where the scene put it.
	var bases: Array[Vector3] = []
	var visible := true
	var offset := Vector3.ZERO
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var start := 0.0  # device seconds (Time.get_ticks_msec) the tween began
	var seconds := 0.0
	var anim := ""
	var anim_start := 0.0


var def: LogicDef
var things := {}  # name -> Thing
var light_nodes := {}  # group name -> Array[Light3D]
var _roots: Array[Node3D] = []
var _players: Array[AnimationPlayer] = []
var _moving := {}  # thing name -> true
## The room's latest state for each group (applied again to late chunks).
var _thing_state := {}
var _light_state := {}


func _ready() -> void:
	set_process(false)


## The definition arrived (or a new space opened: null). A state the room
## sent first (it can be quicker than the file) is drawn now.
func set_def(d: LogicDef) -> void:
	var kept_things := _thing_state.duplicate()
	var kept_lights := _light_state.duplicate()
	def = d
	things.clear()
	light_nodes.clear()
	_moving.clear()
	set_process(false)
	if d == null:
		return
	for name: String in d.things:
		things[name] = Thing.new()
	for name: String in d.lights:
		light_nodes[name] = [] as Array[Light3D]
	for root in _roots:
		_index(root)
	reset()
	for name: String in kept_things:
		apply_thing(name, kept_things[name])
	for name: String in kept_lights:
		apply_light(name, kept_lights[name])


## A scene came in: the space's root or a streamed chunk.
func add_root(root: Node3D) -> void:
	if root in _roots:
		return
	_roots.append(root)
	root.tree_exiting.connect(_forget.bind(root), CONNECT_ONE_SHOT)
	if def:
		_index(root)
		# What the room said so far applies to the new nodes too.
		for name: String in _thing_state:
			apply_thing(name, _thing_state[name])
		for name: String in _light_state:
			apply_light(name, _light_state[name])


## The space closed.
func clear() -> void:
	_roots.clear()
	_players.clear()
	_thing_state.clear()
	_light_state.clear()
	set_def(null)


## Everything as logic.json starts it (offline, or before a full state).
func reset() -> void:
	_thing_state.clear()
	_light_state.clear()
	if def == null:
		return
	for name: String in things:
		var t: Thing = things[name]
		t.anim = ""
		t.offset = Vector3.ZERO
		t.to = Vector3.ZERO
		_place(t)
		_show(t, def.things[name].visible)
	_moving.clear()
	set_process(false)
	for name: String in light_nodes:
		var d: Dictionary = def.lights[name]
		_switch(name, d.on, d.color, d.energy)


## One thing's state from the room: {visible, moved, position,
## move_seconds, move_start_ms, anim, loop, anim_start_ms}.
func apply_thing(name: String, st: Dictionary) -> void:
	_thing_state[name] = st
	var t: Thing = things.get(name)
	if t == null:
		return
	_show(t, bool(st.get("visible", true)))
	var target: Vector3 = st.get("position", Vector3.ZERO) if st.get("moved", false) else Vector3.ZERO
	if target != t.to:
		var seconds := float(st.get("move_seconds", 0.0))
		var left: float = seconds - (clock.call() - int(st.get("move_start_ms", 0)) / 1000.0)
		t.from = t.offset
		t.to = target
		t.seconds = minf(left, seconds)
		t.start = Time.get_ticks_msec() / 1000.0
		if t.seconds <= 0.0:
			t.offset = target
			_place(t)
		else:
			_moving[name] = true
			set_process(true)
	var anim := String(st.get("anim", ""))
	var anim_start := int(st.get("anim_start_ms", 0)) / 1000.0
	if anim != "" and (anim != t.anim or anim_start != t.anim_start):
		t.anim = anim
		t.anim_start = anim_start
		_play(anim, bool(st.get("loop", false)), clock.call() - anim_start)


## One light group's state from the room: {on, color ("" = the scene's),
## energy (below 0 = the scene's)}.
func apply_light(name: String, st: Dictionary) -> void:
	_light_state[name] = st
	if not light_nodes.has(name):
		return
	var color: Variant = null
	var html := String(st.get("color", ""))
	if html != "" and Color.html_is_valid(html):
		color = Color.html(html)
	_switch(name, bool(st.get("on", true)), color, float(st.get("energy", -1.0)))


## The nodes of a thing (interactables use them too), by node name.
func nodes_named(names: PackedStringArray) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var want := {}
	for n in names:
		want[n.validate_node_name()] = true
	for root in _roots:
		if not is_instance_valid(root):
			continue
		if want.has(String(root.name)):
			out.append(root)
		for node in root.find_children("*", "Node3D", true, false):
			if want.has(String(node.name)):
				out.append(node as Node3D)
	return out


## A quick dip of `nodes` (a pressed button), shown before the room answers.
func pulse(nodes: Array[Node3D]) -> void:
	for node in nodes:
		if not is_instance_valid(node) or node.has_meta(&"ws_pulsing"):
			continue
		node.set_meta(&"ws_pulsing", true)
		var scale := node.scale
		var tw := node.create_tween()
		tw.tween_property(node, "scale", scale * PULSE_SCALE, PULSE_SECONDS * 0.4)
		tw.tween_property(node, "scale", scale, PULSE_SECONDS * 0.6)
		tw.finished.connect(node.remove_meta.bind(&"ws_pulsing"))


## Where the space's root puts a point given in space coordinates.
func to_world(p: Vector3) -> Vector3:
	for root in _roots:
		if is_instance_valid(root) and root.is_inside_tree():
			return root.global_transform * p
	return p


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for name: String in _moving.keys():
		var t: Thing = things.get(name)
		if t == null:
			_moving.erase(name)
			continue
		var k := clampf((now - t.start) / maxf(t.seconds, 0.001), 0.0, 1.0)
		t.offset = t.from.lerp(t.to, ease(k, -2.0))  # ease in and out
		_place(t)
		if k >= 1.0:
			_moving.erase(name)
	if _moving.is_empty():
		set_process(false)


func _index(root: Node3D) -> void:
	for player in root.find_children("*", "AnimationPlayer", true, false):
		_players.append(player as AnimationPlayer)
	for name: String in things:
		var t: Thing = things[name]
		for node in _find(root, def.things[name].nodes):
			if node in t.nodes:
				continue
			t.nodes.append(node)
			t.bases.append(node.global_position)
			node.visible = t.visible
			if t.offset != Vector3.ZERO:
				node.global_position = t.bases[-1] + t.offset
	for name: String in light_nodes:
		var list: Array = light_nodes[name]
		for node in _find(root, def.lights[name].nodes):
			if node is Light3D and node not in list:
				list.append(node)


func _find(root: Node3D, names: PackedStringArray) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var want := {}
	for n in names:
		want[n.validate_node_name()] = true
	if want.has(String(root.name)):
		out.append(root)
	for node in root.find_children("*", "Node3D", true, false):
		if want.has(String(node.name)):
			out.append(node as Node3D)
	return out


func _show(t: Thing, on: bool) -> void:
	t.visible = on
	for node in t.nodes:
		if is_instance_valid(node):
			node.visible = on


func _place(t: Thing) -> void:
	for i in t.nodes.size():
		var node := t.nodes[i]
		if is_instance_valid(node) and node.is_inside_tree():
			node.global_position = t.bases[i] + t.offset


func _switch(name: String, on: bool, color: Variant, energy: float) -> void:
	for light: Light3D in light_nodes.get(name, []):
		if not is_instance_valid(light):
			continue
		# A lamp of SpaceLights keeps its quality and distance rules; any
		# other light (a sun, say) just switches.
		if lights == null or not lights.set_override(light, on, color, energy):
			light.visible = on
			if color is Color:
				light.light_color = color


## Plays one of the scene's animations from `elapsed` seconds in, so a
## visitor who joins late sees it where everyone else does.
func _play(anim: String, loop: bool, elapsed: float) -> void:
	for player in _players:
		if not is_instance_valid(player) or not player.has_animation(anim):
			continue
		var a := player.get_animation(anim)
		a.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
		var at := maxf(elapsed, 0.0)
		if loop and a.length > 0.0:
			at = fmod(at, a.length)
		elif at >= a.length:
			at = a.length
		player.play(anim)
		player.seek(at, true)
		return


func _forget(root: Node3D) -> void:
	_roots.erase(root)
	_players = _players.filter(func(p: AnimationPlayer) -> bool:
		return is_instance_valid(p) and not root.is_ancestor_of(p))
	for name: String in things:
		var t: Thing = things[name]
		for i in range(t.nodes.size() - 1, -1, -1):
			if not is_instance_valid(t.nodes[i]) or root.is_ancestor_of(t.nodes[i]) or t.nodes[i] == root:
				t.nodes.remove_at(i)
				t.bases.remove_at(i)
