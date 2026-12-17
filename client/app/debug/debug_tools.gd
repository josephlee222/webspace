class_name DebugTools
extends Node
## The debug menu's Tools tab (plan M6.17): collision shapes, wireframe,
## portal and spawn markers, simulated latency, respawn, reload and clearing
## downloads. Every switch puts things back when turned off and in
## restore(), so a session with the tools used ends like one without.
## Holds no UI; DebugScreen draws the switches.

const MARKERS := &"DebugMarkers"
const MAX_LATENCY_MS := 1000

## Duck-typed so tests can hand in stubs: a SpaceRuntime, a PresenceSync
## (for .room, a RoomConnection) and a Respawner.
var runtime: Object
var presence: Object
var respawner: Object

var collisions := false
var wireframe := false
var markers := false
var latency_ms := 0

var _wireframes_made := false


func _init() -> void:
	name = "DebugTools"


func attach(rt: Object, pr: Object, rs: Object) -> void:
	runtime = rt
	presence = pr
	respawner = rs
	if runtime and runtime.has_signal(&"loaded") and not runtime.is_connected(&"loaded", _on_loaded):
		runtime.connect(&"loaded", _on_loaded)


func _exit_tree() -> void:
	# Leave the engine as found, without reloading anything.
	if collisions:
		get_tree().debug_collisions_hint = false
	if wireframe:
		get_viewport().debug_draw = Viewport.DEBUG_DRAW_DISABLED


## Collision shapes get their debug meshes when they are made, so the open
## space reloads.
func set_collisions(on: bool) -> void:
	if on == collisions:
		return
	collisions = on
	get_tree().debug_collisions_hint = on
	reload()


func set_wireframe(on: bool) -> void:
	if on == wireframe:
		return
	wireframe = on
	if on and not _wireframes_made:
		# Meshes keep wireframe data only when made after this call.
		RenderingServer.set_debug_generate_wireframes(true)
		_wireframes_made = true
		reload()
	get_viewport().debug_draw = Viewport.DEBUG_DRAW_WIREFRAME if on else Viewport.DEBUG_DRAW_DISABLED


func set_markers(on: bool) -> void:
	markers = on
	_clear_markers()
	if on:
		_build_markers()


## Holds incoming room snapshots back by `ms` (0 to MAX_LATENCY_MS).
func set_latency(ms: int) -> void:
	latency_ms = clampi(ms, 0, MAX_LATENCY_MS)
	apply_latency()


## Re-applies the latency to a room joined since (called at refresh rate).
func apply_latency() -> void:
	var room := _room()
	if room and room.has_method(&"set_simulated_latency_ms") and room.get_simulated_latency_ms() != latency_ms:
		room.set_simulated_latency_ms(latency_ms)


func respawn() -> void:
	if respawner:
		respawner.respawn()


func reload() -> void:
	if runtime and str(runtime.get(&"current_url")) != "":
		runtime.reload()


func clear_cache(done := Callable()) -> void:
	if runtime:
		runtime.clear_cache(done)
	elif done.is_valid():
		done.call()


## Everything back to normal.
func restore() -> void:
	set_collisions(false)
	set_wireframe(false)
	set_markers(false)
	set_latency(0)


func _room() -> Object:
	return presence.get(&"room") if presence else null


func _on_loaded(_url: String, _manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	if markers:
		set_markers.call_deferred(true)


func _clear_markers() -> void:
	var root := _space_root()
	var old := root.get_node_or_null(NodePath(MARKERS)) if root else null
	if old:
		old.get_parent().remove_child(old)
		old.free()


## A labelled post at each spawn point and over each portal.
func _build_markers() -> void:
	var root := _space_root()
	if root == null:
		return
	var holder := Node3D.new()
	holder.name = MARKERS
	holder.top_level = true  # markers sit at world positions
	root.add_child(holder)
	var info: SpaceInfo = runtime.get(&"current_info")
	if info:
		for id: String in info.spawn_points:
			var point := info.spawn_points[id] as Node3D
			if point:
				holder.add_child(_marker("spawn · %s" % id, point.global_position, Ui.color(&"accent")))
	for p: Node in root.find_children("*", "Portal", true, false):
		var portal := p as Portal
		var label := "portal → %s" % (portal.title if portal.title != "" else portal.uri)
		holder.add_child(_marker(label, portal.global_position, Ui.color(&"warn")))


func _space_root() -> Node3D:
	return runtime.get(&"current_root") as Node3D if runtime else null


static func _marker(text: String, at: Vector3, tint: Color) -> Node3D:
	var m := Node3D.new()
	m.position = at
	var post := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.05
	mesh.bottom_radius = 0.05
	mesh.height = 2.0
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = tint
	mat.no_depth_test = true
	mesh.material = mat
	post.mesh = mesh
	post.position.y = 1.0
	post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.add_child(post)
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.fixed_size = true
	l.pixel_size = 0.0015
	l.font_size = 24
	l.outline_size = 8
	l.modulate = tint
	l.position.y = 2.3
	m.add_child(l)
	return m
