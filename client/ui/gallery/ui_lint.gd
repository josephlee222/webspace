class_name UiLint
extends RefCounted
## Finds screens built by hand instead of from the UI kit (U1). View
## scripts (res://screens, res://hud) must use the kit: TextField not LineEdit, TabRow not
## TabBar, LinearProgress or ProgressRing not ProgressBar, Text not
## Label.new(), spacing steps (B.pad(&"lg"), B.vbox(&"md")) and text roles
## (Text.make(text, &"caption", &"danger")) and button looks
## (B.button(text, &"tonal")) instead of per-control overrides,
## theme variation names and hand-made StyleBoxFlats; sizes are
## named constants through Ui.dp (no literal minimum sizes) and padding is
## B.pad or B.inset (no MarginContainer.new()). The kit
## itself (res://ui) may do all of these.
##
## ALLOWED lists what a screen may still do by hand, with the reason; U4
## emptied it. test_ui_kit_u1.gd fails on anything new, and also on an
## entry that is no longer needed, so the list only shrinks.

## Rule name -> pattern.
const RULES := {
	"line_edit": "\\bLineEdit\\.new\\(",
	"tab_bar": "\\bTabBar\\b",
	"progress_bar": "\\bProgressBar\\b",
	"raw_label": "(?<![A-Za-z])Label\\.new\\(",
	"stylebox": "StyleBoxFlat\\.new\\(",
	"theme_override": "add_theme_(color|stylebox|constant|font_size|font)_override\\(",
	# v0.3 M13.4: sizes come from named constants through Ui.dp, padding
	# from B.pad / B.inset, columns from B.column.
	"literal_size": "custom_minimum_size(\\.[xy])?\\s*=\\s*(Vector2i?\\(\\s*)?[1-9]",
	"raw_margin": "\\bMarginContainer\\.new\\(",
	# 0.4.0 M26: spacing by step name (B.vbox(&"md"), B.pad(&"lg", c)), text
	# by role and tone (Text.make(text, &"caption")), never the theme's own
	# variation names.
	"old_step_name": "&\"(Pad\\d+|Flush|Tight|Snug|Cozy|Loose|Airy|Roomy|Wide|Vast|xxl|p32|p40)(VBox|HBox|HFlow)?\"",
	"raw_label_variation": "&\"[A-Za-z]+Label\"",
	# Buttons by look and tone (B.button(text, &"tonal", action, &"danger"),
	# IconButton.set_look), never a variation name (FlatDangerButton).
	"raw_button_variation": "&\"[A-Za-z]*Button\"",
}

## View script (under ROOTS) -> rules it may still break, and the
## bundle that removes them.
const ALLOWED := {}

const ROOT := "res://screens"
## Every folder of screen scripts (all_problems()).
const ROOTS := ["res://screens", "res://hud"]


## Every rule each screen script breaks: {"chat_panel.gd": {"line_edit": [12, 40]}}
## (1-based line numbers). Comments are skipped.
static func scan(root := ROOT) -> Dictionary:
	var compiled := {}
	for rule: String in RULES:
		var re := RegEx.new()
		re.compile(RULES[rule])
		compiled[rule] = re
	var out := {}
	for path in _scripts(root):
		var lines := FileAccess.get_file_as_string(path).split("\n")
		var hits := {}
		for i in lines.size():
			var line := lines[i]
			var cut := line.find("#")
			if cut >= 0:
				line = line.left(cut)
			if line.strip_edges() == "":
				continue
			for rule: String in compiled:
				if (compiled[rule] as RegEx).search(line):
					if not hits.has(rule):
						hits[rule] = []
					(hits[rule] as Array).append(i + 1)
		if not hits.is_empty():
			out[path.trim_prefix(root + "/")] = hits
	return out


## Problems: a rule broken outside ALLOWED ("chat_panel.gd:40 line_edit"),
## or an ALLOWED entry the script no longer needs ("tab_strip.gd tab_bar:
## no longer used, remove it from UiLint.ALLOWED").
static func problems(root := ROOT, allowed := ALLOWED) -> PackedStringArray:
	var out := PackedStringArray()
	var found := scan(root)
	for file: String in found:
		var ok: Array = allowed.get(file, [])
		for rule: String in found[file]:
			if rule not in ok:
				for line: int in found[file][rule]:
					out.append("%s:%d %s: use the UI kit (see docs/ui.md)" % [file, line, rule])
	for file: String in allowed:
		for rule: String in allowed[file]:
			if not (found.has(file) and (found[file] as Dictionary).has(rule)):
				out.append("%s %s: no longer used, remove it from UiLint.ALLOWED" % [file, rule])
	return out


## problems() over every folder in ROOTS.
static func all_problems() -> PackedStringArray:
	var out := PackedStringArray()
	for root: String in ROOTS:
		out.append_array(problems(root))
	return out


static func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir.path_join(d)))
	return out
