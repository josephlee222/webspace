extends GutTest
## The New space page: tiles for finished games and places, chips for blank
## ground, tabs that filter them, details beside them in a wide window and in
## a sheet on a phone, and Create, which makes the space on a worker and says
## which one. My templates appear once there is one, and can be deleted.

const ROOT := "user://test_new_space"

var _was_projects := ""
var _was_templates := ""
var _was_compact := false
var _host: Control


func before_each() -> void:
	_was_projects = CreatorProjects.default_root
	_was_templates = CreatorTemplates.default_root
	_was_compact = AppState.compact
	CreatorProjects.remove_tree(ROOT)
	CreatorProjects.default_root = ROOT.path_join("creator")
	CreatorTemplates.default_root = ROOT.path_join("templates")


func after_each() -> void:
	Router.reset()
	Snackbar.clear_all()  # "Saved to My templates"
	CreatorProjects.default_root = _was_projects
	CreatorTemplates.default_root = _was_templates
	AppState.compact = _was_compact
	CreatorProjects.remove_tree(ROOT)
	await wait_process_frames(1)


func test_a_wide_window_shows_the_details_beside_the_templates() -> void:
	var s := await _open(Vector2(1280, 720))
	var m: NewSpaceModel = s.model
	assert_true(s.beside.visible)
	assert_eq(m.picked, CreatorTemplates.bundled()[0].name, "the first one is picked")
	assert_eq(s.details.yours.get_child_count(), 4, "a heading and three lines")
	assert_false(s.create.disabled)
	assert_false(s.details.remove_button.visible, "bundled ones stay")
	assert_eq(_names(s), ["Game", "Place", "Blank"])
	_tile(s, "coins").pressed.emit()
	await wait_process_frames(2)
	assert_eq(m.picked, "coins")
	assert_eq(s.details.name_label.text, "Coin rush")
	assert_true(Router.back(), "Back closes it")
	assert_false(Router.is_open(&"new_space"))


func test_tabs_filter_the_templates() -> void:
	var s := await _open(Vector2(1280, 720))
	s.tabs.selected.emit(2)
	await wait_process_frames(2)
	assert_eq((s.model as NewSpaceModel).kind, &"place")
	assert_eq(_names(s), ["Place"])
	s.tabs.selected.emit(0)
	await wait_process_frames(2)
	assert_eq(_names(s), ["Game", "Place", "Blank"])


func test_create_makes_the_space_and_says_which() -> void:
	var s := await _open(Vector2(1280, 720))
	var m: NewSpaceModel = s.model
	var made: Array[String] = []
	m.created.connect(func(id: String) -> void: made.append(id))
	m.pick("coins")
	s.create.pressed.emit()
	s.create.pressed.emit()
	await _until(func() -> bool: return not made.is_empty())
	m.pick("island")
	s.details.title_field.text = "Palm bay"
	s.create.pressed.emit()
	await _until(func() -> bool: return made.size() > 1)
	assert_eq(made.size(), 2, "pressing twice makes one")
	assert_eq(m.projects.meta(made[0]).title, "Coin rush", "no title: the template's name")
	assert_eq(m.projects.meta(made[1]).title, "Palm bay")
	assert_eq(m.projects.meta(made[1]).template, "island")


func test_a_phone_shows_the_details_in_a_sheet() -> void:
	AppState.compact = true
	var s := await _open(Vector2(390, 844))
	var m: NewSpaceModel = s.model
	assert_false(s.beside.visible)
	assert_eq(m.picked, "", "nothing is picked for you")
	assert_false(s.sheet.is_open())
	_tile(s, "cafe").pressed.emit()
	await wait_process_frames(2)
	assert_true(s.sheet.is_open())
	assert_eq(s.sheet.title, "Café")
	assert_true(s.sheet.is_ancestor_of(s.details))
	assert_true(s.sheet.is_ancestor_of(s.create))
	s.sheet.close()
	await _until(func() -> bool: return m.picked == "")
	assert_eq(m.picked, "", "closing the sheet lets go of it")


func test_my_templates_come_and_go() -> void:
	var start := StartModel.new()
	var id := start.projects.create("Hide and seek", "arena")
	start.save_template(id, "Hide and seek")
	var kept := CreatorTemplates.new()
	await _until(func() -> bool: return not kept.mine().is_empty())
	var s := await _open(Vector2(1280, 720))
	var m: NewSpaceModel = s.model
	assert_eq(_names(s), ["Game", "Place", "Blank", "Mine"])
	var name: String = kept.mine()[0].name
	_tile(s, name).pressed.emit()
	await wait_process_frames(2)
	assert_true(s.details.remove_button.visible)
	assert_eq(s.details.name_label.text, "Hide and seek")
	assert_not_null(s.details.picture.texture, "the picture of the template it came from")
	m.remove(name)
	await wait_process_frames(2)
	assert_eq(_names(s), ["Game", "Place", "Blank"])
	assert_eq(kept.mine().size(), 0)
	assert_true(s.create.disabled, "nothing is picked now")


func _open(size: Vector2) -> NewSpaceScreen:
	_host = Control.new()
	_host.size = size
	add_child_autofree(_host)
	Router.mount(_host)
	var s := Router.open(&"new_space") as NewSpaceScreen
	assert_not_null(s)
	await wait_process_frames(2)
	return s


func _names(s: NewSpaceScreen) -> Array:
	return s.sections.get_children().map(func(n: Node) -> String: return n.name).filter(
		func(n: String) -> bool: return n in ["Game", "Place", "Blank", "Mine"])


## The grid's tile called `name`.
func _tile(s: NewSpaceScreen, name: String) -> Tile:
	return s.sections.find_child(name, true, false) as Tile


func _until(done: Callable) -> void:
	for i in 600:
		if done.call():
			return
		await wait_process_frames(1)
