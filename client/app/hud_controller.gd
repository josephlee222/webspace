class_name HudController
extends Node
## The in-space HUD's wiring: puts the controls in their HudLayout slots, makes
## the jump button, stick hint and room notice, and decides when the touch
## controls show, which way the screen may turn and where the camera looks. The
## views it places listen to AppState for the phone layout themselves.
##
## `app` is the App node: this reads its parts (shell, chat, touch...).

## The jump button's touch size, and how big it is drawn on phones.
const JUMP_DP := 80.0
const JUMP_DP_COMPACT := 68.0

var app: Node
var jump_button: RoundButton
var stick_hint: Label
var room_notice: RoomNotice
## Space logic's prompt, Interact button and notices.
var logic: AppLogic
## The space's 2D panes and their sheet.
var panes: AppPanes
## The Emotes disc and wheel.
var emotes: AppEmotes
## Building on a canvas (0.4.0, the build view): the bar, chat and thumb
## controls give the screen to the build view's own; the space's stat
## chips stay.
var building := false
## The build view's wiring.
var build_part: AppBuild
## Spaces on phones only; tablets and the start page rotate.
var landscape_locked := false
## Settings > Controls > Camera follows.
var camera_follows := true

var _typing := {}  # which text fields have focus


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "HudController"


## Puts the in-space controls in their HUD slots.
func build() -> void:
	var hud: HudLayout = app.hud
	var chat: ChatPanel = app.chat
	hud.register(app.shell.bar, HudLayout.Slot.TOP)
	hud.register(chat.people_chip, HudLayout.Slot.TOP_END)
	hud.register(chat.log_root, HudLayout.Slot.LOG)
	# The lines' backdrop follows the daylight behind them.
	var look: SpaceEnvironment = app.space_look
	chat.log_root.set_world_light(1.0 - look.darkness)
	look.darkness_changed.connect(func(dark: float) -> void: chat.log_root.set_world_light(1.0 - dark))
	jump_button = RoundButton.make(&"chevrons-up", "Jump", JUMP_DP)
	jump_button.name = "Jump"
	jump_button.action = InputActions.JUMP
	hud.register(jump_button, HudLayout.Slot.THUMB)
	hud.register(chat.chat_button, HudLayout.Slot.THUMB)
	hud.register(chat.people_button, HudLayout.Slot.THUMB)
	emotes = AppEmotes.new(app)
	add_child(emotes)
	emotes.build()
	panes = AppPanes.new(app)
	add_child(panes)
	panes.build()
	logic = AppLogic.new(app)
	add_child(logic)
	logic.panes = panes
	logic.build()
	panes.space_name = logic.space_name
	build_part = AppBuild.new(app)
	add_child(build_part)
	build_part.build()
	logic.game.model.won.connect(build_part.confetti_ahead)
	# Over the world, like the chat log: readable on a light floor.
	stick_hint = Text.style(Text.line("Move: touch anywhere on the left", &"caption"), &"caption", &"neutral", true)
	stick_hint.name = "StickHint"
	stick_hint.clip_text = false
	stick_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.register(stick_hint, HudLayout.Slot.HINT)
	app.touch.stick_used.connect(func() -> void:
		stick_hint.set_meta(&"used", true)
		update_touch())
	room_notice = RoomNotice.new()
	UiStack.track(room_notice, UiStack.Layer.DIALOG)
	app.ui.add_child(room_notice)
	room_notice.model.attach(app.presence)
	room_notice.home_requested.connect(app.go_home)
	hud.register(room_notice.banner, HudLayout.Slot.BANNER)
	app.ui.move_child(chat, -1)
	hud.compact_changed.connect(_set_compact)
	Router.route_changed.connect(func(id: StringName, _open: bool) -> void:
		if id == &"error":
			update_touch())
	InputMode.changed.connect(_on_input_mode)
	app.get_viewport().size_changed.connect(apply_orientation)
	var card: PortalCard = app.shell.portal_card
	card.shown_changed.connect(func(on: bool) -> void:
		hud.hold(&"portal", on)
		if on:
			card.set_right_clearance(hud.thumb_clearance()))
	chat.typing_changed.connect(set_typing.bind(&"chat"))
	app.shell.typing_changed.connect(set_typing.bind(&"address"))
	app.get_viewport().size_changed.connect(layout_top)
	Ui.scale_changed.connect(func(_s: float) -> void: layout_top())
	_set_compact(Ui.is_compact(app.get_viewport()))
	update_touch()
	layout_top()


## Tab strip on larger screens only; the HUD and start page sit under it.
func layout_top() -> void:
	if Router.host() != app.screens:  # leaving (tests): the router has let go of our screens
		return
	var strip: TabStrip = app.tab_strip
	strip.visible = not Ui.is_compact(app.get_viewport()) and not WebPage.hosted()
	var top := strip.get_combined_minimum_size().y if strip.visible else 0.0
	(Router.screen(&"start") as Control).offset_top = top
	app.hud.top_inset = top


## The phone layout: views follow AppState; the jump disc is drawn smaller, as
## easy to hit as before.
func _set_compact(on: bool) -> void:
	jump_button.diameter = JUMP_DP_COMPACT if on else JUMP_DP
	jump_button.touch_dp = JUMP_DP
	emotes.set_compact(on)
	AppState.compact = on


## Touch stick, jump and the hint: on touch screens, in a space, not while
## typing, and not after keyboard or gamepad input until the next touch.
func update_touch() -> void:
	if jump_button == null:
		return
	var touch: TouchControls = app.touch
	var error := Router.is_open(&"error")
	var touch_mode := (touch.always_show or TouchControls.has_touch()) and InputMode.wants_touch_controls()
	var on: bool = touch_mode and not app.nav.on_start and _typing.is_empty() and not error and not building
	# The error page sits under the top bar; the world's controls go. The
	# build view brings its own bar and buttons.
	app.hud.slot(HudLayout.Slot.THUMB).visible = not error and not building
	app.hud.slot(HudLayout.Slot.LOG).visible = not error and not building
	app.hud.slot(HudLayout.Slot.GAME).visible = not error and not building
	app.hud.slot(HudLayout.Slot.CENTRE).visible = not error and not building
	app.hud.slot(HudLayout.Slot.TOP).visible = not building
	app.hud.slot(HudLayout.Slot.TOP_END).visible = not building
	touch.visible = on
	jump_button.visible = on
	# Emotes in any space, with a mouse too (the docked bar's cluster).
	emotes.button.visible = not app.nav.on_start and _typing.is_empty() and not error and not building
	logic.set_touch_mode(on)
	logic.hud.visible = not building
	stick_hint.visible = on and not stick_hint.has_meta(&"used")


## Spaces are landscape on phones; the start page, tablets and foldables when
## unfolded turn freely. Runs again when the window resizes, as a fold or
## unfold does.
func apply_orientation() -> void:
	var lock: bool = not app.nav.on_start and Ui.is_compact(app.get_viewport())
	if lock != landscape_locked:
		landscape_locked = lock
		Platform.lock_landscape(lock)


func _on_input_mode(_kind: int) -> void:
	update_touch()
	update_camera_follow()


## The camera swings behind the avatar while walking with the touch stick or a
## gamepad (setting "Camera follows"); mouse and keys steer it themselves.
func update_camera_follow() -> void:
	var avatar: AvatarController = app.avatar
	if avatar and avatar.camera_rig:
		var analog := InputMode.current in [InputMode.Kind.TOUCH, InputMode.Kind.PAD]
		avatar.camera_rig.follow = camera_follows and analog


## The build view opened or closed: the walking HUD steps aside.
func set_building(on: bool) -> void:
	building = on
	update_touch()


## A text field took (or let go of) the keyboard: no walking while typing.
func set_typing(typing: bool, field: StringName) -> void:
	if typing:
		_typing[field] = true
	else:
		_typing.erase(field)
	app.avatar.input.suspended = not _typing.is_empty()
	update_touch()


## A diagnostic line for developers: printed, so it lands in the debug menu's
## Log tab (DebugLog) and the terminal, never on the HUD. Things a person must
## know use Snackbar, RoomNotice or the error page instead.
func status(text: String) -> void:
	if text != "":
		print("webspace: ", text)
