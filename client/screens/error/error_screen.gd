class_name ErrorScreen
extends Screen
## The page shown when a space can't open (plan M6.16; a Screen since S4):
## an icon in the problem's colour, a title, one sentence that names the
## host and says what to do, up to two buttons and a "Details" banner that
## can be copied. ErrorModel holds the problem and runs the buttons; this
## only lays it out. It sits under the top bar (route host &"under_hud"),
## so Back and the address stay usable.
##
## Router.open(&"error", {kind, message, url}).

## Buttons stack below this width (dp).
const NARROW_DP := 520.0
const DISC_DP := 72.0
const ICON_DP := 36.0
## Widest the text gets, the room it keeps from the edges, and its least
## width (dp).
const TEXT_DP := 420.0
const EDGE_DP := 48.0
const TEXT_MIN_DP := 200.0
## Stacked buttons are this wide (dp).
const STACKED_DP := 260.0
## How much of the world shows through the page.
const SHADE_ALPHA := 0.92

var icon_disc: Thumbnail
var title_label: Label
var text_label: Label
var retry_label: Label
var buttons: BoxContainer
var details_button: Button
## The details (error code, host, message) and its Copy action.
var details: Banner
var details_label: Label
var copy_button: Button

var _shade: ColorRect
var _laid_out: Dictionary = {}  # the info laid out last


func make_model() -> ScreenModel:
	return ErrorModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_shade = B.named(ColorRect.new(), "Shade")
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.modulate.a = SHADE_ALPHA
	Ui.bleed(_shade)  # reaches under notches
	add_child(_shade)
	icon_disc = B.named(Thumbnail.make(Ui.color(&"bg"), DISC_DP * 0.5), "Icon")
	icon_disc.fallback_icon_dp = ICON_DP
	icon_disc.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	title_label = Text.wrapped("", &"HeadingLabel")
	text_label = Text.wrapped("", &"MutedLabel")
	retry_label = Text.caption("")
	for l: Label in [title_label, text_label, retry_label]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	buttons = B.named(BoxContainer.new(), "Buttons")
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	details_button = B.named(B.button("Details", &"TextButton"), "Details")
	details_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	details_button.toggle_mode = true
	details_button.toggled.connect(func(on: bool) -> void:
		details.visible = on
		_refresh_look())
	details = B.named(Banner.make(Banner.Kind.INFO, "", ErrorCatalog.ACTIONS.copy_details), "DetailsBanner")
	details.visible = false
	details.action_pressed.connect(func() -> void: model.run("copy_details"))
	details_label = details.label
	copy_button = details.action_button
	copy_button.tooltip_text = "Copy the details to send to the server's owner"
	var box := B.named(B.vbox(&"Loose", [icon_disc, title_label, text_label, retry_label, buttons,
		details_button, details]), "Box")
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	var center := B.center(box)
	B.expand(center, true)
	var scroll := B.scroll(center)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	resized.connect(_fit)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _refresh_look())
	Bind.on(self, Ui.colors_changed, _refresh_look)
	Bind.changed(self, model, _render)
	(model as ErrorModel).note.connect(func(text: String) -> void: Toast.say(self, text))


func enter(args: Dictionary) -> void:
	(model as ErrorModel).show_problem(args.get("kind", ""), args.get("message", ""), args.get("url", ""))
	details_button.button_pressed = false


func leave() -> void:
	(model as ErrorModel).stop()


## Goes at once: the next try's loading card takes its place.
func conceal() -> void:
	visible = false


func _process(delta: float) -> void:
	if is_open():
		(model as ErrorModel).tick(delta)


## The button with action `id`, or null.
func button(id: String) -> Button:
	return buttons.get_node_or_null(id) as Button


func _render() -> void:
	var m := model as ErrorModel
	retry_label.text = m.retry_text()
	retry_label.visible = retry_label.text != ""
	if m.info.is_empty() or m.info == _laid_out:
		return  # only the countdown moved
	_laid_out = m.info.duplicate()
	title_label.text = m.info.title
	text_label.text = m.info.text
	details_label.text = m.info.details
	for b in buttons.get_children():
		buttons.remove_child(b)
		b.queue_free()
	var actions: Array = m.info.actions
	for i in actions.size():
		var id: String = actions[i]
		var b := B.named(B.button(ErrorCatalog.ACTIONS.get(id, id), &"AccentButton" if i == 0 else &"Button",
			m.run.bind(id)), id) as Button
		buttons.add_child(b)
	_fit()


func _refresh_look() -> void:
	_shade.color = Ui.color(&"bg")
	var info: Dictionary = (model as ErrorModel).info
	details_button.icon = Ui.icon(&"chevron-down" if details_button.button_pressed else &"chevron-right", 18)
	if info.is_empty():
		return
	var tone := Ui.color(info.tone)
	var disc := Ui.color(&"bg").lerp(tone, 0.16)
	disc.a = 1.0
	icon_disc.custom_minimum_size = Vector2.ONE * Ui.dp(DISC_DP)
	icon_disc.tint = disc
	icon_disc.fallback_icon = info.icon
	icon_disc.fallback_icon_color = tone
	var w := minf(Ui.dp(TEXT_DP), maxf(size.x - Ui.dp(EDGE_DP), Ui.dp(TEXT_MIN_DP)))
	for c: Control in [title_label, text_label, details]:
		c.custom_minimum_size.x = w


## Buttons side by side when there's room, else stacked full width.
func _fit() -> void:
	buttons.vertical = size.x < Ui.dp(NARROW_DP)
	for b: Control in buttons.get_children():
		b.custom_minimum_size.x = Ui.dp(STACKED_DP) if buttons.vertical else 0.0
	_refresh_look()
