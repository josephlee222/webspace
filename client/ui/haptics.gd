class_name Haptics
extends RefCounted
## Light vibrations on phones (K2): a tick on a press, a stronger one on a
## long press. Off when Settings turns Vibration off, and on devices
## without a vibrator (desktop calls do nothing).

const TAP_MS := 8
const LONG_PRESS_MS := 20

## Follows the Vibration setting (main.apply_setting).
static var enabled := true
## Calls that would vibrate, for tests: [ms, ...] since the last clear.
static var history: Array[int] = []


static func tap() -> void:
	_vibrate(TAP_MS, 0.4)


static func long_press() -> void:
	_vibrate(LONG_PRESS_MS, 0.8)


static func _vibrate(ms: int, amplitude: float) -> void:
	if not enabled:
		return
	history.append(ms)
	if history.size() > 32:
		history.remove_at(0)
	if Platform.is_mobile():
		Input.vibrate_handheld(ms, amplitude)
