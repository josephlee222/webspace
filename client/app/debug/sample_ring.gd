class_name SampleRing
extends RefCounted
## A fixed-size ring of float samples (frame times, round trips) for the
## debug menu (plan M6.17). push() is O(1) and allocates nothing; the
## summaries copy the samples, so call them at refresh rate, not per frame.

var capacity: int
var _data := PackedFloat32Array()
var _next := 0
var _count := 0


func _init(size := 600) -> void:
	capacity = maxi(size, 1)
	_data.resize(capacity)


func push(v: float) -> void:
	_data[_next] = v
	_next = (_next + 1) % capacity
	_count = mini(_count + 1, capacity)


func size() -> int:
	return _count


func clear() -> void:
	_next = 0
	_count = 0


## The newest sample, or 0.
func last() -> float:
	return _data[(_next - 1 + capacity) % capacity] if _count > 0 else 0.0


## The newest `n` samples (all when n <= 0), oldest first.
func values(n := 0) -> PackedFloat32Array:
	var k := _count if n <= 0 else mini(n, _count)
	var out := PackedFloat32Array()
	out.resize(k)
	var start := (_next - k + capacity) % capacity
	for i in k:
		out[i] = _data[(start + i) % capacity]
	return out


## Largest of the newest `n` samples (all when n <= 0).
func max_of(n := 0) -> float:
	var v := values(n)
	var m := 0.0
	for x in v:
		m = maxf(m, x)
	return m


func mean(n := 0) -> float:
	var v := values(n)
	if v.is_empty():
		return 0.0
	var s := 0.0
	for x in v:
		s += x
	return s / v.size()


## The p-th percentile (0..100) of the newest `n` samples, nearest rank.
func percentile(p: float, n := 0) -> float:
	var v := values(n)
	if v.is_empty():
		return 0.0
	v.sort()
	var i := clampi(ceili(p / 100.0 * v.size()) - 1, 0, v.size() - 1)
	return v[i]
