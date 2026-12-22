class_name IdentityStore
extends RefCounted
## The person's identity (spec: Identity). One random 32-byte root; each origin
## (scheme://host:port) gets its own Ed25519 seed derived from it
## (WebspaceIdentity.derive_seed, HKDF-SHA512), so two servers still can't link
## the same person by key, while one secret backs up them all: the 24-word
## recovery phrase or a password-protected .wsid file.
##
## Seeds made before 0.3 (random, one per origin) are kept as pinned
## overrides, so no server sees a new key after the update. Forget gives an
## origin a new derived seed by counting a generation for it.
##
## The seed never leaves the device; RoomConnection only sends the public key
## and signatures. Everything is in one small file in the app's private data
## folder (user://), sealed by the OS vault where there is one (KeyVault: DPAPI
## on Windows, Android Keystore) and readable only by its owner elsewhere. A
## sealed file this device can't open (copied from another device) is set
## aside, never deleted, and `locked_out` is set.

signal changed

const SEED_BYTES := 32
const DEFAULT_PATH := "user://identity/seeds.cfg"
const FORMAT := "webspace-identity/1"
const VERSION := 2

## Origin key used for every server when `separate` is off.
const SHARED := "*"

## How a backup was last made ("" none yet).
const BACKUP_PHRASE := "phrase"
const BACKUP_FILE := "file"

var path := DEFAULT_PATH
## Seals the file; tests swap in a fake.
var vault := KeyVault.new()
## The saved identity was sealed by a vault this device can't open, so a
## new one was made (Settings shows how to restore the old one).
var locked_out := false
## Settings > Separate identity for each server (default on). Off: one
## identity for all servers, so they can tell it is the same person.
var separate := true:
	set(v):
		if v != separate:
			separate = v
			changed.emit()

var _root := PackedByteArray()
var _created := 0  # Unix seconds
var _backed_up := ""
var _pinned: Dictionary = {}  # origin -> PackedByteArray (seeds from before 0.3, or restored)
var _gens: Dictionary = {}  # origin -> int (times forgotten)
var _handed: Dictionary = {}  # origin -> true (keys handed over by the app: adopt)
var _known: Dictionary = {}  # origin -> true (servers with their own identity)
var _loaded := false
var _reseal := false  # a plain file on a device that has a vault


func _init(file_path := DEFAULT_PATH) -> void:
	path = file_path


## The derivation is in the GDExtension; without it (a broken install)
## seeds are random per origin, as before 0.3.
static func can_derive() -> bool:
	return ClassDB.class_exists("WebspaceIdentity")


## The seed for `url`'s origin, made and saved on first use.
func seed_for(url: String) -> PackedByteArray:
	var origin := origin_of(url)
	if origin == "":
		return PackedByteArray()
	_load()
	if separate and not _known.has(origin):
		_known[origin] = true
		_save()
	return _seed_of(origin if separate else SHARED)


func _seed_of(key: String) -> PackedByteArray:
	if _pinned.has(key):
		return _pinned[key]
	if not can_derive():
		var fresh := Crypto.new().generate_random_bytes(SEED_BYTES)
		_pinned[key] = fresh
		_save()
		return fresh
	var gen: int = _gens.get(key, 0)
	var info := key if gen == 0 else "%s#%d" % [key, gen]
	return ClassDB.class_call_static("WebspaceIdentity", "derive_seed", _root, info)


## The public key (base64url) for `url`'s origin.
func public_key_for(url: String) -> String:
	var s := seed_for(url)
	if s.is_empty() or not ClassDB.class_exists("RoomConnection"):
		return ""
	return ClassDB.class_call_static("RoomConnection", "public_key_of", s)


## The tag of an origin's own identity (as when `separate` is on), or of
## the shared one for SHARED.
func own_tag(origin: String) -> String:
	_load()
	if not ClassDB.class_exists("RoomConnection"):
		return ""
	var key: String = ClassDB.class_call_static("RoomConnection", "public_key_of", _seed_of(origin))
	return PersonNames.key_tag(key) if key != "" else ""


## Forgets the identity for one origin: the next visit is a new person.
func forget(url: String) -> void:
	var origin := origin_of(url)
	_load()
	_pinned.erase(origin)
	_known.erase(origin)
	_handed.erase(origin)
	_gens[origin] = int(_gens.get(origin, 0)) + 1
	_save()


## Becomes, on one server, the person the app is there: `seed` is their key
## for it (Handover). False for a seed that isn't one.
func adopt(url: String, seed: PackedByteArray) -> bool:
	var origin := origin_of(url)
	if origin == "" or seed.size() != SEED_BYTES:
		return false
	_load()
	_pinned[origin] = seed
	_known[origin] = true
	_handed[origin] = true
	_save()
	return true


## Whether the key for `url`'s origin came from the app (adopt).
func is_adopted(url: String) -> bool:
	_load()
	return _handed.has(origin_of(url))


## Servers with their own identity (not counting the shared one), sorted.
func origins() -> Array:
	_load()
	var out := _known.keys()
	out.sort()
	return out


## When this identity was made (Unix seconds).
func created() -> int:
	_load()
	return _created


## "" (never), BACKUP_PHRASE or BACKUP_FILE.
func backed_up() -> String:
	_load()
	return _backed_up


func mark_backed_up(how: String) -> void:
	_load()
	_backed_up = how
	_save()


## Servers whose identity a recovery phrase can't bring back: their seed
## was made before 0.3 (only a backup file carries it).
func pinned_count() -> int:
	_load()
	return _pinned.keys().filter(func(o: String) -> bool: return _known.has(o) or o == SHARED).size()


## The 24 recovery words.
func phrase() -> PackedStringArray:
	_load()
	if not can_derive():
		return PackedStringArray()
	return ClassDB.class_call_static("WebspaceIdentity", "phrase", _root)


## Everything a backup file holds, as JSON bytes (sealed by the caller).
func export_payload() -> PackedByteArray:
	_load()
	var pinned := {}
	for o: String in _pinned:
		pinned[o] = Marshalls.raw_to_base64(_pinned[o])
	return JSON.stringify({format = FORMAT, root = Marshalls.raw_to_base64(_root), created = _created,
		pinned = pinned, gens = _gens, known = origins()}).to_utf8_buffer()


## Becomes the person in a backup file's payload. False (and no change)
## when it is not one.
func import_payload(bytes: PackedByteArray) -> bool:
	var d: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not d is Dictionary or d.get("format") != FORMAT:
		return false
	var root := Marshalls.base64_to_raw(str(d.get("root", "")))
	if root.size() != SEED_BYTES:
		return false
	_load()
	_root = root
	_created = int(d.get("created", Time.get_unix_time_from_system()))
	_pinned = _seeds_from(d.get("pinned", {}))
	_gens = _ints_from(d.get("gens", {}))
	_known = {}
	_handed = {}
	for o: Variant in d.get("known", []):
		if o is String:
			_known[o] = true
	_backed_up = BACKUP_FILE
	locked_out = false
	_save()
	return true


## Becomes the person with this root (a typed recovery phrase): servers
## are known again on the next visit.
func restore_root(root: PackedByteArray) -> bool:
	if root.size() != SEED_BYTES:
		return false
	_load()
	_root = root
	_created = int(Time.get_unix_time_from_system())
	_pinned = {}
	_gens = {}
	_known = {}
	_handed = {}
	_backed_up = BACKUP_PHRASE
	locked_out = false
	_save()
	return true


## "https://Host:443/a/b" -> "https://host" (default ports dropped).
static func origin_of(url: String) -> String:
	if ClassDB.class_exists("WebspaceUrl"):
		var r: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", url)
		return r.get("origin", "") if r.get("ok", false) else ""
	var scheme_end := url.find("://")
	if scheme_end < 0:
		return ""
	var rest := url.substr(scheme_end + 3)
	var host := rest.get_slice("/", 0).get_slice("?", 0).get_slice("#", 0).to_lower()
	return url.substr(0, scheme_end).to_lower() + "://" + host if host != "" else ""


func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := _read()
	if cfg != null:
		_pinned = _seeds_from(cfg.get_value("identity", "pinned", {}))
		_root = Marshalls.base64_to_raw(str(cfg.get_value("identity", "root", "")))
		_created = int(cfg.get_value("identity", "created", 0))
		_backed_up = str(cfg.get_value("identity", "backed_up", ""))
		_gens = _ints_from(cfg.get_value("identity", "gens", {}))
		for o: Variant in cfg.get_value("identity", "known", []):
			if o is String:
				_known[o] = true
		for o: Variant in cfg.get_value("identity", "handed", []):
			if o is String:
				_handed[o] = true
		if int(cfg.get_value("identity", "version", 1)) < VERSION:
			# 0.1/0.2 file: every seed stays as it was (pinned), so no
			# server sees a new key; each origin is a known server.
			var old := _seeds_from(cfg.get_value("identity", "seeds", {}))
			for o: String in old:
				_pinned[o] = old[o]
				if o != SHARED:
					_known[o] = true
	if _root.size() != SEED_BYTES:
		_root = Crypto.new().generate_random_bytes(SEED_BYTES)
		_created = int(Time.get_unix_time_from_system())
		_save()
	elif _reseal:
		_save()  # seal a file written before the vault (or by 0.2)


static func _seeds_from(stored: Variant) -> Dictionary:
	var out := {}
	if stored is Dictionary:
		for o: Variant in stored:
			var raw := Marshalls.base64_to_raw(str(stored[o]))
			if raw.size() == SEED_BYTES:
				out[str(o)] = raw
	return out


static func _ints_from(stored: Variant) -> Dictionary:
	var out := {}
	if stored is Dictionary:
		for o: Variant in stored:
			if stored[o] is int or stored[o] is float:
				out[str(o)] = int(stored[o])
	return out


func _save() -> void:
	var pinned := {}
	for o: String in _pinned:
		pinned[o] = Marshalls.raw_to_base64(_pinned[o])
	var cfg := ConfigFile.new()
	cfg.set_value("identity", "version", VERSION)
	cfg.set_value("identity", "root", Marshalls.raw_to_base64(_root))
	cfg.set_value("identity", "created", _created)
	cfg.set_value("identity", "backed_up", _backed_up)
	cfg.set_value("identity", "pinned", pinned)
	cfg.set_value("identity", "gens", _gens)
	cfg.set_value("identity", "known", _known.keys())
	if not _handed.is_empty():
		cfg.set_value("identity", "handed", _handed.keys())
	_write(cfg)
	changed.emit()


func _read() -> ConfigFile:
	if not FileAccess.file_exists(path):
		return null
	var data := FileAccess.get_file_as_bytes(path)
	var opened := vault.open(data)
	if not opened.ok:
		_set_aside()
		return null
	_reseal = opened.kind == KeyVault.Kind.NONE and vault.kind() != KeyVault.Kind.NONE
	var cfg := ConfigFile.new()
	return cfg if cfg.parse(opened.secret.get_string_from_utf8()) == OK else null


## Keeps a file this device can't open next to the new one, so nothing is
## lost if the vault comes back (or for support).
func _set_aside() -> void:
	var aside := "%s.locked-%d" % [path, int(Time.get_unix_time_from_system())]
	DirAccess.rename_absolute(path, aside)
	locked_out = true
	push_warning("IdentityStore: this device can't open %s (moved to %s); made a new identity" % [path, aside])


func _write(cfg: ConfigFile) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("IdentityStore: cannot write %s" % tmp)
		return
	if OS.get_name() != "Windows":  # owner only (Windows: the profile folder's ACL, and DPAPI)
		FileAccess.set_unix_permissions(tmp, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	f.store_buffer(vault.seal(cfg.encode_to_text().to_utf8_buffer()))
	f.close()
	_reseal = false
	DirAccess.rename_absolute(tmp, path)  # replace in one step
