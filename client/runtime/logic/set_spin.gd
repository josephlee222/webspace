class_name SetSpin
extends RefCounted
## How the items of a prop set with `spin` move: things to pick up turn and bob
## a little over the ground, each at its own moment so a row of them ripples;
## one that comes back grows in with a small bounce, and one that is taken lifts
## and shrinks away. SpaceSets asks place() for each item near the camera, every
## frame; with Reduce motion on they stand still and come and go at once.

## Seconds for a full turn, and for one bob up and down.
const TURN_S := 3.6
const BOB_S := 2.4
## They hang this high over their point and bob this far either way (metres).
const LIFT_M := 0.12
const BOB_M := 0.06
## Turn and moment between one item and the next, in turns.
const STEP := 0.13
## Seconds to grow in and to shrink away, and how far a taken one lifts.
const GROW_S := 0.35
const GONE_S := 0.22
const GONE_M := 0.5
## Items this near the camera move, and at most this many in a frame.
const NEAR_M := 35.0
const MOST := 96

## set -> [[model, size 0..1, leaving]...]: what each item shows and how far it
## has grown (or has left to shrink).
var _items := {}
var _moving := {}  # set -> true while something grows or shrinks
var _time := 0.0


func is_empty() -> bool:
	return _items.is_empty()


func clear() -> void:
	_items.clear()
	_moving.clear()


## Set `s` shows `list` ([model, label] per item) with nothing on its way in or
## out: the space opened, or the room sent everything.
func start(s: String, list: Array) -> void:
	var out := []
	for it: Array in list:
		out.append([it[0], 1.0, false])
	_items[s] = out
	_moving.erase(s)


## The room changed some of set `s`'s items.
func changed(s: String, list: Array) -> void:
	if not _items.has(s) or Motion.reduce_motion:
		start(s, list)
		return
	for i in list.size():
		var now: Array = _items[s][i]
		var to: String = list[i][0]
		if to == "" and now[0] != "":
			now[2] = true
		elif to != "" and (now[0] == "" or now[2]):
			_items[s][i] = [to, 0.0, false]
		else:
			now[0] = to
			continue
		_moving[s] = true


## The model item `i` shows, also while it shrinks away; "" for none.
func model_of(s: String, i: int) -> String:
	return _items[s][i][0]


## Moves everything on by `delta` seconds. Returns the sets where something has
## finished shrinking (to be laid out again without it).
func step(delta: float) -> PackedStringArray:
	_time += delta
	var out := PackedStringArray()
	for s: String in _moving.keys():
		var busy := false
		for it: Array in _items[s]:
			if it[2]:
				it[1] -= delta / GONE_S
				if it[1] > 0.0:
					busy = true
				else:
					it[0] = ""
					it[1] = 1.0
					it[2] = false
					if not out.has(s):
						out.append(s)
			elif it[1] < 1.0:
				it[1] = minf(1.0, it[1] + delta / GROW_S)
				busy = true
		if not busy:
			_moving.erase(s)
	return out


## Where item `i` of set `s` is now, from its resting place `at`.
func place(s: String, i: int, at: Transform3D) -> Transform3D:
	if Motion.reduce_motion:
		return at
	var it: Array = _items[s][i]
	var moment := i * STEP
	var up := LIFT_M + BOB_M * sin(TAU * (_time / BOB_S + moment))
	var size: float = it[1]
	if it[2]:
		up += GONE_M * (1.0 - size)
	else:
		size = _bounce(size)
	var turn := Basis(Vector3.UP, TAU * fposmod(_time / TURN_S + moment, 1.0))
	return Transform3D(at.basis * turn.scaled(Vector3.ONE * maxf(size, 0.001)), at.origin + Vector3.UP * up)


## Grows past full size and settles (0 to 1, both ends exact).
static func _bounce(t: float) -> float:
	var u := t - 1.0
	return 1.0 + 2.7 * u * u * u + 1.7 * u * u
