class_name HudStatsModel
extends ScreenModel
## A space's HUD stats (v0.3 M18.4): logic.json's `hud`, up to three chips
## under the top bar ("50 coins", "3 in basket"), each a binding filled
## like a pane's (me.x, vars.x, state.x), for HudStats. It wraps SpaceLogic
## so the view never touches it; tests give a stand-in `source` with
## def, vars, machines and my_vars().

## The chips now: [{icon: StringName, label: String, value: String, number: float or null}].
var stats: Array[Dictionary] = []
## SpaceLogic, or a stand-in.
var source: Object


func attach(logic: SpaceLogic) -> void:
	source = logic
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
			var v: Variant = value(h.value)
			var number: Variant = float(v) if v is float or v is int else null
			var icon: StringName = h.icon if IconImage.known(h.icon) else &""
			stats.append({icon = icon, label = h.label, value = PaneModel.text_of(v) if v != null else PaneModel.MISSING,
				number = number})
	if stats != was:
		notify_changed()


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
