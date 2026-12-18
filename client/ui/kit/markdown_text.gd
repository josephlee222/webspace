class_name MarkdownText
extends RichTextLabel
## A little Markdown, safely (v0.2 M11-A): the only way pane text reaches a
## RichTextLabel. Text from a space is never BBCode: every "[" is escaped,
## so a pane can't open a link, an image or a font tag.
##
##     var t := MarkdownText.make("**Round 2**\n- pick *one*\n- `B` wins")
##     t.set_markdown(text)
##
## Understood: **bold**, *italic* or _italic_, `code`, lines starting with
## "- ", "* " or "1. " (a list), "# " (a bold line), line breaks, and "\\"
## before a marker to show it as written. Anything else shows as written. A marker without its closer on the same line is
## just a character. The converter is pure GDScript (to_bbcode), so it is
## tested on its own with hostile input.

## Characters converted; the rest is cut with "…" (pane text is capped at
## 4096 bytes before it gets here; this guards any other caller).
const MAX_CHARS := 8192
const BULLET := "•"
## Characters a "\\" before shows as themselves.
const ESCAPABLE := "\\*_`#-.["


var _markdown: Variant = null


static func make(markdown := "", style := &"") -> MarkdownText:
	var t := MarkdownText.new()
	if style != &"":
		t.theme_type_variation = style
	t.set_markdown(markdown)
	return t


func _init() -> void:
	bbcode_enabled = true
	fit_content = true
	scroll_active = false
	autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Space text: a translator never sees it (docs/ui.md, B.data()).
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


## Shows `markdown`; does nothing when it did not change.
func set_markdown(markdown: String) -> void:
	if markdown == _markdown:
		return
	_markdown = markdown
	text = to_bbcode(markdown)
	accessibility_name = plain(markdown)


## BBCode for `markdown`, with all of its own text escaped.
static func to_bbcode(markdown: String) -> String:
	if markdown.length() > MAX_CHARS:
		markdown = markdown.left(MAX_CHARS) + "…"
	var out := PackedStringArray()
	for raw in markdown.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		out.append(_line(raw))
	return "\n".join(out)


## `markdown` without its markers (the screen reader's name).
static func plain(markdown: String) -> String:
	var s := markdown.left(MAX_CHARS).replace("**", "").replace("`", "")
	for c in ESCAPABLE:
		s = s.replace("\\" + c, c)
	return s


## Escapes Markdown markers with "\\", so `s` shows as written when put
## into Markdown (a value filled into a pane's text).
static func escape_markdown(s: String) -> String:
	var out := ""
	for c in s:
		out += "\\" + c if ESCAPABLE.contains(c) else c
	return out


## Escapes text for BBCode: "[" becomes [lb] (and nothing else needs it).
static func escape(s: String) -> String:
	return s.replace("[", "[lb]")


static func _line(line: String) -> String:
	var stripped := line.strip_edges(true, false)
	var indent := line.length() - stripped.length()
	if stripped.begins_with("# "):
		return "[b]%s[/b]" % _inline(stripped.substr(2).strip_edges())
	if stripped.begins_with("- ") or stripped.begins_with("* "):
		return "%s%s  %s" % [" ".repeat(mini(indent, 8) + 1), BULLET, _inline(stripped.substr(2))]
	var dot := stripped.find(". ")
	if dot > 0 and dot <= 3 and stripped.left(dot).is_valid_int():
		return "%s%s.  %s" % [" ".repeat(mini(indent, 8) + 1), stripped.left(dot), _inline(stripped.substr(dot + 2))]
	return _inline(line)


## Bold, italic and code in one line. A marker opens only when its closer
## comes later in the line, so tags always pair up.
static func _inline(s: String) -> String:
	var out := ""
	var i := 0
	var open := []  # markers open, innermost last: "**", "*", "_"
	var n := s.length()
	while i < n:
		var c := s[i]
		if c == "\\" and i + 1 < n and ESCAPABLE.contains(s[i + 1]):
			out += "[lb]" if s[i + 1] == "[" else s[i + 1]
			i += 2
			continue
		if c == "`":
			var end := s.find("`", i + 1)
			if end > i + 1:
				out += "[code]%s[/code]" % escape(s.substr(i + 1, end - i - 1))
				i = end + 1
				continue
		var marker := ""
		if s.substr(i, 2) == "**":
			marker = "**"
		elif c == "*" or c == "_":
			marker = c
		if marker != "":
			if not open.is_empty() and open.back() == marker:
				open.pop_back()
				out += _tag(marker, true)
				i += marker.length()
				continue
			if not open.has(marker) and _closes(s, i + marker.length(), marker) and _opens_word(s, i, marker):
				open.append(marker)
				out += _tag(marker, false)
				i += marker.length()
				continue
		out += "[lb]" if c == "[" else c
		i += 1
	while not open.is_empty():  # can't happen (closers are checked), but never leave a tag open
		out += _tag(open.pop_back(), true)
	return out


static func _tag(marker: String, closing: bool) -> String:
	var name := "b" if marker == "**" else "i"
	return "[/%s]" % name if closing else "[%s]" % name


## A closer for `marker` after `from`, with something between.
static func _closes(s: String, from: int, marker: String) -> bool:
	var at := s.find(marker, from)
	while at >= 0:
		# "**" is not a closer for "*" (bold inside italic).
		if marker == "*" and s.substr(at, 2) == "**":
			at = s.find(marker, at + 2)
			continue
		return at > from
	return false


## "_" inside a word (snake_case) is not italics.
static func _opens_word(s: String, at: int, marker: String) -> bool:
	if marker != "_" or at == 0:
		return true
	var before := s.unicode_at(at - 1)
	return not (char(before).is_valid_identifier() or (before >= 48 and before <= 57))
