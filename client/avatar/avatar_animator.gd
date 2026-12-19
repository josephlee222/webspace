class_name AvatarAnimator
extends AnimationTree
## Drives an avatar model's animations from AvatarController state.
##
## Built entirely in code so any model with the shared clip names works:
## idle, walk, run, jump, fall, land, sit, wave (client/avatar/models), and
## the v0.3 gestures clap and cheer when the model has them.
##
##   locomotion  BlendSpace1D on horizontal speed: idle 0, walk 1.6, run 4.5
##   jump, fall, land   single clips
##   GESTURES    held until the avatar moves (emotes)
##
## Remote avatars (M4) reuse this node and feed it replayed state and speed,
## so they look the same as the local one.

## Clips every model has.
const CLIPS := ["idle", "walk", "run", "jump", "fall", "land", "sit", "wave"]
## Clips a model may have (v0.3 M13.20); older generated models play wave
## in their place.
const OPTIONAL := ["clap", "cheer"]
const LOOPING := ["idle", "walk", "run", "fall", "sit", "wave", "clap", "cheer"]
## Held poses, in emote order (EmoteWheel, presence anim codes).
const GESTURES: Array[StringName] = [&"wave", &"sit", &"clap", &"cheer"]
const XFADE := 0.15

## Horizontal speed in m/s, fed every frame.
var speed := 0.0

var _sm: AnimationNodeStateMachinePlayback
var _current := &"locomotion"
var _gestures: Array[StringName] = []  # the GESTURES this model has


## Sets up the tree for `model`, which must contain an AnimationPlayer and a
## Skeleton3D (as produced by importing an avatar .glb). Call it once both
## this node and the model are in the scene tree.
func setup(model: Node) -> Error:
	var player := model.find_children("*", "AnimationPlayer", true, false)
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	if player.is_empty() or skeletons.is_empty():
		return ERR_INVALID_DATA
	var ap: AnimationPlayer = player[0]
	for clip in CLIPS:
		if not ap.has_animation(clip):
			push_warning("avatar model has no '%s' animation" % clip)
			return ERR_INVALID_DATA
	_gestures.clear()
	for g in GESTURES:
		if ap.has_animation(g):
			_gestures.append(g)
	_prepare_library(ap, skeletons[0])
	anim_player = get_path_to(ap)
	root_node = get_path_to(ap.get_node(ap.root_node))  # track paths are relative to this
	tree_root = _build_tree(_gestures)
	active = true
	_sm = get("parameters/playback")
	return OK


## Called with the controller's state each frame (or on change).
func apply_state(state: AvatarController.State, horizontal_speed: float) -> void:
	speed = horizontal_speed
	set("parameters/locomotion/blend_position", speed)
	var target := _state_node(state)
	if _current in GESTURES and state == AvatarController.State.IDLE:
		return  # a gesture holds until the avatar moves
	if target != _current and _sm:
		_sm.travel(target)
		_current = target


## Plays a gesture (GESTURES) until the avatar moves again; one the model
## lacks plays as a wave.
func play_gesture(clip: StringName) -> void:
	if _sm == null or clip not in GESTURES:
		return
	if clip not in _gestures:
		clip = &"wave"
	_sm.travel(clip)
	_current = clip


## Ends a gesture (back to standing or walking); nothing when none plays.
## NPCs' waves end by themselves (v0.3 M17.8); people's end when they move.
func end_gesture() -> void:
	if _sm and _current in GESTURES:
		_sm.travel(&"locomotion")
		_current = &"locomotion"


func current_node() -> StringName:
	return _sm.get_current_node() if _sm else &""


static func _state_node(state: AvatarController.State) -> StringName:
	match state:
		AvatarController.State.JUMP:
			return &"jump"
		AvatarController.State.FALL:
			return &"fall"
		AvatarController.State.LAND:
			return &"land"
		_:
			return &"locomotion"


## glTF has no loop flag and Godot's importer drops tracks that never leave
## the rest pose, so: mark the looping clips, and add a RESET animation with
## every bone at rest so clips without a bone's track blend back to rest.
static func _prepare_library(ap: AnimationPlayer, skel: Skeleton3D) -> void:
	for clip in LOOPING:
		if ap.has_animation(clip):
			ap.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	if ap.has_animation(&"RESET"):
		return
	var reset := Animation.new()
	reset.length = 0.001
	var skel_path := ap.get_node(ap.root_node).get_path_to(skel)
	for i in skel.get_bone_count():
		var path := NodePath("%s:%s" % [skel_path, skel.get_bone_name(i)])
		var rest := skel.get_bone_rest(i)
		var t := reset.add_track(Animation.TYPE_POSITION_3D)
		reset.track_set_path(t, path)
		reset.position_track_insert_key(t, 0.0, rest.origin)
		var q := reset.add_track(Animation.TYPE_ROTATION_3D)
		reset.track_set_path(q, path)
		reset.rotation_track_insert_key(q, 0.0, rest.basis.get_rotation_quaternion())
	var lib: AnimationLibrary = ap.get_animation_library(&"")
	lib.add_animation(&"RESET", reset)


static func _build_tree(gestures: Array[StringName]) -> AnimationNodeStateMachine:
	var sm := AnimationNodeStateMachine.new()
	var loco := AnimationNodeBlendSpace1D.new()
	loco.min_space = 0.0
	loco.max_space = 6.0
	loco.sync = true  # keep walk and run feet in step while blending
	for p in [["idle", 0.0], ["walk", 1.6], ["run", 4.5]]:
		var n := AnimationNodeAnimation.new()
		n.animation = p[0]
		loco.add_blend_point(n, p[1], -1, p[0])
	sm.add_node(&"locomotion", loco, Vector2(0, 0))
	var x := 200.0
	var names: Array[StringName] = [&"locomotion", &"jump", &"fall", &"land"]
	names.append_array(gestures)
	for clip in names.slice(1):
		var n := AnimationNodeAnimation.new()
		n.animation = clip
		sm.add_node(clip, n, Vector2(x, 0))
		x += 200.0
	for a in names:
		for b in names:
			if a == b:
				continue
			var tr := AnimationNodeStateMachineTransition.new()
			tr.xfade_time = XFADE
			sm.add_transition(a, b, tr)
	var start := AnimationNodeStateMachineTransition.new()
	start.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	sm.add_transition(&"Start", &"locomotion", start)
	# land returns to locomotion on its own when the clip ends
	var back := AnimationNodeStateMachineTransition.new()
	back.switch_mode = AnimationNodeStateMachineTransition.SWITCH_MODE_AT_END
	back.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	back.xfade_time = XFADE
	sm.remove_transition(&"land", &"locomotion")
	sm.add_transition(&"land", &"locomotion", back)
	sm.set_graph_offset(Vector2.ZERO)
	return sm
