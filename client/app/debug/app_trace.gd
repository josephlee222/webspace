class_name AppTrace
extends Node
## `-- --trace` prints what the app is doing once a second, as one line of JSON
## after "webspace: trace ". It is how a check outside the app follows it where
## there is no debugger to attach (build.py web-test reads a browser's console).

const PREFIX := "webspace: trace "
const PERIOD_S := 1.0

var app: App


func _init(owner_app: App) -> void:
	app = owner_app
	name = "AppTrace"


static func attach(owner_app: App) -> void:
	if "--trace" in OS.get_cmdline_user_args():
		owner_app.add_child(AppTrace.new(owner_app))


func _ready() -> void:
	var t := Timer.new()
	t.wait_time = PERIOD_S
	t.timeout.connect(func() -> void: print(PREFIX + JSON.stringify(state())))
	add_child(t)
	t.start()


## {space, room, you (metres), others (names, without NPCs), fps, stored,
## screens (open routes), code (the address in a browser's QR code)}.
func state() -> Dictionary:
	var at := app.avatar.global_position
	var people := app.presence.people
	var others := PackedStringArray()
	for u: Dictionary in people.users():
		if u.get("id") != people.your_id:
			others.append(str(u.get("name", "")))
	return {
		space = app.runtime.current_url,
		room = app.presence.state,
		you = [snappedf(at.x, 0.01), snappedf(at.y, 0.01), snappedf(at.z, 0.01)],
		others = others,
		fps = Engine.get_frames_per_second(),
		stored = not WebStorage.blocked(),
		screens = Router.open_routes(),
		code = app.nav.visit.handover.link,
	}
