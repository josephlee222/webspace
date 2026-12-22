"""App exports, the Android helper library and the emulator smoke test."""

from __future__ import annotations

import argparse
import io
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

from .core import CLIENT, ROOT, need, run
from .spaces import bundle_sample, cmd_assets
from .version import app_version, version_options
from .native import cmd_native
from .app import import_client

# Godot export preset and output file per export target.
EXPORTS = {
    "windows": ("Windows Desktop", "windows-x64", "windows/Webspace.exe"),
    "android": ("Android", "android-arm64", "android/Webspace.apk"),
    # Google Play upload: the same preset as an Android App Bundle.
    "android-aab": ("Android", "android-arm64", "android/Webspace.aab"),
    # x86_64 debug build for the emulator smoke test (and Chromebooks).
    "android-emulator": ("Android Emulator", "android-x86_64", "android-emulator/Webspace.apk"),
    "ios": ("iOS", "ios-arm64", "ios/Webspace.ipa"),
    "web": ("Web", "web", "web/index.html"),
}
# Shader baker: the editor must run the target's renderer on a RenderingDevice
# while exporting. Linux hosts bake Vulkan only (Windows and Android); iOS
# needs Metal, which only a macOS host bakes, so its preset has the baker off.
BAKE_RENDERER = {"windows": "forward_plus", "android": "mobile", "android-aab": "mobile"}
# Preset options changed for one export only (export_presets.cfg is put back
# afterwards). The version comes from VERSION or WEBSPACE_VERSION (a tag).
EXPORT_OVERRIDES = {"android-aab": {"gradle_build/export_format": "1"}}
# Godot reads the release keystore from these (Android release exports).
ANDROID_KEYSTORE_ENV = ("GODOT_ANDROID_KEYSTORE_RELEASE_PATH", "GODOT_ANDROID_KEYSTORE_RELEASE_USER",
                        "GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD")


def preset_overrides(preset: str, options: dict[str, str]) -> str | None:
    """Writes `options` into the [preset.N.options] section of `preset` and
    returns the old file text (None if nothing changed)."""
    path = CLIENT / "export_presets.cfg"
    text = path.read_text()
    lines = text.splitlines(keepends=True)
    section, changed = "", False
    names: dict[str, str] = {}
    for i, line in enumerate(lines):
        if line.startswith("["):
            section = line.strip()[1:-1]
            continue
        if line.startswith("name="):
            names[section] = line.split("=", 1)[1].strip().strip('"')
        key = line.split("=", 1)[0]
        base = section.removesuffix(".options")
        if section.endswith(".options") and names.get(base) == preset and key in options:
            lines[i] = f"{key}={options[key]}\n"
            changed = True
    if not changed:
        return None
    path.write_text("".join(lines))
    return text


# The app's own Java helpers (client/platform/android: IdentityVault). javac
# and a zip make the AAR; Godot's Gradle build dexes it (the export plugin
# lists it in _get_android_libraries). No Gradle project of our own.
ANDROID_JAVA_SRC = CLIENT / "platform" / "android"
ANDROID_AAR = CLIENT / "addons" / "webspace_export" / "android" / "webspace-platform.aar"
ANDROID_JAVA_CLASSES = ("io/github/josephlee222/webspace/platform/IdentityVault",)


def android_jar() -> Path:
    """android.jar to compile against: WEBSPACE_ANDROID_JAR, else the newest
    platform in ANDROID_HOME (or ANDROID_SDK_ROOT)."""
    if os.environ.get("WEBSPACE_ANDROID_JAR"):
        return Path(os.environ["WEBSPACE_ANDROID_JAR"])
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or ""
    jars = sorted(Path(sdk, "platforms").glob("android-*/android.jar"),
                  key=lambda j: [int(n) for n in re.findall(r"\d+", j.parent.name)]) if sdk else []
    if not jars:
        sys.exit("android.jar not found: install an Android platform (sdkmanager \"platforms;android-36\") "
                 "or set WEBSPACE_ANDROID_JAR")
    return jars[-1]


def android_platform_aar() -> Path:
    """Compiles client/platform/android into ANDROID_AAR (classes.jar, the
    library manifest and its keep rules)."""
    javac = shutil.which("javac", path=str(Path(os.environ["JAVA_HOME"], "bin")) if os.environ.get("JAVA_HOME") else None) \
        or shutil.which("javac")
    if not javac:
        sys.exit("javac not found (install a JDK 17+ or set JAVA_HOME)")
    sources = sorted(str(f) for f in (ANDROID_JAVA_SRC / "src").rglob("*.java"))
    with tempfile.TemporaryDirectory() as tmp:
        classes = Path(tmp, "classes")
        run(javac, "--release", "11", "-Xlint:all", "-Werror", "-cp", str(android_jar()), "-d", str(classes), *sources)
        jar = io.BytesIO()
        with zipfile.ZipFile(jar, "w", zipfile.ZIP_DEFLATED) as z:
            for f in sorted(classes.rglob("*.class")):
                z.write(f, f.relative_to(classes).as_posix())
        ANDROID_AAR.parent.mkdir(parents=True, exist_ok=True)
        (ANDROID_AAR.parent / ".gdignore").touch()  # not a Godot resource
        with zipfile.ZipFile(ANDROID_AAR, "w", zipfile.ZIP_DEFLATED) as aar:
            aar.write(ANDROID_JAVA_SRC / "AndroidManifest.xml", "AndroidManifest.xml")
            aar.write(ANDROID_JAVA_SRC / "proguard.txt", "proguard.txt")
            aar.writestr("classes.jar", jar.getvalue())
            aar.writestr("R.txt", "")
    print(f"built {ANDROID_AAR.relative_to(ROOT)}")
    return ANDROID_AAR


def check_android_classes(package: Path) -> None:
    """Fails when the exported APK/AAB lacks the app's Java helpers (the
    Gradle build would otherwise drop them without a word)."""
    with zipfile.ZipFile(package) as z:
        dex = b"".join(z.read(n) for n in z.namelist() if re.fullmatch(r"(base/dex/)?classes\d*\.dex", n))
    missing = [c for c in ANDROID_JAVA_CLASSES if f"L{c};".encode() not in dex]
    if missing:
        sys.exit(f"{package.name} lacks {', '.join(missing)}: is the webspace_export plugin enabled?")


def cmd_export(name: str, release: bool, skip_native: bool) -> None:
    preset, lib, out = EXPORTS[name]
    if not skip_native:
        cmd_native(lib, release)
    cmd_assets()
    bundle_sample(packed=True)
    if preset.startswith("Android"):
        android_platform_aar()
    g = import_client()
    dest = ROOT / "export" / out
    dest.parent.mkdir(parents=True, exist_ok=True)
    mode = "--export-release" if release else "--export-debug"
    options = version_options(app_version()) | EXPORT_OVERRIDES.get(name, {})
    if release and preset == "Android" and not all(os.environ.get(k) for k in ANDROID_KEYSTORE_ENV):
        # Without the release keystore (CI secrets) the build still runs, but
        # unsigned: fine for checking, not for installing or uploading.
        print("note: no release keystore (GODOT_ANDROID_KEYSTORE_RELEASE_*), exporting unsigned")
        options["package/signed"] = "false"
    # Godot exits 0 on some export failures, so check its log too.
    editor = export_editor(name, g)
    old = preset_overrides(preset, options)
    project = CLIENT / "project.godot"
    old_project = project.read_text()
    project.write_text(re.sub(r'(?m)^config/version=.*$', f'config/version="{app_version()}"', old_project))
    try:
        code, log = run_export([*editor, mode, preset, str(dest)])
    finally:
        project.write_text(old_project)
        if old is not None:
            (CLIENT / "export_presets.cfg").write_text(old)
    if code != 0 or "ERROR: Project export for preset" in log or "FAILURE: Build failed" in log:
        sys.exit(f"export of {preset} failed")
    if "--headless" not in editor and "Baking shaders" not in log:
        sys.exit(f"export of {preset}: the shader baker did not run")
    if preset.startswith("Android"):
        check_android_classes(dest)
    print(f"exported {dest}")


# Gradle fetches its libraries from Maven while it exports; the servers now and
# then answer 429 (too many requests) or 5xx.
DOWNLOAD_FAILED = re.compile(r"Could not (?:GET|HEAD) |Received status code (?:429|5\d\d)")
DOWNLOAD_WAITS = (30, 90)  # seconds before each further try


def run_export(cmd: list[str], waits: tuple[int, ...] = DOWNLOAD_WAITS) -> tuple[int, str]:
    """Runs Godot's export and prints its log; tries again when it failed on a
    download, and only then. Returns the last exit code and log."""
    for wait in (*waits, None):
        p = subprocess.run(cmd, capture_output=True, text=True)
        log = p.stdout + p.stderr
        print(log, flush=True)
        if wait is None or not DOWNLOAD_FAILED.search(log) or "BUILD SUCCESSFUL" in log:
            break
        print(f"a download failed, trying again in {wait} s", flush=True)
        time.sleep(wait)
    return p.returncode, log


def export_editor(name: str, g: str) -> list[str]:
    """Godot command line for an export. Headless Godot has no RenderingDevice,
    so it cannot bake shaders: where baking is possible, run on a (virtual)
    display with Vulkan instead. Set WEBSPACE_NO_BAKE=1 to skip baking."""
    renderer = BAKE_RENDERER.get(name)
    if renderer is None or os.environ.get("WEBSPACE_NO_BAKE"):
        return [g, "--headless", "--path", str(CLIENT)]
    cmd = [g, "--path", str(CLIENT), "--rendering-driver", "vulkan", "--rendering-method", renderer]
    if platform.system() == "Linux" and not os.environ.get("DISPLAY"):
        if not shutil.which("xvfb-run") or not list(Path("/usr/share/vulkan/icd.d").glob("*.json")):
            print("note: shaders are not baked (needs xvfb-run and a Vulkan driver, e.g. mesa-vulkan-drivers)")
            return [g, "--headless", "--path", str(CLIENT)]
        cmd = ["xvfb-run", "-a", *cmd]
    return cmd

ANDROID_PACKAGE = "io.github.josephlee222.webspace"
ANDROID_ACTIVITY = "com.godot.game.GodotApp"
# Lines the app prints, and log lines that fail the run.
SMOKE_READY = "webspace: space ready"
SMOKE_FIRST_FRAME = "webspace: first frame"
SMOKE_FATAL = ("GDExtension", "SCRIPT ERROR", "FATAL EXCEPTION", "Can't open dynamic library")  # Vulkan failing is fine: Godot falls back to OpenGL


def launcher_activity(adb: str) -> str:
    """The exported launcher activity (package/class) as the device resolves
    it; Godot's own activity is not exported, so `am start` from the shell
    must go through the launcher entry."""
    out = subprocess.run([adb, "shell", "cmd", "package", "resolve-activity", "--brief",
                          "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER",
                          ANDROID_PACKAGE], capture_output=True, text=True, errors="replace").stdout
    lines = [line.strip() for line in out.splitlines() if "/" in line]
    component = lines[-1] if lines else f"{ANDROID_PACKAGE}/{ANDROID_ACTIVITY}"
    print(f"launcher activity: {component}")
    return component


def cmd_smoke(apk: Path, timeout: int, shot: Path) -> None:
    """Installs the APK on the running emulator or device, opens the bundled
    plaza, waits for it, takes a screenshot and fails on native or script
    errors in logcat."""
    adb = os.environ.get("ADB") or need("adb")
    run(adb, "wait-for-device")
    run(adb, "install", "-r", "-g", apk)
    # A freshly booted emulator is still delivering the install's package
    # broadcasts; an app started before they settle can be torn down during
    # engine setup. Wait for the broadcast queues (Android 12+; older
    # devices ignore it).
    try:
        subprocess.run([adb, "shell", "am", "wait-for-broadcast-idle"], capture_output=True, timeout=120)
    except subprocess.TimeoutExpired:
        print("note: broadcasts still busy after 120 s; starting anyway")
    run(adb, "logcat", "-c")
    run(adb, "shell", "am", "force-stop", ANDROID_PACKAGE)
    # The android-emulator preset opens the plaza through its command_line/
    # extra_args: Android drops command-line extras sent to exported
    # activities, so `am start --esa` can't pass them.
    activity = launcher_activity(adb)
    run(adb, "shell", "am", "start", "-W", "-n", activity)
    deadline = time.monotonic() + timeout
    log = ""
    relaunches = 0
    while time.monotonic() < deadline:
        time.sleep(3)
        alive = subprocess.run([adb, "shell", "pidof", ANDROID_PACKAGE], capture_output=True, text=True).stdout.strip()
        log = subprocess.run([adb, "logcat", "-d", "-v", "brief"], capture_output=True, text=True,
                             errors="replace").stdout
        app = [line for line in log.splitlines() if "godot" in line.lower() or "webspace" in line.lower()]
        bad = [line for line in app if any(f in line for f in SMOKE_FATAL) and "ERROR" in line.upper()]
        if bad or "FATAL EXCEPTION" in log:
            print("\n".join(app[-200:]))
            sys.exit("smoke test: errors in logcat:\n" + "\n".join(bad[:20]))
        if SMOKE_READY in log:
            break
        if not alive:
            # Ended without a crash in the log (a crash fails above): the
            # system closed it. Start it again, at most twice.
            if relaunches == 2:
                print("\n".join(app[-200:]))
                sys.exit("smoke test: the app keeps closing before the plaza opens")
            relaunches += 1
            print(f"note: the app closed before the plaza opened; starting it again ({relaunches}/2)")
            run(adb, "shell", "am", "start", "-W", "-n", activity)
    shot.parent.mkdir(parents=True, exist_ok=True)
    with open(shot, "wb") as f:
        subprocess.run([adb, "exec-out", "screencap", "-p"], stdout=f)
    app = [line for line in log.splitlines() if "godot" in line.lower() or "webspace" in line.lower()]
    print("\n".join(app[-200:]))
    if SMOKE_READY not in log:
        sys.exit(f"smoke test: the plaza did not open within {timeout} s")
    first = [line for line in app if SMOKE_FIRST_FRAME in line]
    print(first[0] if first else "note: no first-frame time in the log")
    print(f"smoke test passed; screenshot {shot}")


def add_commands(sub: argparse._SubParsersAction) -> None:
    p = sub.add_parser("export", help="export the app")
    p.add_argument("target", choices=list(EXPORTS))
    p.add_argument("--release", action="store_true")
    p.add_argument("--skip-native", action="store_true", help="use the library already in client/bin")
    p.set_defaults(run=lambda a: cmd_export(a.target, a.release, a.skip_native))

    p = sub.add_parser("smoke", help="install and run an Android APK on a connected emulator or device")
    p.add_argument("--apk", type=Path, default=ROOT / "export" / "android-emulator" / "Webspace.apk")
    p.add_argument("--timeout", type=int, default=240, help="seconds to wait for the plaza")
    p.add_argument("--shot", type=Path, default=ROOT / "export" / "smoke" / "android.png")
    p.set_defaults(run=lambda a: cmd_smoke(a.apk, a.timeout, a.shot))
