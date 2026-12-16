class_name Text
extends RefCounted
## Label helpers (UI kit 2, K1): one call per text style from the type
## scale, so screens don't set font sizes or colours themselves.
##
##     box.add_child(Text.title("Settings"))
##     box.add_child(Text.caption("Changes apply at once"))
##
## Pass `outlined` for text over the 3D world (names, hints).


static func title(text: String) -> Label:
	return _make(text, &"TitleLabel")


static func heading(text: String) -> Label:
	return _make(text, &"HeadingLabel")


static func body(text: String, outlined := false) -> Label:
	return _make(text, &"OutlinedLabel" if outlined else &"")


static func muted(text: String) -> Label:
	return _make(text, &"MutedLabel")


static func caption(text: String) -> Label:
	return _make(text, &"CaptionLabel")


## Error and warning lines.
static func danger(text: String) -> Label:
	return _make(text, &"DangerLabel")


## Fixed-width text (addresses, logs, keys). Uses the system monospace font.
static func mono(text: String) -> Label:
	var l := _make(text, &"MonoLabel")
	return l


## A label that wraps at word boundaries (body copy in dialogs and pages).
static func wrapped(text: String, style := &"") -> Label:
	var l := _make(text, style)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## A single line that ends in "…" when it doesn't fit (list rows, cards).
static func line(text: String, style := &"") -> Label:
	var l := _make(text, style)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.clip_text = true
	return l


static func _make(text: String, style: StringName) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = style
	return l
