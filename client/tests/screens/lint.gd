extends SceneTree
## `python tools/build.py lint` runs this: UiLint's kit rules, ArchLint's
## structure rules and StringLint's text rules over the client's scripts,
## and whether the translation template is current (docs/ui.md, Checks).
## Prints each problem and quits with 1 if there are any.


func _init() -> void:
	var out := PackedStringArray()
	out.append_array(UiLint.all_problems())
	out.append_array(ArchLint.problems())
	out.append_array(StringLint.problems())
	if FileAccess.get_file_as_string(StringLint.POT_PATH) != StringLint.pot():
		out.append("%s is stale: run python tools/build.py strings --update" % StringLint.POT_PATH)
	for p in out:
		print(p)
	print("lint: %d problems" % out.size())
	quit(1 if out.size() > 0 else 0)
