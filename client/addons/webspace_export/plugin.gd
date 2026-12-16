@tool
extends EditorPlugin
## Registers WebspaceExportPlugin. Enabled in project.godot so command-line
## exports (CI) use it too.

var _export: EditorExportPlugin


func _enter_tree() -> void:
	_export = preload("res://addons/webspace_export/export_plugin.gd").new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	remove_export_plugin(_export)
	_export = null
