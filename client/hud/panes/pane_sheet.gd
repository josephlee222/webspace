class_name PaneSheet
extends Sheet
## A pane up close (v0.2 M11.4): its document in a side sheet, where the
## buttons and answers take taps, clicks and keys (1-4 answer). A visitor
## opens it by tapping or clicking a pane, by walking within the pane's
## `focus` distance, and a personal pane (one shown to this visitor alone)
## opens in it by itself. The world stays visible on the left.
##
## AppPanes owns it: it picks the pane (show_model) and opens and closes it.

## A press the room couldn't hear: the owner shows why.
signal note_requested(text: String)

## Countdowns and slides move this often while it is open.
const TICK_S := 0.25

var model: PaneModel
var view: PaneDocumentView
var scroll: ScrollContainer
var fade: ScrollFade
var _beat: Timer


func _init() -> void:
	super()
	name = "PaneSheet"
	edge = Sheet.Edge.RIGHT
	side_width = UiTokens.SIDE_SHEET
	scroll = B.named(B.expand(B.scroll(), true), "Scroll")
	content.add_child(scroll)
	fade = ScrollFade.attach(scroll)  # more below: answers under a long question
	_beat = B.named(Timer.new(), "Beat")
	_beat.wait_time = TICK_S
	_beat.timeout.connect(_tick)
	add_child(_beat)
	visibility_changed.connect(_on_visibility)


## Shows `m`'s document (the sheet keeps its open state).
func show_model(m: PaneModel) -> void:
	if m == model:
		return
	if model:
		model.changed.disconnect(_retitle)
	model = m
	if view:
		view.queue_free()
	view = PaneDocumentView.make(m, true)
	view.note_requested.connect(note_requested.emit)
	view.built.connect(_show_answers)
	scroll.add_child(B.expand(view))
	fit_to = view  # a card as tall as the document, up to the window
	m.changed.connect(_retitle)
	_retitle()


## Forgets the pane (the space closed): its model stops driving the sheet,
## and its document goes.
func clear() -> void:
	if model:
		model.changed.disconnect(_retitle)
	model = null
	fit_to = null
	if view:
		view.queue_free()
		view = null


## The pane shown, or "".
func pane() -> String:
	return model.name if model else ""


func _retitle() -> void:
	model.begin()
	var t := model.title()
	B.data(title_label)
	title = t if t != "" else model.name.capitalize()


## Scrolls a new question's answers into view once it is laid out (a
## question can be long, and the sheet short on a landscape phone).
func _show_answers() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var answers := view.open_choices() if view else null
	if answers and is_instance_valid(answers) and answers.is_inside_tree():
		scroll.ensure_control_visible(answers)


func _tick() -> void:
	if view:
		view.tick()


func _on_visibility() -> void:
	if visible:
		_beat.start()
	else:
		_beat.stop()
