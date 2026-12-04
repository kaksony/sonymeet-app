// Uji logika & tampilan "Update Firmware".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonymeet/main.dart';
import 'package:sonymeet/update.dart';

ReleaseInfo _rel(int build, DateTime pub) =>
    ReleaseInfo(build: build, name: '1.0.$build', publishedAt: pub.toUtc());

/// Pengganti Shorebird untuk pengujian.
class _FakePatches implements PatchSource {
  _FakePatches({this.available = true, this.status = PatchStatus.upToDate, this.current, this.fail = false});
  @override
  bool available;
  PatchStatus status;
  int? current;
  bool fail;
  int downloads = 0;

  @override
  Future<PatchStatus> check() async => status;
  @override
  Future<void> download() async {
    downloads++;
    if (fail) throw StateError('unduh gagal');
    status = PatchStatus.restartRequired;
  }

  @override
  Future<int?> currentPatch() async => current;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pub = DateTime.utc(2026, 12, 3, 10);
  final now = pub.add(const Duration(hours: 1));

  group('buildFromVersion', () {
    test('membaca nomor build dari versi/tag', () {
      expect(buildFromVersion('1.0.37'), 37);
      expect(buildFromVersion('v1.0.37'), 37);
      expect(buildFromVersion(' 1.0.37+37 '), 37);
      expect(buildFromVersion('1.0.0'), 0);
    });
    test('format lain ditolak', () {
      expect(buildFromVersion(''), isNull);
      expect(buildFromVersion('abc'), isNull);
      expect(buildFromVersion('1.0'), isNull);
      expect(buildFromVersion('1.0.x'), isNull);
    });
  });

  group('parseRelease', () {
    test('rilis valid', () {
      final r = parseRelease({'tag_name': 'v1.0.12', 'published_at': '2026-12-03T10:00:00Z'});
      expect(r, isNotNull);
      expect(r!.build, 12);
      expect(r.name, '1.0.12');
      expect(r.publishedAt, DateTime.utc(2026, 12, 3, 10));
    });
    test('draft, pra-rilis, tag/tanggal rusak, bukan peta -> null', () {
      expect(parseRelease({'tag_name': 'v1.0.12', 'published_at': '2026-12-03T10:00:00Z', 'draft': true}), isNull);
      expect(parseRelease({'tag_name': 'v1.0.12', 'published_at': '2026-12-03T10:00:00Z', 'prerelease': true}), isNull);
      expect(parseRelease({'tag_name': 'beta', 'published_at': '2026-12-03T10:00:00Z'}), isNull);
      expect(parseRelease({'tag_name': 'v1.0.12', 'published_at': 'kemarin'}), isNull);
      expect(parseRelease('x'), isNull);
      expect(parseRelease(null), isNull);
    });
  });

  group('updateReady', () {
    test('lebih baru -> siap seketika (APK diambil langsung dari rilis GitHub)', () {
      expect(updateReady(_rel(13, pub), 12, pub), isTrue);
    });
    test('jeda opsional dihormati', () {
      const d = Duration(minutes: 12);
      expect(updateReady(_rel(13, pub), 12, pub.add(const Duration(minutes: 11)), syncDelay: d), isFalse);
      expect(updateReady(_rel(13, pub), 12, pub.add(d), syncDelay: d), isTrue);
    });
    test('versi sama atau lebih lama -> tidak ada update', () {
      expect(updateReady(_rel(12, pub), 12, now), isFalse);
      expect(updateReady(_rel(11, pub), 12, now), isFalse);
    });
  });

  group('UpdateController', () {
    test('terpasang lama -> available; terpasang sama -> tidak', () async {
      final lama = UpdateController(fetch: () async => _rel(20, pub), version: () async => '1.0.5', clock: () => now);
      await lama.check();
      expect(lama.available, isTrue);
      expect(lama.installed, 5);
      expect(lama.failed, isFalse);

      final baru = UpdateController(fetch: () async => _rel(20, pub), version: () async => '1.0.20', clock: () => now);
      await baru.check();
      expect(baru.available, isFalse);
    });

    test('versi lama bawaan (1.0.0) tetap dianggap perlu update', () async {
      final c = UpdateController(fetch: () async => _rel(3, pub), version: () async => '1.0.0', clock: () => now);
      await c.check();
      expect(c.available, isTrue);
    });

    test('gagal ambil rilis -> failed, tidak ada tanda merah', () async {
      final c = UpdateController(fetch: () async => null, version: () async => '1.0.5', clock: () => now);
      await c.check();
      expect(c.failed, isTrue);
      expect(c.available, isFalse);
    });

    test('galat tak terduga ditelan (tidak melempar)', () async {
      final c = UpdateController(
          fetch: () async => throw StateError('x'), version: () async => '1.0.5', clock: () => now);
      await c.check();
      expect(c.failed, isTrue);
      expect(c.checking, isFalse);
    });

    test('"Nanti" berlaku sampai aplikasi dibuka lagi (pengendali baru = muncul lagi)', () async {
      UpdateController baru() =>
          UpdateController(fetch: () async => _rel(20, pub), version: () async => '1.0.5', clock: () => now);
      final c = baru();
      await c.check(force: true);
      expect(c.shouldAnnounce(), isTrue);
      c.snooze();
      expect(c.shouldAnnounce(), isFalse);
      final c2 = baru();
      await c2.check(force: true);
      expect(c2.shouldAnnounce(), isTrue);
    });

    test('install: unduh -> pemasang terbuka; memakai APK arm64 bawaan', () async {
      String? url;
      final c = UpdateController(
        installer: (u) {
          url = u;
          return Stream.fromIterable(const [
            InstallEvent(InstallStage.downloading, percent: 10),
            InstallEvent(InstallStage.downloading, percent: 100),
            InstallEvent(InstallStage.installing),
          ]);
        },
      );
      await c.install();
      expect(url, kApkArm64);
      expect(c.stage, InstallStage.installing);
      expect(c.busy, isTrue);
      await c.onResume(); // kembali dari layar pemasang -> status dibersihkan
      expect(c.stage, InstallStage.idle);
    });

    test('install versi lengkap memakai APK lengkap', () async {
      String? url;
      final c = UpdateController(installer: (u) {
        url = u;
        return Stream.fromIterable(const [InstallEvent(InstallStage.installing)]);
      });
      await c.install(full: true);
      expect(url, kApkFull);
    });

    test('install: galat dari pemasang, stream terhenti, atau lemparan -> error dengan pesan', () async {
      final a = UpdateController(
          installer: (_) => Stream.fromIterable(const [InstallEvent(InstallStage.error, message: 'gagal X')]));
      await a.install();
      expect(a.stage, InstallStage.error);
      expect(a.installError, 'gagal X');

      final b = UpdateController(
          installer: (_) => Stream.fromIterable(const [InstallEvent(InstallStage.downloading, percent: 40)]));
      await b.install();
      expect(b.stage, InstallStage.error);
      expect(b.installError, isNotEmpty);

      final c = UpdateController(installer: (_) => throw StateError('x'));
      await c.install();
      expect(c.stage, InstallStage.error);
      expect(c.busy, isFalse);
    });
  });

  group('patch Shorebird', () {
    UpdateController ctl(_FakePatches p, {int release = 5, Future<void> Function()? restart}) => UpdateController(
        fetch: () async => _rel(release, pub),
        version: () async => '1.0.5',
        clock: () => now,
        patches: p,
        restart: restart);

    test('patch baru -> diunduh otomatis, siap diterapkan, diumumkan', () async {
      final p = _FakePatches(status: PatchStatus.outdated, current: 2);
      final c = ctl(p);
      await c.check();
      expect(p.downloads, 1);
      expect(c.patchReady, isTrue);
      expect(c.installedLabel, '1.0.5 (patch 2)');
      expect(c.shouldAnnouncePatch(), isTrue);
      c.snooze();
      expect(c.shouldAnnouncePatch(), isFalse);
    });

    test('patch sudah diunduh sebelumnya (restartRequired) -> siap tanpa unduh lagi', () async {
      final p = _FakePatches(status: PatchStatus.restartRequired);
      final c = ctl(p);
      await c.check();
      expect(p.downloads, 0);
      expect(c.patchReady, isTrue);
      await c.check(force: true); // tidak mengunduh ulang
      expect(p.downloads, 0);
    });

    test('APK baru tersedia -> pop-up APK diutamakan, bukan pop-up patch', () async {
      final c = ctl(_FakePatches(status: PatchStatus.outdated), release: 20);
      await c.check();
      expect(c.patchReady, isTrue);
      expect(c.shouldAnnounce(), isTrue);
      expect(c.shouldAnnouncePatch(), isFalse);
    });

    test('build non-Shorebird, tanpa patch, atau unduhan gagal -> tidak ada pengumuman, tidak melempar', () async {
      final a = ctl(_FakePatches(available: false, status: PatchStatus.outdated));
      await a.check();
      expect(a.patchReady, isFalse);
      expect(a.installedLabel, '1.0.5');

      final b = ctl(_FakePatches());
      await b.check();
      expect(b.patchReady, isFalse);

      final p = _FakePatches(status: PatchStatus.outdated, fail: true);
      final c = ctl(p);
      await c.check();
      expect(c.patchStage, PatchStage.failed);
      expect(c.checking, isFalse);
      p.fail = false;
      await c.check(force: true); // dicoba lagi
      expect(c.patchReady, isTrue);
    });

    test('patch tetap dicek walau rilis GitHub gagal diambil', () async {
      final c = UpdateController(
          fetch: () async => null,
          version: () async => '1.0.5',
          clock: () => now,
          patches: _FakePatches(status: PatchStatus.outdated));
      await c.check();
      expect(c.failed, isTrue);
      expect(c.patchReady, isTrue);
    });

    test('applyPatch memanggil penutup aplikasi', () async {
      var closed = 0;
      final c = ctl(_FakePatches(), restart: () async => closed++);
      await c.applyPatch();
      expect(closed, 1);
    });
  });

  group('tampilan', () {
    UpdateController ada() => UpdateController(
        fetch: () async => _rel(20, pub), version: () async => '1.0.5', clock: () => now, installer: (_) => const Stream.empty());

    testWidgets('pop-up atas muncul saat dibuka, lalu hilang sendiri', (tester) async {
      SharedPreferences.setMockInitialValues({'server_manual': true});
      UpdateController.instance = ada();
      await tester.pumpWidget(const SonyMeetApp());
      await tester.pumpAndSettle();
      expect(find.text('Segera update firmware HP Anda'), findsOneWidget);

      await tester.pump(const Duration(seconds: 16)); // melewati waktu tampil 15 detik
      await tester.pumpAndSettle();
      expect(find.text('Segera update firmware HP Anda'), findsNothing);
    });

    testWidgets('"Nanti" menutup pop-up', (tester) async {
      SharedPreferences.setMockInitialValues({'server_manual': true});
      UpdateController.instance = ada();
      await tester.pumpWidget(const SonyMeetApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nanti'));
      await tester.pumpAndSettle();
      expect(find.text('Segera update firmware HP Anda'), findsNothing);
      await tester.pump(const Duration(seconds: 16)); // lepaskan timer tampil
    });

    testWidgets('tombol Pengaturan bertitik merah + menu Update Firmware', (tester) async {
      SharedPreferences.setMockInitialValues({'server_manual': true});
      UpdateController.instance = ada();
      await tester.pumpWidget(const SonyMeetApp());
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Pengaturan'), findsOneWidget);
      expect(find.byKey(const Key('update-badge')), findsOneWidget);

      await tester.tap(find.byTooltip('Pengaturan'));
      await tester.pumpAndSettle();
      expect(find.text('Update Firmware'), findsOneWidget);
      expect(find.text('Update sekarang'), findsOneWidget);
    });

    testWidgets('tanpa update: tidak ada titik merah maupun pop-up', (tester) async {
      SharedPreferences.setMockInitialValues({'server_manual': true});
      UpdateController.instance = UpdateController(
          fetch: () async => _rel(5, pub), version: () async => '1.0.5', clock: () => now);
      await tester.pumpWidget(const SonyMeetApp());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-badge')), findsNothing);
      expect(find.text('Segera update firmware HP Anda'), findsNothing);
      expect(find.text('Versi 1.0.5'), findsOneWidget); // label versi di halaman Gabung
    });

    testWidgets('patch siap: pop-up "Pembaruan kecil" + tombol Terapkan menutup aplikasi', (tester) async {
      SharedPreferences.setMockInitialValues({'server_manual': true});
      var closed = 0;
      UpdateController.instance = UpdateController(
          fetch: () async => _rel(5, pub),
          version: () async => '1.0.5',
          clock: () => now,
          patches: _FakePatches(status: PatchStatus.outdated),
          restart: () async => closed++);
      await tester.pumpWidget(const SonyMeetApp());
      await tester.pumpAndSettle();
      expect(find.text('Pembaruan kecil sudah siap'), findsOneWidget);
      expect(find.byKey(const Key('update-badge')), findsWidgets);
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();
      expect(closed, 1);
      await tester.pump(const Duration(seconds: 16)); // lepaskan timer tampil
    });
  });
}
