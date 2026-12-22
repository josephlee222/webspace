class_name AppCodeModel
extends ScreenModel
## The code with which the app lets this browser be the same person as there:
## the QR code, how it stands, and opening the app when it is on this device.
## The Handover service does the work.

## The app is probably on this very phone, where nobody can scan its screen.
var on_phone := Platform.is_mobile()

## Counts who shows the code, so that it is asked for once and stops with the
## last one.
var _showing := 0


func _handover() -> Handover:
	return Services.find(Services.HANDOVER) as Handover


func start() -> void:
	_showing += 1
	var h := _handover()
	if h == null:
		return
	if not h.changed.is_connected(notify_changed):
		h.changed.connect(notify_changed)
	if _showing == 1:
		h.ask(WebPage.origin())


func stop() -> void:
	_showing = maxi(_showing - 1, 0)
	var h := _handover()
	if h and _showing == 0:
		h.stop()


func again() -> void:
	var h := _handover()
	if h:
		h.ask(WebPage.origin())


## The QR code's modules (QrCode), empty while there is none.
func modules() -> PackedByteArray:
	var h := _handover()
	if h == null or h.link == "":
		return PackedByteArray()
	return ClassDB.class_call_static("WebspaceIdentity", "qr_code", h.link)


func is_loading() -> bool:
	var h := _handover()
	return h != null and h.state == Handover.State.ASKING


## Why there is no code any more, or "".
func problem() -> String:
	var h := _handover()
	match h.state if h else Handover.State.FAILED:
		Handover.State.OVER:
			return "Nobody used the code, so it is no longer valid."
		Handover.State.FAILED:
			return "The code didn't work. Check your connection."
	return ""


## Opens the installed app here with the code.
func open_app() -> void:
	var h := _handover()
	if h and h.link != "":
		WebPage.open_app("webspace://" + h.link.get_slice("://", 1))
