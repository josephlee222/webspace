class_name LogicSounds
extends Node
## The sounds of a space's logic.json (v0.2 M10.11): fetched from the
## space's own server through the asset cache when the logic arrives,
## decoded on a worker thread, and played (not positioned: a room's sound
## is for everyone, or for one person) when the room says so.
##
## Ogg Vorbis, MP3 and WAV, told apart by their first bytes, not the name.

## Bytes per sound file; bigger ones are skipped.
const MAX_BYTES := 2 * 1024 * 1024
## Sounds playing at once; the oldest is cut for a new one.
const VOICES := 4
const PRIORITY := -10  # after the scene and chunks

## SpaceRuntime.fetch_asset / release_asset (tests swap them).
var fetch: Callable
var release: Callable
var streams := {}  # name -> AudioStream
var volumes := {}  # name -> 0..1
var _voices: Array[AudioStreamPlayer] = []
var _next := 0
var _gen := 0


func _ready() -> void:
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Voice%d" % i
		p.bus = Sfx.SPACE  # Settings > Sound > Space sounds
		add_child(p)
		_voices.append(p)


## Starts fetching `sounds` (LogicDef.sounds), files relative to `base`.
func load_all(sounds: Dictionary, base: String, origins: Array) -> void:
	clear()
	var gen := _gen
	for name: String in sounds:
		var entry: Dictionary = sounds[name]
		volumes[name] = entry.volume
		var url := _resolve(base, entry.file)
		if url == "" or not fetch.is_valid():
			continue
		_fetch_one(gen, name, url, origins)


func clear() -> void:
	_gen += 1
	streams.clear()
	volumes.clear()
	for p in _voices:
		p.stop()


## Plays a sound by its logic.json name; false if it is not (yet) loaded.
func play(name: String) -> bool:
	var stream: AudioStream = streams.get(name)
	if stream == null:
		return false
	var p := _voices[_next]
	_next = (_next + 1) % _voices.size()
	p.stream = stream
	p.volume_linear = volumes.get(name, 1.0)
	p.play()
	return true


func _fetch_one(gen: int, name: String, url: String, origins: Array) -> void:
	var r: Dictionary = await fetch.call(url, "", 0, PRIORITY, origins, MAX_BYTES)
	if not r.ok:
		print("webspace: logic sound %s: %s" % [name, r.message])
		return
	if gen != _gen:
		if release.is_valid():
			release.call(r.pin)
		return
	var path: String = r.path
	WorkerThreadPool.add_task(_decode.bind(gen, name, path, r.pin))


## Worker thread: reads and decodes one file.
func _decode(gen: int, name: String, path: String, pin: String) -> void:
	var stream := decode(FileAccess.get_file_as_bytes(path))
	_decoded.call_deferred(gen, name, stream, pin)


func _decoded(gen: int, name: String, stream: AudioStream, pin: String) -> void:
	if release.is_valid():
		release.call(pin)  # decoded into memory: the cache may let the file go
	if gen == _gen and stream:
		streams[name] = stream


## An AudioStream from a file's bytes, or null for anything else.
static func decode(bytes: PackedByteArray) -> AudioStream:
	if bytes.size() < 12 or bytes.size() > MAX_BYTES:
		return null
	var head := bytes.slice(0, 4).get_string_from_ascii()
	if head == "OggS":
		return AudioStreamOggVorbis.load_from_buffer(bytes)
	if head == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WAVE":
		return AudioStreamWAV.load_from_buffer(bytes)
	if bytes.slice(0, 3).get_string_from_ascii() == "ID3" or (bytes[0] == 0xFF and (bytes[1] & 0xE0) == 0xE0):
		return AudioStreamMP3.load_from_buffer(bytes)
	return null


static func _resolve(base: String, file: String) -> String:
	if base == "" or not ClassDB.class_exists("WebspaceUrl"):
		return ""
	var r: Dictionary = ClassDB.class_call_static("WebspaceUrl", "resolve", base, file)
	return r.url if r.get("ok", false) else ""
