class_name CreatorRemixView
extends VBoxContainer
## The Publish sheet's part about remixing (over CreatorRemix): who may remix
## the space, whether its credits name its maker, the open requests with
## Allow and Not now, and the people allowed, whom the maker can take off
## again.

const AVATAR_DP := 36.0
## What each choice is called, in Contract.REMIX_WHO's order.
const CHOICES := ["Nobody", "People I allow", "Anyone"]

var model: CreatorModel
var who: SegmentedControl
var details: VBoxContainer
var credit: ToggleRow
var asks_box: VBoxContainer
var asks_title: Label
var asks: VBoxContainer
var allowed_box: VBoxContainer
var allowed_title: Label
var allowed: VBoxContainer
var _shown := []  # [space hash, busy] the rows show


func _init(m: CreatorModel) -> void:
	name = "Remix"
	B.spacing(self, &"md")
	model = m
	who = B.named(SegmentedControl.make(CHOICES), "Who") as SegmentedControl
	who.selected.connect(func(i: int) -> void: _remix().choose(Contract.REMIX_WHO[i]))
	credit = ToggleRow.new(tr("Credit me by name"), true, " ")
	credit.name = "Credit"
	B.data(credit.hint_label)
	credit.toggled.connect(func(on: bool) -> void:
		if on != _remix().credited():
			_remix().set_credited(on))
	var means := Text.wrapped(tr(
		"A remix is a copy they can change and publish as their own. It always says it came from yours. They also see everything in it, such as quiz answers."
		), &"caption")
	details = B.named(B.vbox(&"md", [means, credit]), "Details") as VBoxContainer
	asks_title = B.data(Text.heading("")) as Label
	asks = B.named(B.vbox(&"md"), "Asks") as VBoxContainer
	asks_box = B.vbox(&"sm", [asks_title, asks])
	allowed_title = B.data(Text.heading("")) as Label
	allowed = B.named(B.vbox(&"xxs"), "Allowed") as VBoxContainer
	allowed_box = B.vbox(&"xs", [allowed_title, allowed])
	B.add(self, [Text.heading(tr("Who may remix this")), who, details, asks_box, allowed_box])


func _remix() -> CreatorRemix:
	return model.publisher.remix


## Shows what the publisher last read of the space; hidden where this person
## has no say in it.
func show_space() -> void:
	var p := model.publisher
	visible = p != null and not p.link.is_empty() and p.remix.can_choose()
	if not visible:
		return
	var shown := [p.space.hash(), p.busy()]
	if shown == _shown:
		return
	_shown = shown
	var r := p.remix
	who.index = maxi(Contract.REMIX_WHO.find(r.who()), 0)
	for b in who.buttons:
		b.disabled = p.busy()
	details.visible = r.who() != CreatorRemix.NOBODY
	credit.check.set_pressed_no_signal(r.credited())
	credit.check.disabled = p.busy()
	var title := String(p.space.get("title", ""))
	credit.hint_label.text = tr("Shown as “Remixed from %s by %s”") % [title, r.credit_name()] if r.credited() \
		else tr("Shown as “Remixed from %s”") % title
	_clear(asks)
	var open := r.asks()
	asks_box.visible = not open.is_empty()
	asks_title.text = tr("Asked to remix (%d)") % open.size()
	for a in open:
		asks.add_child(_ask(a, p.busy()))
	_clear(allowed)
	var may := r.allowed()
	allowed_box.visible = not may.is_empty() and r.who() == CreatorRemix.ALLOWED
	allowed_title.text = tr("Allowed (%d)") % may.size()
	for a in may:
		allowed.add_child(_allowed(a, p.busy()))


## A request: who, what they wrote, and the two answers.
func _ask(a: Dictionary, busy: bool) -> Control:
	var not_now := B.button(tr("Not now"), &"plain", func() -> void: _remix().answer(a.key, false), &"accent")
	var allow := B.named(B.button(tr("Allow"), &"outline", func() -> void: _remix().answer(a.key, true)), "Allow") as Button
	not_now.disabled = busy
	allow.disabled = busy
	var words := B.vbox(&"xxs", [B.hbox(&"sm", [B.expand(B.data(Text.line(a.name))), B.data(Text.caption(a.when))])])
	if a.message != "":
		words.add_child(B.data(Text.wrapped(a.message, &"caption")))
	var buttons := B.hbox(&"xs", [B.spacer(), not_now, allow])
	return B.named(B.hbox(&"lg", [B.align(Avatar.of(a.name, a.key, AVATAR_DP), &"start", &"start"),
		B.expand(B.vbox(&"xs", [words, buttons]))]), "Ask_" + String(a.key).left(8)) as Control


func _allowed(a: Dictionary, busy: bool) -> ListRow:
	var row := B.named(B.data(ListRow.make(a.name, a.when)), "Allowed_" + String(a.key).left(8)) as ListRow
	row.clickable = false
	row.set_leading(Avatar.of(a.name, a.key, AVATAR_DP))
	var stop := IconButton.make(&"user-x", tr("Stop allowing %s") % a.name, func() -> void: _remix().answer(a.key, false))
	stop.disabled = busy
	row.add_trailing(stop)
	return row


static func _clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
