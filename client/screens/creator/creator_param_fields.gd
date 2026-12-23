class_name CreatorParamFields
extends RefCounted
## The piece inspector's controls (docs/pieces.md): one for each setting a
## piece template lists, picked by the param's type, so a new template needs no
## new screen code. Text, names and addresses are text fields; numbers sliders
## between the param's min and max; whole numbers steppers; yes/no a switch;
## colours a row of swatches; choices a segmented control or a menu (looks,
## sounds, spawn points, other pieces); a picture a grid of them with a button
## for a photo of the maker's own; a place is set by tapping the world.
## Lists (lines, places, questions) are CreatorListFields and If/Then lines
## CreatorStepsEditor.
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
## A slider over more than this moves in whole numbers.
const SLIDER_MAX_RANGE := 20.0
## Text that may be longer than this wraps in a box of a few lines.
const LONG_TEXT := 60
const NONE := &"_none"  # the menu id for leaving a setting out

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
		"avatar", "sound", "spawn", "piece", "team", "who", "counter":
			c = _pick(p, title, help, String(value), set_value)
		"picture":
			c = _picture(p, title, help, String(value), set_value)
		"point":
			c = _point(p, title, help, value, set_value)
		"points", "lines", "questions":
			c = lists.field(p, title, help, value, set_value)
		"steps":
			c = steps.field(p, title, value, set_value)
		_:
			c = Text.muted(title)
	c.name = "Param_" + String(p.name)
	return c


func _text(p: Dictionary, title: String, help: String, value: String, set_value: Callable) -> Control:
	var most := int(p.get("max_length", 40 if p.type == "text" else (256 if p.type == "address" else 24)))
	if p.type == "text" and most > LONG_TEXT:
		return _labelled(title, help, long_text(title, value, most, set_value), true)
	var f := TextField.new()
	f.label_text = title
	f.help_text = help
	f.text = value
	f.edit.max_length = most
	f.clearable = false
	B.data(f.edit)
	f.text_changed.connect(func(t: String) -> void: set_value.call(t))
	return f


## A box for text that is too long for one line of the panel (`prompt`: what
## it says while empty, and its name for a screen reader).
static func long_text(prompt: String, value: String, most: int, set_value: Callable, lines := 3) -> TextArea:
	var a := TextArea.make(prompt, most)
	a.lines = lines
	a.text = value
	a.text_changed.connect(func(t: String) -> void: set_value.call(t))
	return a


func _number(p: Dictionary, title: String, help: String, value: float, set_value: Callable) -> Control:
	var lo := float(p.get("min", 0.0))
	var hi := float(p.get("max", maxf(lo + 1.0, value)))
	if p.has("unit") and hi - lo > SLIDER_MAX_RANGE:
		return _int({min = maxi(ceili(lo), 1), max = hi}, title, help, roundi(value), set_value)  # 1 to 600 seconds: too fine for a slider
	var step := 0.1 if hi - lo <= SLIDER_MAX_RANGE else 1.0
	var s := SliderRow.new(title, lo, hi, step, clampf(value, lo, hi), help)
	s.format = func(v: float) -> String: return Text.number(v)
	s.value_changed.connect(func(v: float) -> void:
		var n := snappedf(v, step)
		set_value.call(int(n) if step >= 1.0 else n))
	return s


func _int(p: Dictionary, title: String, help: String, value: int, set_value: Callable) -> Control:
	var row := StepperRow.new(title, int(p.get("min", 0)), int(p.get("max", 99)), value, help)
	row.value_changed.connect(func(v: int) -> void: set_value.call(v))
	return row


func _colour(title: String, value: String, set_value: Callable) -> Control:
	var row := B.wrap_row(&"xs")
	var shown := PRESETS.duplicate()
	if not value.to_lower() in shown:
		shown.push_front(value.to_lower())
	for hex: String in shown:
		var sw := ColourSwatch.make(Color.html(hex) if Color.html_is_valid(hex) else Ui.color(&"surface"), SWATCH_DP, hex)
		sw.selected = hex == value.to_lower()
		sw.pressed.connect(func() -> void:
			for other: ColourSwatch in row.get_children():
				other.selected = other == sw
			set_value.call(hex))
		row.add_child(sw)
	return _labelled(title, "", row, true)


func _choice(title: String, help: String, choices: Array, value: String, set_value: Callable) -> Control:
	var game := model.tools.game
	# "team1" is one of the game's teams: by its name, and only those there are.
	var shown := choices.filter(func(ch: Variant) -> bool:
		return ch == value or not game.is_on() or CreatorPieces.team_number(ch) <= game.pieces.teams().size())
	var names: Array = shown.map(func(ch: Variant) -> String:
		return game.pieces.team_name(ch) if CreatorPieces.team_number(ch) > 0 else tr(String(ch).capitalize()))
	if shown.size() > SEGMENTS_MAX or names.any(func(n: String) -> bool: return n.length() > SEGMENT_CHARS):
		var items: Array = []
		for i in shown.size():
			items.append({id = StringName(String(shown[i])), text = names[i], checked = shown[i] == value, data = true})
		return _menu_button(title, help, names[maxi(shown.find(value), 0)], items, set_value)
	var seg := SegmentedControl.make(names, maxi(shown.find(value), 0))
	seg.selected.connect(func(i: int) -> void: set_value.call(String(shown[i])))
	return _labelled(title, help, seg, true)


## Looks, sounds, spawn points, other pieces, teams and counters: a menu of
## what there is. One that may be left out has a choice for that first
## (`none`: what happens then, "Their start").
func _pick(p: Dictionary, title: String, help: String, value: String, set_value: Callable) -> Control:
	var items: Array = []
	var shown := CreatorPieces.pretty(value)
	for opt: Dictionary in model.tools.piece_tool.choices(p):
		items.append({id = StringName(opt.id), text = opt.text, checked = opt.id == value, data = opt.get("data", false)})
		if opt.id == value:
			shown = opt.text
	if value == "":
		shown = tr("Choose…")
	if items.is_empty():
		help = tr("Add one first: there is nothing to pick yet.")
	elif p.get("optional", false):
		var none := tr(String(p.get("none", "None")))
		items.push_front({id = NONE, text = none, checked = value == "", data = true})
		shown = none if value == "" else shown
	return _menu_button(title, help, shown, items, set_value)


func _menu_button(title: String, help: String, shown: String, items: Array, set_value: Callable) -> Control:
	var b := CreatorStepsEditor.menu_button(shown)
	b.disabled = items.is_empty()
	b.pressed.connect(func() -> void:
		var menu := Menu.make(items, title)
		menu.picked.connect(func(id: StringName) -> void:
			for item: Dictionary in items:
				item.checked = item.id == id
				if item.checked:
					b.text = item.text
			set_value.call("" if id == NONE else String(id)))
		menu.open_at(b))
	return _labelled(title, help, b, true)


## The maker's own photos, then the built-in pictures, and a way to add a photo.
func _picture(p: Dictionary, title: String, help: String, value: String, set_value: Callable) -> Control:
	var photos := model.tools.photos
	var grid := TileGrid.new()
	for file in photos.own():
		grid.add_tile(Tile.picture_only(StringName(file), tr("Your photo"), photos.texture(file)))
	for name: String in CreatorPhotos.BUILTINS:
		var file := CreatorPhotos.BUILTIN + name
		grid.add_tile(Tile.picture_only(StringName(file), tr(CreatorPhotos.BUILTINS[name]), photos.texture(file)))
	grid.selected_id = StringName(value)
	grid.chosen.connect(func(id: StringName) -> void: set_value.call(String(id)))
	var arrived := func(file: String) -> void:
		if grid.tile(StringName(file)):
			grid.tile(StringName(file)).set_picture(photos.texture(file))
	photos.loaded.connect(arrived)
	grid.tree_exiting.connect(photos.loaded.disconnect.bind(arrived), CONNECT_ONE_SHOT)
	var key := String(p.name)
	var add := B.named(B.button(tr("Choose a photo"), &"tonal", func() -> void: _choose_photo(grid, key), &"accent"), "Photo") as Button
	B.icon(add, &"image", 20)
	add.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add.disabled = photos.busy
	return _labelled(title, help, B.vbox(&"", [add, grid]), true)


func _choose_photo(grid: TileGrid, key: String) -> void:
	var add := grid.get_parent().get_node(^"Photo") as Button
	add.disabled = true
	add.text = tr("Adding the photo…")
	await model.tools.piece_tool.choose_photo(key, model.tools.photos)
	rebuild.call()  # its tile, and the button as it was
	model.notify_changed()


## A place: where it is, Set by tapping, and None when it may have none.
func _point(p: Dictionary, title: String, help: String, value: Variant, set_value: Callable) -> Control:
	var where := B.data(Text.muted(point_text(value))) as Label
	var key := String(p.name)
	var tap := B.button(tr("Set by tapping"), &"plain", func() -> void: model.tools.piece_tool.pick_point(key, -1), &"accent")
	B.icon(tap, &"map-pin", 18)
	var row := B.wrap_row(&"", [B.expand(where), tap])
	if p.get("default") == null:
		row.add_child(B.button(tr("None"), &"plain", func() -> void: set_value.call(null), &"accent"))
	return _labelled(title, help, row, true)


## "3.5, 0, -2 m", or "None".
static func point_text(v: Variant) -> String:
	if not v is Array or (v as Array).size() < 3:
		return TranslationServer.translate("None")
	return TranslationServer.translate("%s, %s, %s m") % [Text.number(v[0]),
		Text.number(v[1]), Text.number(v[2])]


## Title (and help) over or beside a control.
func _labelled(title: String, help: String, c: Control, under := false) -> Control:
	if under:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return FieldRow.make(title, help, c, FieldRow.Place.BELOW if under else FieldRow.Place.BESIDE)