class_name PortalLook
extends Node3D
## A styled portal's look (v0.3 M16.2 to M16.5): the voxel frame, the
## surface shader, particles and the floating label, as children of the
## Portal. SpacePortals dresses each portal of a loaded scene and keeps the
## looks in step with the quality tier, Reduce motion and preview pictures.
## A style this app cannot draw leaves the portal's plain pane alone.

## Particles per portal by quality tier (Low draws none).
const PARTICLE_COUNT := {
	QualityManager.Tier.LOW: 0,
	QualityManager.Tier.MID: 64,
	QualityManager.Tier.HIGH: 256,
}
## Particles and the label stop drawing this far away (m).
const PARTICLE_RANGE := 30.0
const LABEL_RANGE := 18.0
const LABEL_FADE := 4.0
const LABEL_GAP := 0.3
const LABEL_FONT_SIZE := 64
const LABEL_PIXEL := 0.004
const LABEL_OUTLINE := 14
## A frame with no colour: weathered stone.
const STONE := Color(0.76, 0.74, 0.7)
const RING_GLOW := 0.9
## A closed portal (space logic): its frame darkens and its label fades.
const CLOSED_DARKEN := 0.55
const CLOSED_LABEL_ALPHA := 0.45
const SURFACE_SHADER := preload("res://runtime/portals/portal_surface.gdshader")
## Surface presets in shader order; "preview" and textures draw a picture.
const PRESETS := ["clear", "swirl", "shimmer", "stars", "fire", "preview"]
const PICTURE := 5

var style: PortalStyle
var opening := Vector2(1.6, 2.4)
var frame: MeshInstance3D
var surface: MeshInstance3D
## GPUParticles3D, or CPUParticles3D on the Compatibility renderer.
var particles: GeometryInstance3D
var label: Label3D
## Which picture fills the surface: the target address ("preview") or the
## texture's URL; set by SpacePortals.
var picture_key := ""

var _tier := QualityManager.Tier.MID
var _still := false
var _active := true


## Builds the look for `portal` (already in the tree); null when its style
## asks for nothing this app draws.
static func dress(portal: Portal, tier: QualityManager.Tier, still: bool) -> PortalLook:
	if portal.style == null or portal.style.is_plain():
		return null
	var look := PortalLook.new()
	look.name = "Look"
	look.style = portal.style
	look.opening = Vector2(portal.size.x, portal.size.y)
	look._tier = tier
	look._still = still
	look._build()
	portal.add_child(look)
	return look


func set_tier(tier: QualityManager.Tier) -> void:
	if tier == _tier:
		return
	_tier = tier
	_build_particles()


## Reduce motion: the surface holds still and particles stop.
func set_still(still: bool) -> void:
	if still == _still:
		return
	_still = still
	var mat := _surface_material()
	if mat:
		mat.set_shader_parameter(&"speed", 0.0 if still else 1.0)
	_build_particles()


## Space logic closed (false) or opened the portal: closed, the surface
## and particles go, the frame darkens and loses its glow, the label fades.
func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	if surface:
		surface.visible = on
	if frame:
		frame.material_override = _frame_material()
	if label:
		label.modulate.a = 1.0 if on else CLOSED_LABEL_ALPHA
	_build_particles()


func is_active() -> bool:
	return _active


## The picture for a "preview" surface or the style's texture.
func set_picture(texture: Texture2D) -> void:
	var mat := _surface_material()
	if mat == null or texture == null:
		return
	mat.set_shader_parameter(&"preset", PICTURE)
	mat.set_shader_parameter(&"picture", texture)
	mat.set_shader_parameter(&"has_picture", true)


## True when the surface waits for a target's picture.
func wants_preview() -> bool:
	return style.surface == "preview"


func _build() -> void:
	var mesh := PortalFrames.mesh(style.frame, opening)
	if mesh:
		frame = MeshInstance3D.new()
		frame.name = "Frame"
		frame.mesh = mesh
		frame.material_override = _frame_material()
		add_child(frame)
	if style.surface != "none" and (style.surface != "" or style.texture != ""):
		surface = MeshInstance3D.new()
		surface.name = "Surface"
		var q := QuadMesh.new()
		q.size = opening
		surface.mesh = q
		surface.position = Vector3(0, opening.y * 0.5 + PortalFrames.lift_of(style.frame), 0)
		surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		surface.material_override = _new_surface_material()
		add_child(surface)
	if style.label != "":
		label = Label3D.new()
		label.name = "Label"
		label.text = style.label
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size = LABEL_FONT_SIZE
		label.pixel_size = LABEL_PIXEL
		label.outline_size = LABEL_OUTLINE
		label.outline_modulate = Color(style.color.darkened(0.75), 0.85)
		label.position = Vector3(0, PortalFrames.top_of(style.frame, opening) + LABEL_GAP, 0)
		label.visibility_range_end = LABEL_RANGE
		label.visibility_range_end_margin = LABEL_FADE
		label.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(label)
	_build_particles()


func _frame_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = style.color if style.has_color else STONE
	m.roughness = 0.9
	if not _active:
		m.albedo_color = m.albedo_color.darkened(CLOSED_DARKEN)
		return m
	if style.frame == "ring":
		m.emission_enabled = true
		m.emission = style.color
		m.emission_energy_multiplier = RING_GLOW
	return m


func _new_surface_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SURFACE_SHADER
	var preset := PRESETS.find(style.surface)
	if style.texture != "" or preset < 0:
		preset = PICTURE
	m.set_shader_parameter(&"preset", preset)
	m.set_shader_parameter(&"tint", style.color)
	m.set_shader_parameter(&"scroll", style.scroll)
	m.set_shader_parameter(&"size", opening)
	m.set_shader_parameter(&"speed", 0.0 if _still else 1.0)
	var half := opening.x * 0.5
	match style.frame:
		"arch":
			m.set_shader_parameter(&"shape", 1)
			m.set_shader_parameter(&"arch_ry", minf(half, opening.y * 0.5))
		"ring":
			m.set_shader_parameter(&"shape", 2)
		_:
			m.set_shader_parameter(&"shape", 0)
	return m


func _surface_material() -> ShaderMaterial:
	return surface.material_override as ShaderMaterial if surface else null


func _build_particles() -> void:
	if particles:
		particles.queue_free()
		particles = null
	var count: int = PARTICLE_COUNT.get(_tier, 0)
	if _still or not _active or count == 0 or style.particles in ["", "none"]:
		return
	var cpu := PortalParticles.make(style.particles, count, opening, style.color)
	if cpu == null:
		return
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		particles = cpu
	else:
		var gpu := GPUParticles3D.new()
		gpu.convert_from_particles(cpu)
		gpu.draw_pass_1 = cpu.mesh
		gpu.position = cpu.position
		cpu.free()
		particles = gpu
	particles.name = "Particles"
	particles.visibility_range_end = PARTICLE_RANGE
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(particles)
