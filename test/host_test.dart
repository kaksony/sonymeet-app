// Uji fitur Host: tombol Host di halaman Gabung, halaman Host, dan fungsi bantu.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonymeet/api.dart';
import 'package:sonymeet/host_page.dart';
import 'package:sonymeet/main.dart';

void main() {
  test('validRoomCode mengikuti aturan api.php', () {
    expect(validRoomCode('kelas-a-301126'), isTrue);
    expect(validRoomCode('abcd'), isTrue);
    expect(validRoomCode('abc'), isFalse); // terlalu pendek
    expect(validRoomCode('Kelas-A'), isFalse); // huruf besar
    expect(validRoomCode('kelas a'), isFalse); // spasi
    expect(validRoomCode('a' * 31), isFalse); // terlalu panjang
  });

  test('sameWibDay memakai batas 00.00 WIB', () {
    // 2026-11-30 16:59 UTC = 23:59 WIB (30 Nov); 17:00 UTC = 00:00 WIB (1 Des)
    final a = DateTime.utc(2026, 11, 30, 16, 59).millisecondsSinceEpoch;
    final b = DateTime.utc(2026, 11, 30, 17, 0).millisecondsSinceEpoch;
    final c = DateTime.utc(2026, 11, 29, 17, 0).millisecondsSinceEpoch; // 00:00 WIB 30 Nov
    expect(sameWibDay(a, b), isFalse);
    expect(sameWibDay(a, c), isTrue);
  });

  test('pesan galat host berbahasa Indonesia', () {
    expect(errorText('bad_password'), 'Password host salah.');
    expect(errorText('code_taken'), contains('sudah dipakai'));
  });

  test('formatSchedule menampilkan hari, tanggal, bulan, tahun, jam', () {
    final ms = DateTime(2026, 12, 1, 9, 5).millisecondsSinceEpoch;
    expect(formatSchedule(ms), 'Sel, 1 Des 2026 · 09.05');
  });

  test('jadwal dihapus otomatis 24 jam setelah waktunya', () {
    final t = DateTime(2026, 12, 1, 9, 0).millisecondsSinceEpoch;
    const jam = 3600 * 1000;
    expect(scheduleExpired(t, t + 23 * jam), isFalse);
    expect(scheduleExpired(t, t + 24 * jam), isTrue);
    expect(scheduleExpired(0, t + 99 * jam), isFalse); // 0 = bukan jadwal
  });

  testWidgets('Tombol Host ada di bawah Gabung dan meminta password dulu', (tester) async {
    SharedPreferences.setMockInitialValues({'server_manual': true});
    await tester.pumpWidget(const SonyMeetApp());
    await tester.pumpAndSettle();
    final gabung = tester.getCenter(find.text('Gabung'));
    final host = tester.getCenter(find.text('Host'));
    expect(host.dy, greaterThan(gabung.dy));

    await tester.ensureVisible(find.text('Host'));
    await tester.tap(find.text('Host'));
    await tester.pumpAndSettle();
    // Gerbang password muncul; halaman Host belum terbuka.
    expect(find.text('Masuk sebagai Host'), findsOneWidget);
    expect(find.text('Password host'), findsOneWidget);
    expect(find.text('Host · Sony Meet'), findsNothing);

    // tanpa password: muncul pesan, tidak memanggil server
    await tester.tap(find.text('Masuk'));
    await tester.pump();
    expect(find.text('Isi password host.'), findsOneWidget);

    // Batal menutup gerbang tanpa membuka halaman Host.
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.text('Masuk sebagai Host'), findsNothing);
    expect(find.text('Host · Sony Meet'), findsNothing);
  });

  testWidgets('Halaman Host: pilihan Langsung/Jadwalkan dan daftar jadwal', (tester) async {
    final soon = DateTime.now().add(const Duration(hours: 5)).millisecondsSinceEpoch;
    final old = DateTime.now().subtract(const Duration(hours: 30)).millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      'server_manual': true,
      'host_rooms': jsonEncode([
        {'code': 'kelas-a', 'title': 'Kelas A', 'token': 't', 'passcode': '', 'mode': 'class', 'created': soon, 'sched': soon},
        {'code': 'kelas-lama', 'title': 'Kelas Lama', 'token': 't', 'passcode': '', 'mode': 'class', 'created': old, 'sched': old},
      ]),
    });
    await tester.pumpWidget(const MaterialApp(home: HostPage(server: 'https://example.test/', password: 'x')));
    await tester.pumpAndSettle();
    expect(find.text('Langsung'), findsOneWidget);
    expect(find.text('Jadwalkan'), findsOneWidget);
    expect(find.text('Buat & Mulai'), findsOneWidget);
    // jadwal aktif tampil dengan tombol Mulai & Hapus; jadwal > 24 jam lalu hilang otomatis
    expect(find.text('Kelas A'), findsOneWidget);
    expect(find.text('Kelas Lama'), findsNothing);
    expect(find.text('Mulai'), findsOneWidget);
    expect(find.byTooltip('Hapus'), findsOneWidget);

    await tester.tap(find.text('Jadwalkan'));
    await tester.pumpAndSettle();
    expect(find.text('Simpan Jadwal'), findsOneWidget);
    expect(find.byIcon(Icons.calendar_today), findsOneWidget);
    expect(find.byIcon(Icons.access_time), findsOneWidget);
  });
}
