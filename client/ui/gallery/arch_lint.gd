class_name ArchLint
extends RefCounted
## Structure rules for UI code (UI structure plan, bundle S0), beside
## UiLint's kit rules. Views build from the kit and render data; opening,
## closing, services and sizes belong elsewhere:
##
## - services_in_view: a view reaches into SpaceRuntime, Places,
##   PresenceSync, QualityManager or UserSettings (later bundles move that
##   into the screen's model);
## - opens_itself: a view calls Motion.show/hide or UiStack.track (the
##   router will own opening and closing);
## - raw_container: Button.new() or a container .new() in a view (layout
##   helpers will build trees);
## - color_literal: Color(...) or Color.NAMED outside the kit and tokens;
## - dp_literal: Ui.dp(<number>), a size that belongs in the tokens;
## - long_file: a view script over MAX_LINES lines;
## - kit_knows_app: a script under res://ui names a class from the app
##   (res://shell), so the kit can't be reused or tested alone.
##
## ALLOWED holds what each file still does (S0, shrunk by S1). test_arch_lint.gd
## fails on anything new and on an entry that is no longer needed, so the
## lists only shrink; bundle S5 empties them.

const RULES := {
	"services_in_view": "\\b(SpaceRuntime|Places|PresenceSync|QualityManager|UserSettings)\\b",
	"opens_itself": "\\bMotion\\.(show|hide)\\(|\\bUiStack\\.track\\(",
	"raw_container": "\\b(Button|VBoxContainer|HBoxContainer|MarginContainer|PanelContainer"
		+ "|HFlowContainer|GridContainer|ScrollContainer|CenterContainer)\\.new\\(",
	"color_literal": "\\bColor\\(|\\bColor\\.[A-Z]",
	"dp_literal": "\\bUi\\.dp\\(\\s*[0-9]",
}
const MAX_LINES := 350

## Folders whose scripts are views (res:// paths). In res://screens, a
## screen's model (*_model.gd) is not a view: services belong there.
const VIEWS := ["res://shell", "res://screens"]
const MODEL_SUFFIX := "_model.gd"
## App code that is not a view (the router and Screen base open and close
## screens): only its class names count, for kit_knows_app.
const APP := ["res://app"]
## Scripts in those folders that are not views: services, data and helpers
## that the view rules don't apply to (they still count as app classes).
const NOT_VIEWS := [
	"res://shell/commands.gd",  # the command table
	"res://shell/debug/debug_log.gd",  # log capture
	"res://shell/debug/sample_ring.gd",  # a ring buffer
	"res://shell/errors/error_catalog.gd",  # error texts
	"res://shell/motion.gd",  # the Motion autoload
	"res://shell/places/places.gd",  # the Places autoload
	"res://shell/tabs.gd",  # tab state
	"res://shell/user_settings.gd",  # the settings file
]
## The kit: must not name app classes.
const KIT := "res://ui"
## Kit scripts that name app classes only to check them.
const KIT_SKIP := ["res://ui/gallery/arch_lint.gd", "res://ui/gallery/ui_lint.gd"]

## Script (res:// path) -> rules it may still break, as of S0.
const ALLOWED := {
	"res://shell/browser_shell.gd": ["color_literal", "dp_literal", "long_file", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/chat_composer.gd": ["raw_container"],
	"res://shell/chat_panel.gd": ["dp_literal", "long_file", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/debug/debug_panel.gd": ["dp_literal", "long_file", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/debug/frame_graph.gd": ["color_literal", "dp_literal"],
	"res://shell/errors/error_page.gd": ["color_literal", "dp_literal", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/errors/room_notice.gd": ["dp_literal", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/layout/address_sheet.gd": ["opens_itself", "raw_container"],
	"res://shell/layout/hud_layout.gd": ["dp_literal", "raw_container"],
	"res://shell/main.gd": ["color_literal", "long_file", "opens_itself", "services_in_view"],
	"res://shell/places/address_suggest.gd": ["dp_literal", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/portal_card.gd": ["dp_literal", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/settings/remap_list.gd": ["raw_container", "services_in_view"],
	"res://shell/settings/settings_screen.gd": ["dp_literal", "long_file", "opens_itself", "raw_container", "services_in_view"],
	"res://shell/start_page.gd": ["dp_literal", "opens_itself", "raw_container", "services_in_view"],
	"res://ui/ui.gd": ["kit_knows_app"],
}


## Every rule each script breaks: {"res://shell/main.gd": {"color_literal": [12]}}.
static func scan(views: Array = VIEWS, kit := KIT) -> Dictionary:
	var compiled := {}
	for rule: String in RULES:
		compiled[rule] = RegEx.create_from_string(RULES[rule])
	var out := {}
	var app_classes := PackedStringArray()
	for root: String in views:
		for path in UiLint._scripts(root):
			var lines := FileAccess.get_file_as_string(path).split("\n")
			var hits := {}
			for i in lines.size():
				var line := _code(lines[i])
				if line == "":
					continue
				if line.begins_with("class_name "):
					app_classes.append(line.trim_prefix("class_name ").strip_edges())
				for rule: String in compiled:
					if (compiled[rule] as RegEx).search(line):
						_hit(hits, rule, i + 1)
			if lines.size() > MAX_LINES:
				_hit(hits, "long_file", lines.size())
			if path in NOT_VIEWS or path.ends_with(MODEL_SUFFIX):
				continue
			if not hits.is_empty():
				out[path] = hits
	for root: String in APP:
		for path in UiLint._scripts(root):
			for line in FileAccess.get_file_as_string(path).split("\n"):
				if line.begins_with("class_name "):
					app_classes.append(line.trim_prefix("class_name ").strip_edges())
	if not app_classes.is_empty():
		var re := RegEx.create_from_string("\\b(%s)\\b" % "|".join(app_classes))
		for path in UiLint._scripts(kit):
			if path in KIT_SKIP:
				continue
			var lines := FileAccess.get_file_as_string(path).split("\n")
			for i in lines.size():
				if re.search(_code(lines[i])):
					if not out.has(path):
						out[path] = {}
					_hit(out[path], "kit_knows_app", i + 1)
	return out


## Problems: a rule broken outside ALLOWED, or an ALLOWED entry no longer
## needed.
static func problems(allowed := ALLOWED, views: Array = VIEWS, kit := KIT) -> PackedStringArray:
	var out := PackedStringArray()
	var found := scan(views, kit)
	for file: String in found:
		var ok: Array = allowed.get(file, [])
		for rule: String in found[file]:
			if rule not in ok:
				for line: int in found[file][rule]:
					out.append("%s:%d %s: see docs/ui.md, Checks" % [file, line, rule])
	for file: String in allowed:
		for rule: String in allowed[file]:
			if not (found.has(file) and (found[file] as Dictionary).has(rule)):
				out.append("%s %s: no longer needed, remove it from ArchLint.ALLOWED" % [file, rule])
	return out


## The line without its comment and surrounding space ("" for none).
static func _code(line: String) -> String:
	var cut := line.find("#")
	if cut >= 0:
		line = line.left(cut)
	return line.strip_edges()


static func _hit(hits: Dictionary, rule: String, line: int) -> void:
	if not hits.has(rule):
		hits[rule] = []
	(hits[rule] as Array).append(line)
