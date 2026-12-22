class_name IdentityScreen
extends Screen
## Backing up and restoring your identity, a page in steps over IdentityModel:
## choose the phrase or a file, see the 24 words, pick three of them back; or
## type the words, or open a file with its password. The parts are built by
## IdentitySteps.
##
## Router.open(&"identity", {restore = true}) starts at restoring; else at
## backing up ({phrase = true} goes straight to the words).

const MAX_BODY_DP := 560.0
const DONE_DISC_DP := 72.0
const DONE_ICON_DP := 32.0

var header: SheetHeader
var panels := {}  # IdentityModel.Step -> Control
var error_label: Label
var grid: FitGrid
var pinned_banner: Banner
var check_box: VBoxContainer
var check_buttons: Array[ChoiceButton] = []
var check_done: Button
var password: TextField
var password_again: TextField
var words_field: TextField
var count_label: Label
var suggest_box: HFlowContainer
var restore_button: Button
var file_label: Label
var file_password: TextField
var working_label: Label
var done_title: Label
var done_text: Label
## The last confirm opened (tests).
var dialog: Dialog

var _body: VBoxContainer
var _shown_step := -1


func make_model() -> ScreenModel:
	return IdentityModel.new()


func build() -> void:
	show_kind = Motion.Kind.SLIDE_UP
	hide_kind = Motion.Kind.SLIDE_UP
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := B.named(Panel.new(), "Page") as Panel
	bg.theme_type_variation = &"Page"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	Ui.bleed(bg)
	header = SheetHeader.make("Back up", "Identity", true, true)
	header.closed.connect(close)
	header.back.connect(dismiss)
	error_label = B.named(Text.wrapped("", &"small", &"danger"), "Error") as Label
	_body = B.vbox(&"lg", [header])
	IdentitySteps.build_all(self, _body)
	_body.add_child(error_label)
	var scroll := B.scroll(B.inset(B.column(_body, &"narrow"), [&"lg", &"none"]))  # the column keeps its own sides
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	Bind.on(self, model.changed, _render)


func enter(args: Dictionary) -> void:
	var m := model as IdentityModel
	m.start(bool(args.get("restore", false)))
	if args.get("phrase", false):
		m.show_phrase()
	_shown_step = -1
	_render()


func leave() -> void:
	password.text = ""
	password_again.text = ""
	file_password.text = ""
	words_field.text = ""


func back() -> bool:
	return (model as IdentityModel).back()


## Asks before the identity on this device is replaced (when servers
## already know it), then runs `restore`.
func confirm_restore(restore: Callable) -> void:
	var store := (model as IdentityModel).store
	if store == null or store.origins().is_empty():
		restore.call()
		return
	var body := "Servers you have visited will see a different person: the one you restore."
	if store.backed_up() == "":
		body += " " + tr("This identity isn't backed up, so it can't come back.")
	dialog = Dialog.confirm("Replace the identity on this device?", body, "Restore", &"danger")
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			restore.call())
	dialog.open()


func _render() -> void:
	var m := model as IdentityModel
	header.title = "Restore" if m.restoring else "Back up"
	header.back_button.visible = m.came_from >= 0
	for s: int in panels:
		(panels[s] as Control).visible = s == m.step
	error_label.text = m.error_text()
	error_label.visible = error_label.text != ""
	IdentitySteps.render(self, m)
	if m.step != _shown_step:
		var first := _shown_step < 0
		_shown_step = m.step
		if not first:
			reveal(panels[m.step])
		_focus_step(m.step)


## Keyboard and gamepad users land on the step's first control.
func _focus_step(step: int) -> void:
	if InputMode.current == InputMode.Kind.TOUCH:
		return
	var first: Control = {
		IdentityModel.Step.FILE: password.edit,
		IdentityModel.Step.TYPE: words_field.edit,
		IdentityModel.Step.OPEN: file_password.edit,
	}.get(step)
	if first and first.is_inside_tree():
		first.grab_focus.call_deferred()
