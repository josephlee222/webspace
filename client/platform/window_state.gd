class_name WindowState
extends Node
## Remembers the desktop window between runs (plan M6.14): size, position,
## maximised and full screen, in [webspace_window] of user://settings.cfg. Restores
## on start (only onto a screen that still exists), saves after a change
## settles and on quit. F11 (main) calls toggle_fullscreen().

const SECTION := "webspace_window"
const SAVE_DELAY := 0.5
const MIN_SIZE := Vector2i(640, 400)

var path := UserSettings.PATH

var _save_timer: Timer


static func supported() -> bool:
	return SingleInstance.supported() and DisplayServer.get_name() != "headless"


func _ready() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DELAY
	_save_timer.timeout.connect(save)
	add_child(_save_timer)
	if not supported():
		return
	restore()
	get_tree().root.size_changed.connect(_save_timer.start)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if supported():
			save()


## The window as it is now.
static func capture() -> Dictionary:
	var mode := DisplayServer.window_get_mode()
	return {
		"size": DisplayServer.window_get_size(),
		"position": DisplayServer.window_get_position(),
		"maximized": mode == DisplayServer.WINDOW_MODE_MAXIMIZED,
		"fullscreen": mode in [DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN],
	}


func save() -> void:
	write(capture(), path)


static func write(state: Dictionary, file := UserSettings.PATH) -> Error:
	var cfg := ConfigFile.new()
	cfg.load(file)
	for key: String in state:
		cfg.set_value(SECTION, key, state[key])
	return cfg.save(file)


## The saved state, or {} if none.
static func read(file := UserSettings.PATH) -> Dictionary:
	var cfg := ConfigFile.new()
	if cfg.load(file) != OK or not cfg.has_section(SECTION):
		return {}
	var out := {}
	for key in cfg.get_section_keys(SECTION):
		out[key] = cfg.get_value(SECTION, key)
	return out


func restore() -> void:
	var s := read(path)
	if s.is_empty():
		return
	var size: Vector2i = s.get("size", Vector2i.ZERO)
	var pos: Vector2i = s.get("position", Vector2i.ZERO)
	if size.x >= MIN_SIZE.x and size.y >= MIN_SIZE.y:
		var rect := fit_on_screens(Rect2i(pos, size), _screens())
		DisplayServer.window_set_size(rect.size)
		DisplayServer.window_set_position(rect.position)
	if s.get("fullscreen", false):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif s.get("maximized", false):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)


static func toggle_fullscreen() -> void:
	var full := DisplayServer.window_get_mode() in [
		DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	]
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)


## `rect` moved (and shrunk) so that its title bar is on one of `screens`;
## a monitor that was unplugged sends the window to the first screen.
static func fit_on_screens(rect: Rect2i, screens: Array[Rect2i]) -> Rect2i:
	if screens.is_empty():
		return rect
	var target: Rect2i = screens[0]
	var best := 0
	for s in screens:
		var overlap := s.intersection(rect).get_area()
		if overlap > best:
			best = overlap
			target = s
	var size := rect.size.min(target.size)
	var pos := rect.position
	if best == 0:
		pos = target.position + (target.size - size) / 2
	pos.x = clampi(pos.x, target.position.x, target.end.x - size.x)
	pos.y = clampi(pos.y, target.position.y, target.end.y - size.y)
	return Rect2i(pos, size)


static func _screens() -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	for i in DisplayServer.get_screen_count():
		out.append(DisplayServer.screen_get_usable_rect(i))
	return out
