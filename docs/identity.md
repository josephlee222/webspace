# Identity

The app keeps one secret, the root key, and makes a different key for each server from it, so servers can't link the same person while one recovery phrase or backup file restores everything.

**For:** contributors working on identity, sessions or Settings > Identity, and anyone checking how backups are protected.

## Keys

| Piece | What it is |
| --- | --- |
| Root key | 32 random bytes, made on first start (`IdentityStore`, `client/platform/identity_store.gd`). It never leaves the device except inside a backup the person makes. |
| Server key | The Ed25519 seed for one origin (`scheme://host[:port]`, default ports dropped): `HKDF-SHA512(ikm = root, salt = none, info = "webspace/identity/1/" + origin)`, first 32 bytes. With Settings > Separate identity off, every server gets the seed for the origin `*`. |
| Forgotten server | Forget counts a generation for the origin; the next seed uses `origin + "#" + n` as the origin, so the server sees a new person. |
| Pinned seed | Seeds made before v0.3 were random, one per origin. The update keeps them as pinned overrides (and marks those servers known), so no server sees a new key. A new root is made for every other server. |

The derivation is `webspace::core::derive_seed` (`client/native/core/include/webspace/core/root_identity.hpp`, Monocypher's `crypto_sha512_hkdf`), exposed to GDScript as the static class `WebspaceIdentity`. Test vectors (root bytes 0..31): `https://example.org` gives `d25606cd…dfed`, `*` gives `1d965245…e259` (`client/native/core/tests/test_root_identity.cpp`).

The identity file is `user://identity/seeds.cfg` (format `webspace-identity/1`, version 2): `root`, `created`, `backed_up` (`phrase`, `file` or empty), `pinned`, `gens` and `known` (servers that have seen this person, for the Settings list). Reads and writes go through `_read` / `_write`, so an OS keystore can wrap the file without changing callers.

## Recovery phrase

The phrase is the root key as 24 BIP-39 English words (256 bits plus an 8-bit SHA-256 checksum, the standard encoding, so the Trezor test vectors apply). Typing it back forgives case, extra spaces and words cut to their first 4 letters; a wrong word is named by position, and a checksum failure says a word is wrong without guessing which. The word list is `client/native/core/src/bip39_english.cpp` (MIT; a test checks its SHA-256).

A phrase holds only the root. It can't carry pinned seeds or forget counts, so after a phrase restore, servers known since before v0.3 see a new person, and forgotten servers see the first derived key again. The phrase page says so when pinned seeds exist; a backup file keeps everything.

## Backup files (.wsid)

A `.wsid` file is the identity file's content as JSON (`export_payload`), sealed with a password:

| Bytes | Field |
| --- | --- |
| 0–3 | `WSID` |
| 4 | Format version, 1 |
| 5 | KDF, 1 = Argon2id |
| 6 | Reserved, 0 |
| 7 | Reserved, 0 |
| 8–11 | Memory in KiB, u32 little-endian (default 65536 = 64 MiB) |
| 12–15 | Passes, u32 little-endian (default 3) |
| 16–31 | Salt |
| 32–55 | XChaCha20 nonce |
| 56–71 | Poly1305 tag |
| 72– | Ciphertext (at most 1 MiB) |

The key is `Argon2id(password, salt, memory, passes, 1 lane)`, 32 bytes; the payload is sealed with XChaCha20-Poly1305 (`crypto_aead_lock`) with bytes 0–55 as additional data, so changing the cost or salt fails like a wrong password. Opening refuses files that ask for more than 256 MiB or 10 passes, and reports a phone that can't spare the memory as its own error. Argon2 runs on a worker thread; the page shows a spinner. A vector made with argon2-cffi and PyNaCl is checked in `test_root_identity.cpp`.

## In the app

- **Settings > Identity** (`client/screens/settings/identity_card.gd`): the person's tag, when the identity was made, whether it is backed up, Back up and Restore, and the servers that know this person, each with Forget.
- **Back up** (route `identity`, `client/screens/identity/`): show the phrase (3 words checked as a quiz before it counts as backed up), or save a `.wsid` file with a password typed twice (at least 8 characters).
- **Restore** (route `identity` with `{restore = true}`): type the phrase (up to 6 word suggestions as you type) or open a `.wsid` file. When servers already know the current identity, a dialog asks first.

Saving uses `FilePicker.save` (the OS save dialog where Godot has one, else the engine dialog in the Documents folder); opening uses `FilePicker.pick`.

## See also

- [realtime.md](realtime.md): how the public key signs into a room
- [protocol.md](protocol.md): sessions and versioning
- [ui-screens.md](ui-screens.md): the settings screen
