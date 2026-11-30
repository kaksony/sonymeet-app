// Uji tampilan halaman Gabung. (File ini juga mencegah `flutter create` membuat contoh test bawaan.)
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonymeet/main.dart';

void main() {
  testWidgets('Halaman Gabung tampil dengan kolom kode & nama', (tester) async {
    SharedPreferences.setMockInitialValues({'server_manual': true}); // tanpa akses internet saat uji
    await tester.pumpWidget(const SonyMeetApp());
    await tester.pumpAndSettle();
    expect(find.text('Sony Meet'), findsWidgets);
    expect(find.text('Gabung'), findsOneWidget);
    expect(find.text('Kode rapat atau tautan undangan'), findsOneWidget);
  });
}
