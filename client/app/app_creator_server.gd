class_name AppCreatorServer
extends Node
## The editor's server side in the app (docs/creating.md "Test and publish"):
## gives the editor its CreatorPublisher, opens a draft for Test on server, and
## takes invite links.
##
## Test on server: the draft at https://host/<path>~draft is served only to
## the space's editors, so while it is open every download under that path
## carries the creator token (AssetDownloader.set_credential). The editor
## closes (saving) and the draft opens like any space, with a Back to the
## editor button; leaving the draft forgets the token.
##
## Remixing: the copy made on About this space opens in the editor, and the
## start page shows how many people ask to remix each of this person's spaces.
##
## Invite links (webspace://host/_invite/<code>) ask first, then sign in,
## redeem the code and keep the server for Publish.

var app: Node
var creator: AppCreator
var publisher := CreatorPublisher.new()
var back_button: Button
## The draft being tested: {project, origin, path}, or {}.
var testing := {}
var requests := CreatorRequests.new()


func _init(owner_app: Node, part: AppCreator) -> void:
	app = owner_app
	creator = part
	name = "AppCreatorServer"


static func attach(owner_app: Node, part: AppCreator) -> AppCreatorServer:
	var s := AppCreatorServer.new(owner_app, part)
	owner_app.add_child(s)
	s.build()
	return s


func build() -> void:
	publisher.identity = app.presence.identity
	add_child(publisher)
	var model := creator.model
	model.publisher = publisher
	publisher.save_project = model.project.save_now
	publisher.draft_ready.connect(open_draft)
	model.changed.connect(func() -> void:
		if model.project.id != publisher.project_id and model.project.state == CreatorProject.State.READY:
			publisher.open_project(model.project.id, model.project.projects))
	var info := Router.model(&"space_info") as SpaceInfoModel
	info.server_for = publisher.server
	info.remixed.connect(open_remix)
	var start := Router.model(&"start") as StartModel
	requests.counted.connect(func() -> void: start.show_requests(requests.counts))
	publisher.changed.connect(func() -> void:
		if not publisher.space.is_empty():
			requests.note(publisher.project_id, publisher.remix.asks().size()))
	back_button = B.named(B.button(tr("Back to the editor"), &"filled", back_to_editor, &"accent"), "DraftBack") as Button
	B.icon(back_button, &"chevron-left", 20)
	back_button.visible = false
	app.ui.add_child(back_button)
	# A reload of the draft keeps it; another address or the start page ends it.
	app.runtime.resolved.connect(func(url: String, _m: Dictionary) -> void: _left(url))
	app.runtime.closed.connect(func() -> void: _left(""))
	Router.route_changed.connect(func(id: StringName, open: bool) -> void:
		if id == AppCreator.ROUTE and open:
			_stop_testing()
		elif id == &"start" and open:
			requests.check(start.projects, publisher.server))
	if Router.is_open(&"start"):
		requests.check(start.projects, publisher.server)


## Test on server's draft: the editor closes and the draft opens.
func open_draft(address: String, origin: String, path: String, authorization: String) -> void:
	_stop_testing()
	AssetDownloader.set_credential(origin, path, authorization)
	testing = {project = publisher.project_id, origin = origin, path = path, address = address}
	Router.close(AppCreator.ROUTE)
	app.nav.open_address(address)
	back_button.visible = true
	back_button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE)
	back_button.position += Vector2(Ui.dp(UiTokens.SPACE_MD), -Ui.dp(UiTokens.SPACE_MD) * 6.0)


func back_to_editor() -> void:
	var id := String(testing.get("project", ""))
	_stop_testing()
	if id != "":
		app.tabs.go_home()  # the draft goes: its world must not draw behind the editor
		creator.open_project(id)


## A remix is on this device: into the editor with it.
func open_remix(id: String) -> void:
	Router.close(&"space_info")
	app.tabs.go_home()
	creator.open_project(id)
	Snackbar.say(tr("This copy is yours to change. Publish it when it's ready."))


## Something else opened (`url`: a portal, another address), or nothing
## ("": the start page).
func _left(url: String) -> void:
	var a := String(testing.get("address", ""))
	if not testing.is_empty() and not (url == a or url.begins_with(a + "/") or url.begins_with(a + "#")):
		_stop_testing()


func _stop_testing() -> void:
	if not testing.is_empty():
		AssetDownloader.clear_credential(testing.origin, testing.path)
	testing = {}
	if back_button:
		back_button.visible = false


# --- invites -------------------------------------------------------------------

## Opens an invite link: asks, then joins. True when `address` was one.
func open_invite(address: String) -> bool:
	var invite := CreatorServers.invite_of(address)
	if invite.is_empty():
		return false
	var host := CreatorServer.host_of(invite.origin)
	var d := Dialog.make(tr("Make spaces on %s?") % host,
		tr("%s invites you to make spaces there and publish them from the editor. It will know you by this app's key for that server.") % host)
	d.add_action(Dialog.CANCEL, tr("Not now"))
	d.add_action(&"join", tr("Join"), &"accent")
	d.chosen.connect(func(id: StringName, _text: String) -> void:
		if id == &"join":
			_join(invite))
	d.open()
	return true


func _join(invite: Dictionary) -> void:
	var host := CreatorServer.host_of(invite.origin)
	var r := await publisher.join(invite)
	if r.ok:
		Snackbar.say(tr("You can publish to %s now: open a space in Create and tap Publish.") % host)
	else:
		Snackbar.say(ErrorCatalog.creator_text(r, host))
