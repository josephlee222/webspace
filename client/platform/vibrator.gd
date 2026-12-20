class_name Vibrator
extends RefCounted
## The device's vibration motor (0.4.0 M20.24), behind one call so the
## feedback in Haptics (client/ui/haptics.gd) never names an OS. Android
## (the Vibrator service, amplitude from Android 8) and iOS (Core Haptics,
## amplitude as intensity) go through Godot's Input.vibrate_handheld;
## desktops have no motor and do nothing. A test or a new platform swaps
## `driver` for its own Callable(ms: int, amplitude: float).

## func(ms: int, amplitude: float): drives the motor.
static var driver: Callable = _handheld


## Whether this device can vibrate at all (phones and tablets).
static func supported() -> bool:
	return Platform.is_mobile()


## Vibrates for `ms` milliseconds at `amplitude` (0..1).
static func vibrate(ms: int, amplitude: float) -> void:
	driver.call(ms, clampf(amplitude, 0.0, 1.0))


static func _handheld(ms: int, amplitude: float) -> void:
	if supported():
		Input.vibrate_handheld(ms, amplitude)
