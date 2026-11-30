// Uji fitur Host: tombol Host di halaman Gabung, halaman Host, dan fungsi bantu.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonymeet/api.dart';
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

  testWidgets('Tombol Host ada di bawah Gabung dan membuka halaman Host', (tester) async {
    SharedPreferences.setMockInitialValues({'server_manual': true});
    await tester.pumpWidget(const SonyMeetApp());
    await tester.pumpAndSettle();
    final gabung = tester.getCenter(find.text('Gabung'));
    final host = tester.getCenter(find.text('Host'));
    expect(host.dy, greaterThan(gabung.dy));

    await tester.ensureVisible(find.text('Host'));
    await tester.tap(find.text('Host'));
    await tester.pumpAndSettle();
    expect(find.text('Host · Sony Meet'), findsOneWidget);
    expect(find.text('Password host'), findsOneWidget);
    expect(find.text('Buat & Mulai'), findsOneWidget);

    // tanpa password: muncul pesan, tidak memanggil server
    await tester.ensureVisible(find.text('Buat & Mulai'));
    await tester.tap(find.text('Buat & Mulai'));
    await tester.pump();
    expect(find.text('Isi password host.'), findsOneWidget);
    expect(find.byType(TextField), findsWidgets);
  });
}
