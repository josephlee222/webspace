class_name ChatLine
extends RefCounted
## Makes the label for one chat line (ChatModel's line Dictionaries), the
## same way over the world (outlined, smaller on phones, cut short) and in
## the history panel. A person's line has the name bold in their colour
## (PersonChip's colour, lightened on dark backgrounds), then the text;
## BBCode in names and text is shown as typed.

## Over-world lines on phones are cut to this many characters; the history
## has them whole.
const WORLD_CHARS_COMPACT := 90


## The label for `line`; `over_world` for the outlined lines over the 3D
## view, `compact` for the phone's smaller, shorter ones.
static func make(line: Dictionary, over_world: bool, compact := false) -> Control:
	if line.get("space", false):
		return space(line.who, line.text, over_world, WORLD_CHARS_COMPACT if over_world and compact else 0, compact)
	if line.who == "":
		return Text.wrapped(line.text, &"OutlinedNoteLabel" if over_world else &"LinkLabel")
	var l := person(line.who, line.text, line.key, over_world, line.mention,
		WORLD_CHARS_COMPACT if over_world and compact else 0)
	if over_world:
		l.theme_type_variation = world_style(compact)
	return l


## Over-world lines: smaller on phones.
static func world_style(compact: bool) -> StringName:
	return &"OutlinedSmallRichText" if compact else &"OutlinedRichText"


## One person's line.
static func person(who: String, text: String, key: String, over_world: bool, mention := false, max_chars := 0) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE  # taps go to the world
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # people's words
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if over_world:
		l.theme_type_variation = &"OutlinedRichText"
	var c := name_color(key, over_world or Ui.color(&"text").get_luminance() > 0.5)
	var shown := text
	if max_chars > 0 and text.length() > max_chars:
		shown = text.left(max_chars).strip_edges() + "…"
	var body := _escape(shown)
	if mention:
		body = "[b]%s[/b]" % body
	l.text = "[b][color=#%s]%s[/color][/b]: %s" % [c.to_html(false), _escape(who), body]
	l.set_meta(&"plain", "%s: %s" % [who, text])
	return l


## A line from the space's logic (v0.2 M10.11): a sparkles mark, then the
## space's name in the accent colour, so it never reads as a person's line
## (a person may call themselves "Plaza"; they can't draw the mark).
static func space(space_name: String, text: String, over_world: bool, max_chars := 0, compact := false) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = false
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # the space's words
	if over_world:
		l.theme_type_variation = world_style(compact)
	var accent := Ui.color(&"accent")
	if over_world or Ui.color(&"text").get_luminance() > 0.5:
		accent = accent.lightened(0.35)
	var shown := text
	if max_chars > 0 and text.length() > max_chars:
		shown = text.left(max_chars).strip_edges() + "…"
	l.add_image(Ui.icon(&"sparkles", UiTokens.TYPE_BODY), 0, 0, accent, INLINE_ALIGNMENT_CENTER)
	l.push_bold()
	l.push_color(accent)
	l.add_text(" " + space_name)
	l.pop()
	l.pop()
	l.add_text(": " + shown)
	l.set_meta(&"plain", "%s: %s" % [space_name, text])
	l.set_meta(&"space", true)
	return l


## A person's name colour; `light` for dark backgrounds and the outlined
## text over the world.
static func name_color(key: String, light: bool) -> Color:
	var c := PersonChip.color_for(key)
	return c.lightened(0.35) if light else c.darkened(0.1)


## The text of a line's label as typed, for tests and copy.
static func text_of(label: Control) -> String:
	if label is Label:
		return (label as Label).text
	return str(label.get_meta(&"plain", (label as RichTextLabel).get_parsed_text()))


static func _escape(s: String) -> String:
	return s.replace("[", "[lb]")
