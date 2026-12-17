class_name SettingRows
extends RefCounted
## Builds the kit row for a SettingsSchema entry (UI structure plan, S2):
## ToggleRow, SegmentedRow, SliderRow or TextField, wired to save through
## the model. Returns the row and the control tests reach (the row, or a
## text field's LineEdit).

const FORMATS := {
	"times": "%.2fx",
	"percent": "%d%%",
}


## {row: Control, control: Control}
static func build(e: Dictionary, model: SettingsModel) -> Dictionary:
	match e.kind:
		SettingsSchema.Kind.TOGGLE:
			return _toggle(e, model)
		SettingsSchema.Kind.CHOICE:
			return _choice(e, model)
		SettingsSchema.Kind.SLIDER:
			return _slider(e, model)
		SettingsSchema.Kind.TEXT:
			return _text(e, model)
	return {}


## The value as the row shows it (bound per entry: format.bind(e)).
static func format(v: float, e: Dictionary) -> String:
	match e.get("format", ""):
		"percent":
			return FORMATS.percent % roundi(v * 100.0)
		"seconds":
			return "Instant" if v <= 0.0 else "%.1f s" % v
		"times":
			return FORMATS.times % v
	return "%.2f" % v


static func _named(c: Control, e: Dictionary) -> void:
	if e.has("name"):
		c.name = e.name


static func _toggle(e: Dictionary, model: SettingsModel) -> Dictionary:
	var row := ToggleRow.new(e.label, model.value(e.key), e.get("help", ""))
	_named(row, e)
	row.toggled.connect(func(on: bool) -> void: model.save(e.key, on))
	return {row = row, control = row}


## Avatars as a grid of portraits (v0.2 M7.22, review M7). The Import
## tile joins in M9 (importable avatars).
static func _avatars(e: Dictionary, model: SettingsModel) -> Dictionary:
	var grid := B.named(TileGrid.new(), "AvatarGrid") as TileGrid
	grid.selected_id = StringName(model.value(e.key))
	for a: Dictionary in model.avatars():
		grid.add_tile(Tile.make(a.id, a.name, "", a.portrait))
	grid.chosen.connect(func(id: StringName) -> void: model.save(e.key, String(id)))
	var row := B.vbox(&"Snug", [Text.body(e.label), grid])
	_named(row, e)
	return {row = row, control = grid}


static func _choice(e: Dictionary, model: SettingsModel) -> Dictionary:
	if e.get("options") == &"avatars":
		return _avatars(e, model)
	var c: Array = model.choices(e)
	var values: Array = c[0]
	var row := SegmentedRow.new(e.label, c[1], maxi(values.find(model.value(e.key)), 0))
	_named(row, e)
	if c[2]:
		B.data(row.control)
	row.selected.connect(func(i: int) -> void: model.save(e.key, values[i]))
	return {row = row, control = row}


static func _slider(e: Dictionary, model: SettingsModel) -> Dictionary:
	var row := SliderRow.new(e.label, e.min, e.max, e.step, model.value(e.key))
	_named(row, e)
	row.format = format.bind(e)
	if e.has("value_width"):
		row.value_label.custom_minimum_size.x = Ui.dp(e.value_width)
	row.value_label.text = row.format.call(row.value)
	if e.get("save_on_release", false):
		row.slider.drag_ended.connect(func(_c: bool) -> void: model.save(e.key, row.value))
		row.slider.value_changed.connect(func(v: float) -> void:
			# Keys and gamepads (focus) save each step; a drag saves on release.
			if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and (UiStack.keyboard_nav or not row.slider.has_focus()):
				model.save(e.key, v))
	else:
		row.value_changed.connect(func(v: float) -> void: model.save(e.key, v))
	return {row = row, control = row}


static func _text(e: Dictionary, model: SettingsModel) -> Dictionary:
	var field := TextField.new()
	_named(field, e)
	field.label_text = e.label
	field.help_text = e.get("help", "")
	if e.has("placeholder"):
		field.placeholder = e.placeholder
	if e.get("keyboard", "") == "url":
		field.keyboard = LineEdit.KEYBOARD_TYPE_URL
	field.text = model.value(e.key)
	var edit := field.edit
	if e.has("max_length"):
		edit.max_length = e.max_length
	var save := func(_t := "") -> void:
		var v := edit.text.strip_edges()
		if v == "" and e.get("fallback_to_default", false):
			v = model.default_of(e.key)
			edit.text = v
		model.save(e.key, v)
	edit.text_submitted.connect(save)
	edit.focus_exited.connect(save)
	return {row = field, control = edit}
