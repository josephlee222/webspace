class_name Tabs
extends Node
## Tabs (plan M6.3): several places open, one live. Only the current tab has
## a space loaded; the others are suspended: room left, scene freed, and
## only their address, title, where the avatar stood and their own
## Back/Forward history kept. Switching back reopens the space from the
## asset cache and puts the avatar where it was.
##
## A tab with no address shows the start page (the new-tab page).

## The tab list or a tab's title changed.
signal changed
## Show the start page (true) or the space (false) for the current tab.
signal start_page_wanted(show: bool)

const MAX_TABS := 12


class Tab:
	extends RefCounted
	var address := ""  # URL of the space, or a scene file when is_file
	var is_file := false
	var title := "New tab"
	var at := Transform3D()  # where the avatar stood
	var history: RefCounted  # NavigationHistory
	## The space's colour (manifest accent, else a steady tint of its
	## host) for the tab's dot (v0.2 M7.21).
	var color := Color(0, 0, 0, 0)
	## The space is being fetched or built (the tab shows a spinner).
	var loading := false


var runtime: SpaceRuntime
var avatar: AvatarController
var tabs: Array[Tab] = []
var current := -1


## Hooks the runtime and avatar and starts with one tab.
func attach(rt: SpaceRuntime, av: AvatarController) -> void:
	runtime = rt
	avatar = av
	rt.loaded.connect(_on_loaded)
	rt.state_changed.connect(_on_state)
	rt.failed.connect(_on_failed)
	var first := _new_tab()
	first.history = rt.history
	tabs.append(first)
	current = 0
	changed.emit()


func count() -> int:
	return tabs.size()


func tab(i: int) -> Tab:
	return tabs[i] if i >= 0 and i < tabs.size() else null


func current_tab() -> Tab:
	return tab(current)


## Opens a new tab after the current one and switches to it. With an
## address it opens that space, else the start page.
func new_tab(address := "") -> void:
	if tabs.size() >= MAX_TABS:
		return
	_suspend_current()
	var t := _new_tab()
	tabs.insert(current + 1, t)
	current += 1
	_resume(t)
	changed.emit()
	if address != "":
		runtime.open(address)


func switch_to(i: int) -> void:
	if i == current or tab(i) == null:
		return
	_suspend_current()
	current = i
	_resume(tabs[i])
	changed.emit()


## Next tab, wrapping (Ctrl+Tab); -1 goes back (Ctrl+Shift+Tab).
func cycle(step := 1) -> void:
	if tabs.size() > 1:
		switch_to(posmod(current + step, tabs.size()))


## Closes tab `i` (default: the current one). The last tab is never closed:
## it goes back to the start page instead.
func close_tab(i := -1) -> void:
	if i < 0:
		i = current
	if tab(i) == null:
		return
	if tabs.size() == 1:
		runtime.close()
		var t := _new_tab()
		t.history = tabs[0].history
		tabs[0] = t
		start_page_wanted.emit(true)
		changed.emit()
		return
	if i != current:
		tabs.remove_at(i)
		if i < current:
			current -= 1
		changed.emit()
		return
	tabs.remove_at(i)
	current = mini(i, tabs.size() - 1)
	runtime.close()
	_resume(tabs[current])
	changed.emit()


## The current tab goes to the start page (Home). Its history stays.
func go_home() -> void:
	var t := current_tab()
	if t == null:
		return
	runtime.close()
	t.address = ""
	t.is_file = false
	t.title = "New tab"
	start_page_wanted.emit(true)
	changed.emit()


func _new_tab() -> Tab:
	var t := Tab.new()
	if ClassDB.class_exists("NavigationHistory"):
		t.history = ClassDB.instantiate("NavigationHistory")
	return t


func _suspend_current() -> void:
	var t := current_tab()
	if t == null:
		return
	if runtime.current_url != "" or runtime.current_file != "":
		t.address = runtime.current_url if runtime.current_url != "" else runtime.current_file
		t.is_file = runtime.current_url == ""
		t.title = String(runtime.current_manifest.get("title", t.title))
		if avatar:
			t.at = avatar.global_transform
	t.history = runtime.history
	runtime.close()


func _resume(t: Tab) -> void:
	runtime.history = t.history
	if t.address == "":
		start_page_wanted.emit(true)
		return
	start_page_wanted.emit(false)
	runtime.restore(t.address, t.at, t.is_file, t.title)


func _on_loaded(url: String, manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	var t := current_tab()
	if t == null:
		return
	t.address = url if url != "" else runtime.current_file
	t.is_file = url == ""
	t.title = String(manifest.get("title", "")) if manifest.get("title", "") != "" else Places.host_of(t.address)
	t.color = space_color(t.address, manifest)
	changed.emit()


## A space's colour: its manifest accent, else a steady tint of its host.
static func space_color(address: String, manifest: Dictionary) -> Color:
	var hex := String(manifest.get("accent", ""))
	return Color.html(hex) if Color.html_is_valid(hex) else Places.tint(address)


## The error page shows the address that failed: the tab names its host
## (as a browser does), or the problem when there is no host, and keeps
## the address so switching back tries it again.
func _on_failed(kind: String, _message: String, url: String) -> void:
	var t := current_tab()
	if t == null or url == "":
		return
	t.address = url
	t.is_file = not url.contains("://")
	if kind == "bad_address":
		t.title = tr(String(ErrorCatalog.describe(kind, url).title))  # no host to name
	else:
		t.title = ErrorCatalog.host_of(url) if not t.is_file else url.get_file()
	t.color = Color(0, 0, 0, 0)
	changed.emit()


func _on_state(state: SpaceRuntime.State) -> void:
	var t := current_tab()
	var busy := state in [SpaceRuntime.State.RESOLVING, SpaceRuntime.State.DOWNLOADING, SpaceRuntime.State.LOADING]
	if t and t.loading != busy:
		t.loading = busy
		changed.emit()
