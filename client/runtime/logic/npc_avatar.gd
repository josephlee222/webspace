class_name NpcAvatar
extends RemoteAvatar
## One NPC in the space (v0.3 M17.7): a character the room's rules walk.
## SpaceNpcs places it each frame from its route on the room clock; this
## draws it.
##
## - A person wears a humanoid avatar (built-in, or a .vrm/.glb of the
##   space built through AvatarLibrary) animated by AvatarAnimator like the
##   people around it; a creature wears a .glb with `idle` and `walk`
##   clips, played as they are.
## - It shares the people's level of detail (RemoteAvatar: full under 30 m,
##   10 Hz and no shadows beyond) and hides beyond HIDE_M: nobody can talk
##   to an NPC that far away, and a space may have 32 of them.
## - One tag (NameTag): its name, and under it a robot chip with "NPC"
##   and what pressing does ("NPC · Talk", v0.4.0 R.26), so no person can
##   pass for one; what it says shows in a SpeechBubble; with look_at_players its head turns to
##   the nearest visitor (SpaceNpcs picks them; this only aims the head).

const HIDE_M := 40.0
## Turning eases at this rate (1/s): about a quarter second to face a new way.
const TURN_RATE := 10.0
## A jump this far in a frame is a teleport: no walking there, no turn.
const TELEPORT_M := 3.0
## Head look fades in and out at this rate (1/s), and turns at most this far.
const LOOK_RATE := 4.0
const LOOK_LIMIT_DEG := 60.0
## A creature's walk clip is played at this speed (m/s) for scale 1.
const CREATURE_WALK_MPS := 1.4
const CHIP_ICON_PX := 48
## The chip icon's height against the chip text's font size.
const CHIP_ICON_EM := 0.85

static var _chips := {}  # tag colour -> the chip's robot

## The NPC's logic name (rules, interact target).
var npc_name := ""
## The room shows it (npc_show / npc_hide).
var shown := true
## Turns its head to visitors (logic.json look_at_players).
var look_at_players := false
var speech: SpeechBubble
## A creature's AnimationPlayer (null for a person).
var creature: AnimationPlayer
var chip_icon: Sprite3D

var _near := true
var _yaw := 0.0
var _look: SkeletonModifier3D
var _look_target: Marker3D
var _look_weight := 0.0
var _looking := false


## Sets up a person in `avatar_ref` ("builtin:<id>", else the default
## until wear() puts a space's model on) named `title`; `prompt` (what
## pressing it does, the space's word) goes on its tag's second line.
func setup_npc(name_: String, title: String, avatar_ref: String, prompt := "") -> void:
	npc_name = name_
	setup(0, title, avatar_ref if avatar_ref.begins_with("builtin:") else "")
	name = "Npc_" + name_
	role = "npc"  # keeps the chip shown with the name tag (RemoteAvatar's LOD)
	role_tag.text = tr("NPC") if prompt == "" else "%s · %s" % [tr("NPC"), prompt]
	role_tag.modulate = Ui.color(&"accent").lightened(0.3)
	role_tag.visible = true
	if title == "":
		role = ""  # an untitled creature: no name tag and no chip
		role_tag.visible = false
	chip_icon = Sprite3D.new()
	chip_icon.name = "NpcChip"
	chip_icon.texture = _chip_texture(role_tag)
	var tall := role_tag.font_size * role_tag.pixel_size * CHIP_ICON_EM  # as tall as its letters
	chip_icon.pixel_size = tall / CHIP_ICON_PX
	chip_icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	chip_icon.no_depth_test = role_tag.no_depth_test
	chip_icon.render_priority = role_tag.render_priority
	chip_icon.offset.x = -(_chip_width() * 0.5 + tall * 0.75) / chip_icon.pixel_size  # beside the text, facing you
	role_tag.add_child(chip_icon)  # shown and hidden with it (far away)
	tags.lead = tall * 1.25  # the card makes room for the chip
	tags.refit()
	speech = bubble  # the same bubble as a person's
	_look_target = Marker3D.new()
	_look_target.name = "LookAt"
	add_child(_look_target)
	_hook_look()


## Puts a space's model on: a humanoid avatar, or a creature (`creature`)
## with idle and walk clips. Null puts the default person back.
func wear(scene: PackedScene, as_creature: bool) -> void:
	if as_creature and scene:
		_put_creature(scene)
	else:
		if creature:
			creature = null
			wearing_custom = false
			_put_model(_stand_in)
		custom_scene = scene
		wear_custom(scene != null)
	_hook_look()


## Puts a built-in avatar on ("builtin:<id>"; "" or an unknown id: the default).
func wear_builtin(ref: String) -> void:
	creature = null
	custom_scene = null
	wearing_custom = false
	_stand_in = AvatarCatalog.scene(stand_in_for(ref, ""))
	_put_model(_stand_in)
	_hook_look()


## Places it for this frame: `pos` in its parent's space, facing `yaw`
## degrees (eased), walking at `speed` m/s or standing.
func pose(pos: Vector3, yaw: float, walking: bool, speed: float, delta: float) -> void:
	var jump := position.distance_to(pos) > TELEPORT_M
	position = pos
	var target := deg_to_rad(yaw)
	_yaw = target if jump else lerp_angle(_yaw, target, 1.0 - exp(-TURN_RATE * delta))
	visual.rotation = Vector3(0, _yaw, 0)
	if jump:
		reset_physics_interpolation()
	var v := speed if walking and not jump else 0.0
	if animator:
		animator.apply_state(AvatarController.State.IDLE, v)
	elif creature:
		var clip := _clip(&"walk" if v > 0.0 else &"idle")
		if clip != &"" and creature.current_animation != clip:
			creature.play(clip, 0.2)
		creature.speed_scale = maxf(v / CREATURE_WALK_MPS, 0.5) if v > 0.0 else 1.0


## Plays wave, sit, clap or cheer; "" ends one.
func gesture(clip: String) -> void:
	if animator:
		if clip == "":
			animator.end_gesture()
		else:
			animator.play_gesture(StringName(clip))
	elif creature and clip != "":
		var c := _clip(StringName(clip))
		if c != &"":
			creature.play(c, 0.2)


## Says `text` in the bubble.
func say(text: String) -> void:
	speech.say(text)


## Turns the head to `at` (world position), or back with null.
func look_at_point(at: Variant) -> void:
	_looking = at is Vector3 and _look != null
	if _looking:
		_look_target.global_position = at


## The room's show/hide.
func set_shown(on: bool) -> void:
	shown = on
	visible = shown and _near
	if not on:
		speech.hide_now()


func update_lod() -> void:
	var v := lod_viewer if lod_viewer else get_viewport().get_camera_3d() as Node3D
	if v == null or not is_inside_tree():
		return
	var d := global_position.distance_to(v.global_position)
	_near = d < HIDE_M + (LOD_HYSTERESIS_M if _near else -LOD_HYSTERESIS_M)
	visible = shown and _near
	if _near:
		set_lod(lod_for(d, lod))


func _process(delta: float) -> void:
	super(delta)
	if _look:
		_look_weight = move_toward(_look_weight, 1.0 if _looking and lod == Lod.FULL else 0.0, LOOK_RATE * delta)
		_look.influence = _look_weight
		_look.active = _look_weight > 0.0


## A person's head bone gets a LookAtModifier3D aimed at _look_target.
func _hook_look() -> void:
	_look = null
	_look_weight = 0.0
	if not look_at_players or model == null:
		return
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		return
	var skel: Skeleton3D = skels[0]
	var bone := ""
	for n in ["Head", "head"]:
		if skel.find_bone(n) >= 0:
			bone = n
			break
	if bone == "":
		return
	var m := LookAtModifier3D.new()
	m.name = "HeadLook"
	m.bone_name = bone
	m.forward_axis = _face_axis(skel, skel.find_bone(bone))
	m.use_angle_limitation = true
	m.symmetry_limitation = true
	m.primary_limit_angle = deg_to_rad(LOOK_LIMIT_DEG) * 2.0
	m.secondary_limit_angle = deg_to_rad(LOOK_LIMIT_DEG)
	m.duration = 0.3
	m.influence = 0.0
	m.active = false
	skel.add_child(m)
	m.target_node = m.get_path_to(_look_target)
	_look = m


## The head bone's axis that points where the avatar faces (-Z) at rest:
## rigs differ (VRM 0 and 1 face opposite ways, glTF bones roll freely).
func _face_axis(skel: Skeleton3D, bone: int) -> SkeletonModifier3D.BoneAxis:
	var t := skel.get_bone_global_rest(bone)
	var n: Node = skel
	while n != self and n is Node3D:
		t = (n as Node3D).transform * t
		n = n.get_parent()
	var best := SkeletonModifier3D.BONE_AXIS_PLUS_Z
	var most := -INF
	for i in 3:
		var d := t.basis[i].normalized().dot(Vector3.FORWARD)
		if absf(d) > most:
			most = absf(d)
			best = (i * 2 + (0 if d > 0.0 else 1)) as SkeletonModifier3D.BoneAxis  # +X -X +Y -Y +Z -Z
	return best


func _put_creature(scene: PackedScene) -> void:
	_put_model(null)  # frees the person and their animator
	model = scene.instantiate() as Node3D
	if model == null:
		return
	model.name = "Model"
	visual.add_child(model)
	var players := model.find_children("*", "AnimationPlayer", true, false)
	creature = players[0] if not players.is_empty() else null
	for g in model.find_children("*", "GeometryInstance3D", true, false):
		_meshes.append(g)
	if creature:
		for clip in creature.get_animation_list():
			creature.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
		var idle := _clip(&"idle")
		if idle != &"":
			creature.play(idle)
	_apply_lod()


## The creature's clip called `want`, any case ("Walk", "walk_cycle" too).
func _clip(want: StringName) -> StringName:
	if creature == null:
		return &""
	var w := String(want).to_lower()
	for clip in creature.get_animation_list():
		if String(clip).to_lower() == w:
			return clip
	for clip in creature.get_animation_list():
		if String(clip).to_lower().contains(w):
			return clip
	return &""


## The robot beside "NPC", outlined like the tag's letters: one for every NPC.
static func _chip_texture(tag: Label3D) -> Texture2D:
	var key := tag.modulate.to_html()
	if not _chips.has(key):
		var ring := tag.outline_size * 0.5 * CHIP_ICON_PX / (tag.font_size * CHIP_ICON_EM)
		var img := UiIcons.outlined(&"bot", CHIP_ICON_PX, tag.modulate, tag.outline_modulate, ring)
		_chips[key] = ImageTexture.create_from_image(img) if img else PlaceholderTexture2D.new()
	return _chips[key]


func _chip_width() -> float:
	var f: Font = role_tag.font if role_tag.font else ThemeDB.fallback_font
	return f.get_string_size(role_tag.text, HORIZONTAL_ALIGNMENT_LEFT, -1, role_tag.font_size).x * role_tag.pixel_size
