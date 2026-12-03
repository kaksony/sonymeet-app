#!/usr/bin/env python3
"""Menyesuaikan folder android/ & ios/ hasil `flutter create` untuk Sony Meet.

Dijalankan otomatis oleh GitHub Actions setelah `flutter create`. Aman dijalankan berulang
(idempoten). Setiap langkah dicek; jika pola tidak ditemukan, skrip berhenti dengan pesan jelas.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MARK = "SONYMEET-PATCHED"
# compileSdk minimal: plugin permission_handler_android terbaru mensyaratkan Android SDK 37.
# Hanya memengaruhi kompilasi; HP yang bisa memasang tetap ditentukan minSdk (24 = Android 7.0).
COMPILE_SDK = 37


def fail(msg: str) -> None:
    print("PATCH GAGAL:", msg)
    sys.exit(1)


def patch_manifest() -> None:
    f = ROOT / "android/app/src/main/AndroidManifest.xml"
    s = f.read_text(encoding="utf-8")
    if MARK in s:
        print("manifest: sudah")
        return
    perms = [
        "android.permission.INTERNET",
        "android.permission.CAMERA",
        "android.permission.RECORD_AUDIO",
        "android.permission.ACCESS_NETWORK_STATE",
        "android.permission.CHANGE_NETWORK_STATE",
        "android.permission.MODIFY_AUDIO_SETTINGS",
        "android.permission.BLUETOOTH_CONNECT",
        "android.permission.WAKE_LOCK",
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "android.permission.POST_NOTIFICATIONS",
        "android.permission.FOREGROUND_SERVICE",
        "android.permission.FOREGROUND_SERVICE_MEDIA_PROJECTION",
        "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
    ]
    block = f"    <!-- {MARK} -->\n"
    block += '    <uses-feature android:name="android.hardware.camera" android:required="false" />\n'
    block += '    <uses-feature android:name="android.hardware.camera.autofocus" android:required="false" />\n'
    for p in perms:
        block += f'    <uses-permission android:name="{p}" />\n'
    block += '    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />\n'
    block += '    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />\n'
    if "<application" not in s:
        fail("tag <application> tidak ditemukan di AndroidManifest.xml")
    s = s.replace("<application", block + "    <application", 1)
    s, n = re.subn(r'android:label="[^"]*"', 'android:label="Sony Meet"', s, count=1)
    if n != 1:
        fail("android:label tidak ditemukan")
    service = (
        "        <service\n"
        '            android:name="de.julianassmann.flutter_background.IsolateHolderService"\n'
        '            android:enabled="true"\n'
        '            android:exported="false"\n'
        '            android:foregroundServiceType="mediaProjection" />\n'
    )
    if "</application>" not in s:
        fail("tag </application> tidak ditemukan")
    s = s.replace("</application>", service + "    </application>", 1)
    f.write_text(s, encoding="utf-8")
    print("manifest: OK")


def patch_gradle() -> None:
    kts = ROOT / "android/app/build.gradle.kts"
    groovy = ROOT / "android/app/build.gradle"
    f = kts if kts.exists() else groovy
    if not f.exists():
        fail("build.gradle(.kts) aplikasi tidak ditemukan")
    s = f.read_text(encoding="utf-8")
    if MARK in s:
        print("gradle: sudah")
        return
    is_kts = f.suffix == ".kts"
    # compileSdk -> minimal COMPILE_SDK (lihat catatan di atas)
    s, n = re.subn(r"compileSdk\s*=\s*flutter\.compileSdkVersion", f"compileSdk = {COMPILE_SDK}", s)
    if n == 0:
        s, n = re.subn(
            r"compileSdkVersion\s+flutter\.compileSdkVersion", f"compileSdkVersion {COMPILE_SDK}", s
        )
    if n == 0:
        m = re.search(r"(compileSdk(?:Version)?\s*=?\s*)(\d+)", s)
        if not m:
            fail("baris compileSdk tidak ditemukan")
        if int(m.group(2)) < COMPILE_SDK:
            s = s[: m.start(2)] + str(COMPILE_SDK) + s[m.end(2):]
    # minSdk 24 (Android 7.0) — syarat WebRTC/LiveKit & layanan berbagi layar
    s, n = re.subn(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", s)
    if n == 0:
        s, n = re.subn(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24", s)
    if n == 0:
        fail("baris minSdk tidak ditemukan")
    if is_kts:
        signing = (
            f"    // {MARK}\n"
            "    signingConfigs {\n"
            '        create("release") {\n'
            '            storeFile = file("../../signing/sonymeet.jks")\n'
            '            storePassword = System.getenv("SM_STORE_PASSWORD") ?: "sonymeet2026"\n'
            '            keyAlias = System.getenv("SM_KEY_ALIAS") ?: "sonymeet"\n'
            '            keyPassword = System.getenv("SM_KEY_PASSWORD") ?: "sonymeet2026"\n'
            "        }\n"
            "    }\n\n"
        )
        rel = (
            'signingConfig = signingConfigs.getByName("release")\n'
            "            isMinifyEnabled = false\n"
            "            isShrinkResources = false"
        )
        s, n = re.subn(r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)', rel, s, count=1)
    else:
        signing = (
            f"    // {MARK}\n"
            "    signingConfigs {\n"
            "        release {\n"
            '            storeFile file("../../signing/sonymeet.jks")\n'
            '            storePassword System.getenv("SM_STORE_PASSWORD") ?: "sonymeet2026"\n'
            '            keyAlias System.getenv("SM_KEY_ALIAS") ?: "sonymeet"\n'
            '            keyPassword System.getenv("SM_KEY_PASSWORD") ?: "sonymeet2026"\n'
            "        }\n"
            "    }\n\n"
        )
        rel = "signingConfig = signingConfigs.release\n            minifyEnabled false\n            shrinkResources false"
        s, n = re.subn(r"signingConfig\s*=?\s*signingConfigs\.debug", rel, s, count=1)
    if n != 1:
        fail("baris signingConfig debug pada buildTypes.release tidak ditemukan")
    idx = s.find("    buildTypes {")
    if idx < 0:
        fail("blok buildTypes tidak ditemukan")
    s = s[:idx] + signing + s[idx:]
    # ota_update (menu Update Firmware) mewajibkan core library desugaring.
    if "isCoreLibraryDesugaringEnabled" not in s and "coreLibraryDesugaringEnabled" not in s:
        if is_kts:
            s, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        isCoreLibraryDesugaringEnabled = true", s, count=1)
            dep = '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")\n}\n'
        else:
            s, n = re.subn(r"compileOptions\s*\{", "compileOptions {\n        coreLibraryDesugaringEnabled true", s, count=1)
            dep = "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.5'\n}\n"
        if n != 1:
            fail("blok compileOptions tidak ditemukan (desugaring)")
        s += dep
    f.write_text(s, encoding="utf-8")
    print(f"gradle ({f.name}): OK")


def patch_ios() -> None:
    f = ROOT / "ios/Runner/Info.plist"
    if not f.exists():
        print("ios: dilewati (folder ios tidak ada)")
        return
    s = f.read_text(encoding="utf-8")
    if MARK not in s:
        add = (
            f"\t<!-- {MARK} -->\n"
            "\t<key>NSCameraUsageDescription</key>\n"
            "\t<string>Sony Meet memakai kamera untuk kelas live.</string>\n"
            "\t<key>NSMicrophoneUsageDescription</key>\n"
            "\t<string>Sony Meet memakai mikrofon untuk berbicara di kelas live.</string>\n"
            "\t<key>UIBackgroundModes</key>\n"
            "\t<array>\n\t\t<string>audio</string>\n\t\t<string>voip</string>\n\t</array>\n"
        )
        i = s.rfind("</dict>")
        if i < 0:
            fail("</dict> tidak ditemukan di Info.plist")
        s = s[:i] + add + s[i:]
        s = re.sub(
            r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", r"\1Sony Meet\2", s, count=1
        )
        f.write_text(s, encoding="utf-8")
        print("ios Info.plist: OK")
    pod = ROOT / "ios/Podfile"
    if pod.exists():
        p = pod.read_text(encoding="utf-8")
        p2 = re.sub(r"^#?\s*platform :ios, '[0-9.]+'", "platform :ios, '13.0'", p, count=1, flags=re.M)
        if p2 != p:
            pod.write_text(p2, encoding="utf-8")
        print("ios Podfile: OK")


if __name__ == "__main__":
    patch_manifest()
    patch_gradle()
    patch_ios()
    print("Semua penyesuaian platform selesai.")
