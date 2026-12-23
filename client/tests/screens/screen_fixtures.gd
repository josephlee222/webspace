class_name ScreenFixtures
extends RefCounted
## Fixture states for the screen catalog. Each state builds the real app
## (app/app.tscn) the way a person would reach that screen and returns it; the
## catalog then renders it at each size and theme in SHOTS and compares it with
## the committed baseline.
##
## Rules that keep shots the same on every machine:
## - no network and no live numbers (fps, timers, versions): the debug
##   panel, Settings > About and the portal countdown are left out;
## - data comes from SEED, written into a fresh places file per shot;
## - 3D is off (a flat background), so a space's look never enters a shot.
##
## To add a state: add a func here (logic spaces: game_fixtures.gd), a
## line to STATES, and run
## `python tools/build.py screens --update` (see docs/ui.md, Checks).

## Canvas sizes in dp. Phones show spaces in landscape only.
const PHONE := Vector2i(400, 860)
const PHONE_SPACE := Vector2i(860, 400)
const DESKTOP := Vector2i(1280, 800)

## State name -> [builder method, phone size (or zero for desktop only), desktop?]
const STATES := {
	"start-empty": [&"start_empty", PHONE, true],
	"start-places": [&"start_places", PHONE, true],
	"start-welcome": [&"start_welcome", PHONE, true],
	"history": [&"history", PHONE, true],
	"history-empty": [&"history_empty", PHONE, true],
	"history-clear-dialog": [&"history_clear_dialog", PHONE, true],
	"menu": [&"menu", PHONE, true],
	"card-menu-insets": [&"card_menu_insets", PHONE, false],
	"settings": [&"settings", PHONE, true],
	"settings-you": [&"settings_you", PHONE, false],
	"settings-display": [&"settings_display", PHONE, true],
	"settings-controls": [&"settings_controls", PHONE, true],
	"settings-storage": [&"settings_storage", PHONE, true],
	"settings-sound": [&"settings_sound", PHONE, true],
	"settings-identity": [&"settings_identity", PHONE, true],
	"settings-identity-backed": [&"settings_identity_backed", PHONE, false],
	"identity-phrase": [&"identity_phrase", PHONE, false],
	"identity-restore": [&"identity_restore", PHONE, false],
	"address-sheet": [&"address_sheet", PHONE, false],
	"error-not-found": [&"error_not_found", PHONE, true],
	"error-offline": [&"error_offline", PHONE, true],
	"space-hud": [&"space_hud", PHONE_SPACE, true],
	"space-room-full": [&"space_room_full", PHONE_SPACE, true],
	"space-connection-lost": [&"space_connection_lost", PHONE_SPACE, true],
	"space-chat-typing": [&"space_chat_typing", PHONE_SPACE, false],
	"space-chat-docked": [&"space_chat_docked", PHONE_SPACE, true],
	"space-people": [&"space_people", PHONE_SPACE, true],
	"space-people-alone": [&"space_people_alone", PHONE_SPACE, false],
	"space-people-same-name": [&"space_people_same_name", PHONE_SPACE, false],
	"space-person-card": [&"space_person_card", PHONE_SPACE, true],
	"space-person-card-owner": [&"space_person_card_owner", PHONE_SPACE, false],
	"space-menu": [&"space_menu", PHONE_SPACE, true],
	"space-menu-cutout": [&"space_menu_cutout", PHONE_SPACE, false],
	"space-menu-tabs": [&"space_menu_tabs", PHONE_SPACE, false],
	"space-address-cutout": [&"space_address_cutout", PHONE_SPACE, false],
	"space-site-panel": [&"space_site_panel", PHONE_SPACE, true],
	"space-debug-card": [&"space_debug_card", PHONE_SPACE, true],
	"space-info": [&"space_info", PHONE, true],
	"space-info-sideways": [&"space_info", PHONE_SPACE, false],
	"space-info-remix": [&"space_info_remix", PHONE, true],
	"space-spaces": [&"space_spaces", PHONE_SPACE, true],
	"space-site-panel-room": [&"space_site_panel_room", PHONE_SPACE, true],
	"shortcuts": [&"shortcuts", PHONE, true],
	"space-settings": [&"space_settings", PHONE_SPACE, false],
	"space-history": [&"space_history", PHONE_SPACE, false],
	"space-interact": [&"space_interact", PHONE_SPACE, true],
	"space-emotes": [&"space_emotes", PHONE_SPACE, true],
	"space-world-noon": [&"space_world_noon", PHONE_SPACE, true],
	"space-world-dusk": [&"space_world_dusk", PHONE_SPACE, false],
	"space-world-night": [&"space_world_night", PHONE_SPACE, false],
	"space-interact-offline": [&"space_interact_offline", PHONE_SPACE, true],
	"space-pane-sheet": [&"space_pane_sheet", PHONE_SPACE, true],
	"space-pane-personal": [&"space_pane_personal", PHONE_SPACE, true],
	"space-quiz-answer": [&"space_quiz_answer", PHONE_SPACE, true],
	"space-quiz-reveal": [&"space_quiz_reveal", PHONE_SPACE, true],
	"space-npc-dialogue": [&"space_npc_dialogue", PHONE_SPACE, true],
	"space-free-area": [&"space_free_area", PHONE_SPACE, true],
	"space-game-kit": [&"space_game_kit", PHONE_SPACE, true],
	"space-round": [&"space_round", PHONE_SPACE, true],
	"space-round-waiting": [&"space_round_waiting", PHONE_SPACE, false],
	"space-round-countdown": [&"space_round_countdown", PHONE_SPACE, false],
	"space-round-teams": [&"space_round_teams", PHONE_SPACE, true],
	"space-round-teams-upright": [&"space_round_teams", PHONE, false],
	"space-round-solo": [&"space_round_solo", PHONE_SPACE, false],
	"space-round-won": [&"space_round_won", PHONE_SPACE, true],
	"space-round-lost": [&"space_round_lost", PHONE_SPACE, false],
	"space-round-lost-upright": [&"space_round_lost", PHONE, false],
	"space-round-watching": [&"space_round_watching", PHONE_SPACE, false],
	"space-farm-plot": [&"space_farm_plot", PHONE_SPACE, true],
	"space-farm-field": [&"space_farm_field", PHONE_SPACE, true],
	"space-farm-mabel": [&"space_farm_mabel", PHONE_SPACE, true],
	"space-farm-sell-empty": [&"space_farm_sell_empty", PHONE_SPACE, true],
	"space-yard-blueprints": [&"space_yard_blueprints", PHONE_SPACE, true],
	"space-yard-bench": [&"space_yard_bench", PHONE_SPACE, true],
	"space-yard-finished": [&"space_yard_finished", PHONE_SPACE, true],
	"space-yard-vote": [&"space_yard_vote", PHONE_SPACE, true],
	"space-yard-rate": [&"space_yard_rate", PHONE_SPACE, true],
	"start-create-empty": [&"start_create_empty", PHONE, false],
	"start-create": [&"start_create", PHONE, true],
	"new-space": [&"new_space", PHONE, true],
	"new-space-details": [&"new_space_details", PHONE, true],
	"editor": [&"editor", PHONE_SPACE, true],
	"editor-upright": [&"editor", PHONE, false],
	"editor-inspector": [&"editor_inspector", PHONE_SPACE, false],
	"editor-space": [&"editor_space", PHONE_SPACE, true],
	"editor-problems": [&"editor_problems", PHONE_SPACE, true],
	"editor-pieces": [&"editor_pieces", PHONE_SPACE, true],
	"editor-piece": [&"editor_piece", PHONE_SPACE, true],
	"editor-picture": [&"editor_picture", PHONE_SPACE, true],
	"editor-yours": [&"editor_yours", PHONE_SPACE, true],
	"editor-yours-upright": [&"editor_yours", PHONE, false],
	"editor-game-start": [&"editor_game_start", PHONE, true],
	"editor-game-setup": [&"editor_game_setup", PHONE, true],
	"editor-game-rules": [&"editor_game_rules", PHONE, true],
	"editor-game-rule": [&"editor_game_rule", PHONE_SPACE, true],
	"editor-game-next": [&"editor_game_next", PHONE, true],
	"editor-stamps": [&"editor_stamps", PHONE, true],
	"editor-select": [&"editor_select", PHONE_SPACE, false],
	"editor-quiz": [&"editor_quiz", PHONE, true],
	"editor-publish": [&"editor_publish", PHONE, false],
	"editor-publish-report": [&"editor_publish_report", PHONE_SPACE, true],
	"editor-publish-remix": [&"editor_publish_remix", PHONE, true],
	"space-build": [&"space_build", PHONE_SPACE, true],
	"space-build-upright": [&"space_build", PHONE, false],
	"space-pane-rating": [&"space_pane_rating", PHONE_SPACE, true],
	"visit": [&"visit", PHONE, true],
	"visit-sideways": [&"visit", PHONE_SPACE, false],
	"visit-code-over": [&"visit_code_over", PHONE_SPACE, true],
	"visit-on-phone": [&"visit_on_phone", PHONE, false],
	"page-hud": [&"page_hud", PHONE_SPACE, true],
	"page-menu": [&"page_menu", PHONE_SPACE, true],
	"page-identity": [&"page_identity", PHONE, true],
	"page-app-code": [&"page_app_code", PHONE, true],
	"page-let-in": [&"page_let_in", PHONE, true],
	"avatar-import-done": [&"avatar_import_done", PHONE, true],
	"avatar-import-refused": [&"avatar_import_refused", PHONE, true],
}

## Motion strips (`build.py screens --motion`): name -> [state builder, trigger
## method (takes the app), size]. The catalog builds the state, runs the
## trigger with Motion's clock held, and keeps MOTION_FRAMES frames MOTION_STEP
## apart side by side in one picture.
const MOTIONS := {
	"settings-drill": [&"settings", &"drill_display", PHONE],
	"settings-back": [&"settings_display", &"press_back", PHONE],
	"licences-push": [&"settings_storage", &"push_licences", PHONE],
	"history-sheet": [&"start_places", &"open_history", PHONE],
	"history-panel": [&"start_places", &"open_history", DESKTOP],
	"menu-popover": [&"start_places", &"open_menu", DESKTOP],
	"snackbar": [&"start_places", &"say_something", PHONE],
	"start-cards": [&"start_places", &"cards_arrive", DESKTOP],
}
const MOTION_FRAMES := 6
const MOTION_STEP := 0.04

## States also shot in the light and high-contrast schemes, and at UI size
## 1.5 on phones (the rest are dark at 1.0 only).
const DEFAULTS := ["start-places", "history", "settings-display", "error-not-found", "space-hud"]
## States also shot in the light scheme: controls on dark scrims over the
## world, the editor's panels, and a game's pane sheets.
const LIGHT := ["editor", "editor-select", "editor-piece", "editor-game-rules", "space-build", "space-round", "space-quiz-answer", "space-farm-mabel",
	"space-person-card"]

## The largest UI size (phones are audited at it, and resized to it while a
## screen is open).
const LARGE := Ui.MAX_SCALE
## States whose picture may differ when the UI size changes while they are
## open, and why.
const RESIZE_SKIP := {
	"editor-space": "it opens scrolled to its group, further down at another size",
	"space-quiz-answer": "it opens scrolled to the answers only where they don't fit",
	"space-pane-sheet": "the same",
}

## People in a room with roles: you (Ada) moderate, Cy owns the server.
const ROLE_PEOPLE := [{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "Bo", key = "k2"},
	{id = 3, name = "Cy", key = "k3"}]
const ROLES := {"k1": "moderator", "k3": "owner"}
## History and bookmarks every state starts with (most recent last).
const SEED := [
	["https://gallery.cat2.link/gallery", "Gallery", false],
	["https://city.cat2.link/city", "City", true],
	["https://webspace.cat2.link/plaza", "Plaza", true],
	["https://webspace.cat2.link/plaza#lobby", "Plaza lobby", false],
]

var host: Node
var settings_path := ""
var places_path := ""


func _init(at: Node, settings: String, places: String) -> void:
	host = at
	settings_path = settings
	places_path = places
	# The run's own empty cache: Settings > Storage shows the same size on
	# every machine, not what this one happens to have downloaded.
	SpaceRuntime.default_cache_dir = settings.get_base_dir().path_join("cache")
	# The servers' space lists come from here, never the network.
	ServerSpaces.cache_dir = settings.get_base_dir().path_join("server_spaces")
	ServerSpaces.fake = server_answer


## What every server answers in the catalog: five spaces with people in
## them for GET /api/spaces (mockup board 8), nothing else (no pictures, so
## cards show their colour and initial).
static func server_answer(url: String) -> PackedByteArray:
	if not url.ends_with(ServerSpaces.PATH):
		return PackedByteArray()
	var spaces := []
	for e: Array in [["/plaza", "Plaza", 22], ["/farm", "Farm", 9], ["/quiz", "Quiz", 4], ["/gallery", "Gallery", 2],
			["/starter", "Starter", 0]]:
		spaces.append({path = e[0], title = e[1], players = e[2], auth = "open"})
	return JSON.stringify({spaces = spaces}).to_utf8_buffer()


## Every shot as {name, state, size (dp), scheme, ui_size}, in a stable order.
## Every phone state is taken at the largest UI size too, where screens
## overflow first; most of those are only audited (`audit_only`: no baseline).
static func shots() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for state: String in STATES:
		var phone: Vector2i = STATES[state][1]
		var desktop: bool = STATES[state][2]
		var sizes := {"phone": phone}
		if desktop:
			sizes["desktop"] = DESKTOP
		for size_name: String in sizes:
			var plain := _shot(state, size_name, sizes[size_name], UiTokens.Scheme.DARK, 1.0)
			out.append(plain)
			if state in DEFAULTS or state in LIGHT:
				out.append(_shot(state, size_name, sizes[size_name], UiTokens.Scheme.LIGHT, 1.0))
			if state in DEFAULTS:
				out.append(_shot(state, size_name, sizes[size_name], UiTokens.Scheme.HIGH_CONTRAST, 1.0))
			if size_name == "phone":
				plain.resize = state not in RESIZE_SKIP
				var large := _shot(state, size_name, sizes[size_name], UiTokens.Scheme.DARK, LARGE)
				large.large = true
				large.audit_only = state not in DEFAULTS
				out.append(large)
	return out


static func _shot(state: String, size_name: String, dp: Vector2i, scheme: int, ui_size: float) -> Dictionary:
	var name := "%s-%s-%s" % [state, size_name, UiTokens.SCHEME_IDS[scheme]]
	if ui_size != 1.0:
		name += "-ui%d" % roundi(ui_size * 100)
	return {name = name, state = state, size = dp, scheme = scheme, ui_size = ui_size}


## Every motion strip as {name, state, trigger, size, scheme, ui_size}.
static func motions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: String in MOTIONS:
		var spec: Array = MOTIONS[m]
		var size_name := "phone" if spec[2] == PHONE else "desktop"
		out.append({name = "motion-%s-%s" % [m, size_name], state = _state_of(spec[0]),
			trigger = spec[1], size = spec[2], scheme = UiTokens.Scheme.DARK, ui_size = 1.0})
	return out


static func _state_of(builder: StringName) -> String:
	for state: String in STATES:
		if STATES[state][0] == builder:
			return state
	return ""


## Runs a motion strip's trigger on the built app.
func trigger(what: StringName, main: Node) -> void:
	call(what, main)


func drill_display(main: Node) -> void:
	(main.settings as SettingsScreen).show_section("Display")


func press_back(_main: Node) -> void:
	Router.back()


func push_licences(main: Node) -> void:
	(main.settings as SettingsScreen).open_licences()


func open_history(_main: Node) -> void:
	Router.open(&"history")


func open_menu(main: Node) -> void:
	main.commands.open_menu()


func say_something(_main: Node) -> void:
	Snackbar.say("Bookmark removed", "Undo")


func cards_arrive(main: Node) -> void:
	main.start_page.appear()


## Builds `state` and returns the app's main node once it has settled.
func build(state: String) -> Node:
	var builder: StringName = STATES[state][0]
	if has_method(builder):
		return await call(builder)
	var games := GameFixtures.new(self)  # held by this call until it returns
	if games.has_method(builder):
		return await games.call(builder)
	var creator := CreatorFixtures.new(self)
	if creator.has_method(builder):
		return await creator.call(builder)
	var visits := VisitFixtures.new(self)
	if visits.has_method(builder):
		return await visits.call(builder)
	var rounds := RoundFixtures.new(self)
	if rounds.has_method(builder):
		return await rounds.call(builder)
	var builds := BuildFixtures.new(self)
	var main: Node = await builds.call(builder)
	return main


## Puts everything a state changed outside its app back, so nothing of it
## reaches the next state or test. `main` is what build() returned.
static func clear(main: Node) -> void:
	if main:
		main.queue_free()
	# Kit overlays (dialogs, menus, snackbars) live in UiStack's layers.
	for layer: int in UiStack.Layer.values():
		for c in UiStack.host(layer).get_children():
			c.queue_free()
	(Engine.get_main_loop() as SceneTree).root.disable_3d = false
	Ui.set_space_accent(Color(0, 0, 0, 0))
	CreatorFixtures.reset()
	VisitFixtures.reset()


func _seed(with_bookmarks := true) -> void:
	for e: Array in SEED:
		Places.record_visit(e[0], e[1])
		if with_bookmarks and e[2]:
			Places.toggle_bookmark(e[0], e[1])


func _main(args := PackedStringArray(["--no-start-args"])) -> Node:
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = args
	main.settings_path = settings_path
	host.add_child(main)
	await _frames(2)
	return main


func _frames(n: int) -> void:
	for i in n:
		await host.get_tree().process_frame


func _start() -> Node:
	var main := await _main()
	main.start_page.refresh()
	await _frames(4)
	return main


func start_empty() -> Node:
	return await _start()


func start_places() -> Node:
	_seed()
	return await _start()


## First launch: the welcome card asks for a name and an avatar.
func start_welcome() -> Node:
	UserSettings.set_value(UserSettings.WELCOMED, false, settings_path)
	return await _start()


func history() -> Node:
	_seed()
	var main := await _start()
	Router.open(&"history")
	await _frames(4)
	return main


func history_empty() -> Node:
	var main := await _start()
	Router.open(&"history")
	await _frames(4)
	return main


func history_clear_dialog() -> Node:
	var main := await history()
	main.history_screen.confirm_clear()
	await _frames(4)
	return main


func menu() -> Node:
	var main := await _start()
	main.commands.open_menu()
	await _frames(4)
	return main


func _settings(section: String) -> Node:
	var main := await _start()
	main.show_settings(section)
	await _frames(4)
	return main


func settings() -> Node:
	return await _settings("")


## Phone: the You section (avatars, Show custom avatars).
func settings_you() -> Node:
	return await _settings("you")


func settings_display() -> Node:
	return await _settings("display")


func settings_controls() -> Node:
	return await _settings("controls")


func settings_storage() -> Node:
	return await _settings("storage")


func settings_sound() -> Node:
	return await _settings("sound")


## Settings > Identity with a fixed identity: two servers, not backed up.
func settings_identity() -> Node:
	var main := await _start()
	_fixed_identity(main)
	main.show_settings("identity")
	await _frames(4)
	return main


## Backed up with the recovery phrase: the green status, Back up again.
func settings_identity_backed() -> Node:
	var main := await _start()
	_fixed_identity(main)
	(main.presence.identity as IdentityStore).mark_backed_up(IdentityStore.BACKUP_PHRASE)
	main.show_settings("identity")
	await _frames(4)
	return main


## The 24 words of the fixed identity.
func identity_phrase() -> Node:
	var main := await _start()
	_fixed_identity(main)
	Router.open(&"identity", {phrase = true})
	await _frames(4)
	return main


## Typing the phrase back, with suggestions for the last word.
func identity_restore() -> Node:
	var main := await _start()
	_fixed_identity(main)
	var page := Router.open(&"identity", {restore = true}) as IdentityScreen
	var m := page.model as IdentityModel
	m.type_phrase()
	page.words_field.text = "legal winner thank year wave sausage worth use"
	m.set_typed(page.words_field.text)
	await _frames(4)
	return main


## An identity whose root, date and servers are the same on every run.
func _fixed_identity(main: Node) -> void:
	var root := PackedByteArray()
	root.resize(32)
	root.fill(0x7f)
	var cfg := ConfigFile.new()
	cfg.set_value("identity", "version", IdentityStore.VERSION)
	cfg.set_value("identity", "root", Marshalls.raw_to_base64(root))
	cfg.set_value("identity", "created", 1797638400)  # 2026-12-19
	cfg.set_value("identity", "known", ["https://webspace.cat2.link", "https://gallery.cat2.link"])
	var path := settings_path.get_base_dir().path_join("identity.cfg")
	cfg.save(path)
	var store := IdentityStore.new(path)
	main.presence.identity = store
	Services.provide(Services.IDENTITY, store)


func address_sheet() -> Node:
	_seed()
	var main := await _start()
	main.shell.open_address_sheet(true, "https://webspace.cat2.link/plaza")
	await _frames(4)
	return main


func _error(kind: String, url: String) -> Node:
	_seed()
	var main := await _start()
	main.nav.show_start(false)
	Router.open(&"error", {kind = kind, url = url})
	Router.screen(&"error").set_process(false)  # hold the retry countdown still
	# What the runtime's failure leaves in the chrome: the failed address.
	var space: SpaceModel = main.shell.space
	space.show_address(url)
	space._on_state(SpaceRuntime.State.ERROR)
	main.tabs._on_failed(kind, "", url)  # the tab names the failed address's host
	await _frames(4)
	return main


func error_not_found() -> Node:
	return await _error("not_found", "https://webspace.cat2.link/plazza")


func error_offline() -> Node:
	return await _error("network", "https://city.cat2.link/city")


## The path the toolbar shows for the plaza opened from disk.
const SHOWN_FILE := "/home/you/Spaces/plaza/scene.glb"


func _space() -> Node:
	var main := await _main(PackedStringArray(["--space=" + TestSamples.plaza_glb()]))
	var deadline := Time.get_ticks_msec() + 30000
	while main.runtime.state != SpaceRuntime.State.READY and Time.get_ticks_msec() < deadline:
		await _frames(1)
	if main.runtime.state != SpaceRuntime.State.READY:
		push_error("screen fixtures: the plaza did not load")
	# The toolbar shows a local file's path, which differs per checkout
	# (sandbox, CI runner): show one fixed path so baselines match anywhere.
	var space: SpaceModel = main.shell.space
	space.file = SHOWN_FILE
	space.notify_changed()
	space.flush()
	host.get_viewport().disable_3d = true
	await _frames(6)
	return main


func space_hud() -> Node:
	return await _space()


## The emote wheel, opened from the Emotes disc.
func space_emotes() -> Node:
	var main := await _space()
	var emotes: AppEmotes = main.hud_controller.emotes
	emotes.open_wheel(true)
	await _frames(8)
	return main


func space_room_full() -> Node:
	var main := await _space()
	main.hud_controller.room_notice.show_problem("room_full", "")
	await _frames(4)
	return main


func space_connection_lost() -> Node:
	var main := await _space()
	main.hud_controller.room_notice.show_problem("connection_lost", "")
	main.hud_controller.room_notice.set_process(false)  # hold the reconnect countdown still
	await _frames(4)
	return main


func space_chat_typing() -> Node:
	var main := await _space()
	var chat: ChatPanel = main.chat
	chat.model.people = [{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "Bo", key = "k2"}]
	chat.model._set_in_room(true)
	chat._refresh_people()
	chat.open_input()
	await _frames(4)
	return main


## In a room on a larger screen: the docked chat bar instead of the discs.
func space_chat_docked() -> Node:
	var main := await _space()
	var chat: ChatPanel = main.chat
	chat.model.people = [{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "Bo", key = "k2"}]
	chat.model._set_in_room(true)
	chat._refresh_people()
	await _frames(4)
	return main


## Who is here, opened from the people button: you (a moderator), Bo
## (muted) and Cy (the owner); then alone.
func space_people() -> Node:
	var main := await _people(ROLE_PEOPLE)
	main.chat.model.mute(2, true)
	await _frames(4)
	return main


## Bo's person card, as a moderator sees it: Mute, Block, Report, then Kick
## and Mute in this space.
func space_person_card() -> Node:
	var main := await _people(ROLE_PEOPLE, false)
	main.chat.model.person_requested.emit(2)
	await _frames(8)
	return main


## The owner's card: their role chip, and no moderator actions.
func space_person_card_owner() -> Node:
	var main := await _people(ROLE_PEOPLE, false)
	main.chat.model.person_requested.emit(3)
	await _frames(8)
	return main


func space_people_alone() -> Node:
	return await _people([{id = 1, name = "Ada", key = "k1"}])


## Two people called Ada (one of them you): each gets a tag from their key.
func space_people_same_name() -> Node:
	return await _people([{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "ada", key = "k2"},
		{id = 3, name = "Bo", key = "k3"}])


func _people(people: Array, open_sheet := true) -> Node:
	var main := await _space()
	var chat: ChatPanel = main.chat
	main.presence.people.your_id = 1
	for u: Dictionary in people:
		main.presence.people._users[int(u.id)] = u
	if people == ROLE_PEOPLE:
		main.presence.people.roles = ROLES
	chat.model.set_people(people)
	chat.model._set_in_room(true)
	chat._refresh_people()
	if open_sheet:
		chat.people_sheet.open()
	await _frames(8)
	return main


func space_menu() -> Node:
	var main := await _space()
	main.commands.open_menu()
	await _frames(6)
	return main


## The menu's Tabs item on a phone (no tab strip there, v0.3.1 X6): the
## open tabs, the current one checked, then New tab and Close tab.
func space_menu_tabs() -> Node:
	var main := await _space()
	main.tabs.new_tab()
	await _frames(2)
	main.commands.run(&"tabs")
	await _frames(6)
	return main


## A phone held sideways with its camera cutout on the left and rounded
## corners elsewhere (dp: left, top, right, bottom): edge-attached panels
## reach past these to the screen's edge.
const CUTOUT := Vector4(40, 24, 24, 24)


## A phone held upright: status bar above, gesture bar below, rounded
## corners on the sides (dp).
const UPRIGHT := Vector4(24, 32, 24, 24)


## Long-press on a recent card: the action sheet spans the width, headed
## by the space's picture, name and host.
func card_menu_insets() -> Node:
	_seed()
	var main := await _start()
	main.ui.apply(UPRIGHT)
	await _frames(2)
	var card: Card = main.start_page.recent_grid.get_child(0)
	card.long_pressed.emit()
	await _frames(6)
	return main


func space_menu_cutout() -> Node:
	var main := await _space()
	main.ui.apply(CUTOUT)
	main.commands.open_menu()
	await _frames(6)
	return main


func space_address_cutout() -> Node:
	var main := await _space()
	main.ui.apply(CUTOUT)
	main.shell.open_address_sheet(false)
	await _frames(6)
	return main


func space_settings() -> Node:
	var main := await _space()
	main.show_settings("display")
	await _frames(8)
	return main


func space_history() -> Node:
	_seed()
	var main := await _space()
	Router.open(&"history")
	await _frames(8)
	return main


func space_site_panel() -> Node:
	var main := await _space()
	main.commands.open_site_panel()
	await _frames(6)
	return main


## Spaces on this server from the site panel, the plaza marked as the one
## you're in.
func space_spaces() -> Node:
	var main := await _space()
	Router.open(&"spaces", {origin = "https://webspace.cat2.link", here = "/plaza"})
	for i in 30:  # the canned answer lands after an await
		if (Router.model(&"spaces") as SpacesModel).state == SpacesModel.State.READY:
			break
		await _frames(1)
	await _frames(6)
	return main


## The frame rate card over a space, with numbers that stand still.
func space_debug_card() -> Node:
	var main := await _space()
	var card := (main.overlay as DebugMenu).card
	card.label.text = "233 fps · worst 6.0 ms\ncpu 0.1 ms · gpu 1.3 ms · physics 0.5 ms\ndraws 61 · tris 51.6k\n" \
		+ "memory 227.2 MiB · video 578.9 MiB\nrtt 12 ms"
	var frames := PackedFloat32Array()
	for i in 120:
		frames.append(4.3 + (1.6 if i % 11 == 0 else 0.0))
	card.graph.set_samples(frames)
	card.visible = true
	await _frames(4)
	return main


## About a space whose maker lets people ask, a message half written.
func space_info() -> Node:
	return await _space_info({by = "Ada", who = "allowed"}, [{title = "Team Arena", by = "Sam", address = "make.example.org/arena"}],
		"Can I make a snow version for our club?")


## About one that anyone may remix, by someone who isn't named.
func space_info_remix() -> Node:
	return await _space_info({who = "anyone"}, [])


## The panel over the open space, with a server that answers `remix` about it.
func _space_info(remix: Dictionary, credits: Array, message := "") -> Node:
	var main := await _space()
	var ago := Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) - 1500) + "Z"
	remix.merge({path = "/sunset-arena", title = "Sunset Arena", revision = 6, at = ago, state = ""})
	var s := CreatorServer.new("https://make.example.org")
	s.fake = func(_m: HTTPClient.Method, _path: String, _b: Variant) -> Dictionary: return {status = 200, body = remix}
	main.add_child(s)
	var m := Router.model(&"space_info") as SpaceInfoModel
	m.server_for = func(_origin: String) -> CreatorServer: return s
	Router.open(&"space_info", {url = "https://make.example.org/sunset-arena", title = "Sunset Arena", credits = credits,
		description = "Two teams, one ring. Three minute rounds.", in_room = true, people = 5})
	m.message = message
	m.notify_changed()
	await _frames(8)
	return main


## A secure space in a room (device session 2): the server and room card
## beside the address on a phone held sideways, stacked on desktop.
func space_site_panel_room() -> Node:
	var main := await _space()
	Router.open(&"site", {anchor = main.shell.site_anchor(), url = "https://gallery.cat2.link/quiz#entrance",
		in_room = true, people = 3})
	await _frames(6)
	return main


## The import page after a good file and after one over budget (the generated
## test avatars; 3D is off, so the preview is empty). A space with logic: a
## button in reach. In a room the phone shows the Interact pill, a desktop the
## prompt with its key.
func space_interact() -> Node:
	return await _logic_space(true)


## v0.2 R2: the HUD, chat over the world and the Interact pill over a real
## plaza frame at noon, dusk and night, so text over a bright sky, a pale
## floor or the night is checked. The catalog draws no 3D (shots must match
## on any GPU), so the frame is a picture rendered once by
## `build.py shots plaza --hours 12,17.6,21` (view "switch").
func space_world_noon() -> Node:
	return await _world("noon")


func space_world_dusk() -> Node:
	return await _world("dusk")


func space_world_night() -> Node:
	return await _world("night")


const BACKDROPS := "res://tests/screens/backdrops"
## How dark each backdrop's sky is (SpaceSky.darkness at that hour).
const BACKDROP_DARKNESS := {"noon": 0.0, "dusk": 0.5, "night": 1.0}


func _world(hour: String) -> Node:
	var main := await _logic_space(true)
	var chat: ChatPanel = main.chat
	chat.model.set_people([{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "Bo", key = "k2"}])
	chat.model._set_in_room(true)
	chat._refresh_people()
	chat.model.add_line("Bo", "The fountain is on, come and see", "k2")
	chat.model.add_line("Ada", "On my way!", "k1")
	var image := Image.load_from_file(ProjectSettings.globalize_path(BACKDROPS.path_join("plaza-%s.jpg" % hour)))
	var picture := TextureRect.new()
	picture.name = "Backdrop"
	picture.texture = ImageTexture.create_from_image(image)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var under := CanvasLayer.new()
	under.name = "World"
	under.layer = -100  # under every HUD layer, where the 3D view would be
	under.add_child(picture)
	main.add_child(under)
	main.space_look._set_darkness(BACKDROP_DARKNESS[hour])
	await _frames(6)
	return main


## The same button without a room: the prompt says why pressing can't work.
func space_interact_offline() -> Node:
	return await _logic_space(false)


func _logic_space(in_room: bool) -> Node:
	var main := await _space()
	var at: Vector3 = main.avatar.global_position + Vector3(0, 1, -1)
	var text := JSON.stringify({
		format = "webspace-logic/1",
		interactables = {button = {at = [at.x, at.y, at.z], range = 3, prompt = "Switch the fountain"}},
	})
	var logic: SpaceLogic = main.effects.logic
	if in_room:
		logic.presence.state = "joined"  # held: no room runs in the catalog
		logic.live = true
	logic.use(LogicDef.parse(text))
	if Ui.is_compact(main.get_viewport()):
		main.touch.always_show = true  # phones: the Interact pill over Jump
		InputMode.current = InputMode.Kind.TOUCH
		main.hud_controller.update_touch()
	main.hud_controller.logic.hud.model.refresh()
	await _frames(6)
	return main


func avatar_import_done() -> Node:
	return await _avatar_import("vrm1.vrm")


func avatar_import_refused() -> Node:
	return await _avatar_import("big.glb")


func _avatar_import(file: String) -> Node:
	var main := await _start()
	AvatarLibrary.dir = settings_path.get_base_dir().path_join("avatars")
	AvatarLibrary.clear_cache()
	FilePicker.chooser = func(_title: String, _ext: PackedStringArray) -> String:
		return ProjectSettings.globalize_path("res://tests/fixtures/avatars/" + file)
	var page := Router.open(&"avatar_import", {pick = true}) as AvatarImportScreen
	for i in 600:
		if page.model.step in [AvatarImportModel.Step.DONE, AvatarImportModel.Step.FAILED]:
			break
		await _frames(1)
	FilePicker.chooser = Callable()
	await _frames(2)
	# Hold the preview still (the same picture on every run): front on,
	# first frame of idle.
	page.preview.turning = false
	page.preview.face_front()
	var avatar := page.preview.model()
	if avatar:
		var player := avatar.get_node(^"AnimationPlayer") as AnimationPlayer
		player.seek(0.0, true)
		player.pause()
	await _frames(4)
	return main


func shortcuts() -> Node:
	var main := await _start()
	Router.open(&"shortcuts")
	await _frames(6)
	return main
