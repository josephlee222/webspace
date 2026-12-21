class_name CreatorPalette
extends RefCounted
## A layer's colours as the editor shows them (0.4.0 M23-B): which colours
## are solid, glow or water (the layer entry's `materials`, docs/
## voxel-spaces.md), and how many of the 255 the palette bar offers.

enum Kind { SOLID, GLOW, WATER }

## The palette bar offers at least this many colours.
const MIN_SHOWN := 16
const KEYS := {Kind.GLOW: "glow", Kind.WATER: "water"}


## The kind of colour `colour` (1-based) in a layer entry.
static func kind_of(entry: Dictionary, colour: int) -> Kind:
	var m: Variant = entry.get("materials", {})
	if not m is Dictionary:
		return Kind.SOLID
	for kind: Kind in KEYS:
		var list: Variant = (m as Dictionary).get(KEYS[kind], [])
		if list is Array and _find(list, colour) >= 0:
			return kind
	return Kind.SOLID


## Makes colour `colour` a `kind` in `entry` (changed in place). A colour
## that keeps its kind keeps its settings (a glow's light, a water's flow).
## True when the entry changed.
static func set_kind(entry: Dictionary, colour: int, kind: Kind) -> bool:
	if kind_of(entry, colour) == kind:
		return false
	var m: Dictionary = entry.get("materials", {}) if entry.get("materials") is Dictionary else {}
	for k: Kind in KEYS:
		var list: Array = m.get(KEYS[k], []) if m.get(KEYS[k]) is Array else []
		var at := _find(list, colour)
		if at >= 0:
			list.remove_at(at)
		if k == kind:
			list.append(colour)
			list.sort_custom(func(a: Variant, b: Variant) -> bool: return _index(a) < _index(b))
		if list.is_empty():
			m.erase(KEYS[k])
		else:
			m[KEYS[k]] = list
	if m.is_empty():
		entry.erase("materials")
	else:
		entry["materials"] = m
	return true


## How many colours the bar offers: past the last colour that is used or
## not black (an unset palette entry), and at least MIN_SHOWN.
static func shown_count(palette: PackedColorArray, counts: PackedInt64Array) -> int:
	var last := 0
	for i in mini(palette.size(), Contract.MAX_VOX_COLOURS):
		var used := i + 1 < counts.size() and counts[i + 1] > 0
		if used or palette[i].r + palette[i].g + palette[i].b > 0.0:
			last = i + 1
	return clampi(maxi(last, MIN_SHOWN), 1, mini(palette.size(), Contract.MAX_VOX_COLOURS))


static func _find(list: Array, colour: int) -> int:
	for i in list.size():
		if _index(list[i]) == colour:
			return i
	return -1


static func _index(e: Variant) -> int:
	if e is Dictionary:
		return int((e as Dictionary).get("index", -1))
	return int(e) if (e is int or e is float) else -1
