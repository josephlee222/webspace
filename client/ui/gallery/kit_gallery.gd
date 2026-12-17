class_name KitGallery
extends ScrollContainer
## Every kit control in its states (UI kit 2, K3), one section per family.
## Debug builds open it from Settings > About; CI renders it at phone and
## desktop sizes, UI size 0.8 and 1.5 and every theme (ui/gallery/
## gallery.tscn, `build.py gallery`) and runs UiAudit on each. A new kit
## control gets a section here.

## Section titles, in order (tests check each is present).
const SECTIONS := [
	"Text", "Buttons", "Icon and round buttons", "Segments and tabs", "Fields", "Rows", "Lists",
	"Cards", "Feedback", "People and badges", "Overlays",
]

var column: VBoxContainer
## The section boxes by title.
var sections := {}


func _init() -> void:
	name = "Gallery"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	follow_focus = true
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column = VBoxContainer.new()
	column.name = "Column"
	column.theme_type_variation = &"WideVBox"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(column)
	_text()
	_buttons()
	_icon_buttons()
	_segments()
	_fields()
	_rows()
	_lists()
	_cards()
	_feedback()
	_people()
	_overlays()


func _section(title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = title.to_pascal_case()
	box.theme_type_variation = &"LooseVBox"
	column.add_child(box)
	box.add_child(Text.heading(title))
	sections[title] = box
	return box


func _flow(parent: Control) -> HFlowContainer:
	var f := HFlowContainer.new()
	f.theme_type_variation = &"SnugHFlow"
	parent.add_child(f)
	return f


func _text() -> void:
	var s := _section("Text")
	s.add_child(Text.title("Title"))
	s.add_child(Text.body("Body text"))
	s.add_child(Text.muted("Muted text"))
	s.add_child(Text.caption("Caption"))
	s.add_child(Text.danger("Danger text"))
	s.add_child(Text.mono("mono 0123"))
	s.add_child(Text.wrapped("Wrapped text runs onto more lines when the column is narrow, as on a phone held upright."))
	s.add_child(Text.line("One line that is cut with an ellipsis when it is too long for the space it has"))


func _buttons() -> void:
	var f := _flow(_section("Buttons"))
	for style: StringName in [&"", &"AccentButton", &"DangerButton", &"FlatButton", &"TextButton", &"ChipButton", &"DashedButton"]:
		var b := Button.new()
		b.text = String(style).trim_suffix("Button") if style != &"" else "Default"
		b.theme_type_variation = style
		b.custom_minimum_size = Vector2(Ui.dp(Ui.MIN_TOUCH), Ui.dp(Ui.MIN_TOUCH))
		f.add_child(b)
	var off := Button.new()
	off.text = "Disabled"
	off.disabled = true
	off.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	f.add_child(off)


func _icon_buttons() -> void:
	var f := _flow(_section("Icon and round buttons"))
	f.add_child(IconButton.make(&"house", "Home (Alt+Home)"))
	f.add_child(IconButton.make(&"settings", "Settings", Callable(), "Settings"))
	var filled := IconButton.make(&"plus", "Add")
	filled.style = &""
	f.add_child(filled)
	var accent := IconButton.make(&"send", "Send")
	accent.style = &"AccentButton"
	f.add_child(accent)
	var chat := RoundButton.make(&"message-circle", "Chat", 56.0)
	chat.badge = 3
	f.add_child(chat)
	f.add_child(RoundButton.make(&"chevrons-up", "Jump", 64.0))


func _segments() -> void:
	var s := _section("Segments and tabs")
	s.add_child(SegmentedControl.make(["Low", "Medium", "High"], 1))
	var icons := SegmentedControl.make([
		{text = "All", icon = &"history"}, {text = "Starred", icon = &"star"}, {icon = &"users", tip = "People"}])
	icons.set_badge(2, 4)
	s.add_child(icons)
	s.add_child(SegmentedRow.new("Graphics quality", ["Auto", "Low", "Medium", "High"], 0))
	var tabs := TabRow.make(["Chat", "People", "Places"])
	tabs.set_badge(0, 2)
	tabs.set_badge(1, 0, true)
	s.add_child(tabs)
	s.add_child(TabRow.make([{text = "History", icon = &"history"}, {text = "Bookmarks", icon = &"star"}], 1))
	# Browser tabs (U1): closable, capped width, long titles end in "…".
	var browser := TabRow.make(["Plaza", "A gallery with a very long name", "City"], 1)
	browser.closable = true
	browser.max_tab_dp = 180.0
	s.add_child(browser)


func _fields() -> void:
	var s := _section("Fields")
	var plain := TextField.new()
	plain.label_text = "Display name"
	plain.text = "Ada"
	plain.help_text = "Shown to people in the same space."
	s.add_child(plain)
	var search := TextField.new()
	search.label_text = "Search"
	search.placeholder = "Search history"
	search.leading_icon = &"search"
	s.add_child(search)
	var bad := TextField.new()
	bad.label_text = "Server"
	bad.text = "not a url"
	bad.error = "Enter an address like https://example.com"
	s.add_child(bad)
	var secret := TextField.new()
	secret.label_text = "Password"
	secret.text = "hunter2"
	secret.secret = true
	secret.set_action(&"chevron-right", "Join", func() -> void: pass)
	s.add_child(secret)
	# A bar field (U1): no label, a leading icon and a trailing action.
	var chat := TextField.new()
	chat.placeholder = "Say something"
	chat.set_action(&"send", "Send", func() -> void: pass, true)
	s.add_child(chat)


func _rows() -> void:
	var s := _section("Rows")
	s.add_child(ToggleRow.new("Vibration", true, "Short vibrations on taps and long presses."))
	s.add_child(ToggleRow.new("Show frame rate", false))
	var slider := SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8)
	slider.format = func(v: float) -> String: return "%d%%" % roundi(v * 100.0)
	slider.value_label.text = slider.format.call(slider.value)
	s.add_child(slider)


func _lists() -> void:
	var s := _section("Lists")
	var a := ListRow.make("Plaza", "webspace.cat2.link · 2 min ago", &"history")
	a.add_chevron()
	s.add_child(a)
	var b := ListRow.make("Space colours")
	b.add_switch(true)
	s.add_child(b)
	var c := ListRow.make("Downloaded spaces", "", &"hard-drive")
	c.add_value("48 MB")
	s.add_child(c)
	var d := ListRow.make("Gallery", "gallery.cat2.link · swiped open", &"history")
	d.add_swipe_action(&"star", "Bookmark", func() -> void: pass)
	d.add_swipe_action(&"trash-2", "Remove", func() -> void: pass, true)
	s.add_child(d)
	d.ready.connect(d.open_swipe)
	var e := ListRow.make("Not clickable", "A plain row of information")
	e.clickable = false
	s.add_child(e)


func _cards() -> void:
	var f := _flow(_section("Cards"))
	for t in ["Plaza", "City"]:
		var card := Card.new()
		card.custom_minimum_size = Vector2(Ui.dp(150), Ui.dp(96))
		var l := Text.body(t)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(l)
		f.add_child(card)
	var skel := Skeleton.new()
	skel.custom_minimum_size = Vector2(Ui.dp(150), Ui.dp(96))
	skel.radius_dp = UiTokens.RADIUS_LG
	f.add_child(skel)
	# Thumbnails (U1): a picture, loading, and the fallback icon.
	var pic := Thumbnail.make(Color("3a6ea5"))
	pic.custom_minimum_size = Vector2(Ui.dp(150), Ui.dp(96))
	pic.texture = _sample_picture()
	f.add_child(pic)
	var loading := Thumbnail.make(Color("4a7a52"))
	loading.custom_minimum_size = Vector2(Ui.dp(150), Ui.dp(96))
	loading.loading = true
	f.add_child(loading)
	var none := Thumbnail.make()
	none.custom_minimum_size = Vector2(Ui.dp(150), Ui.dp(96))
	f.add_child(none)


## A small gradient, standing in for a space's picture.
static func _sample_picture() -> Texture2D:
	var img := Image.create(64, 40, false, Image.FORMAT_RGB8)
	for y in 40:
		for x in 64:
			img.set_pixel(x, y, Color(0.25 + x / 128.0, 0.45, 0.6 + y / 100.0))
	return ImageTexture.create_from_image(img)


func _feedback() -> void:
	var s := _section("Feedback")
	s.add_child(Banner.make(Banner.Kind.INFO, "This space is 48 MB. Download on mobile data?", "Download", true))
	s.add_child(Banner.make(Banner.Kind.WARNING, "Connection lost · reconnecting in 3 s", "Retry now"))
	s.add_child(Banner.make(Banner.Kind.ERROR, "The space failed to load", "Retry"))
	var row := HBoxContainer.new()
	row.theme_type_variation = &"LooseHBox"
	s.add_child(row)
	row.add_child(Spinner.new())
	for v in [0.0, 0.62, 1.0]:
		var ring := ProgressRing.new()
		ring.size_dp = 40
		ring.value = v
		row.add_child(ring)
	# Linear progress (U1): part way, and indeterminate.
	var bar := LinearProgress.new()
	bar.value = 0.62
	s.add_child(bar)
	var busy := LinearProgress.new()
	busy.indeterminate = true
	s.add_child(busy)
	# Status chips (U1).
	var chips := _flow(s)
	chips.add_child(StatusChip.make("Not secure", &"lock-open", &"warn"))
	chips.add_child(StatusChip.make("Offline", &"", &"muted"))
	chips.add_child(StatusChip.make("Blocked", &"file-warning", &"danger"))
	chips.add_child(StatusChip.make("Another server", &"route", &"accent"))
	s.add_child(EmptyState.make(&"history", "No spaces yet", "Spaces you open show up here.", "Open the plaza"))


func _people() -> void:
	var s := _section("People and badges")
	for p: Array in [["Ada", "k1", false, true], ["Bo", "k2", true, false], ["", "k3", false, false]]:
		var chip := PersonChip.make(p[0], p[1])
		chip.muted = p[2]
		chip.speaking = p[3]
		s.add_child(chip)
	var f := _flow(s)
	for n in [1, 12, 120]:
		var b := Button.new()
		b.text = "Inbox"
		b.custom_minimum_size = Vector2(Ui.dp(96), Ui.dp(Ui.MIN_TOUCH))
		f.add_child(b)
		Badge.attach(b).count = n
	var dot := Button.new()
	dot.text = "Updates"
	dot.custom_minimum_size = Vector2(Ui.dp(96), Ui.dp(Ui.MIN_TOUCH))
	f.add_child(dot)
	Badge.attach(dot).dot = true


func _overlays() -> void:
	var f := _flow(_section("Overlays"))
	_overlay_button(f, "Dialog", func() -> void:
		Dialog.confirm("Clear all history?", "Recent spaces and their pictures are removed.", "Clear",
			Dialog.Style.DANGER).open())
	_overlay_button(f, "Menu", func() -> void:
		Menu.make([
			{id = &"open", text = "Open", icon = &"external-link"},
			{id = &"star", text = "Bookmark", icon = &"star"},
			{id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
		], "Plaza").open_at(f))
	_overlay_button(f, "Snackbar", func() -> void: Snackbar.say("Bookmark removed", "Undo", func() -> void: pass))
	_overlay_button(f, "Page", func() -> void:
		var body := VBoxContainer.new()
		body.add_child(Text.wrapped("A pushed page with a header and Back. Back, Esc and gamepad B pop it."))
		PageStack.shared().push("Pushed page", body))


func _overlay_button(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.name = text
	b.text = text
	b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	b.pressed.connect(action)
	parent.add_child(b)
	return b
