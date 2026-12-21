class_name CreatorReportView
extends VBoxContainer
## What stands between the project and its visitors (0.4.0 M23.20, in the
## Publish sheet): the editor's own checks in one line with Show checks,
## then the server's last draft build: its problems, saved-data warnings
## (visitors' saved progress that the new version may not keep), notes,
## download size per device tier, and the app version it needs.

signal show_checks

var checks_icon: IconImage
var checks_text: Label
var checks_button: Button
var server_box: VBoxContainer
var server_chip: StatusChip
var server_line: Label
var lines: VBoxContainer
var _shown := []  # what the lines show: [report hash, problems, warnings]


func _init() -> void:
	name = "Report"
	theme_type_variation = &"SnugVBox"
	checks_icon = IconImage.of(&"circle-check", 20, &"good")
	checks_text = B.named(Text.wrapped(""), "Checks") as Label
	checks_button = B.named(B.button(tr("Show checks"), &"TextButton", func() -> void: show_checks.emit()),
		"ShowChecks") as Button
	var checks := B.hbox(&"", [checks_icon, B.expand(checks_text), checks_button])
	checks.alignment = BoxContainer.ALIGNMENT_CENTER
	server_chip = StatusChip.make("", &"circle-check", &"good")
	server_line = B.named(B.data(Text.caption("")), "Built") as Label
	lines = B.named(B.vbox(&"Snug"), "Lines") as VBoxContainer
	server_box = B.named(B.vbox(&"Snug", [B.gap(&"sm"), B.hbox(&"", [Text.heading(tr("Server build")), B.spacer(), server_chip]),
		server_line, lines]), "Server") as VBoxContainer
	B.add(self, [Text.heading(tr("Checks")), checks, server_box])


## Shows the model's checks and the server's `report` ({} before a build).
func show_report(model: CreatorModel, report: Dictionary) -> void:
	var problems := 0
	var warnings := 0
	for p in model.problems:
		if p.level == CreatorChecks.Level.PROBLEM:
			problems += 1
		else:
			warnings += 1
	checks_text.text = _checks_text(problems, warnings)
	var tone := &"danger" if problems > 0 else (&"warn" if warnings > 0 else &"good")
	checks_icon.icon_name = &"circle-check" if tone == &"good" else &"circle-alert"
	checks_icon.tone = tone
	checks_button.visible = problems + warnings > 0
	server_box.visible = not report.is_empty()
	var key := [report.hash(), problems, warnings]
	if key == _shown:
		return  # the upload's progress changes the sheet often: keep the rows
	_shown = key
	for c in lines.get_children():
		lines.remove_child(c)
		c.queue_free()
	if report.is_empty():
		return
	var ok := bool(report.get("ok", false))
	server_chip.text = tr("Ready") if ok else tr("Problems")
	server_chip.icon_name = &"circle-check" if ok else &"circle-alert"
	server_chip.tone = &"good" if ok else &"danger"
	server_line.text = tr("Built in %.1f s, %s to download") % [float(report.get("seconds", 0.0)),
		String.humanize_size(int(report.get("bytes", 0)))]
	for t in report.get("problems", []):
		_line(&"circle-alert", &"danger", String(t))
	var saved: Array = report.get("saved", [])
	if not saved.is_empty():
		lines.add_child(B.named(Text.wrapped(tr("Visitors' saved progress may not carry over:"), &"MutedLabel"), "SavedIntro"))
		for t in saved:
			_line(&"triangle-alert", &"warn", String(t))
	for b: Dictionary in report.get("budgets", []):
		_budget(b)
	for t in report.get("notes", []):
		_line(&"info", &"muted", String(t))
	var min_app := String(report.get("min_app", ""))
	if min_app != "":
		lines.add_child(Text.caption(tr("Visitors need app %s or newer.") % min_app))


func _checks_text(problems: int, warnings: int) -> String:
	if problems > 0:
		return tr_n("The checks found %d problem.", "The checks found %d problems.", problems) % problems
	if warnings > 0:
		return tr_n("The checks found %d thing to look at.", "The checks found %d things to look at.", warnings) % warnings
	return tr("The checks found nothing to fix.")


func _budget(b: Dictionary) -> void:
	var over: Array = b.get("over", [])
	var text := tr("%s: %s, %d triangles") % [String(b.get("label", b.get("tier", ""))),
		String.humanize_size(int(b.get("bytes", 0))), int(b.get("triangles", 0))]
	if over.is_empty():
		_line(&"download", &"muted", text)
	else:
		_line(&"triangle-alert", &"warn", text + " · " + ", ".join(PackedStringArray(over)))


func _line(icon_name: StringName, tone: StringName, text: String) -> void:
	var icon := IconImage.of(icon_name, 18, tone)
	icon.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var label := B.data(Text.wrapped(text)) as Label
	lines.add_child(B.hbox(&"", [icon, B.expand(label)]))
