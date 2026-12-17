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
## screens a column. Built from the UI kit (U3): Thumbnail, Text,
## StatusChip, LinearProgress.

signal going(portal: Portal)
## Shown (true) or hidden (false): the HUD keeps its chrome up meanwhile.
signal shown_changed(on: bool)

@export var delay := 1.0

var runtime: SpaceRuntime
var portal: Portal
var compact := false
var title_label: Label
var host_label: Label
## "Another server" (a portal leaving this origin).
var badge: StatusChip
## The countdown ("Going in 0.6 s"), or why it is paused as a warning chip.
var status_label: Label
var status_chip: StatusChip
var hint_label: Label
var thumb: Thumbnail
var bar: LinearProgress
var go_button: Button

var paused := false
## Room to leave at the right on phones (the HUD's thumb buttons), px.
var right_clearance := 0.0
var _elapsed := 0.0
var _box: BoxContainer
var _text: VBoxContainer
var _why := ""  # "not answering" / "not secure" while paused


## Settings > Controls > Portal countdown.
func bind_settings() -> void:
	Settings.on(UserSettings.PORTAL_DELAY, func(v: Variant) -> void: delay = float(v))


func _ready() -> void:
	name = "PortalCard"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"Card"
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	var pad := MarginContainer.new()
	pad.theme_type_variation = &"Pad12"
	add_child(pad)
	_box = BoxContainer.new()
	_box.theme_type_variation = &"LooseHBox"  # 16 dp either way
	pad.add_child(_box)
	thumb = Thumbnail.new()
	thumb.name = "Picture"
	thumb.radius_dp = UiTokens.RADIUS_MD
	_box.add_child(thumb)
	_text = VBoxContainer.new()
	_text.theme_type_variation = &"SnugVBox"
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_box.add_child(_text)
	badge = StatusChip.make("Another server", &"external-link", &"warn")
	badge.name = "AnotherServer"
	badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_text.add_child(badge)
	title_label = Text.line("", &"TitleLabel")
	title_label.name = "Title"
	_text.add_child(title_label)
	host_label = Text.line("", &"MutedLabel")
	host_label.name = "Host"
	_text.add_child(host_label)
	bar = LinearProgress.new()
	bar.name = "Countdown"
	_text.add_child(bar)
	status_label = Text.caption("")
	status_label.name = "Status"
	_text.add_child(status_label)
	status_chip = StatusChip.make("", &"triangle-alert", &"warn")
	status_chip.name = "Paused"
	status_chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	status_chip.visible = false
	_text.add_child(status_chip)
	hint_label = Text.caption("")
	hint_label.name = "Hint"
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
	set_compact(AppState.compact)
	Bind.on(self, AppState.compact_changed, set_compact)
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
		offset_right = -maxf(Ui.dp(96), right_clearance)
	else:
		thumb.custom_minimum_size = Vector2(Ui.dp(240), Ui.dp(135))
		set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, Ui.dp(96))
	go_button.size_flags_horizontal = Control.SIZE_SHRINK_END if on else Control.SIZE_FILL


## Keeps the phone card clear of `px` at the right edge (thumb buttons).
func set_right_clearance(px: float) -> void:
	right_clearance = px
	if compact:
		set_compact(true)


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
	thumb.tint = Places.tint(p.target)  # until the preview's picture, if it has one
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
		status_chip.text = status_label.text
		status_chip.icon_name = &"wifi-off" if _why == "not answering" else &"lock-open"
		hint_label.text = "Paused until you choose · step back to stay here"
		go_button.text = "Try anyway"
	else:
		status_label.text = "Going in %.1f s" % maxf(delay - _elapsed, 0.0)
		hint_label.text = "Step back to cancel"
		go_button.text = "Go now"
	bar.visible = not paused
	status_label.visible = not paused
	status_chip.visible = paused


func _hide() -> void:
	if visible:
		Motion.hide(self, Motion.Kind.SLIDE_UP)
		shown_changed.emit(false)
	portal = null
	paused = false
	set_process(false)
