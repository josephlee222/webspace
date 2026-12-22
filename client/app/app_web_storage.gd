class_name AppWebStorage
extends RefCounted
## What the app does about storage in a browser: keeps it saved (WebStorage),
## or says in the first space that this browser keeps nothing. Settings >
## Identity shows the same warning for as long as it is true.


static func attach(app: Node, runtime: SpaceRuntime) -> void:
	if not OS.has_feature("web"):
		return
	if WebStorage.blocked():
		runtime.loaded.connect(warn.unbind(5), CONNECT_ONE_SHOT)
	else:
		app.add_child(WebStorage.new())


static func warn() -> void:
	Notice.post(warning(), "", Callable(), AppBackupNudge.SHOW_S)


static func warning() -> String:
	return TranslationServer.translate("This browser keeps nothing for this page. When you close the tab, your name, identity and places are gone.")
