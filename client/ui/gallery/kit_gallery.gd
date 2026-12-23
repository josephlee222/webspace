class_name KitGallery
extends ScrollContainer
## Every kit control in its states (UI kit 2), one section per family. Debug
## builds open it from Settings > About; CI renders it at phone and desktop
## sizes, UI size 0.8 and 1.5 and every theme (ui/gallery/ gallery.tscn,
## `build.py gallery`) and runs UiAudit on each. A new kit control gets a
## section here.

## Section titles, in order (tests check each is present).
const SECTIONS := [
	"Text", "Buttons", "Icon and round buttons", "Tools", "Segments and tabs", "Fields", "Rows", "Lists",
	"Cards", "Feedback", "People and badges", "Overlays", "Keys and world chips", "Tiles and sections",
	"Tables", "Quiz and Markdown",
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
	B.spacing(column, &"3xl")
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(column)
	_text()
	_buttons()
	_icon_buttons()
	_tools()
	_segments()
	_fields()
	_rows()
	_lists()
	_cards()
	_feedback()
	_people()
	_overlays()
	_keys()
	_tiles()
	_tables()
	_quiz()
	_layout()


func _section(title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = title.to_pascal_case()
	B.spacing(box, &"lg")
	column.add_child(box)
	box.add_child(Text.heading(title))
	sections[title] = box
	return box


func _flow(parent: Control) -> HFlowContainer:
	var f := HFlowContainer.new()
	B.spacing(f, &"xs")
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
	for look: StringName in UiTokens.BUTTON_LOOKS:
		for tone: StringName in UiTokens.BUTTON_TONES:
			f.add_child(B.button("%s %s" % [look.capitalize(), tone], look, Callable(), tone))
	for shape: StringName in UiTokens.BUTTON_SHAPES:
		f.add_child(B.button(shape.capitalize(), shape))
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
	filled.set_look(&"filled")
	f.add_child(filled)
	var accent := IconButton.make(&"send", "Send")
	accent.set_look(&"filled", &"accent")
	f.add_child(accent)
	var chat := RoundButton.make(&"message-circle", "Chat", 56.0)
	chat.badge = 3
	f.add_child(chat)
	f.add_child(RoundButton.make(&"chevrons-up", "Jump", 64.0))
	f.add_child(RoundButton.pill(&"pointer", "Interact", 56.0, Callable(), "Switch the fountain"))


## ToolGroup: a rail (names under, Place in use, Mirror on) and a tool
## bar with the shapes folded into one button, as on a phone.
func _tools() -> void:
	var s := _section("Tools")
	var bar := PaletteBar.make(4, 36.0)  # four and More fit a phone at UI size 1.5
	bar.set_colours(_palette())
	s.add_child(bar)
	for folded: bool in [false, true]:
		var g := ToolGroup.make(not folded, ToolGroup.Labels.BESIDE if folded else ToolGroup.Labels.UNDER)
		g.add_section(&"shape", ToolGroup.Kind.PICK_ONE, [
			{id = &"place", icon = &"box", text = "Place"}, {id = &"line", icon = &"minus", text = "Line"},
			{id = &"fill", icon = &"paint-bucket", text = "Fill"}], "Shape")
		g.add_section(&"edit", ToolGroup.Kind.TOGGLES, [
			{id = &"mirror", icon = &"flip-horizontal-2", text = "Mirror", icon_only = folded},
			{id = &"pick", icon = &"pipette", text = "Pick", icon_only = folded}])
		g.pick(&"place")
		g.set_on(&"mirror", true)
		g.folded = folded
		s.add_child(B.align(g, &"start"))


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
	# Browser tabs: closable, capped width, long titles end in "…".
	var browser := TabRow.make(["Plaza", "A gallery with a very long name", "City"], 1)
	browser.closable = true
	browser.max_tab_dp = 180.0
	browser.set_tab_lead(0, &"dot", Color("3a6ea5"))
	browser.set_tab_lead(2, &"loading")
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
	# A few lines, near their limit.
	var note := TextArea.make("Say what you would make", 60)
	note.text = "Can I make a snow version for our club?  We meet on Fridays."
	s.add_child(note)
	# A bar field: no label, a leading icon and a trailing action.
	var chat := TextField.new()
	chat.placeholder = "Say something"
	chat.set_action(&"send", "Send", func() -> void: pass, true)
	s.add_child(chat)
	# Read only (v0.2): selectable and copyable, no clear button.
	var address := TextField.new()
	address.label_text = "Address"
	address.text = "https://webspace.cat2.link/plaza"
	address.read_only = true
	s.add_child(address)


func _rows() -> void:
	var s := _section("Rows")
	s.add_child(ToggleRow.new("Vibration", true, "Short vibrations on taps and long presses."))
	s.add_child(ToggleRow.new("Show frame rate", false))
	var slider := SliderRow.new("Render scale", 0.5, 1.0, 0.05, 0.8)
	slider.format = func(v: float) -> String: return "%d%%" % roundi(v * 100.0)
	s.add_child(slider)
	s.add_child(CheckRow.make("Triangles", "23 400 of 32 000", true))
	s.add_child(CheckRow.make("Size", "41 MB of 32 MB", false))
	var stars := RatingStars.make(4, "Rate this build")  # five 48 dp stars are wider than a phone at UI size 1.5
	stars.value = 3
	s.add_child(stars)
	s.add_child(SegmentedRow.new("Chat over the world", ["All", "Mentions", "Off"], 0))
	s.add_child(StepperRow.new("Seeds to buy", 1, 9, 3, "Five coins each"))
	s.add_child(RadioList.make(["Most points when the time is up", "First to a score", "Last one standing"], 0))
	s.add_child(TonePill.make("Only one team is in the zone", &"warn"))
	s.add_child(TonePill.make("Give that team 1 point", &"good"))
	var grid := B.wrap_row(&"xs", [ColourSwatch.make(Color("#e05a4f"), 48.0, "Red"),
		ColourSwatch.make(Color("#4f8fe0"), 48.0, "Blue")])
	s.add_child(FieldRow.make("Colour", "Any control under its words", grid, FieldRow.Place.BELOW))


func _lists() -> void:
	var s := _section("Lists")
	# A short scroll with more below: the fade says so (ScrollFade).
	var more := B.vbox(&"none")
	for t: String in ["Plaza", "Gallery", "Neon City", "Farm", "Build Yard"]:
		more.add_child(ListRow.make(t, "", &"history"))
	var scroll := B.scroll(more)
	scroll.custom_minimum_size.y = Ui.dp(120)
	ScrollFade.attach(scroll, &"bg")
	s.add_child(scroll)
	# Suggestions under a field, in the layout (inline).
	var field := TextField.new()
	field.placeholder = "Type to see suggestions"
	var hints := SuggestList.new()
	hints.inline = true
	s.add_child(field)
	s.add_child(hints)
	hints.attach(field.edit, func(text: String, _limit: int) -> Array:
		return [{text = "Plaza", detail = "webspace.cat2.link", icon = &"history", value = text}])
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
	# Thumbnails: a picture, loading, and the fallback icon.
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
	for pair: Array in [[&"trophy", &"accent"], [&"star", &"warn"], [&"circle-check", &"good"]]:
		f.add_child(IconImage.of(pair[0], 32.0, pair[1]))
	var model := ModelPreview.new()
	var cube := MeshInstance3D.new()
	cube.mesh = BoxMesh.new()
	model.show_node(cube)
	model.custom_minimum_size = Vector2.ONE * Ui.dp(150)
	f.add_child(model)
	# PictureCards: a picture, and the initial cover.
	var plaza := PictureCard.make("Plaza", "webspace.cat2.link", "2 h ago", Color("3a6ea5"))
	plaza.picture.texture = _sample_picture()
	var city := PictureCard.make("Neon City", "", "22 here", Color("8a5cc7"))
	city.meta_tone = &"good"
	for c: PictureCard in [plaza, city]:
		c.hero = false
		c.custom_minimum_size.x = Ui.dp(160)
		f.add_child(c)


## Twelve colours, standing in for a build palette.
static func _palette() -> PackedColorArray:
	var out := PackedColorArray()
	for i in 12:
		out.append(Color.from_hsv(i / 12.0, 0.55, 0.85))
	return out


## A small gradient, standing in for a space's picture.
static func _sample_picture() -> Texture2D:
	var img := Image.create(64, 40, false, Image.FORMAT_RGB8)
	for y in 40:
		for x in 64:
			img.set_pixel(x, y, Color(0.25 + x / 128.0, 0.45, 0.6 + y / 100.0))
	return ImageTexture.create_from_image(img)


func _feedback() -> void:
	var s := _section("Feedback")
	s.add_child(Banner.make(&"accent", "This space is 48 MB. Download on mobile data?", "Download", true))
	s.add_child(Banner.make(&"warn", "Connection lost · reconnecting in 3 s", "Retry now"))
	s.add_child(Banner.make(&"danger", "The space failed to load", "Retry"))
	var row := HBoxContainer.new()
	B.spacing(row, &"lg")
	s.add_child(row)
	row.add_child(Spinner.new())
	for v in [0.0, 0.62, 1.0]:
		var ring := ProgressRing.new()
		ring.size_dp = 40
		ring.value = v
		row.add_child(ring)
	# Linear progress: part way, and indeterminate.
	var bar := LinearProgress.new()
	bar.value = 0.62
	s.add_child(bar)
	var busy := LinearProgress.new()
	busy.indeterminate = true
	s.add_child(busy)
	# Status chips.
	var chips := _flow(s)
	chips.add_child(StatusChip.make("Not secure", &"lock-open", &"warn"))
	chips.add_child(StatusChip.make("Offline", &"", &"neutral"))
	chips.add_child(StatusChip.make("Blocked", &"file-warning", &"danger"))
	chips.add_child(StatusChip.make("Another server", &"route", &"accent"))
	chips.add_child(StatusChip.make("Right", &"check", &"good"))
	var small := StatusChip.make("Default", &"", &"accent")
	small.small = true
	chips.add_child(small)
	# A big icon in a tinted disc (v0.2): error pages, quiz answers.
	var discs := _flow(s)
	discs.add_child(IconDisc.of(&"check", &"good"))
	discs.add_child(IconDisc.of(&"wifi-off", &"danger"))
	discs.add_child(IconDisc.of(&"info", &"accent", 48.0, 24.0))
	s.add_child(EmptyState.make(&"history", "No spaces yet", "Spaces you open show up here.", "Open the plaza"))


func _people() -> void:
	var s := _section("People and badges")
	# Avatars: the initial at 24, 32, 56 and 80 dp, a portrait.
	var faces := _flow(s)
	for dp: float in [24.0, 32.0, 56.0, 80.0]:
		faces.add_child(Avatar.of("Bo", "k2", dp))
	faces.add_child(Avatar.of("Ada", "k1", 56.0, _sample_picture()))
	var head := PersonHeader.new()
	head.show_person("Mabel", "k4")
	head.add_chip(StatusChip.make("Owner", &"", &"warn"))
	s.add_child(head)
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
			&"danger").open())
	_overlay_button(f, "Menu", func() -> void:
		Menu.make([
			{id = &"open", text = "Open", icon = &"external-link"},
			{id = &"star", text = "Bookmark", icon = &"star"},
			{id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
		], "Plaza").open_at(f))
	_overlay_button(f, "Menu with keys", func() -> void:
		var m := Menu.make([
			{id = &"tab", text = "New tab", icon = &"plus", shortcut = "Ctrl+T"},
			{id = &"share", text = "Share", icon = &"share-2", shortcut = "Ctrl+Shift+S"},
			{id = &"settings", text = "Settings", icon = &"settings", shortcut = "Ctrl+,"},
		])
		m.set_header("Plaza", "webspace.cat2.link", _sample_picture())
		m.open_at(f))
	_overlay_button(f, "Popover", func() -> void:
		var head := SheetHeader.make("Connection is not secure", "plaza", false, false)
		head.title_is_data(false)
		var body := B.vbox(&"", [head, Text.wrapped("Anyone on the network can see what this space sends."),
			B.section("Address", [_read_only_field("http://webspace.cat2.link/plaza")])])
		Popover.show_at(f, body))
	_overlay_button(f, "Side sheet", func() -> void:
		var sheet := Sheet.new()
		sheet.edge = Sheet.Edge.LEFT
		sheet.side_width = UiTokens.SIDE_SHEET
		sheet.title = "Chat"
		sheet.header.eyebrow = "Plaza"
		sheet.header.add_action("Clear", func() -> void: pass)
		sheet.content.add_child(Text.wrapped("A full-height side panel; the world stays visible beside it."))
		sheet.closed.connect(func() -> void: sheet.queue_free.call_deferred())
		f.get_tree().root.add_child(sheet)
		sheet.open())
	_overlay_button(f, "Snackbar", func() -> void: Snackbar.say("Bookmark removed", "Undo", func() -> void: pass))
	_overlay_button(f, "Notice", func() -> void: Notice.say("Link copied", &"good"))
	_overlay_button(f, "Colours", func() -> void:
		var colours := PaletteSheet.new()
		colours.closed.connect(func() -> void: colours.queue_free.call_deferred())
		f.get_tree().root.add_child(colours)
		colours.show_colours(_palette(), 3)
		colours.open())
	_overlay_button(f, "Emote wheel", func() -> void:
		var ring := RadialMenu.make([{icon = &"hand", label = "Wave"}, {icon = &"sparkles", label = "Clap"},
			{icon = &"party-popper", label = "Cheer"}, {icon = &"armchair", label = "Sit"}])
		UiStack.host(UiStack.Layer.MENU).add_child(ring)
		UiStack.track(ring, UiStack.Layer.MENU)
		ring.open_at(f.get_global_rect().get_center()))
	_overlay_button(f, "Curtain", func() -> void:
		var curtain := TransitionCurtain.new()
		f.get_tree().root.add_child(curtain)
		curtain.use("iris")
		curtain.close()
		# A tween on the curtain itself: it stops if the curtain goes first.
		var t := curtain.create_tween()
		t.tween_interval(1.0)
		t.tween_callback(curtain.open)
		t.tween_interval(1.0)
		t.tween_callback(curtain.queue_free))
	_overlay_button(f, "Page", func() -> void:
		var body := VBoxContainer.new()
		body.add_child(Text.wrapped("A pushed page with a header and Back. Back, Esc and gamepad B pop it."))
		PageStack.shared().push("Pushed page", body))


func _read_only_field(text: String) -> TextField:
	var t := TextField.new()
	t.text = text
	t.read_only = true
	return t


func _keys() -> void:
	var s := _section("Keys and world chips")
	var keys := KeyList.make("Building")
	keys.add_keys("Pan", ["Shift", "Middle-drag"])
	keys.add_range("Colours", "1", "0")
	keys.add_action("Jump", &"jump")
	keys.add_shortcut("New tab", "Ctrl+T")
	keys.add_text("Look", "Drag with the right button")
	s.add_child(keys)
	var f := _flow(s)
	f.add_child(KeyCap.parse("Ctrl+T"))
	f.add_child(KeyCap.parse("Ctrl+Shift+C"))
	f.add_child(KeyCap.make(["Esc"]))
	f.add_child(KeyCap.for_action(&"jump"))
	# Over the world: a dark scrim chip with a key or an icon.
	var world := PanelContainer.new()
	world.add_theme_stylebox_override(&"panel", _world_box())
	var chips := _flow(world)
	var press := ScrimChip.make("Press to open the door")
	press.set_keys(["E"])
	chips.add_child(press)
	chips.add_child(ScrimChip.make("3 people here", &"users"))
	# A team's score with its mark (yours outlined), and a clock running out.
	var score := ScrimChip.make("Blue", TeamMark.icon(2)).as_data()
	score.icon_colour = TeamMark.over_world(Color("#4f8fe0"))
	score.value = "41"
	score.marked = true
	chips.add_child(score)
	var clock := ScrimChip.make("", &"timer")
	clock.value = "0:08"
	clock.tone = &"warn"
	chips.add_child(clock)
	# Controls on the same scrim: readable in every theme.
	var height := B.hbox(&"xxs", [IconButton.make(&"chevron-down", "Lower"), Text.make("0.0 m", &"small"),
		IconButton.make(&"chevron-up", "Higher")])
	chips.add_child(WorldPanel.around(height))
	s.add_child(world)


## A stand-in for the 3D world behind world chips.
func _world_box() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color("6d9bc3")
	box.set_corner_radius_all(roundi(Ui.dp(UiTokens.RADIUS_LG)))
	box.set_content_margin_all(Ui.dp(UiTokens.SPACE_LG))
	return box


func _tiles() -> void:
	var s := _section("Tiles and sections")
	var grid := TileGrid.new()
	grid.add_tile(Tile.make(&"robot", "Robot", "Default", _sample_picture()))
	grid.add_tile(Tile.make(&"fox", "Fox"))
	grid.add_tile(Tile.make(&"mine", "My avatar", "Imported"))
	grid.add_add_tile("Import", "A .vrm or .glb file")
	grid.selected_id = &"robot"
	s.add_child(grid)
	var cards := TileGrid.new()
	cards.add_tile(Tile.card(&"lawn", "Empty lawn", "32 m of grass", _sample_picture()))
	cards.add_tile(Tile.card(&"garden", "Garden", "A pond, a stage and a tree", _sample_picture()))
	cards.selected_id = &"garden"
	s.add_child(cards)
	var faces := TileGrid.new()
	for n: String in ["Robot", "Fox", "Owl"]:
		faces.add_tile(Tile.face(StringName(n.to_lower()), n))
	faces.selected_id = &"fox"
	s.add_child(faces)
	var pictures := TileGrid.new()
	for n: String in ["Hills", "City", "Waves", "Flower"]:
		pictures.add_tile(Tile.picture_only(StringName(n.to_lower()), n, _sample_picture()))
	pictures.selected_id = &"city"
	s.add_child(pictures)
	var words := FitGrid.make(4)
	for w: String in ["maple", "river", "candle", "orbit", "velvet", "summit"]:
		words.add_child(StatusChip.make(w))
	s.add_child(words)
	s.add_child(SectionHeader.make("Spaces on cat2.link", "12 spaces · 22 people here", "See all", func() -> void: pass))
	var list := ListView.new()
	list.custom_minimum_size.y = Ui.dp(240)
	list.key = &"id"
	list.section_of = func(it: Dictionary) -> String: return it.day
	list.row_builder = func(it: Dictionary) -> Control: return ListRow.make(it.title, it.host, &"history")
	list.set_items([
		{id = 1, day = "Today", title = "Plaza", host = "webspace.cat2.link"},
		{id = 2, day = "Today", title = "Gallery", host = "gallery.cat2.link"},
		{id = 3, day = "Yesterday", title = "City", host = "city.cat2.link"},
	])
	s.add_child(list)
	var qr := QrCode.new()
	qr.modules = _sample_code()
	s.add_child(B.align(qr, &"start"))
	s.add_child(B.section("Appearance", [ToggleRow.new("Space colours", true)]))


## "3D Webspace" as a QR code (21 modules a side).
static func _sample_code() -> PackedByteArray:
	return ClassDB.class_call_static("WebspaceIdentity", "qr_code", "3D Webspace")


func _tables() -> void:
	var s := _section("Tables")
	var graph := FrameGraph.new()
	var frames := PackedFloat32Array()
	for i in 90:
		frames.append(12.0 + 5.0 * sin(i * 0.3) + (14.0 if i % 31 == 0 else 0.0))
	graph.set_samples(frames)
	s.add_child(graph)
	var t := DataTable.make([
		{title = "Kind", width_dp = 72.0},
		{title = "Name", width_dp = 120.0, mono = true},
		{title = "Value", expand = true, mono = true},
	])
	t.set_rows([
		["var", "flow", "true"],
		["var", "presses", "12"],
		["timer", "round", "running, 4.2 s left"],
		["machine", "game", "asking (question 3 of 10, a long value that ends in an ellipsis)"],
	])
	t.highlight(1)
	s.add_child(t)
	var empty := DataTable.make([{title = "Time", width_dp = 72.0}, {title = "Event", expand = true}])
	s.add_child(empty)


## Pane parts: Markdown text, the four answers in each state, a countdown ring.
func _quiz() -> void:
	var s := _section("Quiz and Markdown")
	s.add_child(MarkdownText.make("**Bold**, *italic*, `code` and a [bracket]\n- a list\n1. numbered"))
	var grid := B.grid(2)
	var states := [ChoiceButton.State.NORMAL, ChoiceButton.State.CHOSEN, ChoiceButton.State.RIGHT,
		ChoiceButton.State.WRONG]
	for i in ChoiceButton.COUNT:
		var b := ChoiceButton.make(i, ["Venus", "Mars", "Jupiter", "Saturn"][i])
		b.state = states[i]
		b.key_hint = i == 0
		grid.add_child(B.expand(b))
	s.add_child(grid)
	var dim := ChoiceButton.make(0, "Dimmed after the reveal")
	dim.state = ChoiceButton.State.DIMMED
	s.add_child(dim)
	var ring := ProgressRing.new()
	ring.size_dp = 72.0
	ring.value = 0.6
	ring.text = "12"
	s.add_child(ring)


func _overlay_button(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.name = text
	b.text = text
	b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## The layout helpers, each with a bordered sample so its padding, column,
## overlay and split show at both UI sizes.
func _layout() -> void:
	var s := _section("Layout")
	s.add_child(_note("B.inset: top sm, sides lg, bottom xl"))
	s.add_child(B.card(B.inset(Text.body("Padded by spacing steps"), [&"sm", &"lg", &"xl"])))
	s.add_child(_note("B.column narrow, centred with gutters"))
	var col := B.column(B.card(B.pad(&"md", Text.body("At most 480 dp wide"))), &"narrow")
	s.add_child(col)
	s.add_child(_note("B.stack with B.align: a badge in the corner"))
	var pic := TextureRect.new()
	pic.texture = _sample_picture()
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var badge := Badge.new()
	badge.count = 3
	B.align(badge, &"end", &"start")
	var framed := B.align(B.aspect(B.stack([pic, badge]), 16.0 / 9.0), &"start", &"start")
	B.size(framed, 192.0, 108.0)
	s.add_child(framed)
	s.add_child(_note("B.split: side by side from 600 dp, stacked below"))
	s.add_child(B.split(B.card(B.pad(&"md", Text.body("First part"))),
		B.card(B.pad(&"md", Text.body("Second part"))), 0.4))
	s.add_child(_note("B.hbox with B.spacer and B.gap"))
	s.add_child(B.hbox(&"none", [Text.body("Start"), B.gap(&"md"), Text.body("Next"), B.spacer(), Text.body("End")]))
	s.add_child(_note("B.by_size: one part per size class"))
	s.add_child(B.by_size(Text.body("Compact part"), Text.body("Medium part"), Text.body("Expanded part")))


## A caption that wraps, so long notes fit a phone at UI size 1.5.
static func _note(text: String) -> Label:
	var l := Text.caption(text)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l
