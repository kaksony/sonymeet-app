import 'package:flutter_test/flutter_test.dart';
import 'package:sonymeet/api.dart';

void main() {
  group('extractCode', () {
    test('kode biasa', () => expect(extractCode('  kelas-ritel1 '), 'kelas-ritel1'));
    test('tautan undangan web (?m=)', () {
      expect(extractCode('https://dosenmarsono.estate/sonymeet/?m=abc123'), 'abc123');
    });
    test('tautan dengan parameter lain', () {
      expect(extractCode('https://dosenmarsono.estate/sonymeet/index.html?x=1&m=rapat-01'), 'rapat-01');
    });
    test('kosong', () => expect(extractCode('   '), ''));
  });

  group('normalizeServer', () {
    test('tanpa skema & garis miring', () {
      expect(normalizeServer('dosenmarsono.estate/sonymeet'), 'https://dosenmarsono.estate/sonymeet/');
    });
    test('kosong → bawaan', () => expect(normalizeServer(''), kDefaultServer));
  });

  test('pesan galat dikenal & tidak dikenal', () {
    expect(errorText('host_absent'), contains('Host belum'));
    expect(errorText('xyz'), contains('xyz'));
  });
}
