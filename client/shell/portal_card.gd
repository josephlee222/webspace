class_name PortalCard
extends PanelContainer
## Portal preview (plans M3.4, M6.11): when the avatar steps into a portal,
## show where it leads (title, host, thumbnail) and go after `delay` seconds
## (Settings > Portal countdown, 0 to 3 s). Go now (Enter on desktop) skips
## the wait; stepping back out cancels. The host is always shown, and a
## portal to another server carries an "Another server" badge, so a link
## cannot pass itself off as part of the current space. A portal that is not
## answering, or not secure (plain http on a local network), pauses the
## countdown and asks: Try anyway.
##
## Phones get a wide horizontal card (thumbnail left, Go now right); larger
## screens a column.

signal going(portal: Portal)
## Shown (true) or hidden (false): the HUD keeps its chrome up meanwhile.
signal shown_changed(on: bool)

@export var delay := 1.0

var runtime: SpaceRuntime
var portal: Portal
var compact := false
var title_label: Label
var host_label: Label
var badge: Label
var status_label: Label
var hint_label: Label
var thumb: TextureRect
var bar: ProgressBar
var go_button: Button

var paused := false
var _elapsed := 0.0
var _box: BoxContainer
var _text: VBoxContainer
var _why := ""  # "not answering" / "not secure" while paused


func _ready() -> void:
	name = "PortalCard"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"Card"
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	_box = BoxContainer.new()
	_box.add_theme_constant_override("separation", roundi(Ui.dp(12)))
	add_child(_box)
	thumb = TextureRect.new()
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_box.add_child(thumb)
	_text = VBoxContainer.new()
	_text.add_theme_constant_override("separation", roundi(Ui.dp(4)))
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_child(_text)
	badge = Label.new()
	badge.name = "AnotherServer"
	badge.text = "Another server"
	badge.theme_type_variation = &"CaptionLabel"
	badge.add_theme_color_override("font_color", Ui.color(&"warn"))
	_text.add_child(badge)
	title_label = Label.new()
	title_label.theme_type_variation = &"TitleLabel"
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_text.add_child(title_label)
	host_label = Label.new()
	host_label.theme_type_variation = &"MutedLabel"
	_text.add_child(host_label)
	bar = ProgressBar.new()
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size.y = Ui.dp(4)
	_text.add_child(bar)
	status_label = Label.new()
	status_label.theme_type_variation = &"CaptionLabel"
	_text.add_child(status_label)
	hint_label = Label.new()
	hint_label.theme_type_variation = &"CaptionLabel"
	hint_label.modulate = Ui.color(&"muted")
	_text.add_child(hint_label)
	go_button = Button.new()
	go_button.name = "GoNow"
	go_button.theme_type_variation = &"AccentButton"
	go_button.text = "Go now"
	go_button.tooltip_text = "Go now (Enter)"
	go_button.focus_mode = Control.FOCUS_NONE
	go_button.mouse_filter = Control.MOUSE_FILTER_STOP
	go_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	go_button.custom_minimum_size = Vector2(Ui.dp(96), Ui.dp(Ui.MIN_TOUCH))
	go_button.pressed.connect(go_now)
	_box.add_child(go_button)
	set_compact(false)
	set_process(false)
	if runtime:
		attach(runtime)


func attach(rt: SpaceRuntime) -> void:
	runtime = rt
	if not is_node_ready():
		return
	rt.portal_entered.connect(_on_entered)
	rt.portal_exited.connect(_on_exited)
	rt.preview_ready.connect(_on_preview)
	rt.preview_thumbnail.connect(_on_thumbnail)
	rt.state_changed.connect(func(_s: SpaceRuntime.State) -> void: _hide())


## Phones: a wide row along the bottom; larger screens: a column.
func set_compact(on: bool) -> void:
	compact = on
	_box.vertical = not on
	if on:
		thumb.custom_minimum_size = Vector2(Ui.dp(128), Ui.dp(72))
		set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, Ui.dp(12))
		offset_left = Ui.dp(96)
		offset_right = -Ui.dp(96)
	else:
		thumb.custom_minimum_size = Vector2(Ui.dp(240), Ui.dp(135))
		set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, Ui.dp(96))
	go_button.size_flags_horizontal = Control.SIZE_SHRINK_END if on else Control.SIZE_FILL


## Goes through the portal now (Go now, Try anyway, Enter).
func go_now() -> void:
	if portal == null:
		return
	var p := portal
	_hide()
	going.emit(p)
	runtime.open_portal(p)


func _on_entered(p: Portal) -> void:
	Haptics.bump()
	# A link to a spawn point in this space needs no card.
	if runtime.is_same_space(p.target):
		runtime.open_portal(p)
		return
	portal = p
	_elapsed = 0.0
	paused = false
	_why = ""
	bar.value = 0.0
	thumb.texture = null
	title_label.text = p.title if p.title != "" else "Portal"
	_show_host(p.target)
	if _why == "" and delay <= 0.0:
		go_now()  # Settings > Portal countdown: Instant
		return
	_update_status()
	Motion.show(self, Motion.Kind.SLIDE_UP)
	shown_changed.emit(true)
	set_process(not paused)
	runtime.preview(p.target)


func _on_exited(p: Portal) -> void:
	if p == portal:
		runtime.cancel_preview()
		_hide()


func _process(delta: float) -> void:
	if paused:
		return
	_elapsed += delta
	bar.value = clampf(_elapsed / maxf(delay, 0.001), 0.0, 1.0)
	_update_status()
	if _elapsed >= delay and portal:
		go_now()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if visible and portal and k and k.pressed and not k.echo and k.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		go_now()
		get_viewport().set_input_as_handled()


func _on_preview(address: String, ok: bool, manifest: Dictionary, landed: String) -> void:
	if portal == null or address != portal.target:
		return
	if ok and landed != "":
		_show_host(landed)  # a redirect may have moved it to another server
	if ok and manifest.get("title", "") != "":
		title_label.text = manifest.title
	elif not ok:
		_pause("not answering")


func _on_thumbnail(address: String, path: String) -> void:
	if portal == null or address != portal.target:
		return
	# Decode off the main thread; only the texture upload happens here.
	var want := address
	WorkerThreadPool.add_task(func() -> void:
		var img := Image.load_from_file(path)
		if img and not img.is_empty():
			_set_thumb.call_deferred(want, img)
	)


func _set_thumb(address: String, img: Image) -> void:
	if portal and address == portal.target:
		thumb.texture = ImageTexture.create_from_image(img)


func _show_host(target: String) -> void:
	var t: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", target)
	var here: Dictionary = {}
	if runtime.current_url != "":
		here = ClassDB.class_call_static("WebspaceUrl", "parse", runtime.current_url)
	var host: String = t.get("host", "?")
	if t.get("port", 443) not in [80, 443]:
		host += ":%d" % t.port
	var secure: bool = t.get("secure", true)
	badge.visible = here.is_empty() or here.get("origin", "") != t.get("origin", "")
	host_label.text = host + ("" if secure else " · not secure")
	# Plain http within the same plain-http server is that server's normal;
	# leaving for plain http elsewhere, or from https, needs a yes.
	if not secure and (badge.visible or here.get("secure", true)):
		_pause("not secure")


## Stops the countdown until the person chooses: Try anyway or step back.
func _pause(why: String) -> void:
	paused = true
	_why = why
	set_process(false)
	bar.value = 0.0
	_update_status()


func _update_status() -> void:
	if paused:
		status_label.text = "Not answering" if _why == "not answering" else "Not secure"
		status_label.add_theme_color_override("font_color", Ui.color(&"warn"))
		hint_label.text = "Paused until you choose · step back to stay here"
		go_button.text = "Try anyway"
		bar.visible = false
	else:
		status_label.text = "Going in %.1f s" % maxf(delay - _elapsed, 0.0)
		status_label.remove_theme_color_override("font_color")
		hint_label.text = "Step back to cancel"
		go_button.text = "Go now"
		bar.visible = true


func _hide() -> void:
	if visible:
		Motion.hide(self, Motion.Kind.SLIDE_UP)
		shown_changed.emit(false)
	portal = null
	paused = false
	set_process(false)
