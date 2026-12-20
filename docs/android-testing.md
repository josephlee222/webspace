# Android testing

CI covers what an emulator can cover; GPU drivers differ by vendor, so a short checklist runs on real phones before each release.

**For:** contributors, and whoever checks a build before a release.

## In CI

- **Emulator smoke test** (`Android emulator smoke test` job in `client.yml`): builds an x86_64 debug library (`build.py native -t android-x86_64`), exports the `Android Emulator` preset, starts an API 34 emulator with KVM, and runs `python tools/build.py smoke`. That installs the APK, starts it through its launcher entry; the `Android Emulator` preset bakes `-- --space=res://spaces/sample/scene.glb` (the bundled sample) (user arguments follow `--`) into the APK (`command_line/extra_args`), because Android drops command-line extras sent to an exported activity. It waits for `webspace: space ready` in logcat, saves a screenshot (artifact `android-smoke-screenshot`) and fails on GDExtension or script errors. The emulator renders with SwiftShader (software Vulkan), so it catches script, GDExtension and loading errors, not driver bugs.
- **16 KB pages**: every Android library build checks that its LOAD segments are aligned to at least 16 KB (`check_page_alignment` in `build.py`), which Google Play needs for apps targeting Android 15+.
- **Cold start**: the app logs `webspace: first frame N ms` (process start to first frame, `Platform.uptime_ms()`); the smoke test prints it and the debug menu's Performance tab shows it. Android vitals flag cold starts over 5 s.

Run the smoke test against your own phone: connect it with USB debugging on, `python tools/build.py export android-emulator` (x86_64, for emulators and Chromebooks) or `export android` (arm64), then `python tools/build.py smoke --apk export/android/Webspace.apk`.

## ABIs

Release builds ship arm64-v8a only (phones). The `Android Emulator` preset is x86_64, debug only, for emulators and Chromebooks; whether releases add x86_64 is decided at release time. 32-bit ARM stays off. Minimum SDK is 29 (Android 10), as the native library; target SDK 36.

## Device matrix

One phone per GPU vendor, because drivers differ most between vendors:

| GPU | Phone | Why |
| --- | --- | --- |
| Adreno | Pixel 4a 5G | The performance target |
| Mali | A Samsung A-series or a MediaTek phone | Most common outside flagships |
| PowerVR | A low-cost MediaTek Helio phone | Oldest drivers in the matrix |
| Xclipse | Samsung S22 or later | AMD RDNA in phones |

Also run one phone once with the OpenGL fallback forced (`--rendering-driver opengl3` in the launch arguments), because the shader baker covers Vulkan only.

Firebase Test Lab game-loop runs could add real devices to CI, but they cost money above the free quota and send builds to Google; not set up (Joseph prefers self-hosted services).

## Checklist (each phone)

| # | Check | Pass when |
| --- | --- | --- |
| 1 | Cold start to the start page | Under 5 s; Performance tab shows the start-up time |
| 2 | Open the plaza, walk for a minute with Show frame rate on | 60 fps, render scale stays at or above the tier floor |
| 3 | City walk (city.cat2.link/city) | Chunks stream without hitches over 100 ms |
| 4 | Chat with the keyboard up, held sideways | The sheet stays on screen; the keyboard does not open full screen over it |
| 5 | Walk while swiping from the left edge | The stick moves; no accidental Back. Back in a space without history asks again |
| 6 | Enter a portal, then Back | Returns to where you left |
| 7 | Home button for 1 minute in a room, then return | The other phone saw you leave; you rejoin with the reconnecting banner |
| 8 | Tap the same webspace:// link twice with another space in between | Opens both times |
| 9 | Split screen with another app | HUD margins are right in both halves |
| 10 | Fold and unfold mid-space; Android 16 desktop windowing on a tablet | Layout follows; no clipped controls |
| 11 | 10 minutes in the plaza | Heat stays FAIR or better, or the cap drops to 30 and recovers |
| 12 | On the start page, Back | The app goes to the background (not a cold start next time) |

Android 15 and 16 (target SDK 36) force edge-to-edge and turn on predictive Back: on one such phone, confirm that Back still closes sheets first (`NOTIFICATION_WM_GO_BACK_REQUEST`) and insets are right with the keyboard up (review C4). Fix only what fails.

## See also

- [releasing.md](releasing.md): publishing a release after these checks
- [performance.md](performance.md): the frame-rate and memory measures the checklist relies on
- [ui-screens.md](ui-screens.md): the phone layout, Back and safe-area rules being checked
