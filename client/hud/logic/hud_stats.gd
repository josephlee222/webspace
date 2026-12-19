class_name HudStats
extends HBoxContainer
## A space's HUD stats (v0.3 M18.4): a view over HudStatsModel. One
## ScrimChip per stat under the top bar ("🪙 50 coins"); a number that
## changes counts up or down to its new value (Motion.count) so a sale
## reads at a glance. On phones (compact) a chip shows its icon and value
## only, the label going to its accessible name. HudLayout places it
## (Slot.STATS, top left under the bar); hidden in spaces without stats.

var model := HudStatsModel.new()
var compact := false:
	set(v):
		compact = v
		_render()

var _shown: Array = []  # the number each chip shows (null for text)


func _init() -> void:
	name = "HudStats"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	model.changed.connect(_render)
	_render()


func _render() -> void:
	var stats := model.stats
	visible = not stats.is_empty()
	if get_child_count() != stats.size():
		for c in get_children():
			c.free()
		_shown.clear()
		for i in stats.size():
			add_child(B.named(ScrimChip.make("").as_data(), "Stat%d" % i))
			_shown.append(null)
	for i in stats.size():
		var chip := get_child(i) as ScrimChip
		var s: Dictionary = stats[i]
		chip.icon_name = s.icon
		chip.accessibility_name = "%s %s" % [s.value, s.label]
		var to: Variant = s.number
		var from: Variant = _shown[i]
		_shown[i] = to
		if to != null and from != null and from != to:
			Motion.count(chip.label, from, to, _format.bind(s.label))
		elif to == null or from != to or not Motion.is_animating(chip.label):  # a count to it runs on
			Motion.finish_now(chip.label)
			chip.label.text = _format(s.value, s.label)


## "50 coins", or "50" on a phone.
func _format(v: Variant, label: String) -> String:
	var value: String = v if v is String else PaneModel.text_of(v)
	return value if compact else "%s %s" % [value, label]
