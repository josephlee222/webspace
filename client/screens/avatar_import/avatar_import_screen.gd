class_name AvatarImportScreen
extends Screen
## Importing your own avatar: the avatar turning in a ModelPreview, its name,
## the phone budget as CheckRows ("23 400 of 32 000"), then Use and Delete. A
## file that can't be used says why (ErrorCatalog avatar_* kinds), lists what
## is over budget or the bones it lacks, and offers another file.
##
## Router.open(&"avatar_import", {pick = true}) picks a file first (closing
## again if the person cancels); {id = "<sha256>"} shows one imported before.

## Preview beside the details from this width (dp); stacked below it.
const SIDE_BY_SIDE_DP := 720.0
const PREVIEW_DP := 280.0
const PREVIEW_PHONE_DP := 200.0
const MAX_BODY_DP := 760.0
const DISC_DP := 56.0
const DISC_ICON_DP := 28.0

var header: SheetHeader
var preview: ModelPreview
var busy: Control
var busy_label: Label
var name_field: TextField
var info_label: Label
var fits_chip: StatusChip
var problem: Control
var problem_disc: IconDisc
var problem_title: Label
var problem_text: Label
var missing_label: Label
var checks_box: VBoxContainer
var unplaced_label: Label
var use_button: Button
var delete_button: Button
var choose_button: Button
## The last confirm opened (tests).
var dialog: Dialog

var _columns: GridContainer
var _body: VBoxContainer
var _details: VBoxContainer
var _shown_scene: PackedScene


func make_model() -> ScreenModel:
	return AvatarImportModel.new()


func build() -> void:
	show_kind = Motion.Kind.SLIDE_UP
	hide_kind = Motion.Kind.SLIDE_UP
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := B.named(Panel.new(), "Page") as Panel
	B.look(bg, &"Page")
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	Ui.bleed(bg)
	header = SheetHeader.make("Your avatar", "Settings", false, true)
	B.data(header.title_label)  # the file's own title, or tr("Your avatar")
	header.closed.connect(close)
	preview = B.named(ModelPreview.new(), "Preview")
	preview.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	preview.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	busy_label = Text.muted("")
	busy = B.named(B.hbox(&"", [Spinner.new(), busy_label]), "Busy")
	name_field = B.named(TextField.new(), "Name")
	name_field.label_text = "Name"
	name_field.edit.max_length = 40
	name_field.edit.text_submitted.connect(func(t: String) -> void: model.rename(t))
	name_field.edit.focus_exited.connect(func() -> void: model.rename(name_field.edit.text))
	info_label = B.data(Text.caption("")) as Label
	fits_chip = StatusChip.make("Fits phones", &"circle-check", &"good")
	problem_disc = IconDisc.of(&"triangle-alert", &"warn", DISC_DP, DISC_ICON_DP)
	problem_disc.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	problem_title = Text.wrapped("", &"heading")
	problem_text = Text.wrapped("", &"small")
	missing_label = B.data(Text.wrapped("")) as Label
	problem = B.named(B.vbox(&"", [problem_disc, problem_title, problem_text, missing_label]), "Problem")
	checks_box = B.named(B.vbox(&"none"), "Checks")
	unplaced_label = Text.wrapped("", &"caption")
	use_button = B.named(B.button("Use this avatar", &"filled", func() -> void: model.use(), &"accent"), "Use")
	delete_button = B.named(B.button("Delete", &"plain", confirm_delete, &"danger"), "Delete")
	choose_button = B.named(B.button("Choose another file", &"filled", _choose), "Choose")
	var buttons := B.flow(&"xs", [use_button, choose_button, delete_button])
	_details = B.named(B.vbox(&"lg", [busy, problem, name_field, B.flow(&"sm", [info_label, fits_chip]),
		checks_box, unplaced_label, buttons]), "Details")
	B.expand(_details)
	_columns = B.named(B.grid(2, [preview, _details]), "Columns")
	_body = B.vbox(&"lg", [header, _columns])
	var scroll := B.scroll(B.pad(&"lg", _body))
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	Bind.layout(self, _layout)
	Bind.on(self, model.changed, _render)


func enter(args: Dictionary) -> void:
	_shown_scene = null
	preview.show_node(null)
	if args.get("pick", false):
		_choose()
	elif args.has("id"):
		model.show(String(args.id))
	_layout()
	_render()


func leave() -> void:
	preview.show_node(null)
	_shown_scene = null


## Asks before deleting (it can't be undone).
func confirm_delete() -> Dialog:
	dialog = Dialog.confirm("Delete this avatar?",
		"It is removed from this device. If you're wearing it, you go back to a built-in avatar.",
		"Delete", &"danger")
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			model.remove()
			close())
	dialog.open()
	return dialog


func _choose() -> void:
	if not await model.start_import():
		if model.id == "" and model.step == AvatarImportModel.Step.IDLE:
			close()  # cancelled with nothing to show


func _layout() -> void:
	var wide := size.x / Ui.ui_scale >= SIDE_BY_SIDE_DP
	_columns.columns = 2 if wide and preview.visible else 1
	B.size(preview, PREVIEW_DP if wide else PREVIEW_PHONE_DP, PREVIEW_DP if wide else PREVIEW_PHONE_DP)
	# A centred column on big screens; the full width on phones.
	var capped := size.x - Ui.dp(UiTokens.SPACE_LG) * 2.0 > Ui.dp(MAX_BODY_DP)
	_body.custom_minimum_size.x = Ui.dp(MAX_BODY_DP) if capped else 0.0
	_body.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if capped else Control.SIZE_EXPAND_FILL


func _render() -> void:
	var m := model as AvatarImportModel
	var step := m.step
	var working := step in [AvatarImportModel.Step.PICKING, AvatarImportModel.Step.IMPORTING]
	busy.visible = working
	busy_label.text = "Choose a file…" if step == AvatarImportModel.Step.PICKING else "Importing…"
	var failed := step == AvatarImportModel.Step.FAILED
	var done := step == AvatarImportModel.Step.DONE
	problem.visible = failed
	if failed:
		var e := m.error()
		problem_disc.fallback_icon = e.icon
		problem_disc.tone = e.tone
		problem_title.text = e.title
		problem_text.text = e.text
	missing_label.visible = failed and not m.missing.is_empty()
	missing_label.text = ", ".join(PackedStringArray(m.missing.map(func(h: StringName) -> String:
		return AvatarBones.profile_name(h))))
	name_field.visible = done
	if done and not name_field.edit.has_focus():
		name_field.text = m.title
	header.title = m.title if failed and m.title != "" else tr("Your avatar")
	info_label.visible = (done or failed) and m.format != ""
	info_label.text = _info(m)
	fits_chip.visible = done
	for old in checks_box.get_children():
		checks_box.remove_child(old)
		old.queue_free()
	for c: Dictionary in m.checks:
		checks_box.add_child(CheckRow.make(tr(c.label), c.value, c.ok))
	unplaced_label.visible = done and m.unplaced > 0
	var n := m.unplaced
	unplaced_label.text = tr_n("%d more bone follows its parent.", "%d more bones follow their parents.", n) % n
	use_button.visible = done
	use_button.disabled = m.in_use()
	use_button.text = tr("Wearing it") if m.in_use() else tr("Use this avatar")
	delete_button.visible = done and m.id != ""
	choose_button.visible = failed
	preview.visible = done
	_layout()
	_show_scene(m.scene if done else null)


func _info(m: AvatarImportModel) -> String:
	var kind := {"vrm1": "VRM 1.0", "vrm0": "VRM 0.x", "gltf": "glTF"}.get(m.format, m.format) as String
	return kind if m.author == "" else "%s · %s" % [kind, m.author]


func _show_scene(scene: PackedScene) -> void:
	if scene == _shown_scene:
		return
	_shown_scene = scene
	if scene == null:
		preview.show_node(null)
		return
	var avatar := scene.instantiate() as Node3D
	preview.show_node(avatar)
	var player := avatar.get_node_or_null(^"AnimationPlayer") as AnimationPlayer
	if player and player.has_animation(&"idle"):
		player.get_animation(&"idle").loop_mode = Animation.LOOP_LINEAR
		player.play(&"idle")
	if (model as AvatarImportModel).needs_portrait():
		var img := await preview.capture_portrait(AvatarImportModel.PORTRAIT_PX)
		(model as AvatarImportModel).save_portrait(img)
