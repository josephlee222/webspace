class_name RemoteAvatar
extends Node3D
## Another person in the room: their model, a name tag and a chat bubble, posed
## from PresenceSync's interpolated samples. Reuses AvatarAnimator so remote
## avatars animate the same as the local one.
##
## Level of detail by distance from the camera:
##   FULL  under 30 m: animated every frame, casts shadows
##   MID   30 to 80 m: animated at 10 Hz, no shadows; a built-in shows
##         its 5 cm far copy (`<id>_far`, v0.3.1) instead of its full mesh
##   FAR   beyond 80 m: model and animation off, a plain capsule instead
##
## Someone who shares their own avatar ("sha256:<hex>") first wears a built-in
## stand-in picked from their key, so the same person always gets the same one;
## PresenceSync puts the shared model on when it is built and the viewer's
## settings, distance and count allow it.
##
## Its name tag and chat bubble stay readable near and far (WorldText,
## v0.3.1), and it fades out right in front of the camera (within
## WorldText.NEAR_FADE_M), so it never fills the screen.

## Wire value of AvatarState.anim: AvatarController.State, then gestures.
## Older apps show codes they don't know as a landing (clap, cheer: v0.3).
const ANIM_SIT := 6
const ANIM_WAVE := 7
const ANIM_CLAP := 8
const ANIM_CHEER := 9
## Gesture anim code -> AvatarAnimator gesture.
const GESTURE_OF_ANIM := {ANIM_SIT: &"sit", ANIM_WAVE: &"wave", ANIM_CLAP: &"clap", ANIM_CHEER: &"cheer"}
## Emote message id (RoomConnection.send_emote) -> gesture. v0.2 apps play
## any id but 1 as sit.
const GESTURE_OF_EMOTE := {1: &"wave", 2: &"sit", 3: &"clap", 4: &"cheer"}
const FLAG_ON_FLOOR := 1
const FLAG_TELEPORT := 2
const BUBBLE_SECONDS := 6.0
const TAG_HEIGHT := 2.05
## Gap between the tag's card and a speech bubble over it, metres (scaled with the tag).
const BUBBLE_GAP_M := 0.04
## Name tag text size, and metres per Label3D pixel.
const NAME_PX := NameTag.NAME_PX
const TAG_PIXEL := NameTag.PIXEL
## Tags fade out from TAG_FADE_M to TAG_HIDE_M from the camera, except for
## someone who spoke in the last TALK_KEEP_S seconds.
const TAG_FADE_M := 10.0
const TAG_HIDE_M := 14.0
const TALK_KEEP_S := 30.0
## Half a person's height: the near fade measures from there.
const BODY_MID := 0.9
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
## Under the name: their team in a game and their role on this server ("Blue",
## "Moderator", "Blue · Owner"); hidden without either.
var role_tag: Label3D
var role := ""
## {team, name, colour} (PeopleTeams.of), {} without one.
var team := {}
var bubble: SpeechBubble
var lod: Lod = Lod.FULL
## The worn model (under visual).
var model: Node3D
## Their shared avatar's hex SHA-256, "" when they wear a built-in.
var custom_id := ""
## Their shared avatar, once built (PresenceSync loads it when wanted).
var custom_scene: PackedScene
var wearing_custom := false
## Distance is measured from here; null = the viewport's camera.
var lod_viewer: Node3D
## Shown at FAR instead of the model.
var impostor: MeshInstance3D
## A built-in's far copy, shown at MID instead of the full mesh (null for
## shared avatars, which have none).
var far_mesh: MeshInstance3D

## Speed of the last sample, m/s (QualityManager's "someone is moving").
var speed := 0.0
## The name and role tags on their card, sized together (WorldText).
var tags: NameTag
## How much of it shows by its distance from the camera (WorldText.near_alpha).
var near_alpha := 1.0
## How much of the tag shows by distance (TAG_FADE_M to TAG_HIDE_M).
var far_alpha := 1.0
var _said_ms := -1
var _anim := -1
var _lod_check := 0.0
var _anim_accum := 0.0
var _meshes: Array[GeometryInstance3D] = []
var _stand_in: PackedScene


func _init() -> void:
	# Samples arrive every rendered frame, already interpolated by the
	# PresenceBuffer; physics interpolation on top would lag a tick behind.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## The name over their head (RoomPeople.shown_name).
func set_display_name(n: String) -> void:
	display_name = n
	if name_tag:
		name_tag.text = n
		tags.refit()


## Their role on this server (RoomPeople.role_of): "owner", "moderator"
## or "". Owners' tags are gold (warn), moderators' the accent.
func set_role(r: String) -> void:
	role = r
	_show_line()


## Their team in the space's game: {team, name, colour} (PeopleTeams.of), {}
## for none. Its mark goes before the line, in the team's colour; the words
## stay white, readable however small the tag gets.
func set_team(t: Dictionary) -> void:
	if t != team:
		team = t
		_show_line()


func _show_line() -> void:
	if role_tag == null:
		return
	var words := PackedStringArray()
	var tint := Ui.color(&"warn" if role == "owner" else &"accent").lightened(0.3)  # on the dark card
	if not team.is_empty():
		words.append(team.name)
		tint = Ui.color(&"world_text")
	if role != "":
		words.append({"owner": tr("Owner"), "moderator": tr("Moderator")}.get(role, ""))
	role_tag.text = " · ".join(words)
	role_tag.modulate = Color(tint, tags.alpha)
	role_tag.visible = role_tag.text != "" and lod != Lod.FAR
	tags.set_icon(&"" if team.is_empty() else TeamMark.icon(team.team), TeamMark.over_world(team.get("colour", tint)))
	tags.refit()


## avatar_url: "builtin:<name>" picks from AvatarCatalog; "sha256:<hex>"
## is a shared avatar (a stand-in until wear_custom); anything else gets the
## default model. key: the person's public key (picks the stand-in).
func setup(id: int, user_name: String, avatar_url: String, key := "") -> void:
	user_id = id
	display_name = user_name
	name = "Remote%d" % id
	visual = Node3D.new()
	visual.name = "Visual"
	add_child(visual)
	custom_id = SharedAvatars.id_of(avatar_url)
	_stand_in = AvatarCatalog.scene(stand_in_for(avatar_url, key))
	if _stand_in == null:
		_stand_in = AvatarCatalog.scene(AvatarCatalog.DEFAULT)
	_put_model(_stand_in)
	tags = NameTag.new()
	tags.rest_at(TAG_HEIGHT)
	add_child(tags)
	name_tag = tags.name_label
	role_tag = tags.line_label
	tags.set_lines(user_name, "")
	_show_line()
	bubble = SpeechBubble.new()
	bubble.position.y = TAG_HEIGHT + 0.16  # its bottom edge, just over the name (_fit_to_camera moves it)
	add_child(bubble)


## The built-in avatar someone wears: their pick, or for a shared avatar a
## stand-in that depends only on their key.
static func stand_in_for(avatar_url: String, key: String) -> StringName:
	if avatar_url.begins_with("builtin:"):
		var pick := StringName(avatar_url.trim_prefix("builtin:"))
		return pick if AvatarCatalog.MODELS.has(pick) else AvatarCatalog.DEFAULT
	if SharedAvatars.id_of(avatar_url) != "" and key != "":
		var names := AvatarCatalog.names()
		names.sort()
		return names[posmod(key.hash(), names.size())]
	return AvatarCatalog.DEFAULT


## Puts their shared avatar on (true, once custom_scene is set) or the
## stand-in back (false). A model that won't animate is dropped for good.
func wear_custom(on: bool) -> void:
	on = on and custom_scene != null
	if on == wearing_custom:
		return
	wearing_custom = on
	if not _put_model(custom_scene if on else _stand_in) and on:
		custom_scene = null
		wearing_custom = false
		_put_model(_stand_in)


func _put_model(scene: PackedScene) -> bool:
	# Freed now, not queued: a swap must not keep two models' meshes and
	# skeletons around until the frame ends.
	if model:
		visual.remove_child(model)
		model.free()
		model = null
	if animator:
		visual.remove_child(animator)
		animator.free()
		animator = null
	_meshes.clear()
	far_mesh = null
	_anim = -1
	if scene == null:
		return false
	model = scene.instantiate() as Node3D
	if model == null:
		return false
	model.name = "Model"
	visual.add_child(model)
	animator = AvatarAnimator.new()
	animator.name = "Animator"
	visual.add_child(animator)
	var ok := animator.setup(model) == OK
	if not ok:
		visual.remove_child(animator)
		animator.free()
		animator = null
	for g in model.find_children("*", "GeometryInstance3D", true, false):
		_meshes.append(g)
	if scene != custom_scene:  # built-ins only: a shared file's node names are anyone's
		far_mesh = far_copy_of(model)
	_apply_lod()
	return ok


## The far copy a built-in avatar file carries (generate.py: a mesh node
## named "<id>_far" on the same skin), or null.
static func far_copy_of(root: Node) -> MeshInstance3D:
	for g: MeshInstance3D in root.find_children("*_far", "MeshInstance3D", true, false):
		return g
	return null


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
	if GESTURE_OF_ANIM.has(anim):
		if _anim != anim:
			animator.play_gesture(GESTURE_OF_ANIM[anim])
	else:
		var state := clampi(anim, 0, AvatarController.State.LAND) as AvatarController.State
		animator.apply_state(state, Vector2(vel.x, vel.z).length())
	_anim = anim


func say(text: String) -> void:
	bubble.say(text, BUBBLE_SECONDS)
	_said_ms = Time.get_ticks_msec()


## Their tag shows past TAG_HIDE_M: they are talking, or spoke lately.
func tag_kept() -> bool:
	return bubble.visible or (_said_ms >= 0 and Time.get_ticks_msec() - _said_ms < TALK_KEEP_S * 1000.0)


func _process(delta: float) -> void:
	_fit_to_camera()
	_lod_check -= delta
	if _lod_check <= 0.0:
		_lod_check = LOD_CHECK_S
		update_lod()
	if lod == Lod.MID and animator:
		_anim_accum += delta
		if _anim_accum >= 1.0 / MID_ANIM_HZ:
			animator.advance(_anim_accum)
			_anim_accum = 0.0


## Sizes the tags for the camera and fades it up close (every frame: the
## camera moves fast; only while the tags show).
func _fit_to_camera() -> void:
	if tags == null or lod == Lod.FAR:
		return
	var cam := lod_viewer as Camera3D if lod_viewer is Camera3D else get_viewport().get_camera_3d()
	if cam == null:
		return
	var dist := WorldText.fit(tags, NAME_PX * TAG_PIXEL, cam)
	far_alpha = 1.0 if tag_kept() else WorldText.fade(dist, TAG_FADE_M, TAG_HIDE_M)
	var body := global_position + Vector3.UP * BODY_MID
	set_near_alpha(WorldText.near_alpha(body.distance_to(cam.global_position)))
	tags.set_alpha(near_alpha * far_alpha)
	if bubble.visible:
		# Just over the tag's card, which grows with its scale and lift.
		bubble.position.y = maxf(tags.top_y(), TAG_HEIGHT) + BUBBLE_GAP_M * tags.scale.y


## Fades the model and tags (1 shows them, 0 hides them). Writes the
## meshes only when it changes; at 1 they are opaque again (no extra
## transparent pass).
func set_near_alpha(a: float) -> void:
	if is_equal_approx(a, near_alpha):
		return
	near_alpha = a
	for g in _meshes:
		if is_instance_valid(g):
			g.transparency = 1.0 - a
	tags.set_alpha(a * far_alpha)
	if visual:
		visual.visible = a > 0.0 and lod != Lod.FAR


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
	_apply_lod()


func _apply_lod() -> void:
	var level := lod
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
		if far_mesh:  # one mesh at a time: the far copy at MID, the full mesh otherwise
			g.visible = (g == far_mesh) == (level == Lod.MID)
	if visual:
		visual.visible = level != Lod.FAR and near_alpha > 0.0
	if tags:
		name_tag.visible = level != Lod.FAR
		role_tag.visible = role_tag.text != "" and level != Lod.FAR
		tags.set_alpha(0.0 if level == Lod.FAR else near_alpha * far_alpha)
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
