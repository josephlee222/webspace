class_name AppBuild
extends Node
## The build view's part of the app (0.4.0 M20-D): a canvas's Build prompt
## opens the `build` route, the BuildModel gets the space's canvases, the
## avatar's camera and its input, and the walking HUD steps aside while it
## is open. Leaving the space, or the room taking the canvas away, closes
## it.
##
## `app` is the App node: this reads its parts (effects, avatar, hud...).

const ROUTE := &"build"

var app: Node
var model: BuildModel


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppBuild"


func build() -> void:
	var canvases: SpaceCanvases = app.effects.logic.canvases
	model = Router.model(ROUTE) as BuildModel
	model.attach(canvases, app.avatar.camera_rig, app.avatar.input)
	model.ended.connect(func() -> void: Router.close(ROUTE))
	canvases.open_build = func(canvas: String) -> void:
		model.rig = app.avatar.camera_rig  # made with the avatar
		Router.open(ROUTE, {canvas = canvas})
	Router.route_changed.connect(_on_route)
	app.runtime.closed.connect(func() -> void: Router.close(ROUTE))


func _on_route(id: StringName, open: bool) -> void:
	if id != ROUTE:
		return
	var mouse: MouseLook = app.mouse_look
	if open:
		mouse.release()  # the pointer places blocks now
	app.hud_controller.set_building(open)
