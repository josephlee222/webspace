class_name CreatorRail
extends PanelContainer
## The editor's tool rail down the left (0.4.0 M23-B/C, mockup "Main"):
## Select, Blocks, Paint, Pieces, Stamps and Layers (which shows or hides
## the inspector), each an icon over its name on desktop and an icon alone
## on a phone. The tool in use is filled with the accent colour.

signal tool_picked(tool: CreatorModel.Tool)
signal layers_pressed
## Pieces and Stamps open their sheets as well as picking the tool.
signal pieces_pressed
signal stamps_pressed

const SIDE_DP := 56.0
const SIDE_COMPACT_DP := 48.0

var select: IconButton
var blocks: IconButton
var paint: IconButton
var pieces: IconButton
var stamps: IconButton
var layers: IconButton
## Pads the buttons clear of a sideways phone's notch and the gesture bar:
## the rail itself reaches the screen's edge (CreatorLayout.place_bars).
var edge: EdgeInset
var _buttons: Array[IconButton] = []


func _init() -> void:
	name = "Rail"
	theme_type_variation = &"Page"
	select = _add(IconButton.make(&"mouse-pointer-2", tr("Select"), tool_picked.emit.bind(CreatorModel.Tool.SELECT),
		tr("Select")), "Select")
	blocks = _add(IconButton.make(&"box", tr("Blocks"), tool_picked.emit.bind(CreatorModel.Tool.BLOCKS),
		tr("Blocks")), "Blocks")
	paint = _add(IconButton.make(&"paintbrush", tr("Paint"), tool_picked.emit.bind(CreatorModel.Tool.PAINT),
		tr("Paint")), "Paint")
	pieces = _add(IconButton.make(&"puzzle", tr("Pieces"), pieces_pressed.emit, tr("Pieces")), "Pieces")
	stamps = _add(IconButton.make(&"stamp", tr("Stamps"), stamps_pressed.emit, tr("Stamps")), "Stamps")
	layers = _add(IconButton.make(&"layers", tr("Layers"), layers_pressed.emit, tr("Layers")), "Layers")
	# Scrolls on a phone too short for every button under the bar.
	var column := B.scroll(B.inset(B.vbox(&"Snug", _buttons), [&"sm", &"sm"]))
	edge = EdgeInset.wrap(column, EdgeInset.LEFT | EdgeInset.BOTTOM)
	add_child(edge)


func _add(b: IconButton, node_name: String) -> IconButton:
	b.name = node_name
	_buttons.append(b)
	return b


## Names under the icons on desktop; icons alone on a phone.
func arrange(compact: bool) -> void:
	for b in _buttons:
		b.size_dp = SIDE_COMPACT_DP if compact else SIDE_DP
		b.text = "" if compact else b.tooltip_text
		b.stacked = not compact


## `layers_open`: the inspector is showing.
func show_state(m: CreatorModel, layers_open: bool) -> void:
	for pair: Array in [[select, CreatorModel.Tool.SELECT], [blocks, CreatorModel.Tool.BLOCKS],
			[paint, CreatorModel.Tool.PAINT], [pieces, CreatorModel.Tool.PIECES], [stamps, CreatorModel.Tool.STAMPS]]:
		(pair[0] as IconButton).style = &"AccentButton" if m.tool == pair[1] else &"FlatButton"
	layers.style = &"AccentButton" if layers_open else &"FlatButton"
