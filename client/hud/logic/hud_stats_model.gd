class_name HudStatsModel
extends ScreenModel
## A space's HUD stats: logic.json's `hud`, chips under the top bar ("50
## coins", "3 in basket"), each a binding filled like a pane's (me.x, vars.x,
## state.x) or a timer counting down ("3:12 left", 0.4.0), for HudStats. A chip
## with `if` shows only while its condition holds, and at most
## Contract.MAX_HUD_SHOWN show at once, the first ones (0.4.0). It wraps
## SpaceLogic so the view never touches it; tests give a stand-in `source` with
## def, vars, machines, timers and my_vars().

## The chips now: [{icon: StringName, label: String, value: String, number: float or null}].
var stats: Array[Dictionary] = []
## SpaceLogic, or a stand-in.
var source: Object
## Milliseconds of the room's clock (unix time), like PaneModel's.
var clock := func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)


func attach(logic: SpaceLogic) -> void:
	source = logic
	clock = logic.now_ms
	logic.changed.connect(refresh)
	logic.panes_changed.connect(func(_names: PackedStringArray) -> void: refresh())
	refresh()


## Reads the values again (the room's variables or the space changed).
func refresh() -> void:
	var was := stats
	stats = []
	var def: Variant = source.get(&"def") if source else null
	if def is LogicDef:
		for h: Dictionary in (def as LogicDef).hud:
			if stats.size() >= Contract.MAX_HUD_SHOWN:
				break
			if not holds(h.get("when", "")):
				continue
			var stat := _stat(h)
			if not stat.is_empty():
				stats.append(stat)
	if stats != was:
		notify_changed()


## True while a timer chip shows: the view calls refresh() once a second
## then, so its time counts down.
func ticking() -> bool:
	var def: Variant = source.get(&"def") if source else null
	return def is LogicDef and (def as LogicDef).hud.any(func(h: Dictionary) -> bool: return h.get("timer", "") != "")


## A chip's condition: "" always holds; else its binding read as a pane
## condition reads it (PaneModel.is_true), "!" turning it round.
func holds(condition: String) -> bool:
	if condition == "":
		return true
	return PaneModel.is_true(value(condition.trim_prefix("!"))) != condition.begins_with("!")


## One chip, or {} for a timer that is not running (it hides).
func _stat(h: Dictionary) -> Dictionary:
	var icon: StringName = h.icon if IconImage.known(h.icon) else &""
	var timer: String = h.get("timer", "")
	if timer != "":
		var t: Dictionary = (source.get(&"timers") as Dictionary).get(timer, {}) if source.get(&"timers") is Dictionary else {}
		if not bool(t.get("running", false)):
			return {}
		var left := maxf(0.0, float(int(t.get("end_ms", 0)) - int(clock.call())) / 1000.0)
		return {icon = icon, label = h.label, value = PaneModel.countdown_text(left), number = null}
	var v: Variant = value(h.value)
	var number: Variant = float(v) if v is float or v is int else null
	return {icon = icon, label = h.label, value = PaneModel.text_of(v) if v != null else PaneModel.MISSING, number = number}


## The value at a binding (me.x, vars.x, state.x), or null.
func value(path: String) -> Variant:
	var dot := path.find(".")
	if dot < 0 or source == null:
		return null
	var key := path.substr(dot + 1)
	match path.left(dot):
		"me":
			return (source.my_vars() as Dictionary).get(key)
		"vars":
			return (source.vars as Dictionary).get(key)
		"state":
			return (source.machines as Dictionary).get(key)
	return null
