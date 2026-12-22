extends GutTest
## Root identity, migration from per-server seeds, recovery phrase, backup
## file, and the backup and restore pages.

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-identity-%d" % Time.get_ticks_usec())


func after_each() -> void:
	Router.reset()
	Services.restore(Services.IDENTITY)
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)


func _store(who := "me") -> IdentityStore:
	return IdentityStore.new(_dir.path_join("%s.cfg" % who))


func _native() -> bool:
	if ClassDB.class_exists("WebspaceIdentity"):
		return true
	pending("GDExtension not loaded")
	return false


func test_seeds_derive_from_the_root() -> void:
	if not _native():
		return
	var store := _store()
	var a := store.seed_for("https://a.example.org/plaza")
	var root: PackedByteArray = Marshalls.base64_to_raw(_cfg(store).get_value("identity", "root"))
	assert_eq(a, ClassDB.class_call_static("WebspaceIdentity", "derive_seed", root, "https://a.example.org"), "HKDF of root and origin")
	assert_eq(store.origins(), ["https://a.example.org"])
	assert_eq(_store().seed_for("https://a.example.org/x"), a, "kept across restarts")
	store.separate = false
	assert_eq(store.seed_for("https://b.example.org/"), ClassDB.class_call_static("WebspaceIdentity", "derive_seed", root, IdentityStore.SHARED))
	assert_eq(store.origins(), ["https://a.example.org"], "the shared identity is not a server")
	assert_gt(store.created(), 0)
	assert_eq(store.backed_up(), "")


## A 0.2 seeds file: every old seed stays, so no server sees a new key.
func test_old_seeds_are_kept_as_pinned() -> void:
	if not _native():
		return
	var old_a := Crypto.new().generate_random_bytes(32)
	var old_shared := Crypto.new().generate_random_bytes(32)
	var cfg := ConfigFile.new()
	cfg.set_value("identity", "seeds", {"https://a.example.org": Marshalls.raw_to_base64(old_a),
		"*": Marshalls.raw_to_base64(old_shared)})
	DirAccess.make_dir_recursive_absolute(_dir)
	cfg.save(_dir.path_join("me.cfg"))
	var store := _store()
	assert_eq(store.seed_for("https://a.example.org/plaza"), old_a, "old server keeps its key")
	assert_eq(store.origins(), ["https://a.example.org"])
	assert_eq(store.pinned_count(), 2)
	var b := store.seed_for("https://b.example.org/")
	assert_eq(b.size(), 32)
	assert_ne(b, old_a, "new servers get derived keys")
	store.separate = false
	assert_eq(store.seed_for("https://c.example.org/"), old_shared, "the old shared key too")
	var again := _store()
	assert_eq(again.seed_for("https://a.example.org/"), old_a, "the migrated file reads back")
	assert_eq(int(_cfg(again).get_value("identity", "version")), IdentityStore.VERSION)


func test_forget_makes_a_new_person_and_keeps_the_rest() -> void:
	if not _native():
		return
	var store := _store()
	var a := store.seed_for("https://a.example.org/")
	var b := store.seed_for("https://b.example.org/")
	store.forget("https://a.example.org/")
	assert_eq(store.origins(), ["https://b.example.org"])
	var a2 := store.seed_for("https://a.example.org/")
	assert_ne(a2, a, "a new person on a")
	assert_eq(store.seed_for("https://b.example.org/"), b)
	assert_eq(_store().seed_for("https://a.example.org/"), a2, "and it stays new")


## The phrase brings back every derived key on another device.
func test_phrase_restores_the_same_keys() -> void:
	if not _native():
		return
	var mine := _store()
	var a := mine.seed_for("https://a.example.org/")
	var words := mine.phrase()
	assert_eq(words.size(), 24)
	var r: Dictionary = ClassDB.class_call_static("WebspaceIdentity", "read_phrase", words)
	assert_true(r.ok)
	var other := _store("other")
	assert_ne(other.seed_for("https://a.example.org/"), a)
	assert_true(other.restore_root(r.root))
	assert_eq(other.seed_for("https://a.example.org/"), a, "same key on the restored device")
	assert_eq(other.backed_up(), IdentityStore.BACKUP_PHRASE)


## The file carries pinned seeds and forgotten servers too.
func test_backup_file_round_trip() -> void:
	if not _native():
		return
	var old := Crypto.new().generate_random_bytes(32)
	var cfg := ConfigFile.new()
	cfg.set_value("identity", "seeds", {"https://old.example.org": Marshalls.raw_to_base64(old)})
	DirAccess.make_dir_recursive_absolute(_dir)
	cfg.save(_dir.path_join("me.cfg"))
	var mine := _store()
	mine.seed_for("https://a.example.org/")
	mine.forget("https://a.example.org/")
	var a := mine.seed_for("https://a.example.org/")
	var random := Crypto.new().generate_random_bytes(40)
	var sealed: PackedByteArray = ClassDB.class_call_static("WebspaceIdentity", "seal_backup", mine.export_payload(), "long password",
		random)
	assert_gt(sealed.size(), 56)
	assert_eq(ClassDB.class_call_static("WebspaceIdentity", "open_backup", sealed, "wrong password").error, "wrong_password")
	var opened: Dictionary = ClassDB.class_call_static("WebspaceIdentity", "open_backup", sealed, "long password")
	assert_true(opened.ok)
	var other := _store("other")
	assert_true(other.import_payload(opened.payload))
	assert_eq(other.seed_for("https://old.example.org/"), old, "pinned seed carried")
	assert_eq(other.seed_for("https://a.example.org/"), a, "forgotten count carried")
	assert_false(other.import_payload("{}".to_utf8_buffer()), "not a payload")


func test_backup_page_checks_three_words() -> void:
	if not _native():
		return
	var screen := _open({})
	var m := screen.model as IdentityModel
	assert_eq(m.step, IdentityModel.Step.BACKUP)
	(screen.panels[IdentityModel.Step.BACKUP].get_node("Phrase") as ListRow).pressed.emit()
	assert_eq(m.step, IdentityModel.Step.PHRASE)
	m.flush()
	assert_eq(screen.grid.get_child_count(), 24)
	m.start_check()
	m.flush()
	assert_eq(screen.check_buttons.size(), 12, "three words, four choices each")
	assert_true(screen.check_done.disabled)
	for pos: int in m.asked:  # one wrong pick first
		var wrong: String = Array(m.options[m.asked.find(pos)]).filter(func(w: String) -> bool: return w != m.phrase[pos])[0]
		m.pick(pos, wrong)
	assert_false(m.finish_check())
	assert_eq(m.error, "wrong_pick")
	for pos: int in m.asked:
		m.pick(pos, m.phrase[pos])
	m.flush()
	assert_false(screen.check_done.disabled)
	assert_true(m.finish_check())
	assert_eq(m.step, IdentityModel.Step.DONE)
	assert_eq(m.store.backed_up(), IdentityStore.BACKUP_PHRASE)
	assert_true(m.phrase.is_empty(), "the words are not kept")


func test_backup_file_page_saves_and_restore_opens() -> void:
	if not _native():
		return
	var screen := _open({})
	var m := screen.model as IdentityModel
	var seed := m.store.seed_for("https://a.example.org/")
	var saved := {}
	m.saver = func(bytes: PackedByteArray) -> Dictionary:
		saved.bytes = bytes
		return {ok = true}
	m.ask_password()
	assert_eq(m.came_from, IdentityModel.Step.BACKUP)
	await m.save_file("short", "short")
	assert_eq(m.error, "short")
	await m.save_file("long enough", "long enougj")
	assert_eq(m.error, "mismatch")
	await m.save_file("long enough", "long enough")
	assert_eq(m.step, IdentityModel.Step.DONE)
	assert_eq(m.store.backed_up(), IdentityStore.BACKUP_FILE)
	assert_true(saved.has("bytes"))

	var other := _store("other")
	Services.provide(Services.IDENTITY, other)
	Router.reset()
	var restore := _open({restore = true}, false)
	var rm := restore.model as IdentityModel
	assert_true(rm.restoring)
	rm.picker = func() -> Dictionary: return {ok = true, name = "webspace-identity.wsid", bytes = saved.bytes}
	assert_true(await rm.pick_file())
	assert_eq(rm.step, IdentityModel.Step.OPEN)
	await rm.open_file("not it at all")
	assert_eq(rm.error, "wrong_password")
	assert_eq(rm.step, IdentityModel.Step.OPEN)
	await rm.open_file("long enough")
	assert_eq(rm.step, IdentityModel.Step.DONE)
	assert_eq(other.seed_for("https://a.example.org/"), seed, "the same person")


func test_restore_page_reads_typed_words() -> void:
	if not _native():
		return
	var mine := _store("mine")
	var seed := mine.seed_for("https://a.example.org/")
	var words := mine.phrase()
	var screen := _open({restore = true})
	var m := screen.model as IdentityModel
	m.type_phrase()
	m.set_typed("aban")
	assert_true("abandon" in m.suggestions)
	assert_eq(m.complete("abandon"), "abandon ")
	m.set_typed(" ".join(words.slice(0, 23)))
	m.flush()
	assert_true(screen.restore_button.disabled, "23 words")
	m.set_typed(" ".join(words.slice(0, 23)) + " qqqq")
	assert_false(m.restore_phrase())
	assert_eq(m.error_text(), tr("Word %d isn't one of the phrase words. Check its spelling.") % 24)
	m.set_typed("  " + " ".join(words).to_upper() + "  ")
	m.flush()
	assert_false(screen.restore_button.disabled)
	assert_true(m.restore_phrase())
	assert_eq(m.store.seed_for("https://a.example.org/"), seed)


func test_settings_identity_card() -> void:
	if not _native():
		return
	var store := _store()
	store.seed_for("https://a.example.org/")
	Services.provide(Services.IDENTITY, store)
	var model := SettingsModel.new()
	var card := IdentityCard.new(model)
	add_child_autofree(card)
	card.render()
	assert_true(card.warning.visible, "not backed up yet")
	assert_eq(card.servers.get_child_count(), 1)
	assert_true(card.tag_label.text.begins_with(tr("A different")))
	store.separate = false
	card.render()
	assert_true(card.tag_label.text.begins_with("#"))
	store.mark_backed_up(IdentityStore.BACKUP_FILE)
	await wait_process_frames(1)
	card.render()
	assert_false(card.warning.visible)
	var d := card.confirm_forget("https://a.example.org", "a.example.org")
	d.chosen.emit(&"ok", "")
	await wait_process_frames(1)
	card.render()
	await wait_process_frames(1)
	assert_eq(card.servers.get_child_count(), 0)
	d.free()  # now: the next test may ask what is open


func _open(args: Dictionary, provide := true) -> IdentityScreen:
	if provide:
		Services.provide(Services.IDENTITY, _store())
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.mount(host)
	return Router.open(&"identity", args) as IdentityScreen


## The saved file as the store reads it (sealed on Windows).
func _cfg(store: IdentityStore) -> ConfigFile:
	var cfg := store._read()
	return cfg if cfg != null else ConfigFile.new()
