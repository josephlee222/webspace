class_name KeyVault
extends RefCounted
## Ties the identity file to this device and OS account (v0.3 M15-B), so a
## copied file can't be used elsewhere. The recovery phrase and the .wsid
## backup are how a person moves; this only guards the file at rest.
##
## Windows: DPAPI for the current user (WebspaceIdentity.vault_*). Android:
## an AES-256-GCM key kept in the Android Keystore (IdentityVault.java,
## reached through JavaClassWrapper). Linux and macOS keep the plain file,
## readable only by its owner (0600); iOS keeps it in the app sandbox, which
## the OS encrypts (the Keychain waits for a test on a Mac).
##
## A sealed file is an envelope: "WSKV", format version, vault kind, then
## the vault's blob. Files without it are plain (older apps, no vault).

enum Kind { NONE, DPAPI, ANDROID_KEYSTORE }

const MAGIC := "WSKV"
const VERSION := 1
const HEADER := 6
const ANDROID_CLASS := "io.github.josephlee222.webspace.platform.IdentityVault"

static var _android: Object
static var _android_checked := false


## Which vault this device has.
func kind() -> Kind:
	if OS.has_feature("android"):
		return Kind.ANDROID_KEYSTORE if _android_vault() != null else Kind.NONE
	if ClassDB.class_exists("WebspaceIdentity") and ClassDB.class_has_method("WebspaceIdentity", "vault_kind"):
		if str(ClassDB.class_call_static("WebspaceIdentity", "vault_kind")) == "dpapi":
			return Kind.DPAPI
	return Kind.NONE


## The sealed envelope for `secret`, or `secret` itself when the device has
## no vault or it refused (so the file is never lost to a vault error).
func seal(secret: PackedByteArray) -> PackedByteArray:
	var k := kind()
	if k == Kind.NONE:
		return secret
	var blob := _protect(k, secret)
	if blob.is_empty():
		push_warning("KeyVault: the OS refused to seal the identity file; keeping it plain")
		return secret
	var out := MAGIC.to_ascii_buffer()
	out.append(VERSION)
	out.append(k)
	out.append_array(blob)
	return out


static func is_sealed(data: PackedByteArray) -> bool:
	return data.size() > HEADER and data.slice(0, 4).get_string_from_ascii() == MAGIC


## {ok, secret, kind}. Plain data comes back as it is (ok, kind NONE); a
## sealed file this device can't open is not ok.
func open(data: PackedByteArray) -> Dictionary:
	if not is_sealed(data):
		return {ok = true, secret = data, kind = Kind.NONE}
	var k: int = data[5]
	if data[4] != VERSION or k == Kind.NONE or k != kind():
		return {ok = false, secret = PackedByteArray(), kind = k}
	var secret := _unprotect(k, data.slice(HEADER))
	return {ok = not secret.is_empty(), secret = secret, kind = k}


## Tests replace these two.
func _protect(k: Kind, secret: PackedByteArray) -> PackedByteArray:
	match k:
		Kind.DPAPI:
			return ClassDB.class_call_static("WebspaceIdentity", "vault_protect", secret)
		Kind.ANDROID_KEYSTORE:
			return _bytes(_android_vault().protect(secret))
	return PackedByteArray()


func _unprotect(k: Kind, blob: PackedByteArray) -> PackedByteArray:
	match k:
		Kind.DPAPI:
			return ClassDB.class_call_static("WebspaceIdentity", "vault_unprotect", blob)
		Kind.ANDROID_KEYSTORE:
			return _bytes(_android_vault().unprotect(blob))
	return PackedByteArray()


static func _bytes(v: Variant) -> PackedByteArray:
	return v if v is PackedByteArray else PackedByteArray()


## The Java class, once; null when the APK lacks it (an export that skipped
## tools/build.py) or the Keystore doesn't answer.
static func _android_vault() -> Object:
	if not _android_checked:
		_android_checked = true
		var cls: Object = JavaClassWrapper.wrap(ANDROID_CLASS)
		if cls == null or not bool(cls.available()):
			push_warning("KeyVault: Android Keystore not available; the identity file stays plain")
		else:
			_android = cls
	return _android
