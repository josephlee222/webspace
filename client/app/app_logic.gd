class_name AppLogic
extends Node
## Space logic's part of the HUD (v0.2 M10-C): the interact prompt and
## button (InteractHud), taps and clicks on things in the world (then on
## panes, AppPanes), and the
## room's notices: toasts as snackbars and chat lines, both labelled with
## the space's name, and portal offers on the portal card.
##
## `app` is the App node: this reads its parts (effects, hud, chat...).

var app: Node
var logic: SpaceLogic
var hud: InteractHud
## The panes (v0.2 M11-A): a tap that is not on an interactable may be on one.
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
	(app.hud as HudLayout).register_above_thumb(hud.button)
	var mouse: MouseLook = app.mouse_look
	mouse.click_world = _tap
	mouse.click_aimed = func() -> bool:
		return model.press() or (panes != null and panes.tap(app.get_viewport().get_visible_rect().size * 0.5))
	app.touch.tapped.connect(_tap)
	logic.toast_requested.connect(_toast)
	logic.chat_requested.connect(func(text: String) -> void: app.chat.model.add_space_line(space_name(), text))
	logic.portal_offered.connect(func(url: String, title: String) -> void:
		app.shell.portal_card.model.offer(url, title, space_name()))


## Touch controls showing (HudController.update_touch): the Interact pill
## shows only then.
func set_touch_mode(on: bool) -> void:
	if hud:
		hud.set_touch_mode(on)


## The open space's name, as the room's notices are labelled.
func space_name() -> String:
	var title := String(app.runtime.current_manifest.get("title", ""))
	return title if title != "" else tr("This space")


## A tap or click on the world: an interactable in reach, else a pane.
func _tap(at: Vector2) -> bool:
	return hud.model.tap(at, Ui.dp(1.0)) or (panes != null and panes.tap(at))


func _toast(text: String) -> void:
	Snackbar.from_source(space_name(), text)
