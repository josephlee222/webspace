class_name NewSpaceModel
extends ScreenModel
## New space's data and actions: the templates by kind (CreatorTemplates),
## the one picked, and making a space from it on a worker thread. The app
## opens the editor on `created`.

signal created(id: String)

## What the tabs show: everything, or one kind.
const ALL := &""

var projects := CreatorProjects.new()
var templates := CreatorTemplates.new()
## The kind shown (CreatorTemplates.KINDS), or ALL.
var kind := ALL
## The picked template's name ("" for none).
var picked := ""

var _mine: Array[Dictionary] = []
var _task := -1
var _made := ""


## A fresh start each time the page opens; `first` picks the first template
## (a wide window shows its details at once).
func start(first: bool) -> void:
	_mine = templates.mine()
	kind = ALL
	picked = String(CreatorTemplates.bundled()[0].name) if first and not CreatorTemplates.bundled().is_empty() else ""
	notify_changed()


## The templates of kind `k`, in order.
func of_kind(k: StringName) -> Array[Dictionary]:
	if k == &"mine":
		return _mine
	return CreatorTemplates.bundled().filter(func(t: Dictionary) -> bool: return t.kind == String(k))


## The kinds with something in them, for the tabs and sections.
func kinds() -> Array[StringName]:
	return CreatorTemplates.KINDS.filter(func(k: StringName) -> bool: return not of_kind(k).is_empty())


func set_kind(k: StringName) -> void:
	kind = k
	notify_changed()


func pick(name: String) -> void:
	picked = name
	notify_changed()


## The picked template, or {}.
func template() -> Dictionary:
	for t in _mine:
		if t.name == picked:
			return t
	return CreatorTemplates.find(picked)


func picture(t: Dictionary) -> Texture2D:
	return CreatorTemplates.picture(String(t.get("base", t.name)))


## The colour behind a template without a picture.
static func tint(t: Dictionary) -> Color:
	return Places.tint(String(t.name))


## When the person saved this one ("2 days ago").
static func when(t: Dictionary) -> String:
	return Places.when(int(t.made))


## Makes a space from the picked template, then says it is `created`. No
## title: the template's own name ("Coin rush"); blank ground is "My space".
func create(title: String) -> void:
	var t := template()
	if _task >= 0 or t.is_empty():
		return
	title = title.strip_edges()
	if title == "":
		title = default_title(t)
	var from := picked
	_task = WorkerThreadPool.add_task(func() -> void: _made = projects.create(title, from, templates), false, "Creator new space")
	notify_changed()
	_wait.call_deferred()


static func default_title(t: Dictionary) -> String:
	match String(t.get("kind", "blank")):
		"blank":
			return CreatorHints.translate("My space")
		"mine":
			return String(t.title)
	return CreatorHints.translate(String(t.title))


func _wait() -> void:
	while _task >= 0 and not WorkerThreadPool.is_task_completed(_task):
		await (Engine.get_main_loop() as SceneTree).process_frame
	if _task < 0:
		return
	Workers.wait(_task)
	_task = -1
	notify_changed()
	if _made != "":
		created.emit(_made)
	else:
		Snackbar.say(tr("Couldn't make the space: is the device's storage full?"))


func creating() -> bool:
	return _task >= 0


## Removes a saved template; spaces made from it stay.
func remove(name: String) -> void:
	if templates.remove(name):
		_mine = templates.mine()
		if picked == name:
			picked = ""
		notify_changed()
