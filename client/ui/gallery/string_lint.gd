class_name StringLint
extends RefCounted
## UI text rules and the translation template.
##
## Text set on a Control (Label, Button, tooltip, placeholder) is translated
## by Godot when it is drawn, so a plain literal needs nothing. Two things
## need care:
##
## - untranslated_format: a sentence built with `%` must translate the
##   template first, or the built text is never found in a catalogue:
##   `tr("Going in %.1f s") % left`, not `"Going in %.1f s" % left` (the
##   same for `.format()`). Static functions use
##   `TranslationServer.translate("...")`.
## - untranslated_concat: no sentences glued with `+` ("Room: " + name):
##   word order differs between languages, so use one `%` template.
##
## And data (space titles, addresses, people's names, typed text) is shown
## with B.data(control) so a catalogue never "translates" a space called
## Settings. test_strings.gd renders every screen state in a test language
## and fails on any visible text that is neither translated nor data.
##
## pot() collects every UI string into client/i18n/messages.pot, the
## template translators start from; `python tools/build.py strings --update`
## rewrites it and the lint fails while it is stale.

const RULES := ["untranslated_format", "untranslated_concat"]
## Folders (and single scripts) whose strings are shown. UiTokens holds
## the colour scheme names.
const ROOTS := ["res://app", "res://screens", "res://hud", "res://ui/kit", "res://input", "res://creator",
	"res://ui/tokens.gd"]
## Developer tools stay in English: their readings are numbers and engine
## names, and only developers open them.
const DEV_ONLY := ["res://app/debug", "res://screens/debug", "res://hud/debug_card.gd"]
const POT_PATH := "res://i18n/messages.pot"
## Bundled data the app shows through tr(): the piece library (titles,
## summaries, help, the sentences of When, If and Then lines with their
## units, and choices as CreatorParamFields labels them), the stamp catalog
## (category and stamp titles) and what New space says about each template.
const DATA_DIRS := ["res://creator/pieces", "res://creator/stamps", "res://creator/templates"]
const DATA_KEYS := ["title", "summary", "help", "says", "says_not", "none"]
## Keys only the templates' list shows (a piece's own "text" is an example).
const TEMPLATE_KEYS := ["line", "about", "text"]
const DATA_SKIP := ["font.json"]
## Parts of a piece the app never shows: its test example, and what wsd builds.
const DATA_SKIP_KEYS := ["example", "build"]
## Calls whose strings are for developers (logs, asserts), never shown.
## The HUD's status line (HudController.status) is a diagnostic line too.
const DEV_CALLS := "\\b(push_error|push_warning|printerr|print|prints|print_verbose|assert|status)\\("
## printf placeholders, removed before deciding whether a literal is prose.
const FORMAT_SPEC := "%[-+ 0#]*[0-9]*(\\.[0-9]+)?[sdifxXcv%]"
## Literals that are node names, paths or compared values, not text:
## .name = "Name" (or a bare name = "Name" in a node's own script), get_node("A/B"), == "Windows", in ["X11", "Wayland"],
## worker task names... (and B.named(x, "Name"): see _not_text()).
const NOT_TEXT := ("((\\.|^\\s*)name\\s*=\\s*|[=!]=\\s*|\\bin\\s*\\[[^\\]]*|add_task\\(.*,\\s*|add_group_task\\(.*,\\s*"
	+ "|(find_child|get_node|get_node_or_null|has_node|load|preload|has_method|has_signal|is_class|has_meta|get_meta|set_meta)\\(\\s*)$")
## Translate calls: a literal right after one is translated.
const TR_BEFORE := "\\b(tr|tr_n|atr|atr_n|translate|translate_plural)\\(\\s*$"


## Every rule each script breaks: {"res://hud/x.gd": {"untranslated_format": [12]}}.
static func scan(roots: Array = ROOTS) -> Dictionary:
	var out := {}
	for path in _files(roots):
		var hits := {}
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			for rule: String in _line_rules(lines[i]):
				if not hits.has(rule):
					hits[rule] = []
				(hits[rule] as Array).append(i + 1)
		if not hits.is_empty():
			out[path] = hits
	return out


## Problems as lines for the lint ("res://hud/x.gd:12 untranslated_format...").
static func problems(roots: Array = ROOTS) -> PackedStringArray:
	var out := PackedStringArray()
	var found := scan(roots)
	for path: String in found:
		for rule: String in found[path]:
			for line: int in found[path][rule]:
				out.append("%s:%d %s: see docs/ui.md, Text and translation" % [path, line, rule])
	return out


## The rules `line` breaks (comments and developer calls skipped).
static func _line_rules(line: String) -> PackedStringArray:
	var code := _code(line)
	var out := PackedStringArray()
	if code == "" or RegEx.create_from_string(DEV_CALLS).search(code):
		return out
	for lit in literals(code):
		var text: String = lit.text
		if not is_prose(text):
			continue
		var before := code.left(lit.start)
		var after := code.substr(lit.end)
		var translated := RegEx.create_from_string(TR_BEFORE).search(before) != null
		if not translated and not _not_text(code, lit) \
				and RegEx.create_from_string("^\\s*(%[^=]|\\.format\\()").search(after):
			out.append("untranslated_format")
		if RegEx.create_from_string("^\\s*\\)?\\s*\\+(?!=)").search(after) or RegEx.create_from_string("\\+=?\\s*\\(?\\s*$").search(before):
			if text.contains(" ") or text.ends_with(":"):
				out.append("untranslated_concat")
	return out


## Text a person reads, not a key, path, format or node name.
static func is_prose(text: String) -> bool:
	var words := RegEx.create_from_string(FORMAT_SPEC).sub(text, "", true)
	words = RegEx.create_from_string("\\[/?[a-z]+(=[^\\]]*)?\\]").sub(words, "", true)  # BBCode tags
	if "://" in words or words.begins_with("res:") or words.begins_with("user:"):
		return false
	if RegEx.create_from_string("[A-Za-z]{2,}").search(words) == null:
		return false
	if words.contains(" ") or words.ends_with("…"):
		return true
	# One word: UI text starts with a capital ("Back"); identifiers are
	# lower case ("title") or CamelCase ("RoomBanner").
	return RegEx.create_from_string("^[A-Z][a-z]+[.!?…]?$").search(words) != null


# --- the template -----------------------------------------------------------


## Every UI string: msgid -> {"plural": msgid_plural or "", "refs": [file]}. Files
## only: with line numbers the template went stale on every edit above a string.
static func extract(roots: Array = ROOTS) -> Dictionary:
	var out := {}
	var plural_call := RegEx.create_from_string("\\b(tr_n|translate_plural)\\(\\s*$")
	for path in _files(roots):
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			var code := _code(lines[i])
			if code == "" or RegEx.create_from_string(DEV_CALLS).search(code):
				continue
			var ref := path.trim_prefix("res://")
			var lits := literals(code)
			for k in lits.size():
				var lit: Dictionary = lits[k]
				var text: String = lit.text
				var before := code.left(lit.start)
				var key := RegEx.create_from_string(TR_BEFORE).search(before) != null
				if not key and (not is_prose(text) or _not_text(code, lit)):
					continue
				if not key and RegEx.create_from_string("^\\s*:[^=]").search(code.substr(lit.end)):
					continue  # a dictionary key
				var msgid := _unescape(text)
				if not out.has(msgid):
					out[msgid] = {"plural": "", "refs": []}
				if plural_call.search(before) and k + 1 < lits.size():
					out[msgid].plural = _unescape(lits[k + 1].text)
				if not ref in out[msgid].refs:
					(out[msgid].refs as Array).append(ref)
	_extract_data(out)
	# A plural's second form is not a msgid of its own.
	for msgid: String in out.keys():
		var p: String = out.get(msgid, {}).get("plural", "")
		if p != "" and out.has(p) and (out[p].refs as Array).all(func(r: String) -> bool: return r in out[msgid].refs):
			out.erase(p)
	return out


## Adds DATA_DIRS' shown strings to `out` (extract()).
static func _extract_data(out: Dictionary) -> void:
	for dir: String in DATA_DIRS:
		var files := DirAccess.get_files_at(dir)
		files.sort()
		for f in files:
			if f.ends_with(".json") and f not in DATA_SKIP:
				_data_strings(JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(f))),
					dir.path_join(f).trim_prefix("res://"), out)


static func _data_strings(v: Variant, ref: String, out: Dictionary) -> void:
	var found := PackedStringArray()
	if v is Dictionary:
		for k: Variant in v:
			var item: Variant = v[k]
			if item is String and (String(k) in DATA_KEYS or (String(k) in TEMPLATE_KEYS and "/templates/" in ref)):
				found.append(item)
			elif String(k) == "choices" and item is Array:
				for ch: Variant in item:
					found.append(String(ch).capitalize())
			elif String(k) == "unit" and item is Dictionary:
				if not out.has(item.one):
					out[item.one] = {"plural": item.other, "refs": []}
				found.append(item.one)
			elif String(k) not in DATA_SKIP_KEYS:
				_data_strings(item, ref, out)
	elif v is Array:
		for item: Variant in v:
			_data_strings(item, ref, out)
	for text in found:
		if text.strip_edges() == "":
			continue
		if not out.has(text):
			out[text] = {"plural": "", "refs": []}
		if ref not in out[text].refs:
			(out[text].refs as Array).append(ref)


## The gettext template for `strings` (extract()), sorted by msgid.
static func pot(strings: Dictionary = extract()) -> String:
	var lines := PackedStringArray([
		"# 3D Webspace client UI strings (generated: python tools/build.py strings --update).",
		"# Translators: copy to <locale>.po; %s, %d and %.1f are filled in at run time.",
		"msgid \"\"",
		"msgstr \"\"",
		"\"Content-Type: text/plain; charset=UTF-8\\n\"",
		"",
	])
	var ids := strings.keys()
	ids.sort()
	for msgid: String in ids:
		var e: Dictionary = strings[msgid]
		var refs: Array = e.refs
		lines.append("#: " + " ".join(refs.slice(0, 4)))
		if (msgid + e.plural).contains("%"):
			lines.append("#, c-format")
		lines.append("msgid " + _quote(msgid))
		if e.plural != "":
			lines.append("msgid_plural " + _quote(e.plural))
			lines.append("msgstr[0] \"\"")
			lines.append("msgstr[1] \"\"")
		else:
			lines.append("msgstr \"\"")
		lines.append("")
	return "\n".join(lines)


## The msgids (and plural forms) in a .pot or .po file's text.
static func read_pot(text: String) -> Dictionary:
	var out := {}
	var last := ""
	for line in text.split("\n"):
		if line.begins_with("msgid "):
			last = _unescape(line.trim_prefix("msgid ").trim_prefix("\"").trim_suffix("\""))
			if last != "":
				out[last] = ""
		elif line.begins_with("msgid_plural ") and last != "":
			out[last] = _unescape(line.trim_prefix("msgid_plural ").trim_prefix("\"").trim_suffix("\""))
	return out


## The string literals in a line of code, in order: [{text, start, end}]
## (start at the opening quote, end after the closing one). &"names" and
## ^"paths" are left out.
static func literals(code: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var i := 0
	while i < code.length():
		var c := code[i]
		if c == "\"" or c == "'":
			var start := i
			var j := i + 1
			while j < code.length() and code[j] != c:
				j += 2 if code[j] == "\\" else 1
			var prefix := code[start - 1] if start > 0 else ""
			if prefix != "&" and prefix != "^":
				out.append({"text": code.substr(start + 1, j - start - 1), "start": start, "end": j + 1})
			i = j + 1
		else:
			i += 1
	return out


## Whether literal `lit` of `code` is a node name or path: after NOT_TEXT,
## or the name argument of B.named(node, "Name") (not a string inside the
## node argument, such as a button's label or tooltip).
static func _not_text(code: String, lit: Dictionary) -> bool:
	if RegEx.create_from_string(NOT_TEXT).search(code.left(lit.start)):
		return true
	# Blank the other literals so their brackets and commas don't count.
	var masked := code
	for other in literals(code):
		for i in range(other.start, other.end):
			masked[i] = "_"
	var depth := 0
	var after_comma := false
	for i in range(lit.start - 1, -1, -1):
		var c := masked[i]
		if c in [")", "]", "}"]:
			depth += 1
		elif c in ["(", "[", "{"]:
			if depth == 0:
				var call := RegEx.create_from_string("\\bnamed\\s*$").search(masked.left(i))
				return c == "(" and call != null and after_comma
			depth -= 1
		elif c == "," and depth == 0:
			after_comma = true
	return false


static func _quote(s: String) -> String:
	return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\t", "\\t") + "\""


static func _unescape(s: String) -> String:
	return s.c_unescape()


static func _files(roots: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for root: String in roots:
		if FileAccess.file_exists(root):
			out.append(root)
			continue
		for path in UiLint._scripts(root):
			if not DEV_ONLY.any(func(d: String) -> bool: return path == d or path.begins_with(d + "/")):
				out.append(path)
	return out


## The line without its comment (a # outside a string) and outer space.
static func _code(line: String) -> String:
	var in_str := false
	var quote := ""
	var i := 0
	while i < line.length():
		var c := line[i]
		if c == "\\" and in_str:
			i += 2
			continue
		if c == "\"" or c == "'":
			if not in_str:
				in_str = true
				quote = c
			elif c == quote:
				in_str = false
		elif c == "#" and not in_str:
			return line.left(i).strip_edges()
		i += 1
	return line.strip_edges()
