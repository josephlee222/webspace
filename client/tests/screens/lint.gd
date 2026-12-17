extends SceneTree
## `python tools/build.py lint` runs this: UiLint's kit rules and
## ArchLint's structure rules over the client's scripts (docs/ui.md, Checks).
## Prints each problem and quits with 1 if there are any.


func _init() -> void:
	var out := PackedStringArray()
	out.append_array(UiLint.all_problems())
	out.append_array(ArchLint.problems())
	for p in out:
		print(p)
	print("lint: %d problems" % out.size())
	quit(1 if out.size() > 0 else 0)
