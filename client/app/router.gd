extends Node
## Opens and closes screens, registered as the `Router` autoload (UI
## structure plan, S1). Screens are made on first open into the host that
## main mounts, and their models on first use (models are made early so
## main can connect their signals before the screen exists).
##
## Back: Router.back() asks the screen that owns the top overlay first
## (Screen.back()), then closes the top overlay, then runs `fallback_back`
## (main: back a space, to the start page, or out of the app).

signal route_changed(id: StringName, open: bool)

## Back when nothing is open (main sets it).
var fallback_back: Callable
## about: pages the app runs itself rather than as a route (main: about:start
## goes home): name -> Callable(arg: String).
var about_handlers := {}

var _routes := {}  # id -> route Dictionary (Routes.ROUTES plus register())
var _host: Control
var _hosts := {}  # name -> Control, for routes with a `host` (mount(host, name))
var _screens := {}  # id -> Screen
var _models := {}  # id -> ScreenModel
var _open: Array[StringName] = []


func _init() -> void:
	_routes = Routes.ROUTES.duplicate()


## Screens go into `host` from now on (models made earlier are kept).
## With a `host_name`, only routes whose `host` is that name go there (the
## error page under the in-space top bar: &"under_hud").
func mount(host: Control, host_name := &"") -> void:
	if host_name == &"":
		_host = host
	else:
		_hosts[host_name] = host


## Where screens go (null before mount() and after reset()); with a
## `host_name`, that named host, else the main one.
func host(host_name := &"") -> Control:
	var h: Variant = _hosts.get(host_name) if host_name != &"" else _host
	if not is_instance_valid(h):
		h = _host
	return h if is_instance_valid(h) else null


## Frees the screens and forgets the models (main does this on exit).
func reset() -> void:
	for id: StringName in _screens:
		var s: Screen = _screens[id]
		if is_instance_valid(s):
			s.queue_free()
	_screens.clear()
	_models.clear()
	_open.clear()
	_host = null
	_hosts.clear()
	fallback_back = Callable()
	about_handlers.clear()


## Adds or replaces a route (tests and plug-ins).
func register(id: StringName, route: Dictionary) -> void:
	_routes[id] = route


func unregister(id: StringName) -> void:
	_routes.erase(id)
	_models.erase(id)
	if _screens.has(id) and is_instance_valid(_screens[id]):
		(_screens[id] as Screen).queue_free()
	_screens.erase(id)
	_open.erase(id)


func has_route(id: StringName) -> bool:
	return _routes.has(id)


## The route's model, made on first use.
func model(id: StringName) -> ScreenModel:
	if not _models.has(id):
		var script: Variant = _routes[id].get("model")
		if script is String:
			script = load(script)
		_models[id] = (script.new() if script else ScreenModel.new()) as ScreenModel
	return _models[id]


## The route's screen, made (not opened) on first use.
func screen(id: StringName) -> Screen:
	var s: Screen = _screens.get(id)
	if is_instance_valid(s):
		return s
	var route: Dictionary = _routes[id]
	var into := host(route.get("host", &""))
	assert(into != null, "Router.mount() first")
	var script: Variant = route.screen  # a path, or a Script (tests)
	s = (load(script) if script is String else script).new()
	s.route = id
	s.model = model(id)
	s.name = String(id).to_pascal_case() + "Screen"
	var layer: int = UiStack.Layer.get(String(route.get("layer", &"PAGE")), UiStack.Layer.PAGE)
	s.set_meta(&"layer", layer)
	into.add_child(s)
	# Draw order follows the layers (a sheet under a page under a menu),
	# whichever was made first.
	for other in into.get_children():
		if other != s and other is Screen and int(other.get_meta(&"layer", 0)) > layer:
			into.move_child(s, other.get_index())
			break
	if not route.get("self_tracked", false):
		UiStack.track(s, layer, route.get("closable", true))
	_screens[id] = s
	return s


## True when `s` is the screen the router made for its route.
func owns(s: Screen) -> bool:
	return s.route != &"" and _screens.get(s.route) == s


func open(id: StringName, args := {}) -> Screen:
	var s := screen(id)
	_open.erase(id)
	_open.append(id)
	s.show_now(args)
	route_changed.emit(id, true)
	return s


func close(id: StringName) -> void:
	if id not in _open:
		return
	_open.erase(id)  # first: conceal() may call back into close()
	(_screens[id] as Screen).hide_now()
	route_changed.emit(id, false)


## Closes the open screens that pick somewhere to go (`closes_on_open`
## routes): a space is opening.
func close_pickers() -> void:
	for id: StringName in _open.duplicate():
		if _routes.get(id, {}).get("closes_on_open", false):
			close(id)


## Opens an about: page typed in an address field (Routes.ABOUT and
## about_handlers): about:history, about:settings/display, about:start.
## False when `uri` is not an about: address (open it as a space).
func open_uri(uri: String) -> bool:
	var text := uri.strip_edges()
	if not text.to_lower().begins_with("about:"):
		return false
	var rest := text.substr(6)
	var page := rest.get_slice("/", 0).to_lower()
	var arg := rest.substr(page.length() + 1).uri_decode().replace("-", " ") if "/" in rest else ""
	if about_handlers.has(page):
		(about_handlers[page] as Callable).call(arg)
		return true
	var known: Dictionary = Routes.ABOUT.get(page, {})
	if known.is_empty() or not has_route(known.route):
		Snackbar.say(tr("There is no page called about:%s") % page, "", Callable(), Snackbar.SHORT)
		return true
	var args := {}
	if known.has("arg"):
		args[known.arg] = arg
	open(known.route, args)
	return true


func toggle(id: StringName, args := {}) -> void:
	if is_open(id):
		close(id)
	else:
		open(id, args)


func is_open(id: StringName) -> bool:
	return id in _open


## The open routes, oldest first.
func open_routes() -> Array[StringName]:
	return _open.duplicate()


## The route of the screen that owns the top overlay, else the route opened
## last, else &"".
func top() -> StringName:
	var s := Screen.of(UiStack.top())
	if s and owns(s):
		return s.route
	return _open.back() if not _open.is_empty() else &""


## Android Back, Esc and gamepad B. False when nothing took it.
func back() -> bool:
	var top_node := UiStack.top()
	if top_node:
		var s := Screen.of(top_node)
		if s == top_node:
			s.dismiss()  # back(), else close (menus pick their own way out)
			return true
		if s and s.is_open() and s.back():
			return true
		return UiStack.close_top()
	if fallback_back.is_valid():
		fallback_back.call()
		return true
	return false


## Low memory: frees the views of closed screens. Their models stay, so
## they come back as they were.
func trim() -> int:
	var freed := 0
	for id: StringName in _screens.keys():
		var s: Screen = _screens[id]
		if id in _open or not is_instance_valid(s) or s.visible:
			continue
		_screens.erase(id)
		s.queue_free()
		freed += 1
	return freed
