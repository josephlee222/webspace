extends SceneTree
## `python tools/build.py strings [--update]` runs this: writes the
## translation template client/i18n/messages.pot from the UI scripts
## (StringLint.pot()), or with no --update says whether it is current.


func _init() -> void:
	var text := StringLint.pot()
	if "--update" in OS.get_cmdline_user_args():
		var f := FileAccess.open(StringLint.POT_PATH, FileAccess.WRITE)
		f.store_string(text)
		f.close()
		print("strings: %d messages written to %s" % [StringLint.read_pot(text).size(), StringLint.POT_PATH])
		quit(0)
		return
	var ok := FileAccess.get_file_as_string(StringLint.POT_PATH) == text
	print("strings: %d messages, template %s" % [StringLint.read_pot(text).size(), "current" if ok else "STALE: run python tools/build.py strings --update"])
	quit(0 if ok else 1)
