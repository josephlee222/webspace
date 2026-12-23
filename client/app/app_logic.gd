class_name AppLogic
extends Node
## Space logic's part of the HUD: the interact prompt and button (InteractHud;
## seats in reach offer Sit, SpaceSeats), taps and clicks on things in the
## world (then on panes, AppPanes), and the room's notices: toasts as snackbars
## and chat lines, both labelled with the space's name, and portal offers on
## the portal card.
##
## `app` is the App node: this reads its parts (effects, hud, chat...).

## How near a tap must land to a person's avatar line on screen, dp.
const PERSON_TAP_DP := 28.0
## How long the "This space was updated" card waits before the new
## version opens by itself, in seconds.
const UPDATED_CARD_S := 10.0

var app: Node
var logic: SpaceLogic
var hud: InteractHud
## A game's stat chips under the top bar.
var stats: HudStats
## A game's rounds: the score bar, the countdown and the result.
var game: GameHud
## The panes: a tap that is not on an interactable may be on one.
var panes: AppPanes


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppLogic"


func build() -> void:
	logic = app.effects.logic
	app.overlay.model.logic = logic  # the debug menu's Logic tab
	hud = InteractHud.new()
	app.ui.add_child(hud)
	app.ui.move_child(hud, app.hud.get_index())  # under the HUD's buttons
	var model := hud.model
	model.attach(logic, app.avatar)
	model.captured = func() -> bool: return app.mouse_look.captured
	model.camera = func() -> Camera3D: return app.get_viewport().get_camera_3d()
	if panes:  # tap to read: world panes in reach are targets too
		model.readables = panes.readable
		model.read = panes.open
	var seats: SpaceSeats = app.effects.seats  # Sit
	model.seats = seats.in_reach
	model.sit = func(id: String) -> void:
		var pose := seats.pose_of(id)
		if not pose.is_empty():
			(app.avatar as AvatarController).sit(pose.sit, pose.stand)
	(app.hud as HudLayout).register_above_thumb(hud.button)
	stats = HudStats.new()
	stats.model.attach(logic)
	var layout := app.hud as HudLayout
	layout.register(stats, HudLayout.Slot.STATS)
	layout.compact_changed.connect(func(c: bool) -> void: stats.compact = c)
	stats.compact = layout.compact
	game = GameHud.new()
	game.model.name_of = app.presence.people.shown_name if app.presence else game.model.name_of
	game.model.attach(logic)
	layout.register(game, HudLayout.Slot.GAME)
	layout.register(game.stage, HudLayout.Slot.CENTRE)
	var mouse: MouseLook = app.mouse_look
	mouse.click_world = _tap
	mouse.click_aimed = func() -> bool:
		return model.press() or (panes != null and panes.tap(app.get_viewport().get_visible_rect().size * 0.5))
	app.touch.tapped.connect(_tap)
	logic.toast_requested.connect(_toast)
	logic.chat_requested.connect(func(text: String) -> void: app.chat.model.add_space_line(space_name(), text))
	logic.npc_said.connect(func(title: String, text: String) -> void: app.chat.model.add_npc_line(title, text))
	logic.portal_offered.connect(func(url: String, title: String) -> void:
		app.shell.portal_card.model.offer(url, title, space_name()))
	app.runtime.portal_refused.connect(func(_p: Portal) -> void: _toast(tr("This way is closed for now")))
	if app.presence:
		app.presence.refused.connect(_on_refused)
		app.presence.space_updated.connect(_on_space_updated)


## Touch controls showing (HudController.update_touch): the Interact pill
## shows only then.
func set_touch_mode(on: bool) -> void:
	if hud:
		hud.set_touch_mode(on)


## The open space's name, as the room's notices are labelled.
func space_name() -> String:
	var title := String(app.runtime.current_manifest.get("title", ""))
	return title if title != "" else tr("This space")


## A tap or click on the world: an interactable in reach, else a pane, else a
## person (their card).
func _tap(at: Vector2) -> bool:
	return hud.model.tap(at, Ui.dp(1.0)) or (panes != null and panes.tap(at)) or _tap_person(at)


func _tap_person(at: Vector2) -> bool:
	var id: int = app.presence.people.person_at(at, app.get_viewport().get_camera_3d(), Ui.dp(PERSON_TAP_DP))
	if id == 0:
		return false
	app.chat.model.person_requested.emit(id)
	return true


## The room sent everyone away to load the space's new build (protocol 5). Its
## creator published a new version: the room closed for everyone in the old
## one. A card says so with Reload; the new version opens when it is pressed,
## or when the card leaves (swiped or timed out), since the old copy has no
## room any more. Nothing happens if the person went somewhere else meanwhile.
func _on_space_updated() -> void:
	var url: String = app.runtime.current_url
	var reload := func() -> void:
		if app.runtime.current_url == url and url != "":
			app.runtime.reload()
	var card := Notice.post(tr("This space was updated"), tr("Reload"), Callable(), UPDATED_CARD_S, space_name())
	card.dismissed.connect(reload, CONNECT_ONE_SHOT)


## The room refused a press: from out of its range, it says so, briefly,
## instead of nothing happening. Anything else stays in the log (the room only
## refuses made-up or stale presses otherwise).
func _on_refused(message: String) -> void:
	if message == PresenceSync.TOO_FAR_MESSAGE:
		Haptics.refuse()
		Notice.post(tr("Move closer"), "", Callable(), Notice.SHORT)
	else:
		push_warning("room: %s" % message)


func _toast(text: String) -> void:
	Notice.from_source(space_name(), text)
