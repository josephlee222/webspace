class_name TrafficLane
extends Node3D
## A traffic lane (docs/voxel-spaces.md#traffic): `count` cars spaced evenly
## along a path, round and round or back and forth, at a steady speed. Each
## lane model is one MultiMesh drawn with traffic.gdshader, which places every
## car from `phase`; this node only works out `phase` from the shared clock
## each frame, so a lane of any length costs a few uniform writes and one draw
## per model. Every visitor in a room sees the same cars in the same places
## (the room's clock).
##
## WsTrafficExtension makes lanes from "ws:traffic" node extras; the voxel
## kit writes them (spacegen.traffic).

const SHADER := preload("res://runtime/traffic/traffic.gdshader")
## On each car's MultiMeshInstance3D: how far its cars reach from the
## lane's middle (m), so QualityManager can draw a lane while any of it is
## within the tier's traffic distance (apply_distance).
const META := &"ws_traffic_reach"

## func() -> float, Unix seconds: the device clock, or the room's
## (the app sets PresenceSync.now_unix). Read once a frame for every lane.
static var clock: Callable = Time.get_unix_time_from_system:
	set(c):
		clock = c
		_clock_frame = -1  # a new clock is read at once
static var _clock_frame := -1
static var _clock_now := 0.0

var speed := 1.0
## Metres before a car is back where it started.
var travel := 1.0
var _materials: Array[ShaderMaterial] = []


## A lane's settings from node extras: {path: PackedVector3Array, loop,
## speed, count}, or {} when they are unusable.
static func read(extras: Variant) -> Dictionary:
	if not extras is Dictionary:
		return {}
	var path_v: Variant = extras.get("path")
	var speed_v: Variant = extras.get("speed")
	var count_v: Variant = extras.get("count")
	var loop_v: Variant = extras.get("loop", true)
	if not (path_v is Array and (speed_v is float or speed_v is int) and (count_v is float or count_v is int)
			and loop_v is bool):
		return {}
	var path := PackedVector3Array()
	for p: Variant in path_v:
		if not (p is Array and p.size() == 3 and p.all(func(v: Variant) -> bool: return v is float or v is int)):
			return {}
		path.append(Vector3(p[0], p[1], p[2]))
	var count := int(count_v)
	if path.size() < 2 or path.size() > Contract.MAX_LANE_POINTS or count < 1 or count > Contract.MAX_LANE_CARS \
			or float(speed_v) < Contract.MIN_LANE_SPEED or float(speed_v) > Contract.MAX_LANE_SPEED:
		return {}
	return {"path": path, "loop": loop_v, "speed": float(speed_v), "count": count}


## A lane drawing `models` (each a list of the model's meshes; their
## surface materials become traffic materials) along data's path. Built off
## the tree, on the loader's worker thread.
static func make(data: Dictionary, models: Array) -> TrafficLane:
	var lane := TrafficLane.new()
	lane.name = "Cars"
	var path: PackedVector3Array = data.path.duplicate()
	if data.loop:
		path.append(path[0])
	var points := PackedVector4Array()
	var along := 0.0
	var box := AABB(path[0], Vector3.ZERO)
	for i in path.size():
		if i > 0:
			along += path[i].distance_to(path[i - 1])
		points.append(Vector4(path[i].x, path[i].y, path[i].z, along))
		box = box.expand(path[i])
	lane.speed = data.speed
	lane.travel = along if data.loop else along * 2.0
	var count: int = data.count
	for m in models.size():
		var offsets := offsets_of(m, models.size(), count)
		for mesh: Mesh in models[m]:
			lane._add_cars(mesh, offsets, points, along, box)
	return lane


## Where model m's cars are behind the first car, as fractions of the lane:
## the cars are evenly spaced, and the models take turns.
static func offsets_of(m: int, models: int, count: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in range(m, count, models):
		out.append(float(i) / count)
	return out


## Sets each car mesh's visibility range for a draw distance in metres
## (0: no limit).
static func apply_distance(geometry: GeometryInstance3D, metres: float) -> void:
	var reach: float = geometry.get_meta(META, 0.0)
	geometry.visibility_range_end = metres + reach if metres > 0.0 else 0.0
	geometry.visibility_range_end_margin = maxf(metres * 0.05, 1.0) if metres > 0.0 else 0.0


## The clock, read at most once a frame.
static func now() -> float:
	var frame := Engine.get_process_frames()
	if frame != _clock_frame:
		_clock_frame = frame
		# The room's clock goes with the app that set it; the device's after.
		_clock_now = float(clock.call()) if clock.is_valid() else Time.get_unix_time_from_system()
	return _clock_now


## Where the first car is along the lane at Unix time t, 0 to 1. Worked out
## in double precision here (Unix seconds times a speed loses too much in a
## shader's 32-bit floats).
static func phase_at(t: float, lane_speed: float, lane_travel: float) -> float:
	return fposmod(t * lane_speed / lane_travel, 1.0)


func _ready() -> void:
	_tick()


func _process(_delta: float) -> void:
	_tick()


func _tick() -> void:
	var p := phase_at(now(), speed, travel)
	for m in _materials:
		m.set_shader_parameter(&"phase", p)


func _add_cars(mesh: Mesh, offsets: PackedFloat32Array, points: PackedVector4Array, length: float, box: AABB) -> void:
	if offsets.is_empty() or mesh == null:
		return
	# Its own copy (a car is small), so a mesh two models share keeps each
	# lane's materials.
	mesh = mesh.duplicate()
	for s in mesh.get_surface_count():
		var m := material(mesh.surface_get_material(s))
		m.set_shader_parameter(&"points", points)
		m.set_shader_parameter(&"point_count", points.size())
		m.set_shader_parameter(&"path_length", maxf(length, 0.001))
		m.set_shader_parameter(&"travel", maxf(travel, 0.001))
		mesh.surface_set_material(s, m)
		_materials.append(m)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	# White: Compatibility multiplies by the instance colour even when there is
	# none, and without one every car was black in browsers.
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = offsets.size()
	for i in offsets.size():
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(offsets[i], 0.0, 0.0, 0.0))
		mm.set_instance_color(i, Color.WHITE)
	var cars := MultiMeshInstance3D.new()
	cars.name = "Cars%d" % get_child_count()
	cars.multimesh = mm
	# The shader moves every car, so Godot cannot know where they are: the
	# lane's box, grown by the car's size, keeps them from being culled.
	var size := mesh.get_aabb().size.length()
	cars.custom_aabb = box.grow(size)
	cars.set_meta(META, box.size.length() / 2.0 + size)
	add_child(cars)


## A traffic material in place of `source` (the voxel kit's material, or
## the app's neon one), keeping its colour, grain and glow.
static func material(source: Material) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	if source is BaseMaterial3D:
		var b := source as BaseMaterial3D
		m.set_shader_parameter(&"base_color", b.albedo_color)
		m.set_shader_parameter(&"roughness", b.roughness)
		m.set_shader_parameter(&"metallic", b.metallic)
		m.set_shader_parameter(&"srgb_colors", b.vertex_color_is_srgb)
		if b.albedo_texture:
			m.set_shader_parameter(&"grain", b.albedo_texture)
		m.set_shader_parameter(&"uv_scale", Vector2(b.uv1_scale.x, b.uv1_scale.y))
		m.set_shader_parameter(&"uv_offset", Vector2(b.uv1_offset.x, b.uv1_offset.y))
		if b.emission_enabled:
			var e := b.emission * b.emission_energy_multiplier
			m.set_shader_parameter(&"emission", Vector3(e.r, e.g, e.b))
	elif source is ShaderMaterial:
		var sm := source as ShaderMaterial
		for key: StringName in [&"base_color", &"roughness", &"metallic", &"grain", &"uv_scale", &"uv_offset",
				&"glow", &"anims"]:
			var v: Variant = sm.get_shader_parameter(key)
			if v != null:
				m.set_shader_parameter(key, v)
		m.set_shader_parameter(&"neon", sm.shader == WsNeon.NEON_SHADER or sm.shader == WsNeon.HOLO_SHADER)
	return m
