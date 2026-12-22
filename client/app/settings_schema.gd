class_name SettingsSchema
extends RefCounted
## Every setting in one table. Each entry gives the key (UserSettings), its
## default, the Settings section and the row that shows it, so a setting is one
## entry here plus one `Settings.on(self, key, ...)` line in the code that uses
## it. UserSettings.DEFAULTS comes from here, and the Settings screen draws its
## sections from it.
##
## Entry fields:
## - key, default: the stored value (UserSettings.get_value/set_value).
## - section: a SECTIONS title; kind: how the row looks (Kind).
## - group: a titled group of rows within the section; rows
##   of one group sit together, "" or none for an untitled group.
## - label, help, name (the row's node name; tests and UiAudit find it).
## - CHOICE: values and labels, or options = &"avatars" (the model lists them).
## - SLIDER: min, max, step, format ("times", "percent", "volume", "seconds"),
##   value_width (dp), save_on_release (resizing the UI under a dragging
##   finger would move the slider).
## - TEXT: placeholder, max_length, keyboard ("url"), fallback_to_default
##   (an empty field puts the default back), shown_by (a toggle's key).
## - only: "touch" or "desktop" to show the row on those devices only; "app" for
##   what a browser does itself (WebPage.hosted()).
## - live = false: read where it is used (no Settings.on handler needed).
## - CUSTOM: custom = a builder the screen has (key remapping, storage...).

enum Kind { TOGGLE, CHOICE, SLIDER, TEXT, CUSTOM, STORED }

## The sections in order.
const SECTIONS := [
	{title = "You", icon = &"user"},
	{title = "Display", icon = &"monitor"},
	{title = "Controls", icon = &"gamepad-2"},
	{title = "Sound", icon = &"volume-2"},
	{title = "When the app opens", icon = &"app-window"},
	{title = "Identity", icon = &"key-round"},
	{title = "Storage", icon = &"hard-drive"},
	{title = "About", icon = &"info"},
]

const ENTRIES := [
	# You
	{key = UserSettings.DISPLAY_NAME, default = "Guest", section = "You", group = "Profile", kind = Kind.TEXT, name = "DisplayName",
		label = "Display name", help = "Others in a space see this name.", max_length = 32, fallback_to_default = true},
	{key = UserSettings.AVATAR, default = "ada", section = "You", group = "Profile", kind = Kind.CHOICE, label = "Avatar", options = &"avatars"},
	# Others' own avatars, shared through each space's server.
	{key = UserSettings.SHOW_CUSTOM_AVATARS, default = "everyone", section = "You", group = "Other people", kind = Kind.CHOICE,
		name = "ShowCustomAvatars", label = "Show custom avatars", values = ["everyone", "chatted", "nobody"],
		labels = ["Everyone", "People who chatted", "No one"],
		help = "The 12 nearest people within 25 m wear their own. Everyone else wears a built-in avatar."},
	# Display
	{key = UserSettings.THEME, default = "dark", section = "Display", group = "Appearance", kind = Kind.CHOICE, label = "Theme",
		values = UiTokens.SCHEME_IDS, labels = UiTokens.SCHEME_LABELS},
	# Follows the OS text size until changed here (UserSettings.ui_scale).
	{key = UserSettings.UI_SCALE, default = 1.0, section = "Display", group = "Appearance", kind = Kind.SLIDER, label = "UI size",
		min = 0.8, max = 1.5, step = 0.05, format = "times", save_on_release = true},
	{key = UserSettings.SPACE_COLORS, default = true, section = "Display", group = "Appearance", kind = Kind.TOGGLE, label = "Space colours",
		help = "A space may tint buttons and links with its own colour."},
	{key = UserSettings.REDUCE_MOTION, default = "", section = "Display", group = "Appearance", kind = Kind.CHOICE, label = "Reduce motion",
		values = ["", "on", "off"], labels = ["System", "On", "Off"]},
	# Lines over the world; the chat button still counts every message.
	{key = UserSettings.CHAT_OVERLAY, default = "all", section = "Display", group = "Chat", kind = Kind.CHOICE, name = "ChatOverlay",
		label = "Chat over the world", values = ["all", "mentions", "off"], labels = ["All", "Mentions", "Off"]},
	{key = UserSettings.NPC_CHAT, default = true, section = "Display", group = "Chat", kind = Kind.TOGGLE, name = "NpcChat",
		label = "NPC lines in chat", help = "What characters in a space say shows in the chat too, not only over their heads."},
	{key = UserSettings.GRAPHICS, default = "auto", section = "Display", group = "Performance", kind = Kind.CHOICE, label = "Graphics quality",
		values = ["auto", "low", "medium", "high"], labels = ["Auto", "Low", "Medium", "High"]},
	{key = UserSettings.RENDER_SCALE, default = 1.0, section = "Display", group = "Performance", kind = Kind.SLIDER, label = "Render scale",
		min = 0.5, max = 1.0, step = 0.05, format = "percent"},
	{key = UserSettings.FRAME_RATE, default = "auto", section = "Display", group = "Performance", kind = Kind.CHOICE, label = "Frame rate",
		values = ["auto", "30", "60", "max"], labels = ["Auto", "30", "60", "Max"]},
	{key = UserSettings.ANIMATED_SKY, default = true, section = "Display", group = "Performance", kind = Kind.TOGGLE, label = "Animated sky",
		help = "Clouds drift across the sky (not on Low quality)"},
	{key = UserSettings.SHOW_FPS, default = false, section = "Display", group = "Performance", kind = Kind.TOGGLE, label = "Show frame rate"},
	# Controls
	{key = UserSettings.LOOK_SPEED, default = 1.0, section = "Controls", group = "Looking", kind = Kind.SLIDER, label = "Look speed",
		min = 0.25, max = 2.0, step = 0.05, format = "times"},
	{key = UserSettings.INVERT_LOOK, default = false, section = "Controls", group = "Looking", kind = Kind.TOGGLE, label = "Invert look",
		help = "Drag or push up to look down"},
	{key = UserSettings.CAMERA_FOLLOWS, default = true, section = "Controls", group = "Looking", kind = Kind.TOGGLE, name = "CameraFollows",
		label = "Camera follows", help = "The camera swings behind you while you walk with the touch stick or a gamepad"},
	{key = UserSettings.CLICK_TO_LOOK, default = true, section = "Controls", group = "Looking", kind = Kind.TOGGLE, only = "desktop",
		label = "Click to look", help = "Click the space to steer with the mouse. Esc gives the pointer back."},
	{key = UserSettings.PORTAL_DELAY, default = 1.0, section = "Controls", group = "Portals and feedback", kind = Kind.SLIDER, label = "Portal countdown",
		min = 0.0, max = 3.0, step = 0.5, format = "seconds", value_width = 64},
	{key = UserSettings.HAPTICS, default = true, section = "Controls", group = "Portals and feedback", kind = Kind.TOGGLE, name = "Haptics", only = "touch",
		label = "Vibration", help = "Light ticks on presses, portals and when someone says your name"},
	{section = "Controls", group = "Keys", kind = Kind.CUSTOM, custom = &"remap"},
	# Sound: Sfx buses. Interface sounds are off by default.
	{key = UserSettings.SOUND_MASTER, default = 1.0, section = "Sound", group = "Volume", kind = Kind.SLIDER, name = "SoundMaster",
		label = "All sounds", min = 0.0, max = 1.0, step = 0.05, format = "volume"},
	{key = UserSettings.SOUND_SPACE, default = 1.0, section = "Sound", group = "Volume", kind = Kind.SLIDER, name = "SoundSpace",
		label = "Space sounds", help = "Sounds a space plays: doors, music, game moments.", min = 0.0, max = 1.0, step = 0.05,
		format = "volume"},
	{key = UserSettings.SOUND_INTERFACE, default = 0.0, section = "Sound", group = "Volume", kind = Kind.SLIDER, name = "SoundInterface",
		label = "Interface sounds", help = "Soft clicks when you tap, open and close.", min = 0.0, max = 1.0, step = 0.05,
		format = "volume"},
	{key = UserSettings.MUTE_IN_BACKGROUND, default = true, section = "Sound", kind = Kind.TOGGLE, name = "MuteInBackground",
		label = "Mute in the background", help = "Silent while you use another app or window."},
	# When the app opens
	{key = UserSettings.OPEN_AT_LAUNCH, default = "start", section = "When the app opens", kind = Kind.CHOICE, live = false, only = "app",
		label = "Show", values = ["start", "last"], labels = ["Start page", "Last space"]},
	{key = UserSettings.LAST_SPACE, default = "", kind = Kind.STORED, live = false},
	{key = UserSettings.WELCOMED, default = false, kind = Kind.STORED, live = false},
	{key = UserSettings.BACKUP_NUDGED, default = false, kind = Kind.STORED, live = false},
	# Identity
	# Identity: the card, the Privacy toggle, then the servers and blocked
	# people (IdentityCard.lists), as the device session 2 mockups have it.
	{section = "Identity", kind = Kind.CUSTOM, custom = &"identities"},
	{key = UserSettings.SEPARATE_IDENTITY, default = true, section = "Identity", group = "Privacy", kind = Kind.TOGGLE, only = "app",
		label = "Separate identity for each server",
		help = "Servers can't tell that you are the same person. Off: one identity everywhere."},
	{section = "Identity", kind = Kind.CUSTOM, custom = &"identity_lists"},
	# Storage
	{section = "Storage", group = "Downloads", kind = Kind.CUSTOM, custom = &"cache"},
	{key = UserSettings.ASK_LARGE_DOWNLOADS, default = true, section = "Storage", group = "Downloads", kind = Kind.TOGGLE, live = false,
		name = "AskLargeDownloads", label = "Ask before large downloads",
		help = "On mobile data, spaces over 20 MB show their size first"},
	{section = "Storage", group = "History", only = "app", kind = Kind.CUSTOM, custom = &"history"},
	# About
	{section = "About", group = "App", kind = Kind.CUSTOM, custom = &"version"},
	{key = UserSettings.DEV_TOOLS, default = false, section = "About", group = "App", kind = Kind.TOGGLE, label = "Developer tools",
		help = "F3 or a three-finger tap cycles the debug panel: network, space and tools tabs."},
	# Crash reports (CrashReporter) stay on this device unless the person
	# names a server of their own to send them to.
	{key = UserSettings.CRASH_REPORTS, default = false, section = "About", group = "Crash reports", kind = Kind.TOGGLE, name = "CrashReports",
		label = "Send crash reports", help = "Off: reports are only kept on this device."},
	{key = UserSettings.CRASH_SERVER, default = "", section = "About", group = "Crash reports", kind = Kind.TEXT, name = "CrashServer",
		label = "Report server", placeholder = "your-server.example", keyboard = "url", shown_by = UserSettings.CRASH_REPORTS,
		help = "A wsd server with crash reports turned on. Reports hold the app version, device model and the end of the app's log."},
	{section = "About", group = "Open source", kind = Kind.CUSTOM, custom = &"licences"},
	{section = "About", group = "Open source", kind = Kind.CUSTOM, custom = &"gallery"},
]


## Key -> default, for every stored setting.
static func defaults() -> Dictionary:
	var out := {}
	for e: Dictionary in ENTRIES:
		if e.has("key"):
			out[e.key] = e.default
	return out


## The entry for `key`, or {}.
static func entry(key: String) -> Dictionary:
	for e: Dictionary in ENTRIES:
		if e.get("key", "") == key:
			return e
	return {}


## The sections that have something to show here.
static func section_titles() -> Array:
	var out := []
	for s: Dictionary in SECTIONS:
		if ENTRIES.any(func(e: Dictionary) -> bool:
			return e.get("section", "") == s.title and (e.get("only", "") != "app" or not WebPage.hosted())):
			out.append(s.title)
	return out


## The rows of `section` in order, for a device with or without touch and
## a desktop.
static func rows(section: String, touch: bool, desktop: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Dictionary in ENTRIES:
		if e.get("section", "") != section:
			continue
		match e.get("only", ""):
			"touch":
				if not touch:
					continue
			"desktop":
				if not desktop:
					continue
			"app":
				if WebPage.hosted():
					continue
		out.append(e)
	return out


## Keys whose value the app applies live (each needs a Settings.on handler).
static func live_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for e: Dictionary in ENTRIES:
		if e.has("key") and e.get("live", true):
			out.append(e.key)
	return out
