class_name AppVisit
extends Node
## Who somebody is in a browser, and how the app lets them be the same person
## there (docs/identity.md, "In a browser").
##
## In a browser: the first visit asks "Who is visiting?" over the loading space
## and joins no room until it is answered; the app's answer to a code, there or
## from Settings > Identity, makes this browser that person; leaving forgets
## them and asks again. It also joins the app to the browser's Back and Forward.
##
## In the app: opens a code's link (webspace://host/_link/<code>), asks, and
## hands over the key for that server.

var app: Node
var handover := Handover.new()
## The last question about a code (tests).
var dialog: Dialog


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppVisit"
	add_child(handover)
	Services.provide(Services.HANDOVER, handover)


func _ready() -> void:
	if not WebPage.hosted():
		return
	# Made now, not on joining: the browser's copy of new files takes seconds
	# while a space comes in, and a tab may close before that.
	app.presence.identity.seed_for(WebPage.origin())
	handover.received.connect(become)
	(Router.model(&"visit") as VisitModel).answered.connect(_go_in)
	(Router.model(&"settings") as SettingsModel).left.connect(leave)
	WebPage.listen(app.runtime.follow, app.handle_back)
	UiStack.changed.connect(_cover)
	if Newcomer.pending() and app.arg("--name=") == "":
		ask()


## "Who is visiting?"; the room waits for the answer.
func ask() -> void:
	app.presence.held = true
	Router.open(&"visit")


func _go_in() -> void:
	Router.close(&"visit")
	app.presence.held = false


## The app answered: this browser is that person from now on.
func become(who: Dictionary) -> void:
	var presence: PresenceSync = app.presence
	presence.held = true  # out of the room as who it was
	presence.identity.adopt(WebPage.origin(), who.seed)
	var known := AvatarCatalog.MODELS.has(StringName(who.avatar))
	Newcomer.answer(who.name, StringName(who.avatar) if known else &"")
	Router.close(&"app_code")
	Router.close(&"settings")
	_go_in()
	Notice.say(tr("You are %s here now") % String(Settings.get_value(UserSettings.DISPLAY_NAME)), &"good")


## Settings > Identity > Leave: this browser forgets the person.
func leave() -> void:
	var presence: PresenceSync = app.presence
	presence.held = true
	presence.identity.forget(WebPage.origin())
	presence.people.blocks.forget_all()
	Places.clear_history()
	Newcomer.forget()
	Router.close(&"settings")
	ask()


## The browser's Back closes what is open first. The first visit's question
## can't be closed, so Back leaves from there.
func _cover() -> void:
	WebPage.cover(UiStack.top() != null and not Router.is_open(&"visit"))


# --- the app's side ---------------------------------------------------------------

## Opens the link of a browser's code: asks, then answers it. True when
## `address` was one.
func open_link(address: String) -> bool:
	var to := Handover.link_of(address)
	if to.is_empty() or WebPage.hosted():
		return false
	var host := Places.host_of(to.origin)
	if not app.presence.identity.separate:
		# The one key for every server would let a web page be this person everywhere.
		dialog = Dialog.make(tr("Can't hand over your key for %s") % host,
			# gdlint:ignore = max-line-length
			"You use one identity on every server, and a browser may only have the key for one. Turn on Settings > Identity > Separate identity for each server first.")
		dialog.add_action(Dialog.CANCEL, "Close", &"accent")
		dialog.open()
		return true
	dialog = Dialog.make(tr("Be yourself in a browser on %s?") % host,
		# gdlint:ignore = max-line-length
		"The browser with this code will be you on this server, with your coins and roles, until you leave it there. Agree only if the code is on a screen in front of you.")
	dialog.add_action(Dialog.CANCEL, "Not now")
	dialog.add_action(&"agree", "Let it in", &"accent")
	dialog.chosen.connect(func(id: StringName, _text: String) -> void:
		if id == &"agree":
			_give(to))
	dialog.open()
	return true


func _give(to: Dictionary) -> void:
	var key: PackedByteArray = app.presence.identity.seed_for(to.origin)
	match await handover.give(to, key, app.presence.display_name, String(Settings.get_value(UserSettings.AVATAR))):
		"":
			Snackbar.say("Done. Go back to your browser.")
		"used":
			Snackbar.say("That code was used already. The browser can show a new one.")
		"gone":
			Snackbar.say("That code is too old. The browser shows a new one.")
		_:
			Snackbar.say(tr("Couldn't reach %s. Check your connection and scan the code again.") % Places.host_of(to.origin))
