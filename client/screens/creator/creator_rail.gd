class_name CreatorRail
extends PanelContainer
## The editor's tool rail down the left (0.4.0 M23-B, mockup "Main"):
## Blocks, Paint and Layers (which shows or hides the inspector), each an
## icon over its name on desktop and an icon alone on a phone. The tool in
## use is filled with the accent colour.
## Select, Pieces and Stamps join it in M23-C.

signal tool_picked(tool: CreatorModel.Tool)
signal layers_pressed

const SIDE_DP := 56.0
const SIDE_COMPACT_DP := 48.0

var blocks: IconButton
var paint: IconButton
var layers: IconButton
var _buttons: Array[IconButton] = []


func _init() -> void:
	name = "Rail"
	theme_type_variation = &"Page"
	blocks = _add(IconButton.make(&"box", tr("Blocks"), tool_picked.emit.bind(CreatorModel.Tool.BLOCKS),
		tr("Blocks")), "Blocks")
	paint = _add(IconButton.make(&"paintbrush", tr("Paint"), tool_picked.emit.bind(CreatorModel.Tool.PAINT),
		tr("Paint")), "Paint")
	layers = _add(IconButton.make(&"layers", tr("Layers"), layers_pressed.emit, tr("Layers")), "Layers")
	add_child(B.inset(B.vbox(&"Snug", _buttons), [&"sm", &"sm"]))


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
	blocks.style = &"AccentButton" if m.tool == CreatorModel.Tool.BLOCKS else &"FlatButton"
	paint.style = &"AccentButton" if m.tool == CreatorModel.Tool.PAINT else &"FlatButton"
	layers.style = &"AccentButton" if layers_open else &"FlatButton"
