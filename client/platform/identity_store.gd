class_name IdentityStore
extends RefCounted
## Per-origin identity seeds (spec: Identity). Each origin (scheme://host:port)
## gets its own random 32-byte Ed25519 seed, so two servers cannot link the
## same person by key. The seed never leaves the device; RoomConnection only
## sends the public key and signatures.
##
## Seeds are kept in one small file in the app's private data folder
## (user://, which Android and iOS sandbox per app and Windows keeps in the
## user's profile). Storage goes through `_read` / `_write` so an OS keystore
## (DPAPI, Keychain, Android Keystore) can replace the file later without
## touching callers.

const SEED_BYTES := 32
const DEFAULT_PATH := "user://identity/seeds.cfg"

## Origin key used for every server when `separate` is off.
const SHARED := "*"

var path := DEFAULT_PATH
## Settings > Separate identity for each server (default on). Off: one
## identity for all servers, so they can tell it is the same person.
var separate := true
var _seeds: Dictionary = {}  # origin -> PackedByteArray
var _loaded := false


func _init(file_path := DEFAULT_PATH) -> void:
	path = file_path


## The seed for `url`'s origin, created and saved on first use.
func seed_for(url: String) -> PackedByteArray:
	var origin := origin_of(url)
	if origin == "":
		return PackedByteArray()
	if not separate:
		origin = SHARED
	_load()
	if _seeds.has(origin):
		return _seeds[origin]
	var fresh := Crypto.new().generate_random_bytes(SEED_BYTES)
	_seeds[origin] = fresh
	_save()
	return fresh


## Forgets the identity for one origin (the next visit is a new person).
func forget(url: String) -> void:
	_load()
	if _seeds.erase(origin_of(url)):
		_save()


## Servers with a saved identity (not counting the shared one).
func origins() -> Array:
	_load()
	return _seeds.keys().filter(func(o: String) -> bool: return o != SHARED)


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
	if cfg == null:
		return
	var stored = cfg.get_value("identity", "seeds", {})
	if not stored is Dictionary:
		return
	for origin in stored:
		var raw := Marshalls.base64_to_raw(str(stored[origin]))
		if raw.size() == SEED_BYTES:
			_seeds[str(origin)] = raw


func _save() -> void:
	var stored := {}
	for origin in _seeds:
		stored[origin] = Marshalls.raw_to_base64(_seeds[origin])
	var cfg := ConfigFile.new()
	cfg.set_value("identity", "seeds", stored)
	_write(cfg)


func _read() -> ConfigFile:
	if not FileAccess.file_exists(path):
		return null
	var cfg := ConfigFile.new()
	return cfg if cfg.load(path) == OK else null


func _write(cfg: ConfigFile) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var tmp := path + ".tmp"
	if cfg.save(tmp) != OK:
		push_error("IdentityStore: cannot write %s" % tmp)
		return
	DirAccess.rename_absolute(tmp, path)  # replace in one step
