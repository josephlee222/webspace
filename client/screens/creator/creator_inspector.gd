class_name CreatorInspector
extends VBoxContainer
## The editor's inspector (0.4.0 M23-B, mockup "Main", right panel): the
## current layer (cube size, solid or walk-through, shown, locked), the
## colour in use (its look, solid, glow or water, how many cubes) and the
## list of layers with Add and Delete, then the space's own settings (sky
## horizon, weather: CreatorSpaceSettings). Docked on the right on desktop; in a
## sheet on a phone (CreatorScreen puts it there).

signal layer_picked(index: int)
signal visible_toggled(index: int, on: bool)
signal locked_toggled(on: bool)
signal collide_toggled(on: bool)
signal kind_picked(kind: CreatorPalette.Kind)
signal colour_edited(srgb: Color)
signal add_layer_pressed
signal delete_layer_pressed

const SWATCH_DP := 48.0
const ROW_EYE_DP := 36.0

var layer_title: Label
var cube_size: Label
var collide: ToggleRow
var shown: ToggleRow
var locked: ToggleRow
var colour_heading: Label
var swatch: ColourSwatch
var colour_name: Label
var colour_count: Label
var kind: SegmentedControl
var kind_help: Label
var hue: SliderRow
var saturation: SliderRow
var brightness: SliderRow
var layer_list: VBoxContainer
var add_layer: Button
var delete_layer: Button
var space := CreatorSpaceSettings.new()
var _layer := -1


func _init() -> void:
	name = "Inspector"
	B.spacing(self, &"2xl")
	layer_title = B.data(Text.title("")) as Label
	cube_size = B.data(Text.body("")) as Label
	collide = ToggleRow.new(tr("Solid"), true, tr("People can't walk through its cubes"))
	collide.toggled.connect(func(on: bool) -> void: collide_toggled.emit(on))
	shown = ToggleRow.new(tr("Visible"), true)
	shown.toggled.connect(func(on: bool) -> void: visible_toggled.emit(_layer, on))
	locked = ToggleRow.new(tr("Locked"), false, tr("Stops edits on this layer"))
	locked.toggled.connect(func(on: bool) -> void: locked_toggled.emit(on))
	var head := B.vbox(&"xxs", [Text.caption(tr("Layer")), layer_title, B.hbox(&"", [Text.muted(tr("Cube size")),
		B.expand(B.spacer()), cube_size])])
	add_child(B.named(B.vbox(&"", [head, collide, shown, locked]), "Layer"))
	add_child(_build_colour())
	layer_list = B.named(B.vbox(&"xs"), "Layers") as VBoxContainer
	add_layer = B.named(B.button(tr("Add a layer"), &"outline", func() -> void: add_layer_pressed.emit()),
		"AddLayer") as Button
	add_layer.icon = Ui.icon(&"plus", 18)
	delete_layer = B.named(B.button(tr("Delete this layer"), &"plain",
		func() -> void: delete_layer_pressed.emit(), &"danger"), "DeleteLayer") as Button
	delete_layer.icon = Ui.icon(&"trash-2", 18)
	add_child(B.section(tr("Layers"), [layer_list, add_layer, delete_layer]))
	add_child(space)


func _build_colour() -> Control:
	colour_heading = B.data(Text.heading("")) as Label
	swatch = ColourSwatch.make(Ui.color(&"surface"), SWATCH_DP, tr("Colour in use"))
	colour_name = B.data(Text.body("")) as Label
	colour_count = B.data(Text.caption("")) as Label
	var words := B.vbox(&"xxs", [colour_name, colour_count])
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	kind = SegmentedControl.make([tr("Solid"), tr("Glow"), tr("Water")])
	kind.name = "Kind"
	kind.selected.connect(func(i: int) -> void: kind_picked.emit(i as CreatorPalette.Kind))
	kind_help = Text.wrapped(tr("Glow cubes light up at night; water is see-through and people wade through it."),
		&"caption")
	hue = SliderRow.new(tr("Hue"), 0.0, 1.0, 0.005)
	saturation = SliderRow.new(tr("Colour"), 0.0, 1.0, 0.005)
	brightness = SliderRow.new(tr("Brightness"), 0.0, 1.0, 0.005)
	for s: SliderRow in [hue, saturation, brightness]:
		s.format = func(v: float) -> String: return "%d%%" % roundi(v * 100.0)
		s.value_changed.connect(func(_v: float) -> void:
			colour_edited.emit(Color.from_hsv(hue.slider.value, saturation.slider.value, brightness.slider.value)))
	return B.named(B.vbox(&"", [colour_heading, B.hbox(&"", [swatch, B.expand(words)]), kind, kind_help, hue,
		saturation, brightness]), "Colour")


func show_state(m: CreatorModel) -> void:
	space.show_state(m)
	var layers := m.layers.list()
	_layer = m.layers.current()
	if _layer < 0 or _layer >= layers.size():
		return
	var l: Dictionary = layers[_layer]
	layer_title.text = l.name
	cube_size.text = tr("%s m") % String.num(l.voxel)
	# No signal: showing the state must not change it.
	collide.check.set_pressed_no_signal(l.collide)
	shown.check.set_pressed_no_signal(l.visible)
	locked.check.set_pressed_no_signal(l.locked)
	delete_layer.disabled = layers.size() <= 1
	var c := m.layers.colour()
	var p := m.layers.palette()
	var srgb: Color = p[c - 1] if c >= 1 and c <= p.size() else Ui.color(&"surface")
	colour_heading.text = tr("Colour %d") % c
	swatch.colour = srgb
	colour_name.text = "#" + srgb.to_html(false).to_upper()
	colour_count.text = tr("%s cubes") % String.num_int64(m.layers.colour_cubes(c))
	kind.index = m.layers.colour_kind(c)
	for pair: Array in [[hue, srgb.h], [saturation, srgb.s], [brightness, srgb.v]]:
		var s: SliderRow = pair[0]
		s.slider.set_value_no_signal(pair[1])
		s.value_label.text = s.format.call(pair[1])
	_fill_layers(m, layers)


func _fill_layers(m: CreatorModel, layers: Array[Dictionary]) -> void:
	for c in layer_list.get_children():
		layer_list.remove_child(c)
		c.queue_free()
	for i in layers.size():
		var l: Dictionary = layers[i]
		var row := ListRow.make(l.name, tr("%s m · %s cubes") % [String.num(l.voxel), String.num_int64(l.cubes)],
			&"lock" if l.locked else &"layers")
		row.name = "Layer%d" % i
		row.selected = i == m.layers.current()
		var eye := IconButton.make(&"eye" if l.visible else &"eye-off", tr("Hide") if l.visible else tr("Show"),
			func() -> void: visible_toggled.emit(i, not l.visible))
		eye.size_dp = ROW_EYE_DP
		row.add_trailing(eye)
		row.pressed.connect(func() -> void: layer_picked.emit(i))
		layer_list.add_child(B.data(row))
