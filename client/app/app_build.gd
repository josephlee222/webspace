class_name AppBuild
extends Node
## The build view's part of the app: a canvas's Build prompt opens the `build`
## route, the BuildModel gets the space's canvases, the avatar's camera and its
## input, and the walking HUD steps aside while it is open. Leaving the space,
## or the room taking the canvas away, closes it. A `confetti` sound bursts
## blocks over the canvas built on, else over the visitor's own canvas nearby,
## else in front of them.
##
## `app` is the App node: this reads its parts (effects, avatar, hud...).

const ROUTE := &"build"
## A celebration looks for the visitor's canvas this near (metres).
const CONFETTI_NEAR_M := 8.0
## With no canvas near, the burst is this far in front of the visitor and up.
const CONFETTI_AHEAD_M := 1.5
const CONFETTI_UP_M := 1.6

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
	app.effects.logic.confetti_requested.connect(confetti)


## A celebration (a `confetti` sound): voxel confetti over the canvas.
func confetti() -> void:
	var canvases: SpaceCanvases = app.effects.logic.canvases
	var body := app.avatar as Node3D
	if canvases.root == null or body == null:
		return
	var spot := canvases.burst_spot(model.canvas, body.global_position, CONFETTI_NEAR_M)
	if spot.is_empty():
		confetti_ahead(PackedColorArray())
		return
	VoxelConfetti.burst(canvases.root, spot.at, spot.colours, spot.voxel)
	Haptics.bump()


## Confetti in front of the visitor, in `colours` (none: every colour): a won
## round.
func confetti_ahead(colours: PackedColorArray) -> void:
	var root: Node3D = app.effects.logic.canvases.root
	var body := app.avatar as Node3D
	if root == null or body == null:
		return
	var cam := app.get_viewport().get_camera_3d()
	var ahead := -(cam.global_basis if cam else body.global_basis).z
	VoxelConfetti.burst(root, body.global_position + Vector3(ahead.x, 0.0, ahead.z).normalized() * CONFETTI_AHEAD_M
		+ Vector3.UP * CONFETTI_UP_M, colours)
	Haptics.bump()


func _on_route(id: StringName, open: bool) -> void:
	if id != ROUTE:
		return
	var mouse: MouseLook = app.mouse_look
	if open:
		mouse.release()  # the pointer places blocks now
	app.hud_controller.set_building(open)
