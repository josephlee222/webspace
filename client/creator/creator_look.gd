class_name CreatorLook
extends RefCounted
## The space settings the editor offers for a space's look (0.4.0 M24-B):
## its sky horizon and its weather, kept in voxspace.json's
## manifest.environment (docs/authoring.md#environment). Megacity is
## written as horizon "city" with skyline "megacity", so apps from before
## 0.4.0 show a plain city skyline.

## As the editor lists them.
const HORIZONS: Array[StringName] = [&"none", &"hills", &"trees", &"city", &"megacity"]
## environment.weather.rain for Dry, Drizzle, Rain and Downpour.
const RAIN_LEVELS: Array[float] = [0.0, 0.3, 0.65, 1.0]


## The horizon a space shows: one of HORIZONS ("none" when unset).
static func horizon(env: Dictionary) -> StringName:
	var box: Variant = env.get("skybox")
	if not box is Dictionary:
		return &"none"
	if box.get("skyline") == "megacity":
		return &"megacity"
	var h := StringName(str(box.get("horizon", "none")))
	return h if h in HORIZONS else &"none"


## Sets the horizon (one of HORIZONS) in `env`.
static func set_horizon(env: Dictionary, h: StringName) -> void:
	var box: Dictionary = env.get("skybox") if env.get("skybox") is Dictionary else {}
	box.erase("skyline")
	match h:
		&"none":
			box.erase("horizon")
		&"megacity":
			box["horizon"] = "city"
			box["skyline"] = "megacity"
		_:
			box["horizon"] = String(h)
	env["skybox"] = box


## Which of RAIN_LEVELS the space's rain is nearest.
static func rain_level(env: Dictionary) -> int:
	var w: Variant = env.get("weather")
	var rain := float(w.get("rain", 0.0)) if w is Dictionary else 0.0
	var best := 0
	for i in RAIN_LEVELS.size():
		if absf(RAIN_LEVELS[i] - rain) < absf(RAIN_LEVELS[best] - rain):
			best = i
	return best


## Sets the rain to RAIN_LEVELS[i]; dry leaves no weather at all.
static func set_rain_level(env: Dictionary, i: int) -> void:
	var level := RAIN_LEVELS[clampi(i, 0, RAIN_LEVELS.size() - 1)]
	var w: Dictionary = env.get("weather") if env.get("weather") is Dictionary else {}
	if level <= 0.0:
		w.erase("rain")
	else:
		w["rain"] = level
	if w.is_empty():
		env.erase("weather")
	else:
		env["weather"] = w


## The open space's environment (a copy to read; edit through the setters).
static func environment_of(m: CreatorModel) -> Dictionary:
	if m.source == null:
		return {}
	var env: Variant = (m.source.doc.get("manifest", {}) as Dictionary).get("environment", {})
	return env if env is Dictionary else {}


## Sets the open space's horizon (one of HORIZONS): saved, and shown again.
static func pick_horizon(m: CreatorModel, h: StringName) -> void:
	if m.source and horizon(environment_of(m)) != h:
		_edit(m, func(env: Dictionary) -> void: set_horizon(env, h))


## Sets the open space's rain to RAIN_LEVELS[i].
static func pick_rain_level(m: CreatorModel, i: int) -> void:
	if m.source and rain_level(environment_of(m)) != i:
		_edit(m, func(env: Dictionary) -> void: set_rain_level(env, i))


static func _edit(m: CreatorModel, change: Callable) -> void:
	var manifest: Dictionary = m.source.doc.get("manifest", {})
	var env := environment_of(m)
	change.call(env)
	manifest["environment"] = env
	m.source.doc["manifest"] = manifest
	m.source.note_doc()
	m.look_rev += 1
	m.saved = CreatorModel.Saved.UNSAVED
	m.notify_changed()
