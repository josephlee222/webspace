class_name PortalCard
extends Control
## Portal preview: a view over PortalModel. When the avatar steps into a
## portal, `panel` shows where it leads (title, host, thumbnail) and counts
## down; Go now (Enter on desktop) skips the wait. The host is always shown,
## and a portal to another server carries an "Another server" badge, so a link
## cannot pass itself off as part of the current space. A paused countdown says
## why and offers Try anyway.
##
## Phones get a wide horizontal card (thumbnail left, Go now right); larger
## screens a column. Built from the UI kit: Thumbnail, Text, StatusChip,
## LinearProgress. The root fills the HUD and lets taps through; only `panel`
## shows and hides.

## Shown (true) or hidden (false): the HUD keeps its chrome up meanwhile.
signal shown_changed(on: bool)

## Picture sizes: phones (row) and larger screens (column).
const THUMB_COMPACT_DP := Vector2(128, 72)
const THUMB_DP := Vector2(240, 135)
## Phones: the gap below the card and the room kept at each side.
const EDGE_DP := 12.0
const SIDE_DP := 96.0
## Larger screens: the gap below the card.
const BOTTOM_DP := 96.0
const GO_WIDTH_DP := 96.0

var model := PortalModel.new()
var compact := false
var panel: PanelContainer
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

## Room to leave at the right on phones (the HUD's thumb buttons), px.
var right_clearance := 0.0
var _box: BoxContainer
var _open := false


## Settings > Controls > Portal countdown.
func bind_settings() -> void:
	model.bind_settings()


func _ready() -> void:
	name = "PortalCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	thumb = B.named(Thumbnail.new(), "Picture")
	thumb.radius_dp = UiTokens.RADIUS_MD
	badge = B.named(StatusChip.make("Another server", &"external-link", &"warn"), "AnotherServer")
	badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	title_label = B.named(Text.line("", &"title"), "Title")
	host_label = B.named(Text.line("", &"small"), "Host")
	bar = B.named(LinearProgress.new(), "Countdown")
	status_label = B.named(Text.caption(""), "Status")
	status_chip = B.named(StatusChip.make("", &"triangle-alert", &"warn"), "Paused")
	status_chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	status_chip.visible = false
	hint_label = B.named(Text.wrapped("", &"caption"), "Hint")
	go_button = B.named(B.button("Go now", &"filled", model.go_now, &"accent", "Go now (Enter)"), "GoNow")
	go_button.focus_mode = Control.FOCUS_NONE
	go_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	B.width(go_button, GO_WIDTH_DP)
	_box = BoxContainer.new()
	B.spacing(_box, &"lg")  # 16 dp either way
	B.add(_box, [thumb, B.expand(B.vbox(&"xs", [badge, title_label, host_label, bar, status_label, status_chip, hint_label])), go_button])
	panel = B.named(B.card(B.pad(&"md", _box)), "Panel")
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(panel)
	set_compact(AppState.compact)
	Bind.on(self, AppState.compact_changed, set_compact)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: set_compact(compact))
	set_process(false)
	model.changed.connect(_render)


## Phones: a wide row along the bottom; larger screens: a column.
func set_compact(on: bool) -> void:
	compact = on
	_box.vertical = not on
	# A card wider than its room on a small phone grows away from the thumb buttons.
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN if on else Control.GROW_DIRECTION_BOTH
	if on:
		B.size(thumb, THUMB_COMPACT_DP.x, THUMB_COMPACT_DP.y)
		panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, Ui.dp(EDGE_DP))
		panel.offset_left = Ui.dp(SIDE_DP)
		panel.offset_right = -maxf(Ui.dp(SIDE_DP), right_clearance)
	else:
		B.size(thumb, THUMB_DP.x, THUMB_DP.y)
		panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, Ui.dp(BOTTOM_DP))
	# Only the bottom edge is set and the content makes the height: a height set
	# here would keep what the hint asks for before it has a width to wrap at.
	panel.offset_top = panel.offset_bottom
	Motion.moved_rest(panel)
	go_button.size_flags_horizontal = Control.SIZE_SHRINK_END if on else Control.SIZE_FILL


## Keeps the phone card clear of `px` at the right edge (thumb buttons).
func set_right_clearance(px: float) -> void:
	right_clearance = px
	if compact:
		set_compact(true)


## The card is showing (or on its way in).
func is_open() -> bool:
	return _open


func _render() -> void:
	var m := model
	if m.is_open():
		badge.visible = m.other_server
		title_label.text = m.title
		host_label.text = m.host
		thumb.texture = m.picture
		thumb.tint = m.tint
		bar.color = m.accent
		bar.value = 0.0 if m.paused else m.progress()
		status_label.text = m.status_text()
		status_chip.text = status_label.text
		status_chip.icon_name = m.status_icon()
		hint_label.text = m.hint_text()
		go_button.text = m.action_text()
		bar.visible = not m.paused
		status_label.visible = not m.paused
		status_chip.visible = m.paused
	set_process(m.counting())
	if m.is_open() == _open:
		return
	_open = m.is_open()
	shown_changed.emit(_open)  # first: the HUD sets the right edge, and the motion ends where it finds the card
	if _open:
		Motion.show(panel, Motion.Kind.SLIDE_UP)
	else:
		Motion.hide(panel, Motion.Kind.SLIDE_UP)


func _process(delta: float) -> void:
	model.tick(delta)


## Before the chat, which opens on Enter too: with the card up, Enter goes.
func _shortcut_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if _open and k and k.pressed and not k.echo and k.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		model.go_now()
		get_viewport().set_input_as_handled()
