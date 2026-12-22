class_name Licences
extends RefCounted
## What the app ships that others made (Settings > About > Licences). The
## same list as THIRD_PARTY.md, without the server and build tools;
## test_settings.gd fails if the two differ.

## [name, what it is for, licence]
const LIST := [
	["Godot Engine 4.8", "Client engine", "MIT"],
	["godot-cpp", "GDExtension bindings", "MIT"],
	["yyjson", "JSON in the native core", "MIT"],
	["Monocypher", "Ed25519 identity and backups", "BSD-2-Clause or CC0"],
	["QR Code generator (nayuki)", "The code a browser shows the app", "MIT"],
	["BIP-39 English word list", "Recovery phrase words", "MIT"],
	["meshoptimizer (decoder)", "Packed meshes", "MIT"],
	["FlatBuffers", "Realtime protocol", "Apache-2.0"],
	["Varela Round", "UI font", "SIL Open Font License 1.1"],
	["DejaVu Sans", "UI symbols", "Bitstream Vera license"],
	["Lucide icons (only the ones used)", "UI icons", "ISC"],
]
