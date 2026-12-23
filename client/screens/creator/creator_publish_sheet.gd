class_name CreatorPublishSheet
extends Sheet
## Test on server and Publish (docs/creating.md "Test and publish"), over the
## editor's CreatorPublisher: where the space goes (a server this person may
## publish to and an address there), what the checks and the server's build
## found (CreatorReportView), Test on server and Publish, then the share link,
## who may remix it (CreatorRemixView), the revisions and the editors (CreatorRevisionsView), and Delete from the
## server.

signal show_checks
signal add_server_pressed
signal conflict_found
signal delete_pressed

const SIDE_DP := 400.0

var model: CreatorModel
var status: VBoxContainer
var status_text: Label
var status_bar: LinearProgress
var failure: Banner
var no_server: EmptyState
var choose_box: VBoxContainer
var server_button: Button
var address: TextField
var use_address: Button
var where_box: VBoxContainer
var where_label: Label
var copy_link: IconButton
var change: Button
var report: CreatorReportView
var test: Button
var publish: Button
var buttons: WrapRow
var published: Banner
var remix: CreatorRemixView
var revisions: CreatorRevisionsView
var delete: Button
var _origin := ""
var _stand_ins := 0  # Try a round: how many join the test
var _shown_conflict := false


func _init(m: CreatorModel) -> void:
	super()
	model = m
	name = "Publish"
	title = tr("Publish")
	side_width = SIDE_DP
	sheet_fraction = 0.8
	status_text = B.named(Text.body(""), "Step") as Label
	status_bar = LinearProgress.new()
	status = B.named(B.vbox(&"xs", [status_text, status_bar]), "Status") as VBoxContainer
	failure = B.named(Banner.make(&"danger", ""), "Failure") as Banner
	B.data(failure.label)
	no_server = EmptyState.make(&"server-crash", tr("No server yet"),
		tr("A server's host can invite you to make spaces there: open the invite link they send you."), tr("Add a server"))
	no_server.name = "NoServer"
	no_server.action_pressed.connect(func() -> void: add_server_pressed.emit())
	_build_choose()
	_build_where()
	report = CreatorReportView.new()
	report.show_checks.connect(func() -> void: show_checks.emit())
	test = B.named(B.button(tr("Test on server"), &"outline", _test), "TestButton") as Button
	B.icon(test, &"flask-conical", 18)
	publish = B.named(B.button(tr("Publish"), &"filled", _publish.bind(false), &"accent"), "PublishButton") as Button
	B.icon(publish, &"upload", 18)
	buttons = B.named(B.wrap_row(&"", [B.expand(test), B.expand(publish)]), "Buttons") as WrapRow
	published = B.named(Banner.make(&"good", "", tr("Copy link")), "Published") as Banner
	published.action_pressed.connect(_copy_link)
	remix = CreatorRemixView.new(m)
	revisions = CreatorRevisionsView.new(m)
	delete = B.named(B.button(tr("Delete from the server"), &"plain", func() -> void: delete_pressed.emit(), &"danger"),
		"DeleteButton") as Button
	B.icon(delete, &"trash-2", 18)
	delete.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var body := B.named(B.vbox(&"2xl", [status, failure, published, no_server, choose_box, where_box, report, buttons,
		remix, revisions, delete, B.gap(&"sm")]), "Body") as VBoxContainer
	content.add_child(B.expand(B.scroll(body), true))
	fit_to = body


func _build_choose() -> void:
	server_button = B.named(B.data(B.button("", &"outline", _pick_server)), "Server") as Button
	B.icon(server_button, &"chevron-down", 16)
	server_button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	address = TextField.new()
	address.name = "Address"
	address.placeholder = tr("/my-space")
	address.keyboard = TextField.KEYBOARD_URL
	address.submitted.connect(func(_t: String) -> void: _choose())
	B.data(address.edit)
	use_address = B.named(B.button(tr("Use this address"), &"filled", _choose, &"accent"), "UseAddress") as Button
	choose_box = B.vbox(&"xs", [Text.heading(tr("Where it goes")), server_button, address,
		Text.caption(tr("Lower-case letters, digits and -. People open it as the server's address plus this.")),
		use_address])


func _build_where() -> void:
	where_label = B.named(B.data(Text.wrapped("")), "Where") as Label
	where_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY  # an address is one long word
	copy_link = IconButton.make(&"link", tr("Copy the share link"), _copy_link)
	change = B.button(tr("Change"), &"plain", func() -> void: model.publisher.forget(), &"accent")
	where_box = B.vbox(&"none", [B.hbox(&"", [B.expand(Text.heading(tr("Address"))), change]),
		B.hbox(&"", [B.expand(where_label), copy_link])])


## Opens on the publisher's state; `start_test` runs Test on server at once
## when the space has its address, with `stand_ins` players for Try a round.
func open_for(start_test := false, stand_ins := 0) -> void:
	var p := model.publisher
	_stand_ins = stand_ins
	if _origin == "" and not p.servers.servers.is_empty():
		_origin = String(p.servers.servers[0].origin)
	_fill_address()
	show_state()
	open()
	if not p.link.is_empty() and not p.busy():
		p.refresh()
		if start_test:
			_test()


func show_state() -> void:
	var p := model.publisher
	if p == null:
		return
	var working := p.phase == CreatorPublisher.Phase.WORKING
	status.visible = working
	status_text.text = p.step
	status_bar.indeterminate = p.progress < 0.0
	status_bar.value = maxf(p.progress, 0.0)
	failure.visible = p.phase == CreatorPublisher.Phase.FAILED
	var host := CreatorServer.host_of(String(p.link.get("origin", _origin)))
	failure.text = ErrorCatalog.creator_text(p.failure, host) if failure.visible else ""
	var linked := not p.link.is_empty()
	no_server.visible = not linked and p.servers.servers.is_empty()
	choose_box.visible = not linked and not no_server.visible
	server_button.text = CreatorServer.host_of(_origin)
	use_address.disabled = working
	where_box.visible = linked
	where_label.text = p.address().trim_prefix("https://")
	report.show_report(model, p.report)
	buttons.visible = linked  # first a server and an address
	test.text = tr("Try a round") if _stand_ins > 0 else tr("Test on server")
	test.disabled = working or not linked or not model.is_ready()
	publish.disabled = test.disabled
	publish.text = tr("Publish anyway") if not _warnings(p).is_empty() else tr("Publish")
	published.visible = p.phase == CreatorPublisher.Phase.PUBLISHED
	published.text = tr("Revision %d is live. Anyone with the app can open the link.") % p.published
	remix.show_space()
	revisions.visible = linked and not (p.space.get("revisions", []) as Array).is_empty()
	revisions.show_space(p.space)
	delete.visible = linked and bool((p.space.get("can", {}) as Dictionary).get("delete", false))
	delete.disabled = working
	if p.conflict and not _shown_conflict:
		_shown_conflict = true
		conflict_found.emit()
	elif not p.conflict:
		_shown_conflict = false


## Picks `origin` for a space that has no address yet (a server just added).
func use_server(origin: String) -> void:
	_origin = origin
	address.text = ""
	_fill_address()
	show_state()


func _fill_address() -> void:
	var p := model.publisher
	var s := p.servers.find(_origin)
	if address.text == "" or not address.text.begins_with(String(s.get("prefix", "/")).trim_suffix("/") + "/"):
		address.text = CreatorServers.path_for(model.project.title, String(s.get("prefix", "/")))


func _pick_server() -> void:
	var items: Array = []
	for s: Dictionary in model.publisher.servers.servers:
		items.append({id = StringName(s.origin), text = CreatorServer.host_of(s.origin), data = true,
			checked = s.origin == _origin})
	items.append({id = &"add", text = tr("Add a server…")})
	var menu := Menu.make(items, tr("Server"))
	menu.picked.connect(func(id: StringName) -> void:
		if id == &"add":
			add_server_pressed.emit()
		else:
			use_server(String(id)))
	menu.open_at(server_button)


func _choose() -> void:
	var path := address.text.strip_edges()
	if not path.begins_with("/"):
		path = "/" + path
	await model.publisher.choose(_origin, path, model.project.title)


func _test() -> void:
	await model.publisher.test(_stand_ins)


## Publishes; warnings on show count as seen once Publish anyway is pressed.
func _publish(replace: bool) -> void:
	var p := model.publisher
	await p.publish(_warnings(p), replace)


static func _warnings(p: CreatorPublisher) -> Array:
	return p.report.get("saved", []) if bool(p.report.get("ok", false)) else []


func _copy_link() -> void:
	DisplayServer.clipboard_set(model.publisher.share_link())
	Snackbar.say(tr("Link copied"), "", Callable(), Snackbar.SHORT)


## Publishes over a newer revision (the conflict dialog's Replace theirs).
func replace_theirs() -> void:
	await _publish(true)
