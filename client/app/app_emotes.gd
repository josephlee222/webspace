class_name AppEmotes
extends Node
## Emotes (v0.3 M13.20): wave, sit, clap and cheer. One action drives them,
## InputActions.EMOTE: the Emotes disc in the thumb cluster sends it, and so
## do G and the gamepad's D-pad up. A short press waves; holding it opens the
## emote wheel (RadialMenu) around the disc (or the screen's centre for keys),
## where sliding the held finger to an emote and letting go plays it.
##
## A gesture plays on the local avatar and holds until it moves;
## PresenceSync sends it to others as the avatar's anim code.
##
## `app` is the App node: this reads its parts (avatar, hud, ui...).

## Longer than this is a hold (seconds).
const HOLD_S := 0.35
const BUTTON_DP := 56.0
const BUTTON_COMPACT_DP := 48.0
## The wheel's choices, in ring order (first at the top, then clockwise).
const EMOTES := [
	{gesture = &"wave", icon = &"hand", label = "Wave"},
	{gesture = &"clap", icon = &"sparkles", label = "Clap"},
	{gesture = &"sit", icon = &"armchair", label = "Sit"},
	{gesture = &"cheer", icon = &"party-popper", label = "Cheer"},
]

var app: Node
var button: RoundButton
var wheel: RadialMenu
## Gesture played last (tests).
var last_played := &""

var _down_at := -1.0  # ticks (s) when EMOTE went down, -1 when up
var _hold_timer: SceneTreeTimer
var _from_button := false


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppEmotes"


func build() -> void:
	button = RoundButton.make(&"smile", "Emotes (G, hold for more)", BUTTON_DP)
	button.name = "EmoteButton"
	button.action = InputActions.EMOTE
	(app.hud as HudLayout).register(button, HudLayout.Slot.THUMB)
	wheel = RadialMenu.make(EMOTES)
	wheel.name = "EmoteWheel"
	UiStack.host(UiStack.Layer.MENU).add_child(wheel)
	UiStack.track(wheel, UiStack.Layer.MENU)
	wheel.picked.connect(func(i: int) -> void: play(EMOTES[i].gesture))


## Phones draw the disc smaller, like chat and people (P1).
func set_compact(on: bool) -> void:
	button.diameter = BUTTON_COMPACT_DP if on else BUTTON_DP


## Plays `gesture` on the local avatar.
func play(gesture: StringName) -> void:
	var avatar: AvatarController = app.avatar
	if avatar == null or avatar.animator == null:
		return
	avatar.animator.play_gesture(gesture)
	last_played = gesture


## Opens the wheel around the disc, or the middle of the screen.
func open_wheel(from_button: bool) -> void:
	var at: Vector2 = button.get_global_rect().get_center() if from_button and button.is_visible_in_tree() \
		else wheel.get_global_rect().get_center()
	wheel.open_at(at)


func _unhandled_input(event: InputEvent) -> void:
	if not button.is_visible_in_tree():
		return
	if event.is_action(InputActions.EMOTE) and not event.is_echo():
		if event.is_pressed():
			_pressed(event is InputEventAction)
		else:
			_released()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	# The held finger or pointer slides over the wheel (it stays captured
	# by the disc, so the wheel never sees it).
	if _down_at >= 0.0 and wheel.is_open() and (event is InputEventScreenDrag or event is InputEventMouseMotion):
		wheel.point_at(event.position)


func _pressed(from_button: bool) -> void:
	if _down_at >= 0.0 or wheel.is_open():
		return
	_down_at = Time.get_ticks_msec() / 1000.0
	_from_button = from_button
	_hold_timer = get_tree().create_timer(HOLD_S)
	_hold_timer.timeout.connect(_held.bind(_down_at))


func _held(started: float) -> void:
	if is_equal_approx(started, _down_at):
		open_wheel(_from_button)


func _released() -> void:
	if _down_at < 0.0:
		return
	_down_at = -1.0
	if wheel.is_open():
		wheel.release()  # picks under the finger, else stays open for a tap
	else:
		play(&"wave")
