class_name Burst
extends GPUParticles2D
## A short burst of coloured dots (Motion.burst, v0.3 M13-B): a quiz answer
## right, a sale, a level-up. One-shot and explosive, so the whole burst is
## one draw call that ends by itself (`finished`). Sizes and speeds follow
## the UI size.

## Dot size, launch speed and fall, in dp (and dp/s, dp/s²).
const DOT_DP := 6.0
const SPEED_MIN_DP := 140.0
const SPEED_MAX_DP := 260.0
const FALL_DP := 520.0
## Seconds a dot lives.
const LIFETIME := 0.9

static var _dot: Texture2D


## A burst of `amount` dots in `colors` (each dot one of them).
static func make(colors: Array[Color], amount: int) -> Burst:
	var b := Burst.new()
	b.name = "Burst"
	b.amount = maxi(amount, 1)
	b.one_shot = true
	b.explosiveness = 1.0
	b.lifetime = LIFETIME
	b.emitting = false
	b.texture = dot()
	var d := Ui.ui_scale
	var m := ParticleProcessMaterial.new()
	m.particle_flag_disable_z = true
	m.direction = Vector3(0, -1, 0)
	m.spread = 70.0
	m.initial_velocity_min = SPEED_MIN_DP * d
	m.initial_velocity_max = SPEED_MAX_DP * d
	m.gravity = Vector3(0, FALL_DP * d, 0)
	m.damping_min = 20.0 * d
	m.damping_max = 60.0 * d
	m.angular_velocity_min = -180.0
	m.angular_velocity_max = 180.0
	var px := DOT_DP * d / float(dot().get_width())
	m.scale_min = px * 0.7
	m.scale_max = px * 1.2
	# Each dot takes one colour of the palette (constant steps, picked at
	# random), and fades over its last third.
	var pick := Gradient.new()
	pick.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	var at := PackedFloat32Array()
	for i in colors.size():
		at.append(float(i) / colors.size())
	pick.offsets = at
	pick.colors = PackedColorArray(colors)
	var pick_tex := GradientTexture1D.new()
	pick_tex.gradient = pick
	m.color_initial_ramp = pick_tex
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.66, 1.0])
	fade.colors = PackedColorArray([Color.WHITE, Color.WHITE, Color(1, 1, 1, 0)])
	var fade_tex := GradientTexture1D.new()
	fade_tex.gradient = fade
	m.color_ramp = fade_tex
	b.process_material = m
	return b


## The theme's bright colours: the answer colours and the accent.
static func default_colors() -> Array[Color]:
	return [Ui.color(&"choice_1"), Ui.color(&"choice_2"), Ui.color(&"choice_3"), Ui.color(&"choice_4"),
		Ui.color(&"accent")]


## A soft round dot, made once.
static func dot() -> Texture2D:
	if _dot == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.7, 1.0])
		g.colors = PackedColorArray([Color.WHITE, Color.WHITE, Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		t.width = 16
		t.height = 16
		_dot = t
	return _dot
