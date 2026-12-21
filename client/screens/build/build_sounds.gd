class_name BuildSounds
extends Node
## The build view's clicks (0.4.0 M25.4): a soft knock as blocks go on, a
## lighter pop as they come off, played here at once (the room is not
## asked). Short tones made in code, no files, on the Space bus (Settings >
## Sound > Space sounds), a little higher or lower each time so a painted
## line ratchets instead of buzzing. At most one plays per MIN_GAP_S.

enum Kind { PLACE, ERASE }

const MIX_RATE := 22050
const VOICES := 3
const VOLUME_DB := -10.0
const MIN_GAP_S := 0.05
## Each click's pitch is this much either side of its note, at random.
const PITCH_JITTER := 0.08
## Hz from, Hz to, seconds, noise share (the knock's woody attack).
const NOTES := {
	Kind.PLACE: [360.0, 210.0, 0.06, 0.35],
	Kind.ERASE: [880.0, 520.0, 0.045, 0.2],
}

static var _streams := {}

var _voices: Array[AudioStreamPlayer] = []
var _next := 0
var _last_ms := -1000


func _ready() -> void:
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Voice%d" % i
		p.bus = Sfx.SPACE
		p.volume_db = VOLUME_DB
		add_child(p)
		_voices.append(p)


## Plays `kind`; false when one played under MIN_GAP_S ago.
func play(kind: Kind) -> bool:
	var now := Time.get_ticks_msec()
	if now - _last_ms < int(MIN_GAP_S * 1000.0) or _voices.is_empty():
		return false
	_last_ms = now
	var p := _voices[_next]
	_next = (_next + 1) % _voices.size()
	p.stream = stream(kind)
	p.pitch_scale = 1.0 + randf_range(-PITCH_JITTER, PITCH_JITTER)
	p.play()
	return true


## The tone for `kind`, made once.
static func stream(kind: Kind) -> AudioStreamWAV:
	if not _streams.has(kind):
		_streams[kind] = _tone(NOTES[kind])
	return _streams[kind]


static func _tone(note: Array) -> AudioStreamWAV:
	var count := int(float(note[2]) * MIX_RATE)
	var noise_share: float = note[3]
	var data := PackedByteArray()
	data.resize(count * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7  # the same click every run
	var phase := 0.0
	for s in count:
		var t := float(s) / count
		phase += TAU * lerpf(note[0], note[1], t) / MIX_RATE
		var attack := minf(1.0, s / (0.002 * MIX_RATE))
		var tone := sin(phase) * exp(-6.0 * t)
		var noise := rng.randf_range(-1.0, 1.0) * exp(-40.0 * t)
		var v := (tone * (1.0 - noise_share) + noise * noise_share) * attack
		data.encode_s16(s * 2, int(clampf(v, -1.0, 1.0) * 32767.0 * 0.8))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = data
	return w
