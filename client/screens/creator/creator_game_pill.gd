class_name CreatorGamePill
extends WorldPanel
## Under the world while the Game tool is in use: the one thing the game
## still needs, with a button that does it ("Put down a start for Red"), and
## once nothing is missing, Try a round (CreatorGameCheck.next_step).

## Try a round.
signal try_pressed
## Open rule `i` in the panel (-1: the set-up).
signal rule_wanted(i: int)

const TEXT_MAX_DP := 300.0
const TEXT_MIN_DP := 120.0

var label: Label
var button: Button
var box: BoxContainer
var _step := {}
var _model: CreatorModel


func _init(m: CreatorModel) -> void:
	super()
	name = "GamePill"
	_model = m
	label = B.data(Text.wrapped("")) as Label
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	button = B.button("", &"filled", _act, &"accent")
	button.name = "Next"
	B.data(button)
	box = BoxContainer.new()
	B.spacing(box, &"md")
	B.add(box, [label, B.align(button)])
	add_child(box)


## What the game needs next; hidden while a piece waits to be put down (the
## hint says where to tap), one is selected or a phone's sheet
## (`covered`) lies over the world.
func show_state(m: CreatorModel, covered: bool) -> void:
	visible = not covered and m.is_ready() and m.tools.tool == CreatorTools.Tool.GAME and m.tools.game.is_on() \
		and m.tools.piece_tool.placing == "" and m.tools.selected_piece() == ""
	if not visible:
		return
	_step = CreatorGameCheck.next_step(m.tools.game)
	label.text = _step.text
	button.text = _step.action
	var icon := &"pencil"
	if _step.ready:
		icon = &"play"
	elif _step.kind != "":
		icon = &"plus"
	B.icon(button, icon, 18)


## Fits `room` px: the words beside the button, wrapped when they must be;
## over it where that leaves them too little.
func fit(room: float) -> void:
	room -= get_theme_stylebox(&"panel").get_minimum_size().x
	var beside := room - button.get_combined_minimum_size().x - box.get_theme_constant(&"separation")
	tall = beside < Ui.dp(TEXT_MIN_DP)
	box.vertical = tall
	CreatorLayout.wrap(label, room if tall else minf(beside, Ui.dp(TEXT_MAX_DP)))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if tall else HORIZONTAL_ALIGNMENT_LEFT


func _act() -> void:
	if _step.get("ready", false):
		try_pressed.emit()
	elif String(_step.get("kind", "")) != "":
		_model.tools.add_piece(_step.kind, _step.settings)
	else:
		rule_wanted.emit(int(_step.get("rule", -1)))
