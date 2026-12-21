class_name PortalSynth
extends RefCounted
## The built-in portal sounds (v0.3 M16.7), made by code instead of shipped
## as files: loops "chimes", "hum", "wind" and "water" and one-shots
## "whoosh", "bell" and "pop" (Contract.PORTAL_SOUNDS, PORTAL_ENTER_SOUNDS). Each is
## a few seconds of 16-bit mono at MIX_RATE, made once on a worker thread
## (make() is thread-safe) and kept; about 600 KB in memory for all seven.
## The same seed every time, so every app hears the same portal.

const MIX_RATE := 22050
const LOOPS := ["chimes", "hum", "wind", "water"]
const SHOTS := ["whoosh", "bell", "pop"]
## Loop lengths in seconds (whole cycles of every tone in them).
const LOOP_S := {"chimes": 4.0, "hum": 2.0, "wind": 4.0, "water": 3.0}
## Peak level, under full scale.
const LEVEL := 0.7
## A pentatonic scale for the chimes (Hz).
const CHIME_NOTES := [1046.5, 1174.7, 1318.5, 1568.0, 1760.0, 2093.0]

static var _made := {}
static var _lock := Mutex.new()


## True for the names make() knows.
static func knows(name: String) -> bool:
	return name in LOOPS or name in SHOTS


## The stream for a built-in name (made on first use; null for others).
## Loops come back with loop_mode set.
static func make(name: String) -> AudioStreamWAV:
	_lock.lock()
	var got: AudioStreamWAV = _made.get(name)
	_lock.unlock()
	if got or not knows(name):
		return got
	var samples: PackedFloat32Array
	match name:
		"chimes":
			samples = _chimes()
		"hum":
			samples = _hum()
		"wind":
			samples = _wind()
		"water":
			samples = _water()
		"whoosh":
			samples = _whoosh()
		"bell":
			samples = _bell(880.0, 1.4)
		"pop":
			samples = _pop()
	var w := _wav(samples, name in LOOPS)
	_lock.lock()
	_made[name] = w
	_lock.unlock()
	return w


static func _rng(seed_text: String) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(seed_text)
	return r


## Soft bells at random times, wrapped round the loop so it has no seam.
static func _chimes() -> PackedFloat32Array:
	var n := int(LOOP_S.chimes * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var r := _rng("chimes")
	for i in 7:
		var at := int(r.randf() * n)
		var hz: float = CHIME_NOTES[r.randi() % CHIME_NOTES.size()]
		_add_bell(out, at, hz, 1.6, 0.25 + r.randf() * 0.2, true)
	return _normalise(out, 0.6)


## A low drone with a slow swell.
static func _hum() -> PackedFloat32Array:
	var n := int(LOOP_S.hum * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / MIX_RATE
		var swell := 0.75 + 0.25 * sin(TAU * 0.5 * t)
		var v := sin(TAU * 110.0 * t) * 0.5 + sin(TAU * 165.0 * t) * 0.25 + sin(TAU * 220.0 * t) * 0.12
		out[i] = v * swell * 0.6
	return out


## Noise through a low-pass filter whose cutoff drifts: gusts.
static func _wind() -> PackedFloat32Array:
	var n := int(LOOP_S.wind * MIX_RATE)
	var r := _rng("wind")
	var out := PackedFloat32Array()
	out.resize(n)
	var y := 0.0
	for i in n:
		var t := float(i) / n
		var gust := 0.03 + 0.05 * (0.5 + 0.5 * sin(TAU * (t * 2.0 + 0.2)))
		y += gust * (r.randf_range(-1.0, 1.0) - y)
		out[i] = y * (0.9 + 0.6 * sin(TAU * t))
	return _seamless(_normalise(out, 0.55))


## A babble of filtered noise with small rising bubbles.
static func _water() -> PackedFloat32Array:
	var n := int(LOOP_S.water * MIX_RATE)
	var r := _rng("water")
	var out := PackedFloat32Array()
	out.resize(n)
	var y := 0.0
	for i in n:
		y += 0.12 * (r.randf_range(-1.0, 1.0) - y)
		out[i] = y * 0.6
	out = _seamless(out)
	for b in 14:
		_add_bubble(out, int(r.randf() * n), r.randf_range(500.0, 1100.0), r.randf_range(0.03, 0.07))
	return _normalise(out, 0.5)


## A rush of noise that opens and closes.
static func _whoosh() -> PackedFloat32Array:
	var n := int(0.7 * MIX_RATE)
	var r := _rng("whoosh")
	var out := PackedFloat32Array()
	out.resize(n)
	var y := 0.0
	for i in n:
		var t := float(i) / n
		var env := sin(PI * pow(t, 0.7))
		var cut := 0.02 + 0.25 * env
		y += cut * (r.randf_range(-1.0, 1.0) - y)
		out[i] = y * env
	return _normalise(out, 0.8)


static func _bell(hz: float, seconds: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(seconds * MIX_RATE))
	_add_bell(out, 0, hz, seconds, 0.8, false)
	return out


## A quick falling blip.
static func _pop() -> PackedFloat32Array:
	var n := int(0.12 * MIX_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	for i in n:
		var t := float(i) / n
		phase += TAU * lerpf(700.0, 220.0, t) / MIX_RATE
		out[i] = sin(phase) * minf(1.0, i / (0.003 * MIX_RATE)) * exp(-6.0 * t)
	return out


## A bell: a few inharmonic partials with fast attack and long decay;
## `wrap` adds past the end at the start (a loop).
static func _add_bell(out: PackedFloat32Array, at: int, hz: float, seconds: float, gain: float, wrap: bool) -> void:
	var n := out.size()
	var count := int(seconds * MIX_RATE)
	for s in count:
		var i := at + s
		if i >= n:
			if not wrap:
				return
			i -= n
		var t := float(s) / MIX_RATE
		var attack := minf(1.0, s / (0.002 * MIX_RATE))
		var v := sin(TAU * hz * t) * exp(-3.0 * t) + sin(TAU * hz * 2.76 * t) * 0.35 * exp(-6.0 * t) \
			+ sin(TAU * hz * 5.4 * t) * 0.15 * exp(-10.0 * t)
		out[i] += v * attack * gain


static func _add_bubble(out: PackedFloat32Array, at: int, hz: float, seconds: float) -> void:
	var n := out.size()
	var count := int(seconds * MIX_RATE)
	var phase := 0.0
	for s in count:
		var t := float(s) / count
		phase += TAU * hz * (1.0 + t * 1.5) / MIX_RATE
		out[(at + s) % n] += sin(phase) * sin(PI * t) * 0.35


## Crossfades the last tenth into the start so the loop has no click.
static func _seamless(a: PackedFloat32Array) -> PackedFloat32Array:
	var fade := a.size() / 10
	var n := a.size() - fade
	var out := a.slice(0, n)
	for i in fade:
		var k := float(i) / fade
		out[i] = a[n + i] * (1.0 - k) + a[i] * k
	return out


static func _normalise(a: PackedFloat32Array, peak: float) -> PackedFloat32Array:
	var top := 0.0001
	for v in a:
		top = maxf(top, absf(v))
	var k := peak / top
	for i in a.size():
		a[i] *= k
	return a


static func _wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i] * LEVEL, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = samples.size()
	return w
