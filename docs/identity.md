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

The identity file is `user://identity/seeds.cfg` (format `webspace-identity/1`, version 2): `root`, `created`, `backed_up` (`phrase`, `file` or empty), `pinned`, `gens` and `known` (servers that have seen this person, for the Settings list).

## The file on the device

`KeyVault` (`client/platform/key_vault.gd`) ties the file to this device, so a copied file is useless elsewhere. The phrase and the `.wsid` file are how a person moves to another device.

| System | How the file is kept |
| --- | --- |
| Windows | DPAPI for the current user (`CryptProtectData`, `webspace::core::os_vault_protect`, through `WebspaceIdentity.vault_*`) |
| Android | AES-256-GCM with a key that never leaves the Android Keystore (`client/platform/android/.../IdentityVault.java`, called through `JavaClassWrapper`) |
| Linux, macOS | Plain, readable only by its owner (0600) |
| iOS | Plain in the app sandbox, which iOS encrypts; the Keychain waits for a test on a Mac |

A sealed file starts with `WSKV`, a format version (1) and the vault kind (1 DPAPI, 2 Android Keystore), then the vault's blob. A plain file (from 0.2, or written before the vault) still opens and is sealed on the next start. When the vault refuses to seal, the file stays plain rather than being lost. When a sealed file can't be opened (copied from another device, or the OS key is gone), it is renamed to `seeds.cfg.locked-<time>`, never deleted, a new identity is made, and Settings > Identity says to restore the old one from its phrase or backup file.

The Java helper is not a Gradle project: `tools/build.py export` compiles `client/platform/android` with `javac` against the SDK's `android.jar` into `client/addons/webspace_export/android/webspace-platform.aar`, the `webspace_export` plugin hands it to Godot's Gradle build (`_get_android_libraries`), and the export fails if the APK or bundle lacks the class.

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

## In a browser

A browser on a server's page (`/_play`, [web.md](web.md)) has an identity of its own, kept with the site's data. The first visit asks who it is: somebody new (a name and an avatar), or the person from the app.

For the second, the app gives the browser its key for that server and nothing else. The browser could be anybody's, so the root key and the phrase never go there: a web page must never ask for them.

```mermaid
sequenceDiagram
    participant B as Browser
    participant S as Server
    participant A as App
    B->>S: POST /api/handover
    S-->>B: a code's id, and a secret for reading the answer
    Note over B: makes an X25519 key,<br/>shows https://host/_link/id+key as a QR code
    A->>A: opens the link, asks "Be yourself in a browser on host?"
    A->>S: PUT /api/handover/id (the server key, sealed for the browser)
    B->>S: GET /api/handover/id (every 2 s)
    S-->>B: the sealed message, once
```

A phone's camera opens `/_link/...` as a page with **Open in the app** (the same address under `webspace://`). A code lasts two minutes and takes one answer. The server keeps codes in memory (`server/internal/handover`) and can't read what passes through:

| Bytes | Field |
| --- | --- |
| 0-3 | `WSKH` |
| 4 | Format version, 1 |
| 5-7 | Reserved, 0 |
| 8-39 | The app's one-time X25519 public key |
| 40-63 | XChaCha20 nonce |
| 64-79 | Poly1305 tag |
| 80- | Ciphertext: `{"format": "webspace-handover/1", "seed", "name", "avatar"}` |

The key is `BLAKE2b-256("webspace/handover/1" + shared secret + app's public key + browser's public key)`; bytes 0-63 and the server's origin are additional data, so a message for one server can't be used on another (`webspace::core::seal_handover`, `client/native/core/src/handover.cpp`). A server could show a code of its own and be handed a key, but only the one for itself, which it can already act for.

With **Separate identity for each server** off, one key works everywhere, so the app refuses and says why. Settings > Identity in a browser offers **Use your app's identity** (the same code) and **Leave**, which forgets the person, their name and blocks in that browser and asks again. The code is in `Handover` (`client/runtime/people/handover.gd`, both sides) and `AppVisit` (`client/app/app_visit.gd`).

## In the app

- **Settings > Identity** (`client/screens/settings/identity_card.gd`): the person's tag, when the identity was made, whether it is backed up, Back up and Restore, and the servers that know this person, each with Forget.
- **Back up** (route `identity`, `client/screens/identity/`): show the phrase (3 words checked as a quiz before it counts as backed up), or save a `.wsid` file with a password typed twice (at least 8 characters).
- **Restore** (route `identity` with `{restore = true}`): type the phrase (up to 6 word suggestions as you type) or open a `.wsid` file. When servers already know the current identity, a dialog asks first.

- **Welcome card** (start page, first launch, `client/screens/start/welcome_card.gd`): a name and one of the built-in avatars, then Done or Skip; it never comes back (setting `webspace/welcomed`).
- **Backup nudge** (`client/app/app_backup_nudge.gd`): the first time a room's session answer says the space saves data (`"saves": true`) and the identity has no backup, a snackbar offers Back up. Once per device (`webspace/backup_nudged`).
- **Person card** (`client/hud/chat/person_card.gd`): tap an avatar, a people row or a name in the chat history. It shows the person's tag and role, with Mute, Block and Report; moderators also get Kick and Mute in this space ([hosting.md](hosting.md#roles-and-reports)).
- **Blocked people** (`client/runtime/people/block_list.gd`, `user://people/blocked.cfg`): kept per server by public key, so a block survives name changes. A blocked person's avatar and chat are hidden on that server; Settings > Identity lists them with Unblock.

Saving uses `FilePicker.save` (the OS save dialog where Godot has one, else the engine dialog in the Documents folder); opening uses `FilePicker.pick`.

## See also

- [web.md](web.md): the app in a browser
- [realtime.md](realtime.md): how the public key signs into a room
- [protocol.md](protocol.md): sessions and versioning
- [ui-screens.md](ui-screens.md): the settings screen
