class_name UiTokens
extends RefCounted
## Design tokens (UI kit 2, K1): colours per scheme, the spacing scale,
## radii, elevation and the type scale. ThemeBuilder turns them into the
## project theme, so a colour or size is changed here once instead of in
## every stylebox. Sizes are dp at UI size 1.0.
##
## Kit controls read sizes through the theme (Ui.dp for code-built ones)
## and colours through Ui.color(), never from here directly, so the UI
## size and the chosen scheme always apply.

enum Scheme { DARK, LIGHT, HIGH_CONTRAST }

## Settings values for Scheme, in order.
const SCHEME_IDS: Array[String] = ["dark", "light", "high_contrast"]
const SCHEME_LABELS: Array[String] = ["Dark", "Light", "High contrast"]

## Spacing scale: 4 dp steps (the numbers code adds up; views name steps,
## STEPS below).
const SPACE_XS := 4
const SPACE_SM := 8
const SPACE_MD := 12
const SPACE_LG := 16
const SPACE_XL := 20
const SPACE_XXL := 24

## The one spacing scale views name (0.4.0 M26.1): every gap, padding and
## inset is a step, B.vbox(&"md"), B.pad(&"lg", c), B.inset(c, [&"sm", &"lg"]).
## xxs is the 2 dp between a title and its hint; the default box gap is sm.
const STEPS := {
	&"none": 0, &"xxs": 2, &"xs": SPACE_XS, &"sm": SPACE_SM, &"md": SPACE_MD, &"lg": SPACE_LG,
	&"xl": SPACE_XL, &"2xl": SPACE_XXL, &"3xl": 32, &"4xl": 40,
}
## Step names a space's pane documents use (`gap`, `pad`; a public format
## that wsd checks), as kit steps.
const PANE_STEPS := {
	&"none": &"none", &"xs": &"xs", &"sm": &"sm", &"md": &"md", &"lg": &"lg", &"xl": &"xl",
	&"xxl": &"2xl", &"p32": &"3xl", &"p40": &"4xl",
}

## The theme variation of `kind` (&"VBox", &"HBox", &"HFlow", &"Grid" or &"Pad")
## with spacing step `step`: step_type(&"md", &"VBox") is &"VBoxMd",
## step_type(&"2xl", &"Pad") is &"Pad2xl". ThemeBuilder makes them all.
static func step_type(step: StringName, kind: StringName) -> StringName:
	if not STEPS.has(step):
		push_error("UiTokens: no spacing step %s (STEPS)" % step)
		step = &"sm"
	var s := String(step)
	return StringName(String(kind) + s.left(1).to_upper() + s.substr(1))


## The Label theme variation of a text role and tone (TEXT_ROLES, TONES):
## &"CaptionLabel", &"SmallDangerLabel", &"OutlinedBodyLabel"; body text in
## neutral is the plain Label (&""). ThemeBuilder makes them all.
static func text_type(role: StringName, tone := &"neutral", outlined := false) -> StringName:
	if role == &"body" and tone == &"neutral" and not outlined:
		return &""
	var parts: Array[StringName] = []
	if outlined:
		parts.append(&"Outlined")
	parts.append(role)
	if tone != &"neutral":
		parts.append(tone)
	parts.append(&"Label")
	var name := ""
	for part: StringName in parts:
		name += String(part).left(1).to_upper() + String(part).substr(1)
	return StringName(name)


## Button looks (0.4.0 M26.7): filled (solid: the main action, accent),
## tonal (the tone's soft fill), outline (an edge: a second action, or one
## on a card), plain (no fill until hovered: toolbars, menus, and a link
## when accent). Each comes in BUTTON_TONES. Shapes are looks without a
## tone: chip (a pill), round_chip (the phone's round icon chips) and
## dashed (an outlined suggestion).
const BUTTON_LOOKS: Array[StringName] = [&"filled", &"tonal", &"outline", &"plain"]
const BUTTON_TONES: Array[StringName] = [&"neutral", &"accent", &"danger"]
const BUTTON_SHAPES := {&"chip": &"ChipButton", &"round_chip": &"RoundChipButton", &"dashed": &"DashedButton"}


## The Button theme variation of a look and tone: &"FilledAccentButton",
## &"PlainDangerButton"; filled neutral is the plain Button (&""), a shape
## its own variation. B.button and IconButton.set_look pick it.
static func button_type(look: StringName, tone := &"neutral") -> StringName:
	if BUTTON_SHAPES.has(look):
		return BUTTON_SHAPES[look]
	if look not in BUTTON_LOOKS:
		push_error("UiTokens: no button look %s (BUTTON_LOOKS, BUTTON_SHAPES)" % look)
		look = &"filled"
	if tone not in BUTTON_TONES:
		push_error("UiTokens: buttons come in %s, not %s" % [BUTTON_TONES, tone])
		tone = &"neutral"
	if look == &"filled" and tone == &"neutral":
		return &""
	var l := String(look)
	var t := String(tone)
	return StringName(l.left(1).to_upper() + l.substr(1) + t.left(1).to_upper() + t.substr(1) + "Button")


## Corner radii (0.4.0 M26.3): six, from small marks to pills. FULL is
## half the height, whatever the height (StyleBoxFlat clamps it).
const RADIUS_XS := 4  # scroll bars, slider tracks, progress bars
const RADIUS_SM := 8  # tooltips, menu rows, flat buttons, tabs
const RADIUS_MD := 12  # buttons, menus, banners, list rows
const RADIUS_LG := 16  # cards, panels
const RADIUS_XL := 20  # sheets, dialogs
const RADIUS_FULL := 999  # chips, pills, text fields

## Tones (0.4.0 M26.4): the one colour vocabulary of kit controls. Each has
## parts per scheme (Ui.tone(tone, part)): fill (a solid mark, 3:1 on the
## page), on_fill (text on fill), soft (a tinted surface), on_soft (text
## on soft, 4.5:1) and text (the tone as text or an icon on the page, 4.5:1).
const TONES: Array[StringName] = [&"neutral", &"accent", &"good", &"warn", &"danger"]
const TONE_PARTS: Array[StringName] = [&"fill", &"on_fill", &"soft", &"on_soft", &"text"]
## Share of a tone's fill in its soft surface.
const TONE_SOFT := 0.16
## The palette colour each tone starts from.
const _TONE_BASE := {
	&"neutral": &"muted", &"accent": &"accent", &"good": &"good", &"warn": &"warn", &"danger": &"danger",
}
## Contrast a tone's text needs (WCAG 2.x AA for body text).
const MIN_TEXT_CONTRAST := 4.5

## Elevation: shadow size per level (offset is always 4 dp down).
const SHADOW_TOOLTIP := 0
const SHADOW_TOAST := 10
const SHADOW_MENU := 12
const SHADOW_SHEET := 16
const SHADOW_OFFSET := Vector2(0, 4)

## Colours for things drawn over the 3D world (chat log, hints, thumb
## buttons): the same in every scheme, since the world behind them is.
const _WORLD := {
	&"world_text": Color("ffffff"),
	&"world_note": Color("8ab8ff"),
	&"world_outline": Color("000000d9"),
	&"overlay": Color("0b0f18"),
}

## Type scale (font sizes).
const TYPE_BODY := 16
const TYPE_HEADING := 15  # bold
const TYPE_TITLE := 22  # bold
const TYPE_SUBTITLE := 18  # bold: a title where space is short (a pane heading on a phone)
const TYPE_MUTED := 13
const TYPE_CAPTION := 12
const TYPE_MONO := 13
## Text roles (0.4.0 M26.5): size, neutral colour and weight of each kind
## of text. Text.make(text, role, tone) picks one; a tone other than
## neutral colours it (the tone's text part).
const TEXT_ROLES := {
	&"title": [TYPE_TITLE, &"text", true],
	&"subtitle": [TYPE_SUBTITLE, &"text", true],
	&"heading": [TYPE_HEADING, &"text2", true],
	&"body": [TYPE_BODY, &"text", false],
	&"small": [TYPE_MUTED, &"muted", false],  # secondary lines under a title
	&"caption": [TYPE_CAPTION, &"muted", false],
	&"mono": [TYPE_MONO, &"text2", false],
}
## Roles that can be drawn over the 3D world with an outline.
const OUTLINED_ROLES: Array[StringName] = [&"body", &"small", &"caption"]
## Bold weight for Varela Round, which has a single weight.
const BOLD_EMBOLDEN := 0.6

## Borders and focus.
const BORDER := 1
const FOCUS_RING := 2

## Smallest touch target, in dp (plan M6.11).
const MIN_TOUCH := 48

## Rhythm of settings-style pages (v0.2 M7-A): the gap between rows of a
## group, and between groups (B.section()).
const ROW_GAP := SPACE_LG
const GROUP_GAP := SPACE_XXL
## Width of a side sheet (Sheet.edge LEFT or RIGHT): settings and history
## beside the world on a landscape phone, panels on desktop.
const SIDE_SHEET := 440
## A side sheet on a phone held sideways (Sheet.compact_side_width): a pane
## up close takes about two fifths of the screen, the world keeps the rest.
const SIDE_SHEET_COMPACT := 360
## Narrowest window (dp) where an AUTO sheet is a side panel on a phone: a
## phone held sideways (v0.3.1, Ui.is_phone_sideways).
const SIDE_PANEL_MIN_W := 640
## Widest a bottom sheet gets: on a landscape phone a short list (people)
## sits in the middle instead of spanning the world.
const BOTTOM_SHEET_MAX := 560

## Widths a ContentColumn caps its child at (v0.3 M13.2): page for start
## pages and lists, form for settings pages and forms, narrow for short
## dialogs and empty states.
const COLUMNS := {&"page": 960, &"form": 680, &"narrow": 480}
## Space a ContentColumn keeps on each side, per size class.
const GUTTERS: Array[int] = [SPACE_LG, SPACE_XXL, 32]
## A Split puts its two parts side by side from this width up (its own
## width, in dp), and stacks them below it.
const SPLIT_MIN := 600

## Size classes (UI structure plan, S1): layouts pick by class, never by
## pixel width. COMPACT: phones (short side under 600 dp, either way up).
## MEDIUM: tablets and narrow windows (under 840 dp wide). EXPANDED: the
## rest.
enum SizeClass { COMPACT, MEDIUM, EXPANDED }
const COMPACT_SHORT_SIDE := 600
const EXPANDED_WIDTH := 840

## Contrast an accent colour needs against the page and its own text
## (WCAG 2.x, 3:1 for large text and controls).
const MIN_ACCENT_CONTRAST := 3.0

## choice_1..4 are the answer colours of ChoiceButton (pane quizzes, M11-A),
## each paired with a shape and a letter so colour is never the only cue;
## on_choice is the letter drawn on them (4.5:1 in every scheme, tested).
const _DARK := {
	&"bg": Color("0f1420"),
	&"chrome": Color("0b0f18"),
	&"surface": Color("1a2130"),
	&"surface_hover": Color("222b3d"),
	&"surface_pressed": Color("2a3345"),
	&"raised": Color("24324d"),
	&"border": Color("2a3345"),
	&"border_strong": Color("3a4660"),
	&"text": Color("e8ecf3"),
	&"text2": Color("c9d1de"),
	&"muted": Color("9aa4b5"),
	&"disabled": Color("5a6478"),
	&"accent": Color("5b9cff"),
	&"accent_hover": Color("76adff"),
	&"accent_pressed": Color("4a86e0"),
	&"on_accent": Color("0b0f18"),
	&"link": Color("8ab8ff"),
	&"warn": Color("ffb84d"),
	&"danger": Color("ff7a7a"),
	&"good": Color("5fd38d"),
	&"sheet": Color("141a27"),
	&"shadow": Color("00000066"),
	&"scrim": Color("00000080"),
	&"choice_1": Color("ff6b6b"),
	&"choice_2": Color("5b9cff"),
	&"choice_3": Color("ffc94d"),
	&"choice_4": Color("5fd38d"),
	&"on_choice": Color("0b0f18"),
}

const _LIGHT := {
	&"bg": Color("f3f5f9"),
	&"chrome": Color("ffffff"),
	&"surface": Color("ffffff"),
	&"surface_hover": Color("eef1f6"),
	&"surface_pressed": Color("e1e6ee"),
	&"raised": Color("e6ebf3"),
	&"border": Color("d9dfe8"),
	&"border_strong": Color("b9c3d2"),
	&"text": Color("141a24"),
	&"text2": Color("39445a"),
	&"muted": Color("5d6880"),
	&"disabled": Color("a3acbb"),
	&"accent": Color("2f6fe0"),
	&"accent_hover": Color("4a82e8"),
	&"accent_pressed": Color("245bc0"),
	&"on_accent": Color("ffffff"),
	&"link": Color("2459c4"),
	&"warn": Color("a65f00"),
	&"danger": Color("c93333"),
	&"good": Color("1d7a45"),
	&"sheet": Color("fbfcfe"),
	&"shadow": Color("1a223338"),
	&"scrim": Color("0b0f1866"),
	&"choice_1": Color("d63a3a"),
	&"choice_2": Color("2f6fe0"),
	&"choice_3": Color("946200"),
	&"choice_4": Color("1d7a45"),
	&"on_choice": Color("ffffff"),
}

const _HIGH_CONTRAST := {
	&"bg": Color("000000"),
	&"chrome": Color("000000"),
	&"surface": Color("111111"),
	&"surface_hover": Color("262626"),
	&"surface_pressed": Color("3a3a3a"),
	&"raised": Color("1c1c1c"),
	&"border": Color("bdbdbd"),
	&"border_strong": Color("ffffff"),
	&"text": Color("ffffff"),
	&"text2": Color("ffffff"),
	&"muted": Color("dadada"),
	&"disabled": Color("8f8f8f"),
	&"accent": Color("7cc0ff"),
	&"accent_hover": Color("a2d3ff"),
	&"accent_pressed": Color("5aa8f0"),
	&"on_accent": Color("000000"),
	&"link": Color("a2d3ff"),
	&"warn": Color("ffd166"),
	&"danger": Color("ff9a9a"),
	&"good": Color("8cf0b0"),
	&"sheet": Color("0a0a0a"),
	&"shadow": Color("000000aa"),
	&"scrim": Color("000000b3"),
	&"choice_1": Color("ff9a9a"),
	&"choice_2": Color("7cc0ff"),
	&"choice_3": Color("ffd166"),
	&"choice_4": Color("8cf0b0"),
	&"on_choice": Color("000000"),
}


## The colours of `scheme` (a copy the caller may change).
static func palette(scheme: Scheme = Scheme.DARK) -> Dictionary:
	var p: Dictionary
	match scheme:
		Scheme.LIGHT:
			p = _LIGHT.duplicate()
		Scheme.HIGH_CONTRAST:
			p = _HIGH_CONTRAST.duplicate()
		_:
			p = _DARK.duplicate()
	p.merge(_WORLD)
	return add_tones(p)


## `pal` with every tone's parts as palette colours (&"good_soft",
## &"danger_on_fill"...), worked out from its base colours so each part
## reads on what it sits on. Returns `pal`.
static func add_tones(pal: Dictionary) -> Dictionary:
	var surface: Color = pal[&"surface"]
	var page: Color = pal[&"bg"]
	for tone: StringName in TONES:
		var fill: Color = pal[_TONE_BASE[tone]]
		var soft := surface.lerp(fill, TONE_SOFT)
		soft.a = 1.0
		var on_fill: Color = pal[&"on_accent"] if tone == &"accent" else _ink_on(fill)
		var on_soft: Color = pal[&"text2"] if tone == &"neutral" else _readable(fill, soft, pal[&"text"])
		var text: Color = pal[&"text"] if tone == &"neutral" else _readable(
			pal[&"link"] if tone == &"accent" else fill, page, pal[&"text"])
		pal[tone_key(tone, &"fill")] = fill
		pal[tone_key(tone, &"on_fill")] = on_fill
		pal[tone_key(tone, &"soft")] = soft
		pal[tone_key(tone, &"on_soft")] = on_soft
		pal[tone_key(tone, &"text")] = text
	return pal


## The palette name of a tone's part: tone_key(&"good", &"soft") is &"good_soft".
static func tone_key(tone: StringName, part: StringName) -> StringName:
	return StringName("%s_%s" % [tone, part])


## Black or white, whichever reads better on `bg`.
static func _ink_on(bg: Color) -> Color:
	return Color.BLACK if contrast(Color.BLACK, bg) >= contrast(Color.WHITE, bg) else Color.WHITE


## `c`, moved towards `toward` (the scheme's text colour) in small steps
## until it reaches MIN_TEXT_CONTRAST on `bg`.
static func _readable(c: Color, bg: Color, toward: Color) -> Color:
	var out := c
	var t := 0.0
	while contrast(out, bg) < MIN_TEXT_CONTRAST and t < 1.0:
		t += 0.05
		out = c.lerp(toward, t)
	return out


## Scheme from its settings id ("dark", "light", "high_contrast").
static func scheme_from_id(id: String) -> Scheme:
	var i := SCHEME_IDS.find(id)
	return Scheme.DARK if i < 0 else i as Scheme


## WCAG relative luminance of `c`.
static func luminance(c: Color) -> float:
	var l := c.srgb_to_linear()
	return 0.2126 * l.r + 0.7152 * l.g + 0.0722 * l.b


## WCAG contrast ratio between two colours (1 to 21).
static func contrast(a: Color, b: Color) -> float:
	var la := luminance(a)
	var lb := luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## `pal` with a space's accent colour, or `pal` unchanged when the colour
## would be hard to read: it must stand out from the page and keep its
## label readable (black or white, whichever reads better).
static func with_accent(pal: Dictionary, accent: Color) -> Dictionary:
	accent.a = 1.0
	if contrast(accent, pal[&"bg"]) < MIN_ACCENT_CONTRAST:
		return pal
	var on := Color.BLACK if contrast(accent, Color.BLACK) >= contrast(accent, Color.WHITE) else Color.WHITE
	if contrast(accent, on) < MIN_ACCENT_CONTRAST:
		return pal
	var out := pal.duplicate()
	var lighter := luminance(pal[&"bg"]) < 0.2  # dark page: hover lightens
	out[&"accent"] = accent
	out[&"accent_hover"] = accent.lightened(0.15) if lighter else accent.darkened(0.1)
	out[&"accent_pressed"] = accent.darkened(0.15)
	out[&"on_accent"] = on
	out[&"link"] = accent.lightened(0.25) if lighter else accent.darkened(0.15)
	return add_tones(out)
