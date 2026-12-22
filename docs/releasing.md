# Releasing

A release is a `v<version>` tag on `main`; `.github/workflows/release.yml` builds and publishes everything from it.

**For:** maintainers who publish a release.

## From a phone (one tap)

1. On github.com or in the GitHub app: **Actions > release > Run workflow**, branch `main`.
2. Tick **Publish** and pick **bump**: `patch` (0.1.2 to 0.1.3, the default), `minor` (0.2.0), `major` (1.0.0), or `none` to release `VERSION` as it is.
3. **Run workflow**. That is all; no version pull request first.

The run then:

- waits for main's checks that are still running, and refuses to release if main's latest checks failed (fix or re-run them, then start again);
- refuses if the new tag already exists;
- reuses the Windows, Android, iOS and web libraries that main's checks built from the same sources, and builds only the ones it can't reuse;
- once every file is built, commits **Release x.y.z** (the new `VERSION`, wsd's `server/internal/version/version_gen.go`, `client/project.godot` and preset version names) to `main`, tags that commit and publishes the release with notes listing the pull requests merged since the last one. When `docs/releases/<version>.md` exists (for example `docs/releases/0.2.0.md`), its text comes first: write one for each minor or major release, in words for people using the app, and merge it before running the release.

If the run fails after the **Release x.y.z** commit reached `main` (it says so in the "Create the release" step), run it again with bump `none`.

## With git

Bump the version locally with `python tools/build.py version --bump patch` (or `--set 0.2.0`), merge that, then `git tag v0.2.0 && git push origin v0.2.0`. The workflow refuses a tag that differs from `VERSION`.

Don't create the release on GitHub's Releases page by hand: the workflow creates it, and fails if it already exists.

## What a release contains

The GitHub release is marked pre-release while the version is 0.x and holds:

| File | What |
| --- | --- |
| `Webspace-<v>-windows-x64.zip` | Windows app (unzip and run `Webspace.exe`) |
| `Webspace-<v>-android.apk` | Android, to install directly |
| `Webspace-<v>-android.aab` | Android App Bundle for Google Play |
| `Webspace-<v>-ios-xcode.zip` | iOS Xcode project; sign and upload to TestFlight from Xcode on a Mac. Added to the release (with its checksum) when a macOS runner is free; it never holds back the rest |
| `wsd-<v>-<os>-<arch>.tar.gz` / `.zip` | Server for Linux, macOS and Windows on amd64 and arm64, with the app for browsers inside and the getting-started and hosting docs |
| `SHA256SUMS` | Checksums of all of the above |

It also pushes the Docker image `ghcr.io/<owner>/wsd:<v>` and `:latest` (amd64 and arm64).

The `web-app` release beside the versions is not one of them: main's checks keep the last built browser app there, for images built straight from the repository ([web.md](web.md)).

To build the same files without publishing, run the workflow by hand with **Publish** left unticked; they appear as run artifacts.

## Versions

- Android `versionCode` is `major * 1000000 + minor * 1000 + patch` (0.1.0 is 1000), so it grows with every release.
- Windows file and product versions are `<v>.0`; iOS `CFBundleShortVersionString` is `<v>` and `CFBundleVersion` the same number as Android's code.
- The app shows its version in Settings > About and puts it in crash reports.
- wsd built with release flags reports the release version; a plain `go build` reports `VERSION` with `-dev` (for example `0.3.1-dev`) through `server/internal/version/version_gen.go`. After changing `VERSION` by hand, run `go generate ./internal/version` in `server/` (`build.py version --set` does it for you); a Go test fails while the two differ.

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

## See also

- [releases/](releases/): the release notes for each version
- [compatibility.md](compatibility.md): the checks a new minor release must pass
- [android-testing.md](android-testing.md): the phone checklist before publishing
