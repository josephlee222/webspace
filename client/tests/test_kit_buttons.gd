extends GutTest
## Buttons by look and tone: every look in every tone and scheme reads, views
## name a look (never a variation), and a selected IconButton is the accent
## with a pressed state the owner controls.

const SCHEMES := [UiTokens.Scheme.DARK, UiTokens.Scheme.LIGHT, UiTokens.Scheme.HIGH_CONTRAST]


func test_every_look_and_tone_is_a_variation_in_every_scheme() -> void:
	for scheme: UiTokens.Scheme in SCHEMES:
		var theme := ThemeBuilder.for_scheme(scheme)
		for look: StringName in UiTokens.BUTTON_LOOKS:
			for tone: StringName in UiTokens.BUTTON_TONES:
				var type := UiTokens.button_type(look, tone)
				if type == &"":
					continue
				assert_eq(theme.get_type_variation_base(type), &"Button", "%s in scheme %d" % [type, scheme])
				assert_true(theme.has_stylebox(&"pressed", type), "%s has a pressed look" % type)
		for shape: StringName in UiTokens.BUTTON_SHAPES:
			assert_eq(theme.get_type_variation_base(UiTokens.button_type(shape)), &"Button", String(shape))


func test_names_of_looks() -> void:
	assert_eq(UiTokens.button_type(&"filled"), &"", "filled neutral is the Button itself")
	assert_eq(UiTokens.button_type(&"filled", &"accent"), &"FilledAccentButton")
	assert_eq(UiTokens.button_type(&"plain", &"danger"), &"PlainDangerButton")
	assert_eq(UiTokens.button_type(&"round_chip", &"accent"), &"RoundChipButton", "shapes have no tone")


## Text on every look reads at 4.5:1: on its own fill, or on the surface
## for the clear looks (outline, plain).
func test_every_look_reads_in_every_scheme() -> void:
	for scheme: UiTokens.Scheme in SCHEMES:
		var theme := ThemeBuilder.for_scheme(scheme)
		var surface := UiTokens.palette(scheme).surface as Color
		for look: StringName in UiTokens.BUTTON_LOOKS:
			for tone: StringName in UiTokens.BUTTON_TONES:
				var type := UiTokens.button_type(look, tone)
				var t := type if type != &"" else &"Button"
				var font := theme.get_color(&"font_color", t)
				var box := theme.get_stylebox(&"normal", t) as StyleBoxFlat
				var under := surface
				if box and box.bg_color.a > 0.99:
					under = box.bg_color
				var ratio := UiTokens.contrast(font, under)
				assert_gte(ratio, 4.5, "%s %s in scheme %d: %.2f" % [look, tone, scheme, ratio])


func test_b_button_and_look_of() -> void:
	var b := B.button("Remove", &"tonal", Callable(), &"danger")
	assert_eq(b.theme_type_variation, &"TonalDangerButton")
	B.look_of(b, &"outline")
	assert_eq(b.theme_type_variation, &"OutlineNeutralButton")
	var icon := IconButton.make(&"trash-2", "Remove")
	B.look_of(icon, &"filled", &"danger")
	assert_eq([icon.look, icon.tone], [&"filled", &"danger"], "an IconButton keeps its look for when it is unselected")
	b.free()
	icon.free()


func test_selected_is_the_accent_and_a_pressed_state() -> void:
	var b: IconButton = add_child_autofree(IconButton.make(&"box", "Place"))
	assert_eq(b.theme_type_variation, &"PlainNeutralButton", "plain by default")
	b.selected = true
	assert_eq(b.theme_type_variation, &"FilledAccentButton")
	assert_true(b.toggle_mode and b.button_pressed, "screen readers hear it is pressed")
	b.selected_look = &"tonal"
	assert_eq(b.theme_type_variation, &"TonalAccentButton", "on, but not a tool")
	b.selected = false
	assert_eq(b.theme_type_variation, &"PlainNeutralButton")
	assert_false(b.button_pressed)


func test_a_press_only_asks() -> void:
	var b: IconButton = add_child_autofree(IconButton.make(&"box", "Place"))
	b.selected = false
	watch_signals(b)
	b.button_pressed = true  # what a tap does in toggle mode
	assert_signal_emitted(b, "toggled")
	assert_false(b.button_pressed, "the owner decides: still not selected")
	b.selected = true
	b.button_pressed = false
	assert_true(b.button_pressed, "and still selected")


func test_views_name_looks_not_variations() -> void:
	var re := RegEx.create_from_string(UiLint.RULES["raw_button_variation"])
	assert_not_null(re.search('b.theme_type_variation = &"BigRedButton"'))
	assert_null(re.search('B.button("Go", &"plain", go, &"danger")'))
	assert_eq(UiLint.problems(), PackedStringArray(), "no view names a button variation")


## A button kept the touch height of the UI size it was made at (the start
## page's Open was 40 dp after a change to 0.8).
func test_a_button_keeps_its_touch_height_when_the_ui_size_changes() -> void:
	var was := Ui.ui_scale
	var b: Button = add_child_autofree(B.button("Open", &"filled"))
	Ui.set_ui_scale(1.5)
	assert_almost_eq(b.custom_minimum_size.y, Ui.dp(UiTokens.MIN_TOUCH), 0.01)
	Ui.set_ui_scale(was)
	assert_almost_eq(b.custom_minimum_size.y, Ui.dp(UiTokens.MIN_TOUCH), 0.01)


## The editor's Walk here and Publish had no name on phones, where their
## words are hidden.
func test_hidden_words_stay_the_name() -> void:
	var b: IconButton = add_child_autofree(IconButton.make(&"upload", "Publish (Ctrl+P)", Callable(), "Publish"))
	assert_eq(b.text, "Publish")
	assert_eq(b.icon_alignment, HORIZONTAL_ALIGNMENT_LEFT, "beside the words")
	b.label_shown = false
	assert_eq(b.text, "")
	assert_eq(b.accessibility_name, "Publish")
	assert_eq(b.icon_alignment, HORIZONTAL_ALIGNMENT_CENTER, "an icon alone is centred")
	b.label_shown = true
	assert_eq(b.text, "Publish")
	assert_eq(b.accessibility_name, "", "the words are the name again")


func test_an_icon_no_longer_over_its_words_is_centred() -> void:
	var b: IconButton = add_child_autofree(IconButton.make(&"box", "Blocks", Callable(), "Blocks"))
	b.stacked = true
	assert_eq(b.vertical_icon_alignment, VERTICAL_ALIGNMENT_TOP)
	b.stacked = false
	assert_eq(b.vertical_icon_alignment, VERTICAL_ALIGNMENT_CENTER)
