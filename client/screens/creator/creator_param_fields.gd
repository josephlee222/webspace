class_name CreatorParamFields
extends RefCounted
## The piece inspector's controls (0.4.0 M23.14, docs/pieces.md): one for
## each setting a piece template lists, picked by the param's type, so a new
## template needs no new screen code. Text, names and addresses are text
## fields; numbers sliders between the param's min and max; whole numbers
## steppers; yes/no a switch; colours a row of swatches; choices a segmented
## control or a menu (looks, sounds, spawn points, other pieces); a place
## is set by tapping the world. Lists (lines, places, questions) are
## CreatorListFields and When/Then lines CreatorStepsEditor.
##
## Every control calls `set_value` with the whole new value.

## Colours offered for a colour setting, besides the one it has.
const PRESETS: Array[String] = ["#d23c3c", "#f08c28", "#f0c850", "#5cb848", "#3a9e8c", "#3a6ea5", "#6ec8ff",
	"#8a5cc8", "#e87ab4", "#f0f0f0", "#5c6068", "#2f3a4a"]
const SWATCH_DP := 30.0
## A choice with this many options or fewer, all short, is a segmented
## control; more open a menu.
const SEGMENTS_MAX := 3
const SEGMENT_CHARS := 10

var model: CreatorModel
## Builds the inspector again (a list row added or removed).
var rebuild := func() -> void: pass
var lists: CreatorListFields
var steps: CreatorStepsEditor


func _init(m: CreatorModel) -> void:
	model = m
	lists = CreatorListFields.new(self)
	steps = CreatorStepsEditor.new(self)


## The control for param `p` showing `value`; `set_value` takes a new one.
## `player`: When/Then lines here may act on the visitor (teleport).
func field(p: Dictionary, value: Variant, set_value: Callable) -> Control:
	var title := tr(String(p.title))
	var help := tr(String(p.get("help", "")))
	var c: Control
	match String(p.type):
		"text", "name", "address":
			c = _text(p, title, help, String(value), set_value)
		"number":
			c = _number(p, title, help, float(value), set_value)
		"int":
			c = _int(p, title, help, int(value), set_value)
		"bool":
			var t := ToggleRow.new(title, bool(value), help)
			t.toggled.connect(func(on: bool) -> void: set_value.call(on))
			c = t
		"colour":
			c = _colour(title, String(value), set_value)
		"choice":
			c = _choice(title, help, p.choices, String(value), set_value)
		"avatar", "sound", "spawn", "piece":
			c = _pick(p, title, help, String(value), set_value)
		"point":
			c = _point(p, title, help, value, set_value)
		"points", "lines", "questions":
			c = lists.field(p, title, help, value, set_value)
		"steps":
			c = steps.field(p, title, value if value is Array else [], set_value)
		_:
			c = Text.muted(title)
	c.name = "Param_" + String(p.name)
	return c


func _text(p: Dictionary, title: String, help: String, value: String, set_value: Callable) -> Control:
	var f := TextField.new()
	f.label_text = title
	f.help_text = help
	f.text = value
	f.edit.max_length = int(p.get("max_length", 40 if p.type == "text" else (256 if p.type == "address" else 24)))
	f.clearable = false
	B.data(f.edit)
	f.text_changed.connect(func(t: String) -> void: set_value.call(t))
	return f


func _number(p: Dictionary, title: String, help: String, value: float, set_value: Callable) -> Control:
	var lo := float(p.get("min", 0.0))
	var hi := float(p.get("max", maxf(lo + 1.0, value)))
	var step := 0.1 if hi - lo <= 20.0 else 1.0
	var s := SliderRow.new(title, lo, hi, step, clampf(value, lo, hi), help)
	s.format = func(v: float) -> String: return String.num(snappedf(v, step))
	s.value_label.text = s.format.call(s.slider.value)
	s.value_changed.connect(func(v: float) -> void:
		var n := snappedf(v, step)
		set_value.call(int(n) if step >= 1.0 else n))
	return s


func _int(p: Dictionary, title: String, help: String, value: int, set_value: Callable) -> Control:
	var st := Stepper.make(int(p.get("min", 0)), int(p.get("max", 99)), value, title)
	st.value_changed.connect(func(v: int) -> void: set_value.call(v))
	return _labelled(title, help, st)


func _colour(title: String, value: String, set_value: Callable) -> Control:
	var row := B.wrap_row(&"Snug")
	var shown := PRESETS.duplicate()
	if not value.to_lower() in shown:
		shown.push_front(value.to_lower())
	for hex: String in shown:
		var sw := ColourSwatch.make(Color.html(hex) if Color.html_is_valid(hex) else Ui.color(&"surface"), SWATCH_DP, hex)
		sw.selected = hex == value.to_lower()
		sw.pressed.connect(func() -> void: set_value.call(hex))
		row.add_child(sw)
	return B.vbox(&"Tight", [Text.body(title), row])


func _choice(title: String, help: String, choices: Array, value: String, set_value: Callable) -> Control:
	var short := choices.size() <= SEGMENTS_MAX
	for ch: Variant in choices:
		short = short and String(ch).length() <= SEGMENT_CHARS
	if not short:
		var items: Array = []
		for ch: Variant in choices:
			items.append({id = StringName(String(ch)), text = tr(String(ch).capitalize()), checked = String(ch) == value})
		return _menu_button(title, help, tr(String(value).capitalize()), items, set_value)
	var labels: Array = choices.map(func(ch: Variant) -> String: return tr(String(ch).capitalize()))
	var seg := SegmentedControl.make(labels, maxi(choices.find(value), 0))
	seg.selected.connect(func(i: int) -> void: set_value.call(String(choices[i])))
	return _labelled(title, help, seg, true)


## Looks, sounds, spawn points and other pieces: a menu of what there is.
func _pick(p: Dictionary, title: String, help: String, value: String, set_value: Callable) -> Control:
	var items: Array = []
	var shown := value
	for opt: Dictionary in model.piece_tool.choices(p):
		items.append({id = StringName(opt.id), text = opt.text, checked = opt.id == value, data = opt.get("data", false)})
		if opt.id == value:
			shown = opt.text
	if value == "":
		shown = tr("Choose…")
	if items.is_empty():
		help = tr("Add one first: there is nothing to pick yet.")
	return _menu_button(title, help, shown, items, set_value)


func _menu_button(title: String, help: String, shown: String, items: Array, set_value: Callable) -> Control:
	var b := B.button(shown, &"OutlineButton")
	B.data(b)
	b.icon = Ui.icon(&"chevron-down", 18)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.disabled = items.is_empty()
	b.pressed.connect(func() -> void:
		var menu := Menu.make(items, title)
		menu.picked.connect(func(id: StringName) -> void: set_value.call(String(id)))
		menu.open_at(b))
	return _labelled(title, help, b, true)


## A place: where it is, Set by tapping, and None when it may have none.
func _point(p: Dictionary, title: String, help: String, value: Variant, set_value: Callable) -> Control:
	var where := B.data(Text.muted(point_text(value))) as Label
	var key := String(p.name)
	var tap := B.button(tr("Set by tapping"), &"TextButton", func() -> void: model.piece_tool.pick_point(key, -1))
	tap.icon = Ui.icon(&"map-pin", 18)
	var row := B.hbox(&"", [B.expand(where), tap])
	if p.get("default") == null:
		row.add_child(B.button(tr("None"), &"TextButton", func() -> void: set_value.call(null)))
	return _labelled(title, help, row, true)


## "3.5, 0, -2 m", or "None".
static func point_text(v: Variant) -> String:
	if not v is Array or (v as Array).size() < 3:
		return TranslationServer.translate("None")
	return TranslationServer.translate("%s, %s, %s m") % [String.num(snappedf(float(v[0]), 0.01)),
		String.num(snappedf(float(v[1]), 0.01)), String.num(snappedf(float(v[2]), 0.01))]


## Title (and help) over or beside a control.
func _labelled(title: String, help: String, c: Control, under := false) -> Control:
	var head := Text.body(title)
	var box: Control
	if under:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box = B.vbox(&"Tight", [head, c])
	else:
		box = B.hbox(&"", [B.expand(head), c])
	if help == "":
		return box
	return B.vbox(&"Tight", [box, Text.wrapped(help, &"CaptionLabel")])
