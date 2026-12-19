@tool
extends EditorExportPlugin
## Android: an intent filter on Godot's activity so webspace:// links open
## the app (build plan M3.6). Godot only merges manifest additions in Gradle
## builds, which is why the Android preset uses gradle_build/use_gradle_build.
## iOS needs no plugin: CFBundleURLTypes is in the preset's
## application/additional_plist_content.
##
## It also adds the app's own Java helpers (client/platform/android, e.g.
## IdentityVault for the Android Keystore), which `tools/build.py export`
## compiles into android/webspace-platform.aar before exporting.

const SCHEME := "webspace"
## Relative to res://addons/, as _get_android_libraries wants.
const PLATFORM_AAR := "webspace_export/android/webspace-platform.aar"


func _get_name() -> String:
	return "WebspaceExport"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return """
		<intent-filter>
			<action android:name="android.intent.action.VIEW" />
			<category android:name="android.intent.category.DEFAULT" />
			<category android:name="android.intent.category.BROWSABLE" />
			<data android:scheme="%s" />
		</intent-filter>
""" % SCHEME


func _get_android_libraries(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
	if not FileAccess.file_exists("res://addons/" + PLATFORM_AAR):
		push_warning("WebspaceExport: %s is missing; export through tools/build.py (the identity stays unwrapped)" % PLATFORM_AAR)
		return PackedStringArray()
	return PackedStringArray([PLATFORM_AAR])
