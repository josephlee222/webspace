class_name HudStats
extends HBoxContainer
## A space's HUD stats: a view over HudStatsModel. One ScrimChip per stat under
## the top bar ("🪙 50 coins"); a number that changes counts up or down to its
## new value (Motion.count) so a sale reads at a glance. Each chip says what
## its number is ("50 coins", v0.3.1 review: a bare "50" on phones read as
## nothing); when the chips would take more than their share of the width,
## labels go first, from the last chip back, so values always show (the label
## stays the accessible name). HudLayout places it (Slot.STATS, top left under
## the bar); hidden in spaces without stats. While the space has a timer chip,
## the model reads again every TICK_S so its time counts down (0.4.0).

## Share of the window's width the chips may take, on phones and elsewhere.
const COMPACT_SHARE := 0.45
const WIDE_SHARE := 0.6
## Seconds between reads while a timer chip may show.
const TICK_S := 1.0

var model := HudStatsModel.new()
## Phone layout: a smaller share of the width (set by HudLayout).
var compact := false:
	set(v):
		compact = v
		_render()

var _shown: Array = []  # the number each chip shows (null for text)
var _since_tick := 0.0


func _init() -> void:
	name = "HudStats"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	model.changed.connect(_render)
	get_viewport().size_changed.connect(_render)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _render())  # fewer labels fit when they grow
	_render()


func _process(delta: float) -> void:
	_since_tick += delta
	if _since_tick >= TICK_S:
		_since_tick = 0.0
		model.refresh()


func _render() -> void:
	var stats := model.stats
	set_process(model.ticking())
	visible = not stats.is_empty()
	if get_child_count() != stats.size():
		for c in get_children():
			c.free()
		_shown.clear()
		for i in stats.size():
			add_child(B.named(ScrimChip.make("").as_data(), "Stat%d" % i))
			_shown.append(null)
	for i in stats.size():
		(get_child(i) as ScrimChip).icon_name = stats[i].icon
	var labelled := _labels_that_fit()
	for i in stats.size():
		var chip := get_child(i) as ScrimChip
		var s: Dictionary = stats[i]
		var label: String = s.label if labelled[i] else ""
		chip.accessibility_name = "%s %s" % [s.value, s.label]
		var to: Variant = s.number
		var from: Variant = _shown[i]
		_shown[i] = to
		if to != null and from != null and from != to:
			Motion.count(chip.label, from, to, _format.bind(label))
		elif to == null or from != to or not Motion.is_animating(chip.label):  # a count to it runs on
			Motion.finish_now(chip.label)
			chip.label.text = _format(s.value, label)


## Which chips keep their label: all while they fit in their share of the
## width, else the last ones lose theirs first.
func _labels_that_fit() -> Array[bool]:
	var stats := model.stats
	var keep: Array[bool] = []
	keep.resize(stats.size())
	keep.fill(true)
	if not is_inside_tree() or stats.is_empty():
		return keep
	var room := get_viewport_rect().size.x * (COMPACT_SHARE if compact else WIDE_SHARE)
	var full: Array[float] = []
	var short: Array[float] = []
	var total := float(get_theme_constant(&"separation")) * (stats.size() - 1)
	for i in stats.size():
		var chip := get_child(i) as ScrimChip
		var font := chip.label.get_theme_font(&"font")
		var px := chip.label.get_theme_font_size(&"font_size")
		chip.label.text = ""
		var pad := chip.get_combined_minimum_size().x
		full.append(pad + font.get_string_size(_format(stats[i].value, stats[i].label), HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
		short.append(pad + font.get_string_size(_format(stats[i].value, ""), HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
		total += full[i]
	for i in range(stats.size() - 1, -1, -1):
		if total <= room:
			break
		keep[i] = false
		total -= full[i] - short[i]
	return keep


## "50 coins", or "50" without a label.
func _format(v: Variant, label: String) -> String:
	var value: String = v if v is String else PaneModel.text_of(v)
	return value if label == "" else "%s %s" % [value, label]
