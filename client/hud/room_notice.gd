class_name RoomNotice
extends Control
## Problems with the room while the space itself stays open:
##   - connection_lost: a slim banner under the top bar, "Connection lost ·
##     reconnecting in 3 s" with Retry now; it goes by itself on rejoin.
##   - the rest (password, removed, not allowed, open elsewhere, full): a
##     card at the bottom with the catalogue's two actions. The space keeps
##     running behind it, so "Keep exploring" only closes the card.
## A view over RoomModel (texts from ErrorCatalog). Put `banner` in the
## HUD's BANNER slot; the owner tracks it on UiStack's DIALOG layer. The
## card stays a card, not a Dialog: it must not block the space behind it.

signal home_requested

## Card width: at most MAX, else the space less MARGIN, at least MIN.
const CARD_MAX_DP := 440.0
const CARD_MIN_DP := 240.0
const CARD_MARGIN_DP := 24.0
## The card's padding on both sides (Pad16), for the text's wrap width.
const CARD_PAD_DP := 32.0
const BOTTOM_DP := 16.0
const ICON_DP := 22

var model := RoomModel.new()
var banner: Banner
var banner_label: Label
var card: Card
var card_icon: TextureRect
var card_title: Label
var card_text: Label
var password: TextField
var actions: HBoxContainer
## The problem shown, "" when none.
var kind: String:
	get:
		return model.kind


func _init() -> void:
	name = "RoomNotice"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	model.changed.connect(_render)
	model.home_requested.connect(home_requested.emit)
	_build_banner()
	_build_card()


func _ready() -> void:
	set_process(false)
	Bind.layout(self, _size_card)


func _build_banner() -> void:
	banner = Banner.make(&"warn", "", ErrorCatalog.ACTIONS.retry_now)
	banner.name = "RoomBanner"
	banner.visible = false
	banner.action_button.name = "RetryNow"
	banner.action_pressed.connect(func() -> void: run("retry_now"))
	banner_label = banner.label
	add_child(banner)


func _build_card() -> void:
	card_icon = TextureRect.new()
	card_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	card_title = B.named(Text.title(""), "Title")
	card_text = B.named(Text.wrapped("", &"small"), "Text")
	# Show/hide comes with the kit field; Enter joins.
	password = B.named(TextField.new(), "Password")
	password.secret = true
	password.placeholder = "Room password"
	password.edit.accessibility_name = "Room password"
	password.submitted.connect(func(_t: String) -> void: run("enter_password"))
	actions = B.hbox()
	actions.alignment = BoxContainer.ALIGNMENT_END
	card = B.named(Card.new(), "RoomCard")
	card.clickable = false
	card.visible = false
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE)
	card.grow_horizontal = Control.GROW_DIRECTION_BOTH
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	card.add_child(B.pad(&"lg", B.vbox(&"", [
		B.hbox(&"", [card_icon, card_title]), card_text, password, actions])))
	add_child(card)


## Shows `problem_kind` (PresenceSync.problem); "ok" clears it.
func show_problem(problem_kind: String, message: String) -> void:
	model.set_problem(problem_kind, message)


func close() -> void:
	model.clear()


func _render() -> void:
	set_process(model.lost())
	if model.lost():
		card.visible = false
		_update_banner()
		if not banner.visible:
			Motion.show(banner, Motion.Kind.DROP)
		return
	banner.visible = false
	if model.kind == "":
		if card.visible:
			Motion.hide(card, Motion.Kind.FADE, Motion.FAST)
		return
	_show_card(model.info)


func _show_card(info: Dictionary) -> void:
	B.icon(card_icon, info.icon, ICON_DP)
	card_icon.modulate = Ui.tone(info.tone, &"fill")
	card_title.text = info.title
	card_text.text = info.text
	password.visible = model.kind == "needs_password"
	password.text = ""
	for b in actions.get_children():
		actions.remove_child(b)
		b.queue_free()
	var list: Array = info.actions
	for i in list.size():
		var id: String = list[list.size() - 1 - i]  # primary last, at the right
		var tone := &"accent" if id == list[0] else &"neutral"
		actions.add_child(B.named(B.button(ErrorCatalog.ACTIONS.get(id, id), &"filled", run.bind(id), tone), id))
	_size_card()
	_fit_card.call_deferred()  # again once wrapped text knows its height
	UiStack.raise(self)
	Motion.show(card, Motion.Kind.FADE)  # no slide: _fit_card moves it once more
	if password.visible and not Platform.is_mobile():
		password.edit.grab_focus.call_deferred()


func _size_card() -> void:
	card.custom_minimum_size.x = minf(Ui.dp(CARD_MAX_DP), maxf(size.x - Ui.dp(CARD_MARGIN_DP), Ui.dp(CARD_MIN_DP)))
	# Wrapping labels need a width up front, or they measure one word wide.
	card_text.custom_minimum_size.x = card.custom_minimum_size.x - Ui.dp(CARD_PAD_DP)
	_fit_card()


## Sizes the card to its contents (it never shrinks by itself), BOTTOM_DP
## above the bottom edge, centred.
func _fit_card() -> void:
	card.offset_left = 0.0
	card.offset_right = 0.0
	card.offset_bottom = -Ui.dp(BOTTOM_DP)
	card.offset_top = card.offset_bottom
	card.reset_size()


## The card is open (Android Back closes it first).
func is_open() -> bool:
	return card.visible


## The button for action `id` on the card or banner, or null.
func button(id: String) -> Button:
	if id == "retry_now" and banner.visible:
		return banner.find_child("RetryNow", true, false) as Button
	return actions.get_node_or_null(id) as Button


func run(id: String) -> void:
	var text := password.text
	if id == "enter_password":
		if text == "":
			return
		password.text = ""
	model.run(id, text)


func _process(delta: float) -> void:
	model.tick(delta)
	_update_banner()


func _update_banner() -> void:
	banner_label.text = model.banner_text()
