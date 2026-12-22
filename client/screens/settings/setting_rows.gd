class_name SettingRows
extends RefCounted
## Builds the kit row for a SettingsSchema entry: ToggleRow, SegmentedRow,
## SliderRow or TextField, wired to save through the model. Returns the row and
## the control tests reach (the row, or a text field's LineEdit).

## The Import tile's icon, as the kit's add tile draws its own (dp).
const IMPORT_ICON_DP := 20.0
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
		"volume":  # Settings > Sound: 0 is off
			return "Off" if v <= 0.0 else FORMATS.percent % roundi(v * 100.0)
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


## Avatars as a grid of portraits, then the ones the person imported and an
## Import tile. With an imported avatar chosen, a row below opens its page
## (name, budget, Delete).
static func _avatars(e: Dictionary, model: SettingsModel) -> Dictionary:
	var grid := B.named(TileGrid.new(), "AvatarGrid") as TileGrid
	grid.selected_id = StringName(model.value(e.key))
	for a: Dictionary in model.avatars():
		grid.add_tile(Tile.make(a.id, a.name, "Imported" if a.imported else "", a.portrait))
	var add := grid.add_add_tile("Import", "Use your own avatar: a VRM file or a rigged .glb model")
	B.icon(add, &"upload", IMPORT_ICON_DP)
	grid.add_pressed.connect(model.import_avatar)
	var about := B.named(ListRow.make("About this avatar", "Name, size and Delete", &"user"), "AboutAvatar") as ListRow
	about.add_chevron()
	about.pressed.connect(func() -> void: model.open_avatar(String(grid.selected_id)))
	about.visible = AvatarLibrary.is_custom(String(grid.selected_id))
	grid.chosen.connect(func(id: StringName) -> void:
		about.visible = AvatarLibrary.is_custom(String(id))
		model.save(e.key, String(id)))
	var row := B.vbox(&"xs", [Text.body(e.label), grid, about])
	_named(row, e)
	return {row = row, control = grid}


static func _choice(e: Dictionary, model: SettingsModel) -> Dictionary:
	if e.get("options") == &"avatars":
		return _avatars(e, model)
	var c: Array = model.choices(e)
	var values: Array = c[0]
	var row := SegmentedRow.new(e.label, c[1], maxi(values.find(model.value(e.key)), 0), e.get("help", ""))
	_named(row, e)
	if c[2]:
		B.data(row.control)
	row.selected.connect(func(i: int) -> void: model.save(e.key, values[i]))
	return {row = row, control = row}


static func _slider(e: Dictionary, model: SettingsModel) -> Dictionary:
	var row := SliderRow.new(e.label, e.min, e.max, e.step, model.value(e.key), e.get("help", ""))
	_named(row, e)
	row.format = format.bind(e)
	if e.has("value_width"):
		B.width(row.value_label, e.value_width)
	if e.get("save_on_release", false):
		row.slider.drag_ended.connect(func(_c: bool) -> void: model.save(e.key, row.value))
		row.slider.value_changed.connect(func(v: float) -> void:
			# Keys and gamepads (focus) save each step; a drag saves on release.
			if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and (UiStack.keyboard_nav or not row.slider.has_focus()):
				model.save(e.key, v))
	else:
		row.value_changed.connect(func(v: float) -> void: model.save(e.key, v))
	Bind.on(row, Settings.changed, func(key: String, v: Variant) -> void:
		if key == e.key:
			row.value = float(v))  # changed elsewhere; no signal when it's the same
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
