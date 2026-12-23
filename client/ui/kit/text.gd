class_name Text
extends RefCounted
## Labels by text role and tone (UI kit 2): screens never set font sizes or
## colours, and never name a label variation.
##
##     box.add_child(Text.title("Settings"))
##     box.add_child(Text.make("Changes apply at once", &"caption"))
##     box.add_child(Text.wrapped(error, &"small", &"danger"))
##     hint = Text.outlined("Move: touch anywhere on the left", &"caption")
##
## Roles (UiTokens.TEXT_ROLES): display (a countdown), title, subtitle, heading, body, small
## (secondary lines), caption, mono. Tones (UiTokens.TONES): neutral (the
## role's own colour), accent, good, warn, danger.


## A label of `role` in `tone`.
static func make(text: String, role := &"body", tone := &"neutral") -> Label:
	var l := Label.new()
	l.text = text
	return style(l, role, tone)


## A label that wraps at word boundaries (body copy in dialogs and pages).
static func wrapped(text: String, role := &"body", tone := &"neutral") -> Label:
	var l := make(text, role, tone)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## A single line that ends in "…" when it doesn't fit (list rows, cards).
static func line(text: String, role := &"body", tone := &"neutral") -> Label:
	var l := make(text, role, tone)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	return l


## Gives a line() its whole width where `room` px allow it, else `room`: a
## trimmed label alone asks for none, and its row would squeeze it away.
## Returns `room`, for callers that hide the label when that is too little.
static func fit(l: Label, room: float) -> float:
	var font := l.get_theme_font(&"font")
	var natural := font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
	l.custom_minimum_size.x = ceilf(clampf(natural, 0.0, maxf(room, 0.0)))
	return room


## One line when `l` fits `width` px, else wrapped to it (a pill that hugs its
## words). Returns the label's size.
static func wrap_to(l: Label, width: float) -> Vector2:
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.custom_minimum_size.x = 0.0
	l.update_minimum_size()  # Label leaves it for its next draw
	if l.get_combined_minimum_size().x <= width:
		return l.get_combined_minimum_size()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = width
	l.size.x = width
	l.update_minimum_size()
	return Vector2(width, l.get_combined_minimum_size().y)


## A number to read: at most `decimals` places, whole ones without ".0"
## (String.num keeps it).
static func number(v: float, decimals := 2) -> String:
	return String.num(v, decimals).trim_suffix(".0")


## Text over the 3D world (hints, names): an outline so it reads on any
## floor or sky; body, small or caption (UiTokens.OUTLINED_ROLES).
static func outlined(text: String, role := &"body", tone := &"neutral") -> Label:
	var l := Label.new()
	l.text = text
	return style(l, role, tone, true)


## Gives `l` (any Label) a role and tone, outlined over the world or not,
## and returns it: for labels a control already has.
static func style(l: Label, role: StringName, tone := &"neutral", over_world := false) -> Label:
	if not UiTokens.TEXT_ROLES.has(role):
		push_error("Text: no role %s (UiTokens.TEXT_ROLES)" % role)
		role = &"body"
	if tone not in UiTokens.TONES:
		push_error("Text: no tone %s (UiTokens.TONES)" % tone)
		tone = &"neutral"
	if over_world and role not in UiTokens.OUTLINED_ROLES:
		push_error("Text: %s is not drawn over the world (UiTokens.OUTLINED_ROLES)" % role)
		over_world = false
	l.theme_type_variation = UiTokens.text_type(role, tone, over_world)
	return l


static func title(text: String) -> Label:
	return make(text, &"title")


static func heading(text: String) -> Label:
	return make(text, &"heading")


static func body(text: String, over_world := false) -> Label:
	return outlined(text) if over_world else make(text)


static func muted(text: String) -> Label:
	return make(text, &"small")


static func caption(text: String) -> Label:
	return make(text, &"caption")


## Error and warning lines.
static func danger(text: String) -> Label:
	return make(text, &"small", &"danger")


## Fixed-width text (addresses, logs, keys). Uses the system monospace font.
static func mono(text: String) -> Label:
	return make(text, &"mono")
