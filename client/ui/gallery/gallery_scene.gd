extends Control
## The kit gallery as its own scene (UI kit 2).
##
##     godot --path client res://ui/gallery/gallery.tscn
##         shows the gallery full screen
##     godot --path client res://ui/gallery/gallery.tscn -- --shots=DIR
##         renders it at phone and desktop sizes, UI size 0.8 and 1.5 and
##         every theme into DIR/<size>-<ui size>-<theme>.png, runs UiAudit on
##         each, writes DIR/report.txt and quits with 1 on any problem
##
## `build.py gallery` runs the second form (under xvfb-run in CI).

## Canvas size (dp) and pixels per dp of each screenshot.
const SIZES := {
	"phone": [Vector2i(400, 860), 2.0],
	"desktop": [Vector2i(1280, 800), 1.0],
}
const UI_SIZES := [0.8, 1.5]


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var dir := _arg("shots")
	if dir == "":
		_fill(self)
		return
	OS.low_processor_usage_mode = false
	_shoot.call_deferred(dir)


## A page background with the gallery in it.
func _fill(parent: Control) -> KitGallery:
	var bg := Panel.new()
	bg.theme_type_variation = &"Page"
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(bg)
	var m := MarginContainer.new()
	B.spacing(m, &"lg")
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(m)
	var g := KitGallery.new()
	m.add_child(g)
	return g


func _shoot(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var report := PackedStringArray()
	var failed := 0
	for size_name: String in SIZES:
		var dp: Vector2i = SIZES[size_name][0]
		var px_per_dp: float = SIZES[size_name][1]
		for ui_size: float in UI_SIZES:
			for scheme: int in UiTokens.Scheme.values():
				var label := "%s-%.1f-%s" % [size_name, ui_size, UiTokens.SCHEME_IDS[scheme]]
				Ui.set_scheme(scheme)
				Ui.set_ui_scale(ui_size)
				var vp := SubViewport.new()
				vp.transparent_bg = false
				vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
				vp.size_2d_override_stretch = true
				add_child(vp)
				_resize(vp, dp, px_per_dp)
				var holder := Control.new()
				vp.add_child(holder)
				holder.size = Vector2(dp)
				var g := _fill(holder)
				await _frames(4)
				# Tall enough for the whole gallery: one picture, no scrolling.
				var tall := Vector2i(dp.x, maxi(dp.y, ceili(g.column.get_combined_minimum_size().y + Ui.dp(32))))
				_resize(vp, tall, px_per_dp)
				holder.size = Vector2(tall)
				await _frames(4)
				await RenderingServer.frame_post_draw
				var img := vp.get_texture().get_image()
				var problems := UiAudit.all(g)
				if img:
					img.save_png(dir.path_join(label + ".png"))
					problems.append_array(UiAudit.contrast(g, img))
				report.append("%s: %s" % [label, "ok" if problems.is_empty() else "%d problems" % problems.size()])
				for p in problems:
					report.append("  " + p)
				failed += problems.size()
				vp.queue_free()
				await _frames(1)
	var f := FileAccess.open(dir.path_join("report.txt"), FileAccess.WRITE)
	if f:
		f.store_string("\n".join(report) + "\n")
	print("\n".join(report))
	print("gallery: %d problems" % failed)
	get_tree().quit(1 if failed > 0 else 0)


func _resize(vp: SubViewport, dp: Vector2i, px_per_dp: float) -> void:
	vp.size_2d_override = dp
	vp.size = Vector2i(Vector2(dp) * px_per_dp)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func _arg(key: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.get_slice("=", 1)
	return ""
