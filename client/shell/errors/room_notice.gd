class_name RoomNotice
extends Control
## Problems with the room while the space itself stays open (plan M6.16):
##   - connection_lost: a slim banner under the top bar, "Connection lost ·
##     reconnecting in 3 s" with Retry now; it goes by itself on rejoin.
##   - the rest (password, removed, not allowed, open elsewhere, full): a
##     card at the bottom with the catalogue's two actions. The space keeps
##     running behind it, so "Keep exploring" only closes the card.
## Texts come from ErrorCatalog. Put `banner` in the HUD's BANNER slot.

signal home_requested

var presence: PresenceSync
var banner: PanelContainer
var banner_label: Label
var card: PanelContainer
var card_icon: TextureRect
var card_title: Label
var card_text: Label
var password: LineEdit
var actions: HBoxContainer
var kind := ""  # the problem shown, "" when none

var _title := ""
var _host := ""
var _countdown := 0.0


func _init() -> void:
	name = "RoomNotice"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_to_group(&"back_closable")
	_build_banner()
	_build_card()


func _ready() -> void:
	set_process(false)


func attach(p: PresenceSync) -> void:
	presence = p
	p.problem.connect(show_problem)
	if p.runtime:
		p.runtime.loaded.connect(func(url: String, manifest: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void:
			_title = String(manifest.get("title", ""))
			_host = url
			close())


func _build_banner() -> void:
	banner = PanelContainer.new()
	banner.name = "RoomBanner"
	banner.theme_type_variation = &"Toast"
	banner.visible = false
	banner.mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	banner.add_child(row)
	banner_label = Label.new()
	banner_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(banner_label)
	var retry := Button.new()
	retry.name = "RetryNow"
	retry.theme_type_variation = &"FlatButton"
	retry.text = ErrorCatalog.ACTIONS.retry_now
	retry.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	retry.add_theme_color_override("font_color", Ui.color(&"link"))
	retry.pressed.connect(func() -> void: run("retry_now"))
	row.add_child(retry)
	add_child(banner)


func _build_card() -> void:
	card = PanelContainer.new()
	card.name = "RoomCard"
	card.theme_type_variation = &"Card"
	card.visible = false
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
	card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(card)
	var pad := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, roundi(Ui.dp(16)))
	card.add_child(pad)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	pad.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", roundi(Ui.dp(10)))
	box.add_child(head)
	card_icon = TextureRect.new()
	card_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	head.add_child(card_icon)
	card_title = Label.new()
	card_title.theme_type_variation = &"TitleLabel"
	head.add_child(card_title)
	card_text = Label.new()
	card_text.theme_type_variation = &"MutedLabel"
	card_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(card_text)
	password = LineEdit.new()
	password.name = "Password"
	password.secret = true
	password.placeholder_text = "Room password"
	password.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	password.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_PASSWORD
	password.text_submitted.connect(func(_t: String) -> void: run("enter_password"))
	box.add_child(password)
	actions = HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	box.add_child(actions)


## Shows `problem_kind` (PresenceSync.problem); "ok" clears it.
func show_problem(problem_kind: String, message: String) -> void:
	if problem_kind == "ok":
		close()
		return
	kind = problem_kind
	var info := ErrorCatalog.describe(problem_kind, _host, message, {"title": _title})
	if problem_kind == "connection_lost":
		card.visible = false
		_countdown = PresenceSync.REJOIN_AFTER_S
		set_process(true)
		_update_banner()
		if not banner.visible:
			Motion.show(banner, Motion.Kind.DROP)
		return
	banner.visible = false
	set_process(false)
	card_icon.texture = Ui.icon(info.icon, 22)
	card_icon.modulate = Ui.color(info.tone)
	card_title.text = info.title
	card_text.text = info.text
	password.visible = problem_kind == "needs_password"
	password.text = ""
	for b in actions.get_children():
		actions.remove_child(b)
		b.queue_free()
	var list: Array = info.actions
	for i in list.size():
		var id: String = list[list.size() - 1 - i]  # primary last, at the right
		var b := Button.new()
		b.name = id
		b.text = ErrorCatalog.ACTIONS.get(id, id)
		b.theme_type_variation = &"AccentButton" if id == list[0] else &""
		b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		b.pressed.connect(run.bind(id))
		actions.add_child(b)
	card.custom_minimum_size.x = minf(Ui.dp(440), maxf(size.x - Ui.dp(24), Ui.dp(240)))
	# Wrapping labels need a width up front, or they measure one word wide.
	card_text.custom_minimum_size.x = card.custom_minimum_size.x - Ui.dp(32)
	_fit_card()
	_fit_card.call_deferred()  # again once wrapped text knows its height
	Motion.show(card, Motion.Kind.FADE)  # no slide: _fit_card moves it once more
	if password.visible and not Platform.is_mobile():
		password.grab_focus.call_deferred()


## Sizes the card to its contents (it never shrinks by itself), 16 dp above
## the bottom edge, centred.
func _fit_card() -> void:
	card.offset_left = 0.0
	card.offset_right = 0.0
	card.offset_bottom = -Ui.dp(16)
	card.offset_top = card.offset_bottom
	card.reset_size()


func close() -> void:
	kind = ""
	set_process(false)
	banner.visible = false
	if card.visible:
		Motion.hide(card, Motion.Kind.FADE, Motion.FAST)


## The card is open (Android Back closes it first).
func is_open() -> bool:
	return card.visible


## The button for action `id` on the card or banner, or null.
func button(id: String) -> Button:
	if id == "retry_now" and banner.visible:
		return banner.find_child("RetryNow", true, false) as Button
	return actions.get_node_or_null(id) as Button


func run(id: String) -> void:
	match id:
		"retry_now":
			close()
			if presence:
				presence.rejoin()
		"enter_password":
			if presence and password.text != "":
				presence.submit_password(password.text)
				password.text = ""
				close()
		"explore_alone", "leave":
			if presence:
				presence.leave()
			close()
			if id == "leave":
				home_requested.emit()
		"keep_exploring":
			close()
		"start_page":
			close()
			home_requested.emit()


func _process(delta: float) -> void:
	_countdown = maxf(_countdown - delta, 0.0)
	_update_banner()


func _update_banner() -> void:
	banner_label.text = "Connection lost · reconnecting in %d s" % ceili(_countdown) if _countdown > 0.0 else "Connection lost · reconnecting…"
