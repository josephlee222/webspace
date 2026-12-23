class_name GameHud
extends VBoxContainer
## A game's rounds on screen: a view over GameModel. This column (HudLayout's
## GAME slot, at the top in the middle) has the score bar and a line under it:
## who the room waits for, when the round starts, which team you are on and how
## to win. `stage` (the CENTRE slot) has the big numbers of the countdown and
## the result, which leave by themselves; taps go through all of it, so nobody
## has to stop walking to close anything.

## Seconds between looks at the room's clock: twice in the shortest thing it
## shows, so a second never lasts visibly longer than another.
const TICK_S := 0.1
## The line's widest, dp.
const LINE_DP := 420.0

var model := GameModel.new()
var bar := GameBar.new()
var line: ScrimChip
var stage: GameStage
## Width it may take, px (HudLayout).
var room := INF:
	set(v):
		if not is_equal_approx(v, room):
			room = v
			bar.room = v
			_fit()

var _since := 0.0


func _init() -> void:
	name = "GameHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	B.spacing(self, &"xs")
	visible = false
	line = B.named(ScrimChip.make("").as_data(), "Line")
	line.label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	B.add(self, [bar, B.align(line, &"center", &"start")])
	stage = GameStage.new()


func _ready() -> void:
	Bind.changed(self, model, _render)
	Bind.rescaled(self, _fit)
	model.ticked.connect(Haptics.tick)
	model.won.connect(func(_colours: PackedColorArray) -> void: Sfx.play(&"success"))
	_render()


func _process(delta: float) -> void:
	_since += delta
	if _since >= TICK_S:
		_since = 0.0
		model.refresh()


func _render() -> void:
	set_process(model.is_on())
	bar.show_bar(model.bar)
	line.visible = model.line != ""
	if line.text != model.line:
		line.text = model.line
		_fit()
	visible = bar.visible or line.visible
	stage.show_state(model)


func _fit() -> void:
	var pad := line.get_combined_minimum_size().x - line.label.get_combined_minimum_size().x
	var width := minf(room, Ui.dp(LINE_DP))
	Text.wrap_to(line.label, width - pad)
	line.tall = line.label.autowrap_mode != TextServer.AUTOWRAP_OFF
