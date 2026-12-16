extends SceneTree
## Writes ThemeBuilder's dark theme to res://ui/theme.tres. Run through
## `python tools/build.py theme` after changing UiTokens or ThemeBuilder.


func _init() -> void:
	var err := ThemeBuilder.save(ProjectSettings.globalize_path("res://ui/theme.tres"))
	if err != OK:
		push_error("save_theme: %s" % error_string(err))
	quit(1 if err != OK else 0)
