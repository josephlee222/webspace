class_name Screen
extends Control
## The base of every screen (UI structure plan, S1): menus, sheets and
## pages that open over the app. A screen builds its view from the kit
## (build()), reads its ScreenModel and never opens or closes itself:
## Router.open(route) and Router.close(route) do that, and Back goes through
## Router.back(), which asks the top screen first (back()).
##
## Subclasses override build(), and as needed make_model(), enter(args),
## leave(), back(), present() and conceal(). A screen made with .new()
## outside the router (tests, the gallery) still opens with open().

## The route id when the router made this screen, else &"".
var route: StringName = &""
var model: ScreenModel
## How present() and conceal() animate (Motion.Kind), and how fast.
var show_kind := Motion.Kind.FADE
var hide_kind := Motion.Kind.FADE
var show_time := Motion.FAST
var hide_time := Motion.FAST

var _built := false
var _shown := false


func _init() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ensure_built()


## Builds the view once, making the model first if none was given.
func ensure_built() -> void:
	if _built:
		return
	_built = true
	if model == null:
		model = make_model()
	build()


## The model to use when the router gave none.
func make_model() -> ScreenModel:
	return ScreenModel.new()


## Builds the view (once).
func build() -> void:
	pass


## Called each time the screen opens, with the router's arguments.
func enter(_args: Dictionary) -> void:
	pass


## Called each time the screen closes.
func leave() -> void:
	pass


## Back while this screen is on top. True when the screen handled it (for
## example a drill-down going up a level); false closes the screen.
func back() -> bool:
	return false


## Shows the view with show_kind. Screens that wrap an overlay (a Sheet)
## open it here instead.
func present() -> void:
	Motion.show(self, show_kind, show_time)


## Hides the view with hide_kind.
func conceal() -> void:
	Motion.hide(self, hide_kind, hide_time)


func is_open() -> bool:
	return _shown


## Back from UiStack (gamepad B, close_top) and the screen's own back
## arrow: back() first, else close.
func dismiss() -> void:
	if not back():
		close()


## Fades in part of the screen (a drill-down's new level).
func reveal(part: CanvasItem) -> void:
	Motion.show(part, Motion.Kind.FADE, Motion.FAST)


## Fades in and lifts `parts` one after another (the start page's cards at
## launch; motion spec: app start). Motion.stagger caps the delays.
func rise_in(parts: Array, step := Motion.STAGGER_STEP) -> void:
	Motion.stagger(parts, Motion.Kind.RISE, step)


## A drill-down's page change inside the screen: `to` slides in (phones)
## or shifts in (elsewhere) over `from`, which leaves the other way.
func turn_page(from: CanvasItem, to: CanvasItem, forward: bool) -> void:
	Motion.page(from, to, forward)


## Opens through the router when it owns this screen, else on its own.
func open(args := {}) -> void:
	if Router.owns(self):
		Router.open(route, args)
	else:
		show_now(args)


## Closes through the router when it owns this screen, else on its own.
func close() -> void:
	if Router.owns(self):
		Router.close(route)
	else:
		hide_now()


## Router only: opens the view without asking the router.
func show_now(args: Dictionary) -> void:
	ensure_built()
	_shown = true
	enter(args)
	present()


## Router only: closes the view without asking the router.
func hide_now() -> void:
	if not _shown:
		return
	_shown = false
	leave()
	conceal()


## This screen's size class (UiTokens.SizeClass), from its own size, so a
## screen laid out in part of the window picks the right layout.
func size_class() -> UiTokens.SizeClass:
	return Ui.size_class_for(size / Ui.ui_scale)


## The screen that `node` is part of, or null.
static func of(node: Node) -> Screen:
	while node:
		if node is Screen:
			return node
		node = node.get_parent()
	return null
