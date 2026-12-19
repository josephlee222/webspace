extends GutTest
## v0.3 M15-B: the identity file sealed by the OS vault (KeyVault), plain
## files resealed, and a file from another device set aside, not lost.

var _dir := ""


## A vault that "seals" by flipping bits, standing in for DPAPI or the
## Android Keystore on the test machine.
class FakeVault:
	extends KeyVault
	var refuse := false

	func kind() -> KeyVault.Kind:
		return KeyVault.Kind.DPAPI

	func _protect(_k: KeyVault.Kind, secret: PackedByteArray) -> PackedByteArray:
		if refuse:
			return PackedByteArray()
		var out := PackedByteArray([7])
		for b in secret:
			out.append(b ^ 0x5a)
		return out

	func _unprotect(_k: KeyVault.Kind, blob: PackedByteArray) -> PackedByteArray:
		if blob.is_empty() or blob[0] != 7:
			return PackedByteArray()
		var out := PackedByteArray()
		for b in blob.slice(1):
			out.append(b ^ 0x5a)
		return out


## A device whose vault is gone or different (the file came from elsewhere).
class NoVault:
	extends KeyVault

	func kind() -> KeyVault.Kind:
		return KeyVault.Kind.NONE


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-vault-%d" % Time.get_ticks_usec())


func after_each() -> void:
	Services.restore(Services.IDENTITY)
	if not DirAccess.dir_exists_absolute(_dir):
		return
	for f in DirAccess.get_files_at(_dir):
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir)


func _store(vault: KeyVault) -> IdentityStore:
	var store := IdentityStore.new(_dir.path_join("me.cfg"))
	store.vault = vault
	return store


func _native() -> bool:
	if ClassDB.class_exists("WebspaceIdentity"):
		return true
	pending("GDExtension not loaded")
	return false


func test_envelope_round_trip() -> void:
	var vault := FakeVault.new()
	var secret := "[identity]\nroot=\"x\"".to_utf8_buffer()
	var sealed := vault.seal(secret)
	assert_true(KeyVault.is_sealed(sealed))
	assert_eq(sealed.slice(0, 4).get_string_from_ascii(), KeyVault.MAGIC)
	assert_eq(sealed[5], KeyVault.Kind.DPAPI)
	var opened := vault.open(sealed)
	assert_true(opened.ok)
	assert_eq(opened.secret, secret)
	var plain := vault.open(secret)
	assert_true(plain.ok, "plain files still open")
	assert_eq(plain.kind, KeyVault.Kind.NONE)
	assert_false(NoVault.new().open(sealed).ok, "another device can't open it")
	vault.refuse = true
	assert_eq(vault.seal(secret), secret, "a refusing vault leaves the file plain, never lost")


func test_identity_file_is_sealed_and_reopens() -> void:
	if not _native():
		return
	var tag := _store(FakeVault.new()).own_tag("https://a.example.org")
	var data := FileAccess.get_file_as_bytes(_dir.path_join("me.cfg"))
	assert_true(KeyVault.is_sealed(data), "sealed on disk")
	assert_eq(data.get_string_from_utf8().find("root"), -1, "no readable root")
	assert_eq(_store(FakeVault.new()).own_tag("https://a.example.org"), tag, "same person after a restart")


func test_plain_file_is_sealed_on_load() -> void:
	if not _native():
		return
	var tag := _store(NoVault.new()).own_tag("https://a.example.org")
	assert_false(KeyVault.is_sealed(FileAccess.get_file_as_bytes(_dir.path_join("me.cfg"))))
	var store := _store(FakeVault.new())
	assert_eq(store.own_tag("https://a.example.org"), tag, "a 0.2-style plain file still opens")
	assert_true(KeyVault.is_sealed(FileAccess.get_file_as_bytes(_dir.path_join("me.cfg"))), "and is sealed now")


func test_file_from_another_device_is_set_aside() -> void:
	if not _native():
		return
	var tag := _store(FakeVault.new()).own_tag("https://a.example.org")
	var store := _store(NoVault.new())
	assert_ne(store.own_tag("https://a.example.org"), tag, "a new identity")
	assert_true(store.locked_out)
	var aside := Array(DirAccess.get_files_at(_dir)).filter(func(f: String) -> bool: return f.begins_with("me.cfg.locked-"))
	assert_eq(aside.size(), 1, "the old file is kept")
	Services.provide(Services.IDENTITY, store)
	var card := IdentityCard.new(SettingsModel.new())
	add_child_autofree(card)
	card.render()
	assert_true(card.locked.visible, "Settings says how to get it back")
	assert_false(card.warning.visible)
	store.restore_root(Crypto.new().generate_random_bytes(32))
	assert_false(store.locked_out, "a restore clears it")


func test_file_is_owner_only() -> void:
	if OS.get_name() == "Windows":
		pending("Windows: the profile folder's ACL and DPAPI")
		return
	if not _native():
		return
	_store(NoVault.new()).own_tag("https://a.example.org")
	var perms := FileAccess.get_unix_permissions(_dir.path_join("me.cfg"))
	assert_eq(perms & 0x3f, 0, "no group or other access")


func test_this_device_vault() -> void:
	var vault := KeyVault.new()
	if vault.kind() == KeyVault.Kind.NONE:
		pending("no OS vault here (%s)" % OS.get_name())
		return
	var secret := Crypto.new().generate_random_bytes(64)
	var sealed := vault.seal(secret)
	assert_true(KeyVault.is_sealed(sealed))
	assert_eq(vault.open(sealed).secret, secret)
