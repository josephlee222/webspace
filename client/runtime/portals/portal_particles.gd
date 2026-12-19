class_name PortalParticles
extends RefCounted
## Particle kinds for portal styles (v0.3 M16.4): sparkles, embers, snow,
## bubbles and leaves. Each is set up as CPUParticles3D; PortalLook turns
## it into GPUParticles3D unless the renderer is Compatibility. Square
## particles, so they read as voxels.

## kind -> where they start (bottom, middle or top of the opening), speed
## (m/s), gravity (m/s², +up), lifetime (s), size (m), spin (deg/s), and
## how much of the style colour they take (rest is the kind's own).
const KINDS := {
	"sparkles": {from = "middle", speed = 0.15, gravity = 0.05, life = 1.6, size = 0.05, spin = 0.0,
		own = Color(1, 1, 0.9), tint = 0.6},
	"embers": {from = "bottom", speed = 0.5, gravity = 0.35, life = 2.0, size = 0.045, spin = 90.0,
		own = Color(1.0, 0.55, 0.15), tint = 0.3},
	"snow": {from = "top", speed = 0.1, gravity = -0.35, life = 3.2, size = 0.05, spin = 45.0,
		own = Color(1, 1, 1), tint = 0.15},
	"bubbles": {from = "bottom", speed = 0.35, gravity = 0.1, life = 2.6, size = 0.08, spin = 0.0,
		own = Color(0.85, 0.95, 1.0), tint = 0.4},
	"leaves": {from = "top", speed = 0.2, gravity = -0.3, life = 3.4, size = 0.08, spin = 120.0,
		own = Color(0.45, 0.75, 0.3), tint = 0.4},
}
## How far around the opening particles start (m).
const MARGIN := 0.3


## A ready emitter for `kind` around an opening `opening` metres big;
## its position is relative to the portal's floor point. null for a kind
## it does not know.
static func make(kind: String, count: int, opening: Vector2, tint: Color) -> CPUParticles3D:
	var k: Dictionary = KINDS.get(kind, {})
	if k.is_empty():
		return null
	var p := CPUParticles3D.new()
	p.amount = maxi(count, 1)
	p.lifetime = k.life
	p.preprocess = k.life  # already going when the space appears
	p.randomness = 0.5
	p.local_coords = true
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	var half := Vector3(opening.x * 0.5 + MARGIN, 0.1, 0.25)
	match String(k.from):
		"bottom":
			p.position = Vector3(0, 0.1, 0)
		"top":
			p.position = Vector3(0, opening.y + MARGIN, 0)
		_:
			p.position = Vector3(0, opening.y * 0.5, 0)
			half.y = opening.y * 0.5 + MARGIN
	p.emission_box_extents = half
	p.direction = Vector3.UP if float(k.gravity) >= 0.0 else Vector3.DOWN
	p.spread = 35.0
	p.initial_velocity_min = float(k.speed) * 0.5
	p.initial_velocity_max = float(k.speed)
	p.gravity = Vector3(0, k.gravity, 0)
	p.angular_velocity_min = -float(k.spin)
	p.angular_velocity_max = float(k.spin)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.0
	p.color = (k.own as Color).lerp(tint.lightened(0.3), k.tint)
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.set_color(1, Color(1, 1, 1, 0))
	fade.add_point(0.15, Color(1, 1, 1, 1))
	fade.add_point(0.8, Color(1, 1, 1, 0.9))
	p.color_ramp = fade
	p.mesh = _quad(float(k.size))
	return p


static func _quad(size: float) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	q.material = m
	return q
