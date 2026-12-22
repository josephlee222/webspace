class_name AppBackupNudge
extends Node
## The one-time backup nudge: the first time you join a room in a space that
## saves data for you, and your identity has no backup, a notice under the top
## bar offers Back up. Shown once per device: Settings > Identity keeps the
## reminder after that.

## How long the nudge stays, seconds: long enough to read and decide.
const SHOW_S := 8.0

var presence: PresenceSync


func _init(p: PresenceSync) -> void:
	name = "BackupNudge"
	presence = p
	p.space_saves.connect(_on_space_saves)


func _on_space_saves() -> void:
	if WebPage.hosted() or bool(Settings.get_value(UserSettings.BACKUP_NUDGED)):  # a browser's backup is the app
		return
	Settings.set_value(UserSettings.BACKUP_NUDGED, true)
	var store := presence.identity
	if store == null or store.backed_up() != "":
		return
	Notice.post(tr("This space saves your progress. Back up your identity so you can't lose it with this device."),
		tr("Back up"), func() -> void: Router.open(&"identity"), SHOW_S)
