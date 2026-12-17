class_name DebugCard
extends PanelContainer
## The small debug card (plan M6.17): frame rate, a frame-time graph,
## CPU/GPU, draws, memory, heat and round trip, under the top bar. It lets
## every tap through. render() fills it from a DebugModel.

## Where it sits (under the top bar) and its graph's size, dp.
const AT_DP := Vector2(8.0, 120.0)
const GRAPH_DP := Vector2(220.0, 36.0)
## A little of the world shows through.
const ALPHA := 0.92

var label: Label
var graph: FrameGraph


func _init() -> void:
	name = "Card"
	theme_type_variation = &"ChipCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	modulate.a = ALPHA
	label = B.named(Text.caption(""), "Stats")
	graph = FrameGraph.new()
	var box := B.vbox(&"", [label, graph])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	visible = false
	_size()


func _ready() -> void:
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _size())


func render(m: DebugModel) -> void:
	label.text = m.texts.get("card", "")
	graph.set_samples(m.card_samples)


func _size() -> void:
	position = Ui.dp_size(AT_DP)
	graph.custom_minimum_size = Ui.dp_size(GRAPH_DP)
