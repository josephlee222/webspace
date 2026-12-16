class_name RemoteAvatar
extends Node3D
## Another person in the room (plan M4.8): their model, a name tag and a
## chat bubble, posed from PresenceSync's interpolated samples. Reuses
## AvatarAnimator so remote avatars animate the same as the local one.

## Wire value of AvatarState.anim: AvatarController.State, then gestures.
const ANIM_SIT := 6
const ANIM_WAVE := 7
const FLAG_ON_FLOOR := 1
const FLAG_TELEPORT := 2
const BUBBLE_SECONDS := 6.0
const TAG_HEIGHT := 2.05

var user_id := 0
var display_name := ""
var visual: Node3D
var animator: AvatarAnimator
var name_tag: Label3D
var bubble: Label3D

var _bubble_left := 0.0
var _anim := -1


## avatar_url: "builtin:<name>" picks from AvatarCatalog; anything else
## (custom avatars are M5) falls back to the default model.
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
	name_tag = _label(user_name, TAG_HEIGHT, 48)
	bubble = _label("", TAG_HEIGHT + 0.3, 40)
	bubble.modulate = Color(1, 1, 0.85)
	bubble.visible = false


## Applies one interpolated sample from RoomConnection.sample().
func apply(sample: Dictionary) -> void:
	position = sample.position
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
