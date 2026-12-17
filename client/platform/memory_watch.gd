class_name MemoryWatch
extends Node
## Tells the app when the OS runs short of memory (Android review P6), so
## it can free what it can rebuild (far chunks). Two sources:
##
## - NOTIFICATION_OS_MEMORY_WARNING, which the engine sends on iOS (and on
##   other platforms that report it).
## - Polling OS.get_memory_info() every POLL_S where "available" is known
##   (Android, Linux): under LOW_FRACTION of physical memory, or under
##   LOW_BYTES, counts as a warning. At most one warning per COOLDOWN_S.

signal low_memory

const POLL_S := 10.0
const LOW_FRACTION := 0.1
const LOW_BYTES := 300 * 1024 * 1024
const COOLDOWN_S := 30.0

## Polling is for phones; desktops page memory out instead (main sets it).
var poll := true
## func() -> Dictionary like OS.get_memory_info(); tests swap it.
var info_source: Callable = OS.get_memory_info

var _poll_left := POLL_S
var _cooldown := 0.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_OS_MEMORY_WARNING:
		warn()


func _process(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - delta)
	_poll_left -= delta
	if not poll or _poll_left > 0.0:
		return
	_poll_left = POLL_S
	if is_low(info_source.call()):
		warn()


## Sends low_memory unless one went out in the last COOLDOWN_S.
func warn() -> void:
	if _cooldown > 0.0:
		return
	_cooldown = COOLDOWN_S
	low_memory.emit()


static func is_low(info: Dictionary) -> bool:
	var available := int(info.get("available", -1))
	var physical := int(info.get("physical", -1))
	if available <= 0 or physical <= 0:
		return false  # not reported here
	return available < LOW_BYTES or float(available) / physical < LOW_FRACTION
