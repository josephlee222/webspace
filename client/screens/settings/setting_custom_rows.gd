class_name SettingCustomRows
extends RefCounted
## The settings rows that are not a plain schema row (SettingsSchema
## Kind.CUSTOM): key remapping, saved identities, downloads, history,
## the version, licences and the kit gallery. Each builder adds its rows
## to `box` and keeps the parts that refresh() updates on the screen.


## Every builder (SettingsSchema `custom` values).
const NAMES: Array[StringName] = [&"remap", &"identities", &"identity_lists", &"cache", &"history", &"version", &"licences", &"gallery"]


static func has(custom: StringName) -> bool:
	return custom in NAMES


static func build(custom: StringName, screen: SettingsScreen, box: VBoxContainer) -> void:
	match custom:
		&"remap":
			_remap(screen, box)
		&"identities":
			_identities(screen, box)
		&"identity_lists":
			box.add_child(screen.identity_card.lists)
		&"cache":
			_cache(screen, box)
		&"history":
			_history(screen, box)
		&"version":
			_version(screen, box)
		&"licences":
			_licences(screen, box)
		&"gallery":
			_gallery(screen, box)


## On a touch phone where no keyboard or gamepad has been used, the
## bindings wait behind one row (most phones have neither).
static func _remap(screen: SettingsScreen, box: VBoxContainer) -> void:
	screen.remap = RemapList.new(Settings.path)
	box.add_child(screen.remap)
	if InputMode.current != InputMode.Kind.TOUCH or InputMode.keys_or_pad_seen:
		return
	screen.remap.visible = false
	var row := B.named(ListRow.make("Keyboard and controller", "Change the keys and buttons", &"keyboard"), "ShowKeys") as ListRow
	row.add_chevron()
	row.pressed.connect(func() -> void:
		row.visible = false
		screen.remap.visible = true)
	box.add_child(row)


static func _identities(screen: SettingsScreen, box: VBoxContainer) -> void:
	screen.identity_card = IdentityCard.new(screen.model)
	box.add_child(screen.identity_card)


static func _cache(screen: SettingsScreen, box: VBoxContainer) -> void:
	screen.cache_row = B.named(ListRow.make("Downloaded spaces", "", &"download"), "Cache")
	screen.cache_row.clickable = false
	B.data(screen.cache_row.subtitle_label)  # a size, formatted (and translated) by Godot
	box.add_child(screen.cache_row)
	var clear := B.named(B.button("Clear", &"plain", Callable(), &"accent", "Clear downloaded spaces"), "ClearCache") as Button
	clear.pressed.connect(func() -> void:
		clear.disabled = true
		var started: bool = screen.model.clear_cache(func() -> void:
			clear.disabled = false
			Snackbar.say("Downloaded spaces cleared", "", Callable(), Snackbar.SHORT))
		if not started:
			clear.disabled = false)
	screen.cache_row.add_trailing(clear)
	box.add_child(Text.wrapped("Spaces download again when you visit them. The open space is kept.", &"caption"))


static func _history(screen: SettingsScreen, box: VBoxContainer) -> void:
	screen.history_row = B.named(ListRow.make("History", "", &"history"), "History")
	screen.history_row.clickable = false
	box.add_child(screen.history_row)
	screen.history_row.add_trailing(B.named(B.button("Clear", &"plain", screen.confirm_clear_history, &"danger", "Clear all history"),
		"ClearHistory"))


static func _version(screen: SettingsScreen, box: VBoxContainer) -> void:
	box.add_child(Text.muted(screen.model.version_text()))


static func _licences(screen: SettingsScreen, box: VBoxContainer) -> void:
	var lic := B.named(ListRow.make("Licences", "Open-source software in this app", &"file-text"), "Licences") as ListRow
	lic.add_chevron()
	lic.pressed.connect(screen.open_licences)
	box.add_child(lic)


static func _gallery(screen: SettingsScreen, box: VBoxContainer) -> void:
	if not OS.is_debug_build():
		return
	var kit := B.named(ListRow.make("UI kit gallery", "Every control in every state (debug builds)", &"layout-grid"), "Gallery") as ListRow
	kit.add_chevron()
	kit.pressed.connect(screen.open_gallery)
	box.add_child(kit)
