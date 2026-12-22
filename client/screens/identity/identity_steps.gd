class_name IdentitySteps
extends RefCounted
## The parts of IdentityScreen, one panel per IdentityModel step. build_all
## makes them once and keeps the live controls on the screen; render fills
## them from the model.

const S := IdentityModel.Step
const PHRASE_COLUMNS := 3
const CHECK_COLUMNS := 2


static func build_all(screen: IdentityScreen, body: VBoxContainer) -> void:
	var m := screen.model as IdentityModel
	_add(screen, body, S.BACKUP, &"Backup", [
		Text.wrapped("Lose this device and a backup brings back you and what spaces saved for you, on any new device."),
		_row("Recovery phrase", "24 words to write on paper", &"key-round", &"Phrase", m.show_phrase),
		_row("Encrypted file", "Protected by a password you choose", &"lock", &"File", m.ask_password),
	])
	screen.grid = B.named(FitGrid.make(PHRASE_COLUMNS), "Words") as FitGrid
	screen.pinned_banner = B.named(Banner.make(&"warn",
		"Servers you visited before version 0.3 keep their older key, which only an encrypted file carries."), &"Pinned")
	_add(screen, body, S.PHRASE, &"PhraseStep", [
		Text.wrapped("These 24 words bring back you on any server and device. Write them on paper: anyone with them can be you."),
		screen.grid, screen.pinned_banner,
		Text.wrapped("Next you pick three of them, to show you wrote them down.", &"small"),
		B.named(B.button("I wrote them down", &"filled", m.start_check, &"accent"), "Wrote"),
		_wrapping(B.named(B.button("Save an encrypted file instead", &"plain", m.ask_password), "FileInstead")),
	])
	screen.check_box = B.named(B.vbox(&"lg"), "Questions") as VBoxContainer
	screen.check_done = B.named(B.button("Done", &"filled", func() -> void: m.finish_check(), &"accent"), "CheckDone")
	_add(screen, body, S.CHECK, &"CheckStep", [Text.wrapped("Pick each word from what you wrote down."),
		screen.check_box, screen.check_done])
	screen.password = _secret("Password", "At least 8 characters", &"Password")
	screen.password_again = _secret("Password again", "", &"Again")
	var save := func() -> void: m.save_file(screen.password.text, screen.password_again.text)
	screen.password_again.submitted.connect(func(_t: String) -> void: save.call())
	_add(screen, body, S.FILE, &"FileStep", [
		Text.wrapped("The file holds your identity, sealed with this password. Keep it off this device: nobody can open it without the password."),
		screen.password, screen.password_again,
		B.named(B.button("Save file", &"filled", save, &"accent"), "Save"),
	])
	_add(screen, body, S.RESTORE, &"Restore", [
		Text.wrapped("Bring back an identity you backed up: the same you on every server, with what spaces saved."),
		_row("Type your recovery phrase", "The 24 words you wrote down", &"key-round", &"TypePhrase", m.type_phrase),
		_row("Open a backup file", "A .wsid file and its password", &"file-text", &"OpenFile", func() -> void: m.pick_file()),
	])
	screen.words_field = B.named(TextField.new(), "Words") as TextField
	screen.words_field.label_text = "Recovery phrase"
	screen.words_field.placeholder = "First word, second word…"
	screen.words_field.text_changed.connect(m.set_typed)
	screen.count_label = B.data(Text.caption("")) as Label
	screen.suggest_box = B.named(B.flow(&"xs"), "Suggestions") as HFlowContainer
	screen.restore_button = B.named(B.button("Restore", &"filled",
		func() -> void: screen.confirm_restore(m.restore_phrase), &"accent"), "RestorePhrase")
	_add(screen, body, S.TYPE, &"TypeStep", [Text.wrapped("Type the 24 words in order, with a space between them."),
		screen.words_field, screen.count_label, screen.suggest_box,
		screen.restore_button])
	screen.file_label = B.data(Text.muted("")) as Label
	screen.file_password = _secret("Password", "", &"FilePassword")
	var open := func() -> void: screen.confirm_restore(func() -> void: m.open_file(screen.file_password.text))
	screen.file_password.submitted.connect(func(_t: String) -> void: open.call())
	_add(screen, body, S.OPEN, &"OpenStep", [screen.file_label, screen.file_password,
		B.named(B.button("Open", &"filled", open, &"accent"), "Open")])
	screen.working_label = Text.muted("")
	_add(screen, body, S.WORKING, &"Working", [B.hbox(&"", [Spinner.new(), screen.working_label])])
	screen.done_title = Text.heading("")
	screen.done_text = Text.wrapped("", &"small")
	var disc := IconDisc.of(&"circle-check", &"good", IdentityScreen.DONE_DISC_DP, IdentityScreen.DONE_ICON_DP)
	disc.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_add(screen, body, S.DONE, &"Done", [disc, screen.done_title, screen.done_text,
		B.named(B.button("Done", &"filled", screen.close, &"accent"), "Finish")])


## A button as wide as the page whose words take a second line on a narrow
## one instead of widening it.
static func _wrapping(b: Button) -> Button:
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return b


static func render(screen: IdentityScreen, m: IdentityModel) -> void:
	match m.step:
		S.PHRASE:
			if screen.grid.get_child_count() != m.phrase.size():
				_fill_words(screen.grid, m.phrase)
			screen.pinned_banner.visible = m.pinned_count() > 0
		S.CHECK:
			if screen.check_buttons.size() != m.asked.size() * IdentityModel.CHECK_OPTIONS:
				_fill_check(screen, m)
			for b: ChoiceButton in screen.check_buttons:
				var pos: int = b.get_meta(&"pos")
				b.state = ChoiceButton.State.CHOSEN if m.picks.get(pos, "") == b.label.text else ChoiceButton.State.NORMAL
			screen.check_done.disabled = not m.check_ready()
		S.TYPE:
			screen.count_label.text = _fmt("%d of 24 words", m.word_count())
			_fill_suggestions(screen, m)
			screen.restore_button.disabled = m.word_count() != IdentityModel.PHRASE_WORDS
		S.OPEN:
			screen.file_label.text = m.file_name
		S.WORKING:
			screen.working_label.text = "Opening your identity…" if m.restoring else "Sealing your identity…"
		S.DONE:
			screen.done_title.text = {"phrase": "Your phrase is your backup", "file": "Backup file saved",
				"restored": "Identity restored"}.get(m.finished, "")
			screen.done_text.text = {
				"phrase": "Keep the paper safe. Settings > Identity can show the words again.",
				"file": "Keep it on another device or in your cloud storage, and remember the password.",
				"restored": "Servers know you again from your next visit.",
			}.get(m.finished, "")
	if m.step != S.CHECK and not screen.check_buttons.is_empty():
		for c in screen.check_box.get_children():
			c.queue_free()
		screen.check_buttons.clear()


static func _add(screen: IdentityScreen, body: VBoxContainer, step: int, node_name: StringName, children: Array) -> void:
	var panel := B.named(B.vbox(&"lg", children), node_name) as VBoxContainer
	panel.visible = false
	body.add_child(panel)
	screen.panels[step] = panel


static func _row(title: String, subtitle: String, icon: StringName, node_name: StringName, action: Callable) -> ListRow:
	var row := B.named(ListRow.make(title, subtitle, icon), node_name) as ListRow
	row.add_chevron()
	row.pressed.connect(action)
	return row


static func _secret(label: String, help: String, node_name: StringName) -> TextField:
	var f := B.named(TextField.new(), node_name) as TextField
	f.label_text = label
	f.help_text = help
	f.secret = true
	return f


static func _fill_words(grid: FitGrid, words: PackedStringArray) -> void:
	for c in grid.get_children():
		c.queue_free()
	for i in words.size():
		var n := B.data(Text.caption(str(i + 1))) as Label
		var w := B.data(Text.body(words[i])) as Label
		grid.add_child(B.card(B.inset(B.hbox(&"xs", [n, w]), [&"xs", &"sm"]), &"Card"))


static func _fill_check(screen: IdentityScreen, m: IdentityModel) -> void:
	for c in screen.check_box.get_children():
		c.queue_free()
	screen.check_buttons.clear()
	for q in m.asked.size():
		var pos: int = m.asked[q]
		var choices := B.grid(CHECK_COLUMNS)
		for i in m.options[q].size():
			var b := ChoiceButton.make(i, m.options[q][i])
			B.data(b.label)
			b.set_meta(&"pos", pos)
			b.chosen.connect(func(_i: int) -> void: m.pick(pos, b.label.text))
			B.expand(b)
			choices.add_child(b)
			screen.check_buttons.append(b)
		screen.check_box.add_child(B.vbox(&"xs", [Text.heading(_fmt("Word %d", pos + 1)), choices]))


static func _fmt(template: String, n: int) -> String:
	return TranslationServer.translate(template) % n


static func _fill_suggestions(screen: IdentityScreen, m: IdentityModel) -> void:
	for c in screen.suggest_box.get_children():
		c.queue_free()
	for w: String in m.suggestions:
		var b := B.data(B.button(w, &"chip")) as Button
		b.pressed.connect(func() -> void:
			screen.words_field.text = m.complete(w)
			m.set_typed(screen.words_field.text)
			screen.words_field.edit.caret_column = screen.words_field.text.length()
			screen.words_field.edit.grab_focus())
		screen.suggest_box.add_child(b)
