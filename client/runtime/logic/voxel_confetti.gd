class_name VoxelConfetti
extends GPUParticles3D
## A burst of little coloured blocks (0.4.0 M25.4): a finished blueprint,
## a won contest. Rules ask for it with a `confetti` sound (docs/logic.md
## "sounds"); AppLogic places it over the canvas being built on, else in
## front of the visitor. One-shot and explosive, so the whole burst is one
## draw call; the blocks shrink away instead of fading (no transparency to
## sort) and the node frees itself when the last one is gone.
##
##     VoxelConfetti.burst(root, at, palette, 0.25)

## Blocks in a burst.
const AMOUNT := 96
## Seconds a block lives.
const LIFETIME := 1.8
## Launch speed and fall, in metres (per second, per second squared), for a
## burst of size 1.
const SPEED_MIN := 3.5
const SPEED_MAX := 6.5
const FALL := 7.0
## A block's side, as a share of the burst's size (one canvas block at 1).
const BLOCK := 0.45
## The colours when the caller has none.
const DEFAULT_COLOURS: Array[Color] = [Color("#ffcf4a"), Color("#ff6b6b"), Color("#4ad6ff"), Color("#7ce07a"),
	Color("#c38bff"), Color("#ffffff")]

static var _mesh: BoxMesh


## Starts a burst of blocks in `colours` (each block one of them) at `at`
## (global) under `parent`. `size` scales the blocks and the throw (a
## canvas's block size; 0.25 is the yard's).
static func burst(parent: Node3D, at: Vector3, colours: PackedColorArray, size := 0.25) -> VoxelConfetti:
	var c := make(colours, size)
	parent.add_child(c)
	c.global_position = at
	c.restart()
	c.finished.connect(c.queue_free)
	return c


static func make(colours: PackedColorArray, size := 0.25) -> VoxelConfetti:
	var c := VoxelConfetti.new()
	c.name = "Confetti"
	c.amount = AMOUNT
	c.one_shot = true
	c.explosiveness = 0.85
	c.lifetime = LIFETIME
	c.emitting = false
	c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The throw scales with the block size, so a big build gets a big burst.
	var k := clampf(size / 0.25, 0.5, 4.0)
	c.visibility_aabb = AABB(Vector3(-6, -4, -6) * k, Vector3(12, 10, 12) * k)
	c.draw_pass_1 = _block()
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3.UP
	m.spread = 55.0
	m.initial_velocity_min = SPEED_MIN * k
	m.initial_velocity_max = SPEED_MAX * k
	m.gravity = Vector3(0, -FALL * k, 0)
	m.damping_min = 0.5
	m.damping_max = 1.5
	m.angular_velocity_min = -360.0
	m.angular_velocity_max = 360.0
	m.particle_flag_rotate_y = true
	m.angle_min = -180.0
	m.angle_max = 180.0
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.3 * k
	m.scale_min = size * BLOCK * 0.7
	m.scale_max = size * BLOCK * 1.2
	var shrink := Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(0.7, 1.0))
	shrink.add_point(Vector2(1.0, 0.0))
	var shrink_tex := CurveTexture.new()
	shrink_tex.curve = shrink
	m.scale_curve = shrink_tex
	m.color_initial_ramp = _picker(colours if not colours.is_empty() else PackedColorArray(DEFAULT_COLOURS))
	c.process_material = m
	return c


## Each block takes one colour (constant steps, picked at random).
static func _picker(colours: PackedColorArray) -> GradientTexture1D:
	var g := Gradient.new()
	g.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	var at := PackedFloat32Array()
	for i in colours.size():
		at.append(float(i) / colours.size())
	g.offsets = at
	g.colors = colours
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


## A unit cube coloured by each particle, made once and shared.
static func _block() -> BoxMesh:
	if _mesh == null:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.roughness = 0.6
		mat.emission_enabled = true  # stays bright in a night space
		mat.emission = Color(0.12, 0.12, 0.12)
		_mesh = BoxMesh.new()
		_mesh.size = Vector3.ONE
		_mesh.material = mat
	return _mesh
