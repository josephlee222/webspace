class_name Thermal
extends RefCounted
## Device thermal state (plan M5.9), the same scale on every OS.
##
## iOS: NSProcessInfo.thermalState, through the GDExtension (DeviceThermal).
## Android 10+: PowerManager.getCurrentThermalStatus(), through Godot's
## AndroidRuntime plugin and JavaClassWrapper. Elsewhere: UNKNOWN.

enum State { UNKNOWN = -1, NOMINAL = 0, FAIR = 1, SERIOUS = 2, CRITICAL = 3 }

static var _power_manager: Object
static var _android_ready := false


static func state() -> State:
	if OS.has_feature("ios"):
		if ClassDB.class_exists("DeviceThermal"):
			return ClassDB.class_call_static("DeviceThermal", "state") as State
		return State.UNKNOWN
	if OS.has_feature("android"):
		return _android_state()
	return State.UNKNOWN


## Android THERMAL_STATUS_* (0 none .. 6 shutdown) on the iOS scale:
## none -> nominal, light/moderate -> fair, severe -> serious, worse -> critical.
static func from_android(status: int) -> State:
	if status < 0:
		return State.UNKNOWN
	if status == 0:
		return State.NOMINAL
	if status <= 2:
		return State.FAIR
	if status == 3:
		return State.SERIOUS
	return State.CRITICAL


static func _android_state() -> State:
	if not _android_ready:
		_android_ready = true
		if Engine.has_singleton("AndroidRuntime"):
			var activity: Object = Engine.get_singleton("AndroidRuntime").getActivity()
			if activity:
				_power_manager = activity.getSystemService("power")
	if _power_manager == null:
		return State.UNKNOWN
	# getCurrentThermalStatus is API 29+; older phones report nothing.
	if _power_manager.has_method("has_java_method") and not _power_manager.has_java_method("getCurrentThermalStatus"):
		return State.UNKNOWN
	return from_android(int(_power_manager.getCurrentThermalStatus()))
