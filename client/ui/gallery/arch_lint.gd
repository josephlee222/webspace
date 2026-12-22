class_name ArchLint
extends RefCounted
## Structure rules for UI code, beside UiLint's kit rules. Views build from the
## kit and render data; opening, closing, services and sizes belong elsewhere:
##
## - services_in_view: a view reaches into SpaceRuntime, Places,
##   PresenceSync, QualityManager or UserSettings (that belongs in the
##   screen's model);
## - opens_itself: a view shows, hides or tracks itself
##   (Motion.show(self), UiStack.track(self)): the router or the view's owner
##   opens and closes it. Animating its own parts is fine;
## - raw_container: Button.new() or a container .new() in a view (B builds
##   trees);
## - color_literal: Color(...) or Color.NAMED outside the kit and tokens;
## - dp_literal: Ui.dp(<number>), a size that belongs in the tokens;
## - long_file: a view script over MAX_LINES lines;
## - kit_knows_app: a script under res://ui names a class from the app
##   (res://app, res://hud, res://screens), so the kit can't be reused or
##   tested alone;
## - skips_parent_init: a script whose parent is one of ours with its own
##   _init() defines _init() without calling super() first: Godot doesn't
##   call the parent's for it, so the parent's set-up (a Card's focus mode
##   and focus ring) silently never runs;
## - plain_wait: any app script outside Workers waits for a worker task with
##   WorkerThreadPool itself, which can freeze the app (Workers.wait()).
##
## test_arch_lint.gd fails on any hit and on an ALLOWED entry that is no
## longer needed; ALLOWED is empty.

const RULES := {
	"services_in_view": "\\b(SpaceRuntime|Places|PresenceSync|QualityManager|UserSettings)\\b",
	"opens_itself": "\\bMotion\\.(show|hide)\\(\\s*self\\b|\\bUiStack\\.track\\(\\s*self\\b",
	"raw_container": "\\b(Button|VBoxContainer|HBoxContainer|MarginContainer|PanelContainer"
		+ "|HFlowContainer|GridContainer|ScrollContainer|CenterContainer)\\.new\\(",
	"color_literal": "\\bColor\\(|\\bColor\\.[A-Z]",
	"dp_literal": "\\bUi\\.dp\\(\\s*[0-9]",
}
const MAX_LINES := 350
const PLAIN_WAIT := "\\bWorkerThreadPool\\.wait_for_\\w+_completion\\b"
const WORKERS := "res://runtime/workers.gd"

## Folders whose scripts are views (res:// paths). In res://screens, a
## screen's model (*_model.gd) is not a view: services belong there.
const VIEWS := ["res://hud", "res://screens"]
const MODEL_SUFFIX := "_model.gd"
## App code that is not a view (the router and Screen base open and close
## screens): only its class names count, for kit_knows_app.
const APP := ["res://app"]
## The rest of the app, for the rules every script follows (plain_wait).
const SERVICES := ["res://avatar", "res://creator", "res://input", "res://platform", "res://runtime"]
## Scripts in those folders that are not views: services, data and helpers
## that the view rules don't apply to (they still count as app classes).
const NOT_VIEWS := [
	"res://screens/settings/licences.gd",  # licence texts
]
## The kit: must not name app classes.
const KIT := "res://ui"
## Kit scripts that name app classes only to check them.
const KIT_SKIP := ["res://ui/gallery/arch_lint.gd", "res://ui/gallery/ui_lint.gd"]

## Script (res:// path) -> rules it may still break. S5 emptied it: keep it
## empty and fix the code instead (docs/ui.md, Checks).
const ALLOWED := {}


## Every rule each script breaks: {"res://hud/chat/chat_panel.gd": {"dp_literal": [12]}}.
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
	_parent_inits(views + APP + [kit], out)
	_plain_waits(views + APP + SERVICES + [kit], out)
	return out


## plain_wait over every script under `roots`.
static func _plain_waits(roots: Array, out: Dictionary) -> void:
	var re := RegEx.create_from_string(PLAIN_WAIT)
	for root: String in roots:
		for path in UiLint._scripts(root):
			if path == WORKERS:
				continue
			var lines := FileAccess.get_file_as_string(path).split("\n")
			for i in lines.size():
				if re.search(_code(lines[i])):
					if not out.has(path):
						out[path] = {}
					_hit(out[path], "plain_wait", i + 1)


## skips_parent_init over every script under `roots`.
static func _parent_inits(roots: Array, out: Dictionary) -> void:
	var sources := {}  # path -> lines
	var with_init := {}  # class_name -> true when its script has _init()
	for root: String in roots:
		for path in UiLint._scripts(root):
			var lines := FileAccess.get_file_as_string(path).split("\n")
			sources[path] = lines
			var name := ""
			var has_init := false
			for line in lines:
				if line.begins_with("class_name "):
					name = line.trim_prefix("class_name ").strip_edges()
				elif line.begins_with("func _init("):
					has_init = true
			if name != "" and has_init:
				with_init[name] = true
	for path: String in sources:
		var lines: PackedStringArray = sources[path]
		var parent := ""
		for line in lines:
			if line.begins_with("extends "):
				parent = line.trim_prefix("extends ").strip_edges()
				break
		if not with_init.has(parent):
			continue
		for i in lines.size():
			if lines[i].begins_with("func _init("):
				var first := i + 1
				while first < lines.size() and _code(lines[first]) == "":
					first += 1
				if first >= lines.size() or not _code(lines[first]).begins_with("super("):
					if not out.has(path):
						out[path] = {}
					_hit(out[path], "skips_parent_init", i + 1)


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
## The code of a line: no comment, and string literals emptied (a tab
## called tr("Places") or a "#ff0000" is text, not a service or a comment).
static func _code(line: String) -> String:
	if not (line.contains("\"") or line.contains("'")):
		var cut := line.find("#")
		return (line.left(cut) if cut >= 0 else line).strip_edges()
	var out := ""
	var quote := ""
	var i := 0
	while i < line.length():
		var ch := line[i]
		if quote != "":
			if ch == "\\":
				i += 1  # an escaped character stays in the string
			elif ch == quote:
				quote = ""
				out += ch
		elif ch == "#":
			break
		else:
			if ch == "\"" or ch == "'":
				quote = ch
			out += ch
		i += 1
	return out.strip_edges()


static func _hit(hits: Dictionary, rule: String, line: int) -> void:
	if not hits.has(rule):
		hits[rule] = []
	(hits[rule] as Array).append(line)
