class_name RemoteAvatar
extends Node3D
## Another person in the room (plan M4.8): their model, a name tag and a
## chat bubble, posed from PresenceSync's interpolated samples. Reuses
## AvatarAnimator so remote avatars animate the same as the local one.
##
## Level of detail by distance from the camera (plan M5.6):
##   FULL  under 30 m: animated every frame, casts shadows
##   MID   30 to 80 m: animated at 10 Hz, no shadows
##   FAR   beyond 80 m: model and animation off, a plain capsule instead

## Wire value of AvatarState.anim: AvatarController.State, then gestures.
const ANIM_SIT := 6
const ANIM_WAVE := 7
const FLAG_ON_FLOOR := 1
const FLAG_TELEPORT := 2
const BUBBLE_SECONDS := 6.0
const TAG_HEIGHT := 2.05
const LOD_FULL_M := 30.0
const LOD_FAR_M := 80.0
## A level changes only this far past its edge, so an avatar standing on the
## line does not flicker between two levels.
const LOD_HYSTERESIS_M := 2.0
const LOD_CHECK_S := 0.25
const MID_ANIM_HZ := 10.0

enum Lod { FULL, MID, FAR }

var user_id := 0
var display_name := ""
var visual: Node3D
var animator: AvatarAnimator
var name_tag: Label3D
var bubble: Label3D
var lod: Lod = Lod.FULL
## Distance is measured from here; null = the viewport's camera.
var lod_viewer: Node3D
## Shown at FAR instead of the model.
var impostor: MeshInstance3D

## Speed of the last sample, m/s (QualityManager's "someone is moving").
var speed := 0.0
var _bubble_left := 0.0
var _anim := -1
var _lod_check := 0.0
var _anim_accum := 0.0
var _meshes: Array[GeometryInstance3D] = []


## avatar_url: "builtin:<name>" picks from AvatarCatalog; anything else
## (custom avatars are M5) falls back to the default model.
func _init() -> void:
	# Samples arrive every rendered frame, already interpolated by the
	# PresenceBuffer; physics interpolation on top would lag a tick behind.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func setup(id: int, user_name: String, avatar_url: String) -> void:
	user_id = id
	display_name = user_name
	name = "Remote%d" % id
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	var model_name := StringName(avatar_url.trim_prefix("builtin:")) if avatar_url.begins_with("builtin:") else AvatarCatalog.DEFAULT
	var scene := AvatarCatalog.scene(model_name)
	if scene == null:
		scene = AvatarCatalog.scene(AvatarCatalog.DEFAULT)
	if scene:
		var model := scene.instantiate() as Node3D
		model.name = "Model"
		visual.add_child(model)
		animator = AvatarAnimator.new()
		animator.name = "Animator"
		visual.add_child(animator)
		if animator.setup(model) != OK:
			animator.queue_free()
			animator = null
		for g in model.find_children("*", "GeometryInstance3D", true, false):
			_meshes.append(g)
	name_tag = _label(user_name, TAG_HEIGHT, 48)
	bubble = _label("", TAG_HEIGHT + 0.3, 40)
	bubble.modulate = Color(1, 1, 0.85)
	bubble.visible = false


## Applies one interpolated sample from RoomConnection.sample().
func apply(sample: Dictionary) -> void:
	position = sample.position
	speed = (sample.velocity as Vector3).length()
	var rot: Quaternion = sample.rotation
	visual.quaternion = rot.normalized()
	if (int(sample.flags) & FLAG_TELEPORT) != 0:
		reset_physics_interpolation()
	if animator == null:
		return
	var vel: Vector3 = sample.velocity
	var anim := int(sample.anim)
	match anim:
		ANIM_SIT:
			if _anim != anim:
				animator.play_gesture(&"sit")
		ANIM_WAVE:
			if _anim != anim:
				animator.play_gesture(&"wave")
		_:
			var state := clampi(anim, 0, AvatarController.State.LAND) as AvatarController.State
			animator.apply_state(state, Vector2(vel.x, vel.z).length())
	_anim = anim


func say(text: String) -> void:
	bubble.text = text if text.length() <= 80 else text.left(77) + "..."
	bubble.visible = true
	_bubble_left = BUBBLE_SECONDS


func _process(delta: float) -> void:
	if _bubble_left > 0.0:
		_bubble_left -= delta
		if _bubble_left <= 0.0:
			bubble.visible = false
	_lod_check -= delta
	if _lod_check <= 0.0:
		_lod_check = LOD_CHECK_S
		update_lod()
	if lod == Lod.MID and animator:
		_anim_accum += delta
		if _anim_accum >= 1.0 / MID_ANIM_HZ:
			animator.advance(_anim_accum)
			_anim_accum = 0.0


## Picks the level for the current camera distance (normally every
## LOD_CHECK_S; tests call it directly).
func update_lod() -> void:
	var v := lod_viewer if lod_viewer else get_viewport().get_camera_3d() as Node3D
	if v == null or not is_inside_tree():
		return
	set_lod(lod_for(global_position.distance_to(v.global_position), lod))


static func lod_for(dist: float, current: Lod) -> Lod:
	var full_edge := LOD_FULL_M + (LOD_HYSTERESIS_M if current == Lod.FULL else -LOD_HYSTERESIS_M)
	var far_edge := LOD_FAR_M + (LOD_HYSTERESIS_M if current != Lod.FAR else -LOD_HYSTERESIS_M)
	if dist < full_edge:
		return Lod.FULL
	if dist < far_edge:
		return Lod.MID
	return Lod.FAR


func set_lod(level: Lod) -> void:
	if level == lod:
		return
	lod = level
	_anim_accum = 0.0
	if animator:
		animator.active = level != Lod.FAR
		animator.callback_mode_process = (
			AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
			if level == Lod.FULL
			else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		)
	var shadows := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON if level == Lod.FULL else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	for g in _meshes:
		g.cast_shadow = shadows
	if visual:
		visual.visible = level != Lod.FAR
	name_tag.visible = level != Lod.FAR
	if level == Lod.FAR and impostor == null:
		impostor = _make_impostor()
	if impostor:
		impostor.visible = level == Lod.FAR


func _make_impostor() -> MeshInstance3D:
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.3
	capsule.height = 1.7
	capsule.radial_segments = 8
	capsule.rings = 2
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Stable per-person colour, so the same person keeps the same blob.
	mat.albedo_color = Color.from_hsv(fmod(float(user_id) * 0.618034, 1.0), 0.45, 0.85)
	capsule.material = mat
	var mi := MeshInstance3D.new()
	mi.name = "Impostor"
	mi.mesh = capsule
	mi.position.y = 0.85
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _label(text: String, height: float, size: int) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.position.y = height
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = false
	l.pixel_size = 0.004
	l.font_size = size
	l.outline_size = 8
	l.no_depth_test = false
	l.width = 600
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(l)
	return l
