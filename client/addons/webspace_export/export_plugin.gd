@tool
extends EditorExportPlugin
## Android: an intent filter on Godot's activity so webspace:// links open
## the app (build plan M3.6). Godot only merges manifest additions in Gradle
## builds, which is why the Android preset uses gradle_build/use_gradle_build.
## iOS needs no plugin: CFBundleURLTypes is in the preset's
## application/additional_plist_content.

const SCHEME := "webspace"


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
