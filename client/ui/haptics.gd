class_name Haptics
extends RefCounted
## Light vibrations on phones (K2): a tick on a press, a stronger one on a
## long press, a bump when walking into a portal and a double tap when a
## chat line mentions you (Android review U5); a faint tick per block
## placed and a short buzz when the room refuses a press (0.4.0). Off when
## Settings turns Vibration off, and on devices without a vibrator: the
## motor is Vibrator (client/platform/), which does nothing on desktops.

const TAP_MS := 8
const LONG_PRESS_MS := 20
const BUMP_MS := 30
const MENTION_MS := 15
## A block placed or erased: fainter than a press, as one drag places many.
const TICK_MS := 5
## The room refused a press (too far, v0.4.0 R.21).
const REFUSE_MS := 40

## Follows the Vibration setting (Settings.on in main).
static var enabled := true
## Calls that would vibrate, for tests: [ms, ...] since the last clear.
static var history: Array[int] = []


static func tap() -> void:
	_vibrate(TAP_MS, 0.4)


static func long_press() -> void:
	_vibrate(LONG_PRESS_MS, 0.8)


## Walking into a portal.
static func bump() -> void:
	_vibrate(BUMP_MS, 1.0)


## Someone wrote your name in chat: two short pulses.
static func mention() -> void:
	_vibrate(MENTION_MS, 0.7)
	if enabled and Vibrator.supported():
		await Engine.get_main_loop().create_timer(0.12).timeout
		Vibrator.vibrate(MENTION_MS, 0.7)


## A block went on or came off a build.
static func tick() -> void:
	_vibrate(TICK_MS, 0.25)


## The room said no (a press from too far away).
static func refuse() -> void:
	_vibrate(REFUSE_MS, 0.6)


static func _vibrate(ms: int, amplitude: float) -> void:
	if not enabled:
		return
	history.append(ms)
	if history.size() > 32:
		history.remove_at(0)
	Vibrator.vibrate(ms, amplitude)
