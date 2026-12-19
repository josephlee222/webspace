class_name PortalModel
extends ScreenModel
## The portal preview PortalCard shows (plans M3.4, M6.11; split out in
## S5): when the avatar steps into a portal, where it leads (title, host,
## picture) and a countdown of `delay` seconds (Settings > Portal
## countdown, 0 to 3 s) before going. Stepping back out cancels; walking or
## running right through goes at once (v0.3.1), so nobody runs on past the
## portal and off the world's edge. A portal to
## another server is called out, and one that is not answering, or not
## secure (plain http on a local network), pauses until the person chooses.
## It wraps a SpaceRuntime so the card never touches it.
##
## Space logic can also offer a portal (v0.2 M10.11, offer()): the card
## shows where it leads, from which space, with Go; nothing happens unless
## the visitor taps it, and the offer lapses after OFFER_SECONDS.
##
## Changes are sent at once (flush): the card shows in the frame the
## avatar steps in.

signal going(portal: Portal)

## How long a portal offered by a space's logic stays on the card.
const OFFER_SECONDS := 20.0

var runtime: SpaceRuntime
var delay := 1.0
## The portal stepped into, or null when the card is closed.
var portal: Portal
var title := ""
## The target's host (with a non-default port), marked "not secure" for http.
var host := ""
## The portal leaves this origin ("Another server").
var other_server := false
## Waiting for a choice: `why` is "not answering" or "not secure".
var paused := false
var why := ""
## Seconds counted since stepping in.
var elapsed := 0.0
## The target's picture once its preview arrives, else null (show `tint`).
var picture: Texture2D
var tint := Color(0, 0, 0, 0)
## A styled portal's colour for the countdown bar (alpha 0: the app accent).
var accent := Color(0, 0, 0, 0)
## Offered by the space's logic (no portal to step out of): `space_name` offered it.
var offered := false
var space_name := ""


## Settings > Controls > Portal countdown.
func bind_settings() -> void:
	Settings.on(UserSettings.PORTAL_DELAY, func(v: Variant) -> void: delay = float(v))


func attach(rt: SpaceRuntime) -> void:
	runtime = rt
	rt.portal_entered.connect(_on_entered)
	rt.portal_exited.connect(_on_exited)
	rt.portal_crossed.connect(_on_crossed)
	rt.preview_ready.connect(_on_preview)
	rt.preview_thumbnail.connect(_on_thumbnail)
	rt.state_changed.connect(func(_s: SpaceRuntime.State) -> void: close())


func is_open() -> bool:
	return portal != null


## How far the countdown is, 0 to 1 (an offer's time left runs down).
func progress() -> float:
	if offered:
		return clampf(1.0 - elapsed / OFFER_SECONDS, 0.0, 1.0)
	return clampf(elapsed / maxf(delay, 0.001), 0.0, 1.0)


## The card's countdown runs (an offer counts down even when paused).
func counting() -> bool:
	return portal != null and (offered or not paused)


## Counts down by `delta` seconds and goes when the time is up (an offer
## lapses instead).
func tick(delta: float) -> void:
	if portal == null:
		return
	if offered:
		elapsed += delta
		if elapsed >= OFFER_SECONDS:
			close()
		else:
			_send()
		return
	if paused:
		return
	elapsed += delta
	if elapsed >= delay:
		go_now()
	else:
		_send()


## Goes through the portal now (Go now, Try anyway, Enter).
func go_now() -> void:
	if portal == null:
		return
	var p := portal
	close()
	going.emit(p)
	runtime.open_portal(p)


func close() -> void:
	if portal == null and not paused:
		return
	if offered and portal:
		portal.queue_free()  # made by offer(), never in the tree
	portal = null
	paused = false
	offered = false
	_send()


## A space's logic offers a portal to `url` (absolute), titled `label`.
## Replaces an earlier offer, never a portal the visitor is standing in.
func offer(url: String, label: String, from_space: String) -> void:
	if portal and not offered:
		return
	if offered:
		close()
	var p := Portal.new()
	p.target = url
	p.title = label
	portal = p
	offered = true
	space_name = from_space
	elapsed = 0.0
	paused = false
	why = ""
	picture = null
	tint = Places.tint(url)
	accent = Color(0, 0, 0, 0)
	title = label if label != "" else "Portal"
	_set_host(url)
	_send()
	runtime.preview(url)


func status_text() -> String:
	if offered and not paused:
		return tr("From %s") % space_name if space_name != "" else tr("From this space")
	if paused:
		return "Not answering" if why == "not answering" else "Not secure"
	return tr("Going in %.1f s") % maxf(delay - elapsed, 0.0)


func status_icon() -> StringName:
	return &"wifi-off" if why == "not answering" else &"lock-open"


func hint_text() -> String:
	if offered:
		return "Go to leave · it goes away by itself"
	return "Paused until you choose · step back to stay here" if paused else "Step back to cancel"


func action_text() -> String:
	if offered:
		return "Try anyway" if paused else "Go"
	return "Try anyway" if paused else "Go now"


func _on_entered(p: Portal) -> void:
	Haptics.bump()
	if offered:
		close()  # stepping into a real portal wins over an offer
	# A link to a spawn point in this space needs no card.
	if runtime.is_same_space(p.target):
		runtime.open_portal(p)
		return
	portal = p
	elapsed = 0.0
	paused = false
	why = ""
	picture = null
	# Until the preview's picture, if it has one: the portal's own colour
	# (its style, v0.3 M16.11), else a steady tint of the target.
	tint = p.style.color if p.style and p.style.has_color else Places.tint(p.target)
	accent = p.style.color if p.style and p.style.has_color else Color(0, 0, 0, 0)
	title = p.title if p.title != "" else "Portal"
	_set_host(p.target)
	if why == "" and delay <= 0.0:
		go_now()  # Settings > Portal countdown: Instant
		return
	_send()
	runtime.preview(p.target)


func _on_exited(p: Portal) -> void:
	if p == portal:
		runtime.cancel_preview()
		close()


# Through the back: the countdown is skipped. A card paused for a choice
# (not answering, not secure) stays until the person picks.
func _on_crossed(p: Portal) -> void:
	if p == portal and not offered and not paused:
		go_now()


func _on_preview(address: String, ok: bool, manifest: Dictionary, landed: String) -> void:
	if portal == null or address != portal.target:
		return
	if ok and landed != "":
		_set_host(landed)  # a redirect may have moved it to another server
	if ok and manifest.get("title", "") != "":
		title = manifest.title
	elif not ok:
		_pause("not answering")
	_send()


func _on_thumbnail(address: String, path: String) -> void:
	if portal == null or address != portal.target:
		return
	# Decode off the main thread; only the texture upload happens here.
	var want := address
	WorkerThreadPool.add_task(func() -> void:
		var img := ImageKind.load_file(path)
		if img:
			_set_picture.call_deferred(want, img)
	)


func _set_picture(address: String, img: Image) -> void:
	if portal and address == portal.target:
		picture = ImageTexture.create_from_image(img)
		_send()


func _set_host(target: String) -> void:
	var t: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", target)
	var here: Dictionary = {}
	if runtime.current_url != "":
		here = ClassDB.class_call_static("WebspaceUrl", "parse", runtime.current_url)
	var name: String = t.get("host", "?")
	if t.get("port", 443) not in [80, 443]:
		name += ":%d" % t.port
	var secure: bool = t.get("secure", true)
	other_server = here.is_empty() or here.get("origin", "") != t.get("origin", "")
	host = name if secure else tr("%s · not secure") % name
	# Plain http within the same plain-http server is that server's normal;
	# leaving for plain http elsewhere, or from https, needs a yes.
	if not secure and (other_server or here.get("secure", true)):
		_pause("not secure")


## Stops the countdown until the person chooses: Try anyway or step back.
func _pause(reason: String) -> void:
	paused = true
	why = reason


func _send() -> void:
	notify_changed()
	flush()
