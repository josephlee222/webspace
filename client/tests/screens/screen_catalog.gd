extends Node
## The screen catalog: renders every fixture state in ScreenFixtures at its
## sizes, schemes and UI sizes, and compares each picture with the committed
## baseline.
##
##     godot --path client --rendering-driver opengl3 res://tests/screens/catalog.tscn \
##         -- --out=DIR [--baseline=DIR] [--only=TEXT] [--shard=K/N] [--motion]
##
## With --motion it renders the motion strips (ScreenFixtures.MOTIONS)
## instead: each transition as a row of frames taken with Motion's clock
## held and stepped (Motion.manual), compared like any picture. Their
## baselines are named motion-*.png; each mode leaves the other's alone.
##
## writes DIR/shots/<name>.png, DIR/diff/<name>.png for pictures that
## changed, and DIR/results.json; quits with 1 if any picture changed, is
## new, or has no picture any more, or if UiAudit finds a problem on any
## (a control too small, cut off, without a name or out of reach, or text
## and icons hard to read on what is behind them), or if a phone screen looks
## different when the UI size changes while it is open (_check_live). With --shard=K/N it takes every Nth
## state from the Kth, writes DIR/results-K.json and leaves the check for
## baselines no state renders to `python tools/build.py screens`, which runs
## the shards in parallel under xvfb, merges them, writes the HTML report
## and, with --update, copies the new pictures over the baselines.

## A pixel counts as changed when a channel moves more than this (0-255),
## so tiny anti-aliasing differences between Mesa versions don't.
const CHANNEL_TOLERANCE := 24
## A picture fails when more than this share of its pixels changed.
const MAX_CHANGED := 0.001
const BASELINE := "res://tests/screens/baseline"
## Seconds to wait after a state is built, so transitions have finished.
const SETTLE_S := 0.6
## Seconds to wait after the UI size changed on an open screen (Motion is off).
const LIVE_SETTLE_S := 0.15

var _out := ""
var _baseline := ""
var _only := ""
var _shard := 0  # 1-based, 0 = every state
var _shards := 1
var _settings := ""
var _places := ""
var _motion := false
var _live := {}  # state -> its picture after the UI size changed while it was open
## Strip frames are shrunk to at most this wide (px).
const STRIP_FRAME_W := 320


func _ready() -> void:
	_out = _arg("out")
	_baseline = _arg("baseline")
	if _baseline == "":
		_baseline = ProjectSettings.globalize_path(BASELINE)
	_only = _arg("only")
	_motion = "--motion" in OS.get_cmdline_user_args()
	var shard := _arg("shard").split("/")
	if shard.size() == 2 and shard[0].is_valid_int() and shard[1].is_valid_int():
		_shard = clampi(shard[0].to_int(), 1, maxi(shard[1].to_int(), 1))
		_shards = maxi(shard[1].to_int(), 1)
	if _out == "":
		push_error("screen catalog: pass -- --out=DIR")
		get_tree().quit(2)
		return
	var tmp := OS.get_cache_dir().path_join("webspace-screens-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(tmp)
	_settings = tmp.path_join("settings.cfg")
	_places = tmp.path_join("places.json")
	# Pictures must not depend on the machine: no motion, no caret blink,
	# no screen density, the canvas exactly the shot's size in dp.
	Motion.reduce_motion = true
	var root := get_tree().root
	for s: Signal in [root.size_changed, root.dpi_changed]:
		if s.is_connected(Ui.apply_display_scale):
			s.disconnect(Ui.apply_display_scale)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	OS.low_processor_usage_mode = false
	_run.call_deferred()


func _run() -> void:
	for d in ["shots", "diff", "live"]:
		DirAccess.make_dir_recursive_absolute(_out.path_join(d))
	var results: Array[Dictionary] = []
	var made := {}
	var failed := 0
	var states := {}  # a state's shots stay in one shard: _check_live compares two of them
	for shot: Dictionary in (ScreenFixtures.motions() if _motion else ScreenFixtures.shots()):
		var index: int = states.get_or_add(shot.state, states.size())
		if _shard > 0 and index % _shards != _shard - 1:
			continue
		if _only != "" and not (shot.name as String).contains(_only):
			continue
		var t0 := Time.get_ticks_msec()
		var r := await _take(shot)
		made[shot.name] = true
		results.append(r)
		if r.status != "same" or not (r.audit as Array).is_empty():
			failed += 1
		print("%-56s %-8s %5d ms%s" % [shot.name, r.status, Time.get_ticks_msec() - t0,
			(" %.3f%% changed" % (r.changed * 100.0)) if r.status == "changed" else ""])
		for problem: String in r.audit:
			print("    audit: ", problem)
	if _only == "" and _shard == 0 and DirAccess.dir_exists_absolute(_baseline):
		for f in DirAccess.get_files_at(_baseline):
			if f.ends_with(".png") and not made.has(f.get_basename()) and f.begins_with("motion-") == _motion:
				results.append({name = f.get_basename(), status = "missing", changed = 0.0, audit = []})
				failed += 1
				print("%-60s missing (no fixture renders it any more)" % f.get_basename())
	var file := "results-%d.json" % _shard if _shard > 0 else "results.json"
	var f := FileAccess.open(_out.path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify({
		channel_tolerance = CHANNEL_TOLERANCE, max_changed = MAX_CHANGED, results = results,
	}, "\t"))
	f.close()
	print("screens: %d pictures, %d not matching the baselines or with audit problems" % [results.size(), failed])
	get_tree().quit(1 if failed > 0 else 0)


func _take(shot: Dictionary) -> Dictionary:
	_reset_data()
	# Through the settings file too: the app applies its settings when it
	# starts, so setting Ui alone was undone (the light, high-contrast and UI
	# 1.5 pictures came out dark at 1.0x; fixed in S2).
	UserSettings.set_value(UserSettings.THEME, UiTokens.SCHEME_IDS[shot.scheme], _settings)
	UserSettings.set_value(UserSettings.UI_SCALE, shot.ui_size, _settings)
	UserSettings.set_value(UserSettings.WELCOMED, true, _settings)  # start_welcome shows it
	Ui.set_scheme(shot.scheme)
	Ui.set_ui_scale(shot.ui_size)
	var dp: Vector2i = shot.size
	get_window().size = dp
	get_tree().root.content_scale_size = dp
	await _frames(2)
	# Input mode is global: without this a state showed whatever the state
	# before it left (key hints, the composer bar), so a picture depended on
	# the order. Phones start on touch, larger windows on the mouse; a
	# fixture can still pick another mode.
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(get_viewport()) else InputMode.Kind.MOUSE
	InputMode.keys_or_pad_seen = false
	var fixtures := ScreenFixtures.new(self, _settings, _places)
	var main: Node = await fixtures.build(shot.state)
	# The start page turns on low-processor mode, which only draws when
	# something changes: frame_post_draw below would wait for seconds.
	OS.low_processor_usage_mode = false
	# Let every fade and slide finish (the longest Motion is 320 ms).
	await get_tree().create_timer(SETTLE_S).timeout
	await _frames(3)
	var img: Image
	var audit: PackedStringArray = []
	if shot.has("trigger"):
		img = await _strip(fixtures, main, shot.trigger)
	else:
		await RenderingServer.frame_post_draw
		img = get_viewport().get_texture().get_image()
		audit = UiAudit.all(get_tree().root) + UiAudit.contrast(get_tree().root, img)
		if shot.get("resize", false):
			await _resize_live(shot)
	_teardown(main)
	await _frames(2)
	var name: String = shot.name
	img.convert(Image.FORMAT_RGB8)
	img.save_png(_out.path_join("shots").path_join(name + ".png"))
	_check_live(shot, img, audit)
	var r := {name = name, state = shot.state, size = [dp.x, dp.y], audit = Array(audit), changed = 0.0}
	if shot.get("audit_only", false):
		r.status = "same"
		return r
	var base_path := _baseline.path_join(name + ".png")
	if not FileAccess.file_exists(base_path):
		r.status = "new"
		return r
	var base := Image.load_from_file(base_path)
	base.convert(Image.FORMAT_RGB8)
	if base.get_size() != img.get_size():
		r.status = "size"
		return r
	if base.get_data() == img.get_data():
		r.status = "same"
		return r
	var diff := _diff(base, img)
	r.changed = diff[0]
	r.status = "changed" if diff[0] > MAX_CHANGED else "same"
	if r.status == "changed":
		(diff[1] as Image).save_png(_out.path_join("diff").path_join(name + ".png"))
	return r


## Changes the UI size while the screen is open, as Settings does, and keeps
## the picture for _check_live().
func _resize_live(shot: Dictionary) -> void:
	Settings.set_value(UserSettings.UI_SCALE, ScreenFixtures.LARGE)
	await get_tree().create_timer(LIVE_SETTLE_S).timeout
	await _frames(3)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	_live[shot.state] = img


## A screen whose size changed while it was open looks like one opened at
## that size: a part that kept its old size is a problem.
func _check_live(shot: Dictionary, img: Image, audit: PackedStringArray) -> void:
	if not shot.get("large", false) or not _live.has(shot.state):
		return
	var live: Image = _live[shot.state]
	_live.erase(shot.state)
	if live.get_data() == img.get_data():
		return
	var diff := _diff(img, live)
	if diff[0] > MAX_CHANGED:
		audit.append("%.2f%% differs when the UI size changes while it is open (live/, diff/live-)" % (diff[0] * 100.0))
		live.save_png(_out.path_join("live").path_join(shot.name + ".png"))
		(diff[1] as Image).save_png(_out.path_join("diff").path_join("live-" + shot.name + ".png"))


## Runs `trigger` with Motion's clock held and returns its frames side by
## side: the first right after the trigger, then one every MOTION_STEP.
func _strip(fixtures: ScreenFixtures, main: Node, trigger: StringName) -> Image:
	Motion.reduce_motion = false
	Motion.manual = true
	var frames: Array[Image] = []
	fixtures.trigger(trigger, main)
	for i in ScreenFixtures.MOTION_FRAMES:
		if i > 0:
			Motion.step(ScreenFixtures.MOTION_STEP)
		await _frames(2)  # containers sort, overlays place themselves
		await RenderingServer.frame_post_draw
		frames.append(get_viewport().get_texture().get_image())
	Motion.step(10.0)  # everything to its end before teardown
	Motion.manual = false
	Motion.reduce_motion = true
	var w := frames[0].get_width()
	var h := frames[0].get_height()
	var k := maxi(1, ceili(float(w) / STRIP_FRAME_W))
	var fw := w / k
	var fh := h / k
	var strip := Image.create_empty(fw * frames.size(), fh, false, Image.FORMAT_RGB8)
	for i in frames.size():
		var f := frames[i]
		f.convert(Image.FORMAT_RGB8)
		f.resize(fw, fh, Image.INTERPOLATE_BILINEAR)
		strip.blit_rect(f, Rect2i(0, 0, fw, fh), Vector2i(i * fw, 0))
	return strip


## [share of changed pixels, a picture: the baseline faded, changes in red].
static func _diff(a: Image, b: Image) -> Array:
	var da := a.get_data()
	var db := b.get_data()
	var out := PackedByteArray()
	out.resize(da.size())
	var changed := 0
	var i := 0
	var n := da.size()
	while i < n:
		var hit := absi(da[i] - db[i]) > CHANNEL_TOLERANCE \
			or absi(da[i + 1] - db[i + 1]) > CHANNEL_TOLERANCE \
			or absi(da[i + 2] - db[i + 2]) > CHANNEL_TOLERANCE
		if hit:
			changed += 1
			out[i] = 255
			out[i + 1] = 40
			out[i + 2] = 90
		else:
			var grey := (da[i] + da[i + 1] + da[i + 2]) / 12 + 32
			out[i] = grey
			out[i + 1] = grey
			out[i + 2] = grey
		i += 3
	var img := Image.create_from_data(a.get_width(), a.get_height(), false, Image.FORMAT_RGB8, out)
	return [float(changed) / float(n / 3), img]


## A fresh settings file and places file for every picture.
func _reset_data() -> void:
	for p in [_settings, _places]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	Places.open(_places)


func _teardown(main: Node) -> void:
	if main:
		main.queue_free()
	# Kit overlays (dialogs, menus, snackbars) live in UiStack's layers.
	for layer: int in UiStack.Layer.values():
		var h := UiStack.host(layer)
		for c in h.get_children():
			c.queue_free()
	get_viewport().disable_3d = false
	Ui.set_space_accent(Color(0, 0, 0, 0))
	CreatorFixtures.reset()
	VisitFixtures.reset()


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


static func _arg(key: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.substr(key.length() + 3)
	return ""
