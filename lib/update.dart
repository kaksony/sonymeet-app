// Pemeriksaan & pemasangan pembaruan aplikasi ("Update Firmware").
// Versi terpasang dibaca dari aplikasi itu sendiri (versionName "1.0.N", N = nomor build GitHub Actions).
// Versi terbaru dibaca dari rilis GitHub terakhir (tag "v1.0.N") — sumber yang sama dengan halaman unduh,
// yang menaut langsung ke berkas rilis tersebut. APK diunduh & dipasang LANGSUNG dari dalam aplikasi.
//
// Dua jalur pembaruan:
// 1. APK baru (rilis GitHub, puluhan MB) — wajib bila plugin/izin/folder android/aset berubah.
// 2. Patch Shorebird (ukuran KB) — hanya kode Dart; diunduh diam-diam, berlaku setelah aplikasi dibuka ulang.
//    Hanya bekerja pada APK yang dibuat dengan `shorebird release` (lihat README).
import 'dart:convert';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

const String kReleaseApi = 'https://api.github.com/repos/kaksony/sonymeet-app/releases/latest';

/// APK yang diunduh saat "Update sekarang" (sama dengan tombol unduh utama di halaman unduh: ±38 MB).
const String kApkArm64 = 'https://github.com/kaksony/sonymeet-app/releases/latest/download/SonyMeet-arm64.apk';

/// APK lengkap untuk HP lama (sama dengan "versi lengkap" di halaman unduh).
const String kApkFull = 'https://github.com/kaksony/sonymeet-app/releases/latest/download/SonyMeet.apk';

/// Halaman unduh yang sudah dikenal mahasiswa (cadangan bila pemasangan langsung gagal).
const String kDownloadPage = 'https://dosenmarsono.estate/sonymeet/app/';

/// Jeda setelah rilis terbit sebelum pemberitahuan dimunculkan. Nol: APK diambil langsung dari rilis GitHub.
const Duration kSyncDelay = Duration.zero;

/// "1.0.37" / "v1.0.37" / "1.0.37+37" -> 37. Format lain -> null.
int? buildFromVersion(String v) {
  final m = RegExp(r'^v?\d+\.\d+\.(\d+)(?:\+\d+)?$').firstMatch(v.trim());
  return m == null ? null : int.tryParse(m.group(1)!);
}

class ReleaseInfo {
  const ReleaseInfo({required this.build, required this.name, required this.publishedAt});
  final int build; // N pada tag v1.0.N
  final String name; // mis. "1.0.37"
  final DateTime publishedAt; // UTC
}

/// Ubah balasan GitHub `releases/latest` menjadi [ReleaseInfo]; null bila bentuknya tidak dikenali.
ReleaseInfo? parseRelease(Object? json) {
  if (json is! Map) return null;
  if (json['draft'] == true || json['prerelease'] == true) return null;
  final tag = (json['tag_name'] ?? '').toString().trim();
  final build = buildFromVersion(tag);
  final pub = DateTime.tryParse((json['published_at'] ?? '').toString());
  if (build == null || pub == null) return null;
  return ReleaseInfo(
    build: build,
    name: tag.startsWith('v') ? tag.substring(1) : tag,
    publishedAt: pub.toUtc(),
  );
}

/// Ada pembaruan yang siap diunduh: nomor build lebih baru DAN sudah lewat [syncDelay].
bool updateReady(ReleaseInfo r, int installedBuild, DateTime now, {Duration syncDelay = kSyncDelay}) =>
    r.build > installedBuild && now.toUtc().difference(r.publishedAt) >= syncDelay;

/// Ambil rilis terakhir dari GitHub. null bila gagal (offline, batas permintaan, dll.) — tanpa melempar galat.
Future<ReleaseInfo?> fetchLatestRelease({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(Uri.parse(kReleaseApi), headers: const {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    return parseRelease(jsonDecode(utf8.decode(r.bodyBytes)));
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

Future<String> loadInstalledVersion() async => (await PackageInfo.fromPlatform()).version;

enum InstallStage { idle, downloading, installing, error }

class InstallEvent {
  const InstallEvent(this.stage, {this.percent = 0, this.message = ''});
  final InstallStage stage;
  final int percent; // 0–100 saat mengunduh
  final String message; // pesan galat (Bahasa Indonesia)
}

/// Unduh APK dari [url] lalu buka pemasang Android (memakai plugin ota_update).
Stream<InstallEvent> otaInstall(String url) {
  return OtaUpdate().execute(url, destinationFilename: 'SonyMeet.apk').map((e) {
    switch (e.status) {
      case OtaStatus.DOWNLOADING:
        return InstallEvent(InstallStage.downloading, percent: int.tryParse('${e.value}') ?? 0);
      case OtaStatus.INSTALLING:
        return const InstallEvent(InstallStage.installing);
      case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
        return const InstallEvent(InstallStage.error,
            message: 'Izin pemasangan belum diberikan. Aktifkan "Izinkan dari sumber ini" untuk Sony Meet, lalu coba lagi.');
      case OtaStatus.DOWNLOAD_ERROR:
        return const InstallEvent(InstallStage.error, message: 'Unduhan gagal. Periksa koneksi internet lalu coba lagi.');
      default:
        return const InstallEvent(InstallStage.error, message: 'Pemasangan tidak selesai. Coba lagi.');
    }
  });
}

/// Status patch Shorebird (dipetakan dari `UpdateStatus` agar logika bisa diuji tanpa mesin Shorebird).
enum PatchStatus { upToDate, outdated, restartRequired, unavailable }

/// Sumber patch kode (Shorebird). Dipisah agar bisa diganti saat pengujian.
abstract class PatchSource {
  /// false pada build biasa (`flutter build`/debug) — patch hanya untuk APK hasil `shorebird release`.
  bool get available;
  Future<PatchStatus> check();
  Future<void> download();
  Future<int?> currentPatch();
}

class ShorebirdPatches implements PatchSource {
  late final ShorebirdUpdater _u = ShorebirdUpdater();

  @override
  bool get available => _u.isAvailable;

  @override
  Future<PatchStatus> check() async {
    final s = await _u.checkForUpdate();
    if (s == UpdateStatus.outdated) return PatchStatus.outdated;
    if (s == UpdateStatus.restartRequired) return PatchStatus.restartRequired;
    if (s == UpdateStatus.upToDate) return PatchStatus.upToDate;
    return PatchStatus.unavailable;
  }

  @override
  Future<void> download() => _u.update();

  @override
  Future<int?> currentPatch() async => (await _u.readCurrentPatch())?.number;
}

enum PatchStage { none, downloading, ready, failed }

/// Tutup aplikasi sepenuhnya agar patch yang sudah diunduh dipakai saat dibuka lagi.
/// (Shorebird tidak menyediakan API mulai-ulang; menutup layar saja tidak mengakhiri proses.)
Future<void> closeAppForPatch() async {
  await SystemNavigator.pop();
  exit(0);
}

/// Status pembaruan untuk seluruh aplikasi (tombol Pengaturan, pop-up atas, lembar Pengaturan).
class UpdateController extends ChangeNotifier {
  UpdateController({
    Future<ReleaseInfo?> Function()? fetch,
    Future<String> Function()? version,
    Stream<InstallEvent> Function(String url)? installer,
    DateTime Function()? clock,
    PatchSource? patches,
    Future<void> Function()? restart,
  })  : _fetch = fetch ?? fetchLatestRelease,
        _version = version ?? loadInstalledVersion,
        _installer = installer ?? otaInstall,
        _clock = clock ?? DateTime.now,
        _patches = patches,
        _restart = restart ?? closeAppForPatch;

  /// Satu pengendali bersama; dapat diganti saat pengujian.
  static UpdateController instance = UpdateController(patches: ShorebirdPatches());

  final Future<ReleaseInfo?> Function() _fetch;
  final Future<String> Function() _version;
  final Stream<InstallEvent> Function(String url) _installer;
  final DateTime Function() _clock;
  final PatchSource? _patches;
  final Future<void> Function() _restart;

  /// Nomor patch Shorebird yang sedang berjalan (null = belum ada patch / bukan build Shorebird).
  int? patchNumber;
  PatchStage patchStage = PatchStage.none;
  bool _patchDismissed = false;

  /// Patch sudah diunduh dan menunggu aplikasi dibuka ulang.
  bool get patchReady => patchStage == PatchStage.ready;

  /// Mis. "1.0.40" atau "1.0.40 (patch 3)".
  String get installedLabel => patchNumber == null ? installedName : '$installedName (patch $patchNumber)';

  int installed = 0;
  String installedName = '';
  ReleaseInfo? latest;
  bool checking = false;
  bool failed = false;
  DateTime? _lastCheck;
  bool _dismissed = false; // "Nanti" pada pop-up: berlaku sampai aplikasi dibuka lagi

  InstallStage stage = InstallStage.idle;
  int percent = 0;
  String installError = '';

  /// Ada update firmware yang siap diunduh (menyalakan tanda merah).
  bool get available => latest != null && updateReady(latest!, installed, _clock());

  bool get busy => stage == InstallStage.downloading || stage == InstallStage.installing;

  /// Periksa pembaruan. Tanpa [force], pemeriksaan yang berhasil dilewati bila baru <5 menit lalu.
  Future<void> check({bool force = false}) async {
    if (checking) return;
    final t = _lastCheck;
    if (!force && t != null && _clock().difference(t) < const Duration(minutes: 5)) return;
    checking = true;
    failed = false;
    notifyListeners();
    try {
      installedName = await _version();
      installed = buildFromVersion(installedName) ?? 0;
      final r = await _fetch();
      if (r == null) {
        failed = true;
      } else {
        latest = r;
        _lastCheck = _clock();
      }
    } catch (_) {
      failed = true;
    }
    await _checkPatch();
    checking = false;
    notifyListeners();
  }

  /// Cek & unduh patch Shorebird (KB). Tidak pernah melempar galat.
  Future<void> _checkPatch() async {
    final p = _patches;
    if (p == null || patchStage == PatchStage.downloading || patchStage == PatchStage.ready) return;
    try {
      if (!p.available) return;
      patchNumber = await p.currentPatch();
      final s = await p.check();
      if (s == PatchStatus.restartRequired) {
        patchStage = PatchStage.ready;
      } else if (s == PatchStatus.outdated) {
        patchStage = PatchStage.downloading;
        notifyListeners();
        await p.download();
        patchStage = PatchStage.ready;
      } else {
        patchStage = PatchStage.none;
      }
    } catch (_) {
      patchStage = PatchStage.failed; // dicoba lagi pada pemeriksaan berikutnya
    }
  }

  /// Dipanggil saat pengguna kembali ke aplikasi (mis. dari layar pemasang): bersihkan status pemasangan
  /// yang menggantung, lalu segarkan pemeriksaan versi.
  Future<void> onResume() async {
    if (stage == InstallStage.installing || stage == InstallStage.error) {
      stage = InstallStage.idle;
      notifyListeners();
    }
    await check();
  }

  /// Pop-up atas tampil setiap aplikasi dibuka selama update belum terpasang, kecuali sudah ditekan "Nanti".
  bool shouldAnnounce() => latest != null && available && !_dismissed;

  /// Pop-up "pembaruan kecil siap" — hanya bila tidak ada APK baru (APK baru lebih penting).
  bool shouldAnnouncePatch() => patchReady && !available && !_patchDismissed;

  void snooze() {
    _dismissed = true;
    _patchDismissed = true;
  }

  /// Terapkan patch: aplikasi ditutup; patch berlaku saat Sony Meet dibuka lagi.
  Future<void> applyPatch() => _restart();

  /// Unduh APK terbaru lalu buka pemasang Android — tanpa membuka peramban. [full] = APK lengkap untuk HP lama.
  Future<void> install({bool full = false}) async {
    if (busy) return;
    stage = InstallStage.downloading;
    percent = 0;
    installError = '';
    notifyListeners();
    try {
      await for (final e in _installer(full ? kApkFull : kApkArm64)) {
        stage = e.stage;
        percent = e.percent;
        if (e.stage == InstallStage.error) {
          installError = e.message;
          break;
        }
        notifyListeners();
      }
      if (stage == InstallStage.downloading) {
        stage = InstallStage.error;
        installError = 'Unduhan terhenti. Periksa koneksi internet lalu coba lagi.';
      }
    } catch (_) {
      stage = InstallStage.error;
      installError = 'Tidak bisa memulai pemasangan. Coba lagi, atau gunakan "Unduh versi lengkap".';
    }
    notifyListeners();
  }
}
