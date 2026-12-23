class_name CreatorRail
extends PanelContainer
## The editor's tool rail down the left: Select, Blocks, Paint, Pieces, Stamps,
## Game and Layers (which shows or hides the inspector), each an icon over its name
## on desktop and an icon alone on a phone. The tool in use is filled with the
## accent colour (a ToolGroup).

signal tool_picked(tool: CreatorTools.Tool)
signal layers_pressed
## Pieces and Stamps open their sheets as well as picking the tool.
signal pieces_pressed
signal stamps_pressed
## Game shows its panel as well.
signal game_pressed

const SIDE_DP := 56.0
const SIDE_COMPACT_DP := 48.0
const TOOLS := {&"select": CreatorTools.Tool.SELECT, &"blocks": CreatorTools.Tool.BLOCKS,
	&"paint": CreatorTools.Tool.PAINT, &"pieces": CreatorTools.Tool.PIECES, &"stamps": CreatorTools.Tool.STAMPS,
	&"game": CreatorTools.Tool.GAME}

var tools: ToolGroup
var select: IconButton
var blocks: IconButton
var paint: IconButton
var pieces: IconButton
var stamps: IconButton
var game: IconButton
var layers: IconButton
## Pads the buttons clear of a sideways phone's notch and the gesture bar:
## the rail itself reaches the screen's edge (CreatorLayout.place_bars).
var edge: EdgeInset


func _init() -> void:
	name = "Rail"
	B.look(self, &"Page")
	tools = ToolGroup.make(true)
	tools.add_section(&"tool", ToolGroup.Kind.PICK_ONE, [
		{id = &"select", icon = &"mouse-pointer-2", text = "Select"},
		{id = &"blocks", icon = &"box", text = "Blocks"},
		{id = &"paint", icon = &"paintbrush", text = "Paint"},
		{id = &"pieces", icon = &"puzzle", text = "Pieces"},
		{id = &"stamps", icon = &"stamp", text = "Stamps"},
		{id = &"game", icon = &"gamepad-2", text = "Game"}])
	tools.add_section(&"view", ToolGroup.Kind.TOGGLES, [{id = &"layers", icon = &"layers", text = "Layers"}])
	tools.picked.connect(_picked)
	tools.toggled.connect(func(_id: StringName, _on: bool) -> void: layers_pressed.emit())
	select = tools.button(&"select")
	blocks = tools.button(&"blocks")
	paint = tools.button(&"paint")
	pieces = tools.button(&"pieces")
	stamps = tools.button(&"stamps")
	game = tools.button(&"game")
	layers = tools.button(&"layers")
	# Scrolls on a phone too short for every button under the bar.
	var column := B.scroll(B.inset(tools, [&"sm", &"sm"]))
	edge = EdgeInset.wrap(column, EdgeInset.LEFT | EdgeInset.BOTTOM)
	add_child(edge)


func _picked(id: StringName) -> void:
	if id == &"pieces":
		pieces_pressed.emit()
	elif id == &"stamps":
		stamps_pressed.emit()
	elif id == &"game":
		game_pressed.emit()
	else:
		tool_picked.emit(TOOLS[id])


## Names under the icons on desktop; icons alone on a phone.
func arrange(compact: bool) -> void:
	tools.size_dp = SIDE_COMPACT_DP if compact else SIDE_DP
	tools.labels = ToolGroup.Labels.NONE if compact else ToolGroup.Labels.UNDER


## `layers_open`: the inspector is showing.
func show_state(m: CreatorModel, layers_open: bool) -> void:
	tools.pick(TOOLS.find_key(m.tools.tool))
	tools.set_on(&"layers", layers_open)
