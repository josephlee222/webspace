extends GutTest
## UI text and translation (UI structure plan, S6; docs/ui.md, Text and
## translation). English is the only language so far; these tests keep the
## app ready for more: built sentences translate their template, data is
## never translated, and the template translators start from is current.

## The test language: every message in the template, wrapped in MARK.
const LOCALE := "eo"
const MARK := "⟦"

var _dir := ""
var _scale_size := Vector2i.ZERO


func before_each() -> void:
	_scale_size = get_tree().root.content_scale_size
	_dir = OS.get_cache_dir().path_join("webspace-strings-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)


func after_each() -> void:
	get_tree().root.content_scale_size = _scale_size  # later tests lay out at the usual size
	TranslationServer.set_locale("en")
	Router.reset()
	Places.open(ProjectSettings.globalize_path(Places.FILE))


func test_template_is_current() -> void:
	assert_eq(FileAccess.get_file_as_string(StringLint.POT_PATH), StringLint.pot(),
		"run python tools/build.py strings --update")


func test_rules_fire_on_built_sentences_only() -> void:
	var cases := {
		'label.text = "Going in %.1f s" % left': ["untranslated_format"],
		'label.text = tr("Going in %.1f s") % left': [],
		'text = TranslationServer.translate("%d min ago") % n': [],
		'var s := "{host} is down".format(fill)': ["untranslated_format"],
		'label.text = "Room: " + name': ["untranslated_concat"],
		'x = host + (" · building" if b else "")': ["untranslated_concat"],
		'page.name = "Page%d" % n': [],
		'push_error("could not open %s" % path)': [],
		'var p := "res://ui/%s.gd" % name': [],
		'l.text = "[b]%s[/b]: %s" % [who, body]': [],
		'# "Going in %.1f s" % left in a comment': [],
	}
	for code: String in cases:
		assert_eq(Array(StringLint._line_rules(code)), cases[code], code)


func test_extract_finds_text_not_names() -> void:
	var path := _dir.path_join("view.gd")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join([
		'var a := Text.title("History")',
		'B.named(B.button("Clear all", &"plain", clear, &"accent", "Clear every space"), "ClearAll")',
		'var row := B.named(B.hbox(&"", [Text.body("Look")]), "Look row")',
		'var t := {"title": "Plaza", "key": "value"}',
		'x.text = tr_n("%d space", "%d spaces", n) % n',
		'var url := "https://example.com/plaza"',
		'return DisplayServer.get_name() in ["Windows", "macOS"]',
		'if kind == "Not found": pass',
		'WorkerThreadPool.add_task(_decode.bind(path), false, "Thumbnail decode")',
	]))
	f.close()
	var found := StringLint.extract([path])
	assert_has(found, "History")
	assert_has(found, "Clear all")
	assert_has(found, "Plaza", "a dictionary value is text")
	assert_has(found, "Clear every space", "a tooltip inside B.named() is text")
	assert_has(found, "Look")
	assert_does_not_have(found, "ClearAll", "node names are not text")
	assert_does_not_have(found, "Look row", "node names are not text, even with spaces")
	assert_does_not_have(found, "title", "keys are not text")
	assert_eq(found.get("%d space", {}).get("plural"), "%d spaces")
	assert_does_not_have(found, "%d spaces", "the plural form belongs to its singular")
	assert_does_not_have(found, "https://example.com/plaza")
	for compared in ["Windows", "Not found", "Thumbnail decode"]:
		assert_does_not_have(found, compared, "compared values and task names are not text")


## Renders every screen state in the test language: any visible text that
## is neither from the template (so translated) nor marked as data with
## B.data() is a string a translator could never reach.
func test_every_screen_state_is_translatable() -> void:
	var lang := _test_language()
	TranslationServer.add_translation(lang)
	TranslationServer.set_locale(LOCALE)
	var problems := PackedStringArray()
	var settings := _dir.path_join("settings.cfg")
	var places := _dir.path_join("places.json")
	for state: String in ScreenFixtures.STATES:
		Places.open(places)
		get_tree().root.content_scale_size = ScreenFixtures.STATES[state][1]
		var fixtures := ScreenFixtures.new(self, settings, places)
		var main: Node = await fixtures.build(state)
		await wait_process_frames(3)
		var shown: Array[Node] = [main]
		for layer: int in UiStack.Layer.values():
			shown.append(UiStack.host(layer))
		for p in untranslated(shown):
			problems.append("%s: %s" % [state, p])
		main.queue_free()
		for layer: int in UiStack.Layer.values():
			for c in UiStack.host(layer).get_children():
				c.queue_free()
		await wait_process_frames(2)
		for p in [settings, places]:
			DirAccess.remove_absolute(p)
	TranslationServer.remove_translation(lang)
	assert_eq(problems, PackedStringArray(), "translate it (tr, or a plain literal on the control) or mark data with B.data()")


## Visible texts under `roots` shown untranslated: "path 'text'".
static func untranslated(roots: Array[Node]) -> PackedStringArray:
	var out := PackedStringArray()
	var controls: Array[Node] = []
	for root in roots:
		if root is Control:
			controls.append(root)
		controls.append_array(root.find_children("*", "Control", true, false))
	for n in controls:
		var c := n as Control
		if not c.is_visible_in_tree() or not c.can_auto_translate():
			continue
		for prop in ["text", "placeholder_text", "tooltip_text"]:
			# Godot translates the text of these; typed text (LineEdit,
			# TextEdit, TextField) never.
			if not prop in c or (prop == "text" and not (c is Label or c is Button or c is RichTextLabel)):
				continue
			var raw := str(c.get(prop))
			if raw.strip_edges() == "" or not _has_words(raw):
				continue
			var shown := c.atr(raw)
			if not shown.contains(MARK):
				out.append("%s %s '%s'" % [c.get_path(), prop, raw])
	return out


static func _has_words(s: String) -> bool:
	return RegEx.create_from_string("[A-Za-z]{2,}").search(s) != null


## Every template message, translated as MARK + itself + "⟧".
static func _test_language() -> Translation:
	var t := Translation.new()
	t.locale = LOCALE
	t.plural_rules_override = "nplurals=2; plural=(n != 1);"
	var msgs := StringLint.read_pot(FileAccess.get_file_as_string(StringLint.POT_PATH))
	for msgid: String in msgs:
		var plural: String = msgs[msgid]
		if plural == "":
			t.add_message(msgid, MARK + msgid + "⟧")
		else:
			t.add_plural_message(msgid, PackedStringArray([MARK + msgid + "⟧", MARK + plural + "⟧"]))
	return t
