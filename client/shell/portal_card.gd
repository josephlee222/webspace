class_name PortalCard
extends PanelContainer
## Portal preview (plan M3.4): when the avatar steps into a portal, show
## where it leads for `delay` seconds (title, host, thumbnail), then go.
## Stepping back out cancels. The host is always shown, and called out when
## the portal leads to another server, so a link cannot pass itself off as
## part of the current space.

signal going(portal: Portal)

@export var delay := 1.0

var runtime: SpaceRuntime
var portal: Portal
var title_label: Label
var host_label: Label
var thumb: TextureRect
var bar: ProgressBar

var _elapsed := 0.0


func _ready() -> void:
	name = "PortalCard"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 96)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	add_child(box)
	thumb = TextureRect.new()
	thumb.custom_minimum_size = Vector2(240, 135)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	box.add_child(thumb)
	title_label = Label.new()
	title_label.add_theme_font_size_override("font_size", 20)
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title_label)
	host_label = Label.new()
	host_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(host_label)
	bar = ProgressBar.new()
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(240, 6)
	box.add_child(bar)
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


func _on_entered(p: Portal) -> void:
	# A link to a spawn point in this space needs no card.
	if runtime.is_same_space(p.target):
		runtime.open_portal(p)
		return
	portal = p
	_elapsed = 0.0
	bar.value = 0.0
	thumb.texture = null
	title_label.text = p.title if p.title != "" else "Portal"
	_show_host(p.target)
	Motion.show(self, Motion.Kind.SLIDE_UP)
	set_process(true)
	runtime.preview(p.target)


func _on_exited(p: Portal) -> void:
	if p == portal:
		runtime.cancel_preview()
		_hide()


func _process(delta: float) -> void:
	_elapsed += delta
	bar.value = clampf(_elapsed / delay, 0.0, 1.0)
	if _elapsed >= delay and portal:
		var p := portal
		_hide()
		going.emit(p)
		runtime.open_portal(p)


func _on_preview(address: String, ok: bool, manifest: Dictionary, landed: String) -> void:
	if portal == null or address != portal.target:
		return
	if ok and landed != "":
		_show_host(landed)  # a redirect may have moved it to another server
	if ok and manifest.get("title", "") != "":
		title_label.text = manifest.title
	elif not ok:
		title_label.text = (portal.title if portal.title != "" else "Portal") + " (not answering)"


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
	var other: bool = here.is_empty() or here.get("origin", "") != t.get("origin", "")
	host_label.text = ("Another server: " if other else "") + host + ("" if t.get("secure", true) else " · not secure")
	host_label.add_theme_color_override(
		"font_color", Color(1.0, 0.8, 0.4) if other else Color(0.8, 0.85, 0.9)
	)


func _hide() -> void:
	if visible:
		Motion.hide(self, Motion.Kind.SLIDE_UP)
	portal = null
	set_process(false)
