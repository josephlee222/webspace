class_name VisitScreen
extends Screen
## The first visit in a browser, over the space that is loading: who are you? A
## new name and avatar on the left, the app's QR code on the right (below, on a
## narrow screen). It can't be closed, only answered.

## The parts sit side by side from this width of the card on.
const SPLIT_MIN_DP := 480.0

var who: WhoFields
var intro: Label
var go_button: Button
var code: AppCodeView

var _scroll: ScrollContainer


func make_model() -> ScreenModel:
	return VisitModel.new()


func build() -> void:
	show_kind = Motion.Kind.RISE
	mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(B.scrim())
	var m := model as VisitModel
	intro = B.named(Text.wrapped("", &"small"), "Intro") as Label
	who = WhoFields.new(true)
	who.submitted.connect(go_in)
	go_button = B.named(B.button("Go in", &"filled", go_in, &"accent"), "GoIn") as Button
	go_button.focus_mode = Control.FOCUS_ALL
	code = AppCodeView.new(m.code)
	var fresh := B.vbox(&"md", [Text.wrapped("New here", &"heading"), intro, who, go_button])
	var app := B.vbox(&"md", [Text.wrapped("Have the app?", &"heading"), code])
	var parts := B.split(fresh, app)
	parts.min_dp = SPLIT_MIN_DP
	parts.gap = &"2xl"
	var card := B.named(B.card(B.vbox(&"lg", [Text.wrapped("Who is visiting?", &"title"), parts]), &"DialogPanel"), "Card") as PanelContainer
	var middle := B.align(B.inset(B.column(card, &"form"), [&"lg", &"none"]), &"fill", &"center")
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll = B.scroll(middle)
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_scroll)


func enter(_args: Dictionary) -> void:
	var m := model as VisitModel
	m.code.start()
	intro.text = tr("Pick a name and an avatar. This browser keeps nothing, so it asks again next time.") if m.forgets() \
		else tr("Pick a name and an avatar. This browser remembers you on %s.") % m.host()
	who.fill(m.fields())
	if InputMode.current != InputMode.Kind.TOUCH:
		who.name_field.edit.grab_focus.call_deferred()


func leave() -> void:
	(model as VisitModel).code.stop()


func go_in() -> void:
	(model as VisitModel).go_in(who.name_field.text, who.avatars.selected_id)
