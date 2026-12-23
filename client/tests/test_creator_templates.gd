extends GutTest
## What New space starts from, and what comes after. Every bundled template
## says what it is, has a picture and opens in the editor with nothing wrong;
## a space can be kept as a template and starts new ones; the "Make it yours"
## list goes to the thing a line is about, ticks itself once that changes and
## is remembered with the space.

const ROOT := "user://test_creator_templates"
const PROJECTS := ROOT + "/creator"
const SAVED := ROOT + "/templates"

var _projects: CreatorProjects
var _templates: CreatorTemplates


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(PROJECTS)
	_projects = CreatorProjects.new(PROJECTS)
	_templates = CreatorTemplates.new(SAVED)


func after_each() -> void:
	Snackbar.clear_all()  # "The list is put away"


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_every_bundled_template_says_what_it_is() -> void:
	assert_gt(CreatorTemplates.bundled().size(), 8)
	for t in CreatorTemplates.bundled():
		assert_has(CreatorTemplates.KINDS, StringName(t.kind), t.name)
		assert_ne(t.title, "")
		assert_ne(t.line, "")
		assert_not_null(CreatorTemplates.picture(t.name), "%s has a picture" % t.name)
		assert_true(DirAccess.dir_exists_absolute(_templates.source_dir(t.name)), t.name)
	assert_eq(CreatorTemplates.find("castle"), {})
	assert_null(CreatorTemplates.picture("castle"))
	assert_eq(_templates.source_dir("castle"), "")


## What the editor's Checks sheet would say about each one, untouched.
func test_every_bundled_template_opens_without_a_problem() -> void:
	for t in CreatorTemplates.bundled():
		var s := CreatorSource.open(_templates.source_dir(t.name))
		assert_eq(s.error, "", t.name)
		assert_eq(CreatorPieces.new(s.doc).problems(), [] as Array[Dictionary], "%s's pieces" % t.name)


func test_a_space_kept_as_a_template_starts_new_ones() -> void:
	var id := _projects.create("Our café", "cafe")
	CreatorProjects.write_file(_projects.source_dir(id).path_join("notes.txt"), "kept".to_utf8_buffer())
	assert_eq(_templates.mine(), [] as Array[Dictionary])
	var name := _templates.save(_projects, id, "  Café\nwith plants ")
	assert_true(name.begins_with(CreatorTemplates.MINE), name)
	assert_eq(_templates.mine().size(), 1)
	var t := _templates.mine()[0]
	assert_eq([t.name, t.kind, t.title, t.base], [name, "mine", "Café with plants", "cafe"])
	assert_gt(int(t.pieces), 0, "says how many pieces it has")
	assert_eq(_templates.base_of(name), "cafe", "whose picture stands for its spaces")

	assert_true(_projects.remove(id), "the space may go")
	var from := _projects.create("Second", name, _templates)
	assert_ne(from, "")
	assert_eq(FileAccess.get_file_as_string(_projects.source_dir(from).path_join("notes.txt")), "kept", "the whole source comes along")
	assert_true(_templates.remove(name))
	assert_eq(_templates.mine().size(), 0)
	assert_eq(_projects.meta(from).title, "Second", "spaces made from it stay")
	assert_eq(_projects.create("Third", name, _templates), "", "a template that is gone makes nothing")


func test_only_saved_templates_can_be_saved_over_or_removed() -> void:
	assert_eq(_templates.save(_projects, "nope", "x"), "", "no such space")
	for bad in ["cafe", "my-", "my-../creator", "my-nope"]:
		assert_false(_templates.remove(bad), bad)
	assert_true(DirAccess.dir_exists_absolute(PROJECTS))


func test_make_it_yours_goes_there_and_ticks_itself() -> void:
	var m := await _open("coins")
	var y := m.yours
	assert_eq(y.lines.size(), 3)
	assert_eq(y.done_count(), 0)
	assert_false(y.away)

	y.go(0)
	assert_eq(m.tools.tool, CreatorTools.Tool.PIECES)
	assert_eq(m.tools.piece_tool.selected, "coins", "the line's piece is selected")
	m.tools.piece_tool.turn(1)
	assert_true(y.lines[0].done, "changing it ticks the line")
	assert_eq(y.done_count(), 1, "and only that one")

	watch_signals(y)
	y.go(1)
	assert_signal_emitted(y, "game_wanted")
	assert_false(y.lines[1].done, "going there is not doing it")
	m.tools.game.set_value("win.target", 7)
	assert_true(y.lines[1].done)

	y.go(2)
	assert_eq(m.tools.tool, CreatorTools.Tool.BLOCKS)
	assert_false(y.lines[2].done)
	y.toggle(2)
	assert_eq(y.done_count(), 3)
	y.toggle(2)
	assert_eq(y.done_count(), 2, "unticked by hand")

	# With the piece gone the line goes to another of its kind, or just the tool.
	y.go(0)
	m.tools.piece_tool.remove_selected()
	y.go(0)
	assert_eq(m.tools.tool, CreatorTools.Tool.PIECES)
	var id := m.project.id
	y.put_away()
	m.close()
	assert_eq(y.lines.size(), 0)
	m.open(id)
	await _ready_now(m)
	assert_eq(y.done_count(), 2, "ticks are kept with the space")
	assert_true(y.away, "and so is putting it away")
	m.close()


func test_blank_ground_has_no_list() -> void:
	var m := await _open("lawn")
	assert_true(m.yours.away)
	assert_eq(m.yours.lines.size(), 0)
	m.close()


func test_the_list_shows_folds_and_goes_away() -> void:
	var m := await _open("arena")
	var panel := CreatorYoursPanel.new(m.yours)
	add_child_autofree(panel)
	panel.show_state(true, false, false)
	assert_true(panel.visible)
	assert_eq(panel.rows.get_child_count(), 3)
	assert_eq(panel.count_label.text, "0 of 3")
	assert_true(panel._scroll.visible, "open on a computer")
	panel.fold.pressed.emit()
	panel.show_state(true, false, false)
	assert_false(panel._scroll.visible)
	panel.show_state(true, true, false)
	assert_false(panel.visible, "not under a sheet")
	panel._put_away()
	panel.show_state(true, false, false)
	assert_false(panel.visible)
	assert_true(_projects.meta(m.project.id).yours_away)
	m.close()
	await wait_process_frames(1)


func _open(template: String) -> CreatorModel:
	var m := CreatorModel.new()
	m.project.projects = _projects
	m.stage = CreatorStage.new()
	m.cam = CreatorCamera.new()
	add_child_autofree(m.stage)
	add_child_autofree(m.cam)
	m.open(_projects.create("Test", template))
	await _ready_now(m)
	return m


func _ready_now(m: CreatorModel) -> void:
	for i in 600:
		m.tick(0.016)
		if m.project.state != CreatorProject.State.LOADING and not m.stage.busy():
			break
		await wait_process_frames(1)
	assert_true(m.is_ready(), m.project.error)
