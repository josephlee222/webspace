class_name UiLint
extends RefCounted
## Finds screens built by hand instead of from the UI kit (U1). Screen
## scripts (res://shell) must use the kit: TextField not LineEdit, TabRow not
## TabBar, LinearProgress or ProgressRing not ProgressBar, Text not
## Label.new(), and theme variations (Pad16, SnugVBox, DangerLabel, Card...)
## instead of per-control overrides and hand-made StyleBoxFlats. The kit
## itself (res://ui) may do all of these.
##
## ALLOWED lists what each screen still does by hand until its bundle moves
## it (U2 to U4). test_ui_kit_u1.gd fails on anything new, and also on an
## entry that is no longer needed, so the list only shrinks.

## Rule name -> pattern.
const RULES := {
	"line_edit": "\\bLineEdit\\.new\\(",
	"tab_bar": "\\bTabBar\\b",
	"progress_bar": "\\bProgressBar\\b",
	"raw_label": "(?<![A-Za-z])Label\\.new\\(",
	"stylebox": "StyleBoxFlat\\.new\\(",
	"theme_override": "add_theme_(color|stylebox|constant|font_size|font)_override\\(",
}

## Screen script (under res://shell) -> rules it may still break, and the
## bundle that removes them.
const ALLOWED := {
	"browser_shell.gd": ["line_edit", "raw_label", "theme_override"],  # U2
	"tab_strip.gd": ["tab_bar"],  # U2
	"start_page.gd": ["line_edit", "stylebox", "theme_override"],  # U2
	"layout/address_sheet.gd": ["line_edit"],  # U2
	"places/address_suggest.gd": ["theme_override"],  # U2
	"chat_panel.gd": ["line_edit", "theme_override"],  # U3
	"portal_card.gd": ["progress_bar", "raw_label", "theme_override"],  # U3
	"errors/room_notice.gd": ["line_edit", "raw_label", "theme_override"],  # U3
	"main.gd": ["raw_label"],  # U3
	"layout/hud_layout.gd": ["theme_override"],  # U3
	"settings/settings_screen.gd": ["theme_override"],  # U4
	"errors/error_page.gd": ["raw_label", "stylebox", "theme_override"],  # U4
	"app_menu.gd": ["raw_label"],  # U4
	"debug/debug_panel.gd": ["tab_bar", "raw_label", "theme_override"],  # U4
}

const ROOT := "res://shell"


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


static func _scripts(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scripts(dir.path_join(d)))
	return out
