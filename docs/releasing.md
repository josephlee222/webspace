# Releasing

A release is a `v<version>` tag on `main`; `.github/workflows/release.yml` builds and publishes everything from it.

1. Bump `VERSION` (for example `0.2.0`) in a pull request and merge it. The release workflow refuses a tag that differs from `VERSION`.
2. Start the release, either way:
   - **No git needed** (works from a phone browser or the GitHub app): Actions > release > Run workflow, branch `main`, tick **Publish**, Run. The workflow tags `v<VERSION>` on that commit itself and refuses a tag that already exists.
   - **With git**: `git tag v0.2.0 && git push origin v0.2.0`.

   Don't create the release on GitHub's Releases page by hand: the workflow creates it, and fails if it already exists.
3. The workflow builds, then publishes a GitHub release (marked pre-release while the version is 0.x) with:

| File | What |
| --- | --- |
| `Webspace-<v>-windows-x64.zip` | Windows app (unzip and run `Webspace.exe`) |
| `Webspace-<v>-android.apk` | Android, to install directly |
| `Webspace-<v>-android.aab` | Android App Bundle for Google Play |
| `Webspace-<v>-ios-xcode.zip` | iOS Xcode project; sign and upload to TestFlight from Xcode on a Mac. Added to the release (with its checksum) when a macOS runner is free; it never holds back the rest |
| `wsd-<v>-<os>-<arch>.tar.gz` / `.zip` | Server for Linux, macOS and Windows on amd64 and arm64, with the getting-started and hosting docs |
| `SHA256SUMS` | Checksums of all of the above |

It also pushes the Docker image `ghcr.io/<owner>/wsd:<v>` and `:latest` (amd64 and arm64).

To build the same files without publishing, run the workflow by hand with **Publish** left unticked; they appear as run artifacts.

## Versions

- Android `versionCode` is `major * 1000000 + minor * 1000 + patch` (0.1.0 is 1000), so it grows with every release.
- Windows file and product versions are `<v>.0`; iOS `CFBundleShortVersionString` is `<v>` and `CFBundleVersion` the same number as Android's code.
- The app shows its version in Settings > About and puts it in crash reports.

## Signing

| Secret | For |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The release keystore, `base64 -w0 release.keystore` |
| `ANDROID_KEYSTORE_USER` | Key alias |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore and key password |
| `IOS_TEAM_ID` | Apple team for the Xcode project |

Publishing refuses to start without the Android secrets, because phones won't install an unsigned APK. Runs without Publish still build unsigned files for checking (the log says so). Add the secrets on github.com (a phone browser works): Settings > Secrets and variables > Actions > New repository secret. Keep the keystore safe: Play only accepts updates signed with the same key. Create one with:

```
keytool -genkeypair -v -keystore release.keystore -alias webspace -keyalg RSA -keysize 4096 -validity 10000
```

Windows builds are not code-signed yet, so SmartScreen warns on first run. iOS needs an Apple developer account and a Mac for signing and TestFlight.
