class_name AppCreator
extends Node
## The space editor's part of the app (docs/creating.md): the start page's
## Create section opens the `creator` route on a project; this puts the
## editor's 3D world (CreatorStage) and camera (CreatorCamera) in the scene,
## turns the world on (the start page turns it off), gives it the space's sky,
## and brings the start page back when the editor closes.
##
## Walk here: the stage's auto colliders, the avatar dropped at the spot
## with the normal controls and a Back to the editor button; rules, NPCs
## and panes stay still (they run on a server). Back returns to the editor
## at the same view.
##
## `app` is the App node: this reads its parts (avatar, space_look, nav...).

const ROUTE := &"creator"
## Where the editor's look is parsed from (never fetched).
const LOOK_URL := "https://creator.invalid/space.json"

var app: Node
var model: CreatorModel
var stage := CreatorStage.new()
var cam := CreatorCamera.new()
var walking := false
## Test on server, Publish and invite links.
var server: AppCreatorServer
var walk_back: Button
var _look_for := ""  # the project whose sky is showing


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppCreator"


## The stage, camera and Back button are out of the tree while the editor
## is closed: they go with this part.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	# One by one: one may be gone already (the Back button goes with app.ui),
	# and a freed object can't go in a typed array.
	if is_instance_valid(stage) and stage.get_parent() == null:
		stage.free()
	if is_instance_valid(cam) and cam.get_parent() == null:
		cam.free()
	if is_instance_valid(walk_back) and walk_back.get_parent() == null:
		walk_back.free()


## Makes the part, adds it under `owner_app` and builds it.
static func attach(owner_app: Node) -> AppCreator:
	var c := AppCreator.new(owner_app)
	owner_app.add_child(c)
	c.build()
	return c


## Mouse look while walking: only with nothing over the (hidden) editor.
func look_allowed() -> bool:
	return UiStack.top() == null or UiStack.top() == Router.screen(ROUTE)


func build() -> void:
	model = Router.model(ROUTE) as CreatorModel
	model.stage = stage
	model.cam = cam
	model.walk_requested.connect(walk)
	model.walk_end_requested.connect(end_walk)
	model.changed.connect(_on_model_changed)
	Router.route_changed.connect(_on_route)
	(Router.model(&"new_space") as NewSpaceModel).created.connect(func(id: String) -> void:
		Router.close(&"new_space")
		open_project(id))
	walk_back = B.named(B.button(tr("Back to the editor"), &"filled", end_walk, &"accent"), "WalkBack") as Button
	B.icon(walk_back, &"chevron-left", 20)
	walk_back.visible = false
	server = AppCreatorServer.attach(app, self)


## Opens project `id` in the editor (the start page's My spaces).
func open_project(id: String) -> void:
	Router.open(ROUTE, {project = id})


func _on_route(id: StringName, open: bool) -> void:
	if id != ROUTE:
		return
	if open:
		_enter()
	else:
		_leave()


func _enter() -> void:
	if stage.get_parent() == null:
		app.add_child(stage)
		app.add_child(cam)
	if walk_back.get_parent() == null:
		app.ui.add_child(walk_back)
	Router.close(&"start")
	app.nav.on_start = false
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
	Platform.keep_screen_on(true)
	app.shell.bar.visible = false
	app.hud.visible = false
	cam.make_current()
	# The start page closes the curtain (the app's background colour, over
	# the world); the editor's world is behind it.
	app.nav.curtain.open()


func _leave() -> void:
	if walking:
		end_walk()
	for n: Node in [stage, cam]:
		if n.get_parent():
			n.get_parent().remove_child(n)
	_look_for = ""
	app.space_look.reset()
	app.hud.visible = true
	app.nav.show_start(true)


## The space's sky and sun once its source is in.
func _on_model_changed() -> void:
	var showing := "%s/%d" % [model.project.id, model.look_rev]
	if model.project.state != CreatorProject.State.READY or _look_for == showing:
		return
	_look_for = showing
	var m := look_manifest(model.project.title, CreatorLook.environment_of(model))
	if not m.is_empty():
		app.space_look.apply(m)


## The parsed manifest that shows a source's look (title and environment),
## or {} when the environment is refused. The app's own reader, so the
## editor shows a space as visitors will.
static func look_manifest(title: String, env: Dictionary) -> Dictionary:
	var text := JSON.stringify({"format": "webspace/1", "title": title if title != "" else "Space",
		"scene": {"url": "scene.glb"}, "environment": env})
	var r: Dictionary = WebspaceManifest.parse(text.to_utf8_buffer(), LOOK_URL)
	if not r.get("ok", false):
		push_warning("editor sky: %s" % r.get("message", ""))
		return {}
	return r.manifest


## Walk here: the avatar at `at` facing `yaw`, on the solid layers' boxes.
func walk(at: Vector3, yaw: float) -> void:
	var solid: Array[int] = []
	for i in model.layers.list().size():
		if model.layers.list()[i].collide:
			solid.append(i)
	stage.make_colliders(solid)
	stage.markers.show_markers(false)  # the pieces' previews stay, their markers go
	stage.ghost.hide_all()
	stage.camera = null  # the tiers follow whichever camera is current
	walking = true
	model.walking = true
	var screen := Router.screen(ROUTE)
	if screen:
		screen.visible = false
	var avatar: AvatarController = app.avatar
	avatar.process_mode = Node.PROCESS_MODE_INHERIT
	avatar.visible = true
	avatar.teleport(Transform3D(Basis(Vector3.UP, yaw), at + Vector3.UP * 0.05))
	avatar.camera_rig.camera.make_current()
	app.touch.visible = TouchControls.has_touch() and InputMode.wants_touch_controls()
	walk_back.visible = true
	walk_back.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE)
	walk_back.position += Vector2.ONE * Ui.dp(UiTokens.SPACE_MD)


## Back from Walk here to the editor, at the view it had.
func end_walk() -> void:
	if not walking:
		return
	walking = false
	model.walking = false
	walk_back.visible = false
	app.touch.visible = false
	var avatar: AvatarController = app.avatar
	avatar.visible = false
	avatar.process_mode = Node.PROCESS_MODE_DISABLED
	stage.remove_colliders()
	stage.markers.show_markers(true)
	stage.camera = cam.camera
	cam.make_current()
	var screen := Router.screen(ROUTE)
	if screen:
		screen.visible = true

