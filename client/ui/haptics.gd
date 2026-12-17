class_name Haptics
extends RefCounted
## Light vibrations on phones (K2): a tick on a press, a stronger one on a
## long press, a bump when walking into a portal and a double tap when a
## chat line mentions you (Android review U5). Off when Settings turns Vibration off, and on devices
## without a vibrator (desktop calls do nothing).

const TAP_MS := 8
const LONG_PRESS_MS := 20
const BUMP_MS := 30
const MENTION_MS := 15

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
	if enabled and Platform.is_mobile():
		await Engine.get_main_loop().create_timer(0.12).timeout
		Input.vibrate_handheld(MENTION_MS, 0.7)


static func _vibrate(ms: int, amplitude: float) -> void:
	if not enabled:
		return
	history.append(ms)
	if history.size() > 32:
		history.remove_at(0)
	if Platform.is_mobile():
		Input.vibrate_handheld(ms, amplitude)
