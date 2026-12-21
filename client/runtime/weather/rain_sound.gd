class_name RainSound
extends RefCounted
## The rain loop (0.4.0 M24-B), made by code instead of shipped as a file:
## soft filtered noise with scattered drop ticks, 4 s of 16-bit mono at
## MIX_RATE, seamless, made once and kept (about 170 KB). The same seed
## every time, so every app hears the same rain. make() is thread-safe and
## takes tens of milliseconds the first time: call it on a worker.

const MIX_RATE := 22050
const LOOP_S := 4.0
const TICKS := 260
const LEVEL := 0.6

static var _made: AudioStreamWAV
static var _lock := Mutex.new()


## The loop, if made already (else null).
static func ready() -> AudioStreamWAV:
	_lock.lock()
	var w := _made
	_lock.unlock()
	return w


static func make() -> AudioStreamWAV:
	_lock.lock()
	if _made == null:
		_made = _wav(_samples())
	var w := _made
	_lock.unlock()
	return w


static func _samples() -> PackedFloat32Array:
	var n := int(LOOP_S * MIX_RATE)
	var r := RandomNumberGenerator.new()
	r.seed = hash("rain")
	var out := PackedFloat32Array()
	out.resize(n)
	# Two low-passes of white noise: a hiss with a little body.
	var a := 0.0
	var b := 0.0
	for i in n:
		var x := r.randf_range(-1.0, 1.0)
		a += 0.35 * (x - a)
		b += 0.05 * (x - b)
		out[i] = a * 0.5 + b * 0.9
	# Drops: short decaying clicks, wrapping round the end so the loop is seamless.
	for t in TICKS:
		var at := r.randi_range(0, n - 1)
		var level := r.randf_range(0.15, 0.6)
		var decay := r.randf_range(0.0008, 0.003) * MIX_RATE
		var freq := r.randf_range(1800.0, 4200.0)
		for k in int(decay * 5.0):
			out[(at + k) % n] += sin(TAU * freq * k / MIX_RATE) * level * exp(-k / decay)
	# Fade the tail into the head and drop it, so the loop point is seamless.
	var fade := int(0.05 * MIX_RATE)
	for i in fade:
		var f := float(i) / fade
		out[i] = out[i] * f + out[n - fade + i] * (1.0 - f)
	n -= fade
	out.resize(n)
	var peak := 0.0001
	for v in out:
		peak = maxf(peak, absf(v))
	for i in n:
		out[i] = out[i] / peak * LEVEL
	return out


static func _wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = samples.size()
	return w
