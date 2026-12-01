import 'package:flutter_test/flutter_test.dart';
import 'package:sonymeet/presence.dart';

void main() {
  test('host hilang dihitung berturut-turut, host kembali mereset', () {
    var c = 0;
    for (var i = 0; i < 3; i++) {
      c = nextHostGoneCount(false, status: 'in', amHost: false, count: c);
    }
    expect(c, 3);
    expect(c >= hostGonePolls, isFalse);
    c = nextHostGoneCount(false, status: 'in', amHost: false, count: c);
    expect(c >= hostGonePolls, isTrue);
    expect(nextHostGoneCount(true, status: 'in', amHost: false, count: c), 0);
  });
  test('server lama (null), host, atau belum masuk tidak dihitung', () {
    expect(nextHostGoneCount(null, status: 'in', amHost: false, count: 2), 0);
    expect(nextHostGoneCount(false, status: 'in', amHost: true, count: 2), 0);
    expect(nextHostGoneCount(false, status: 'waiting', amHost: false, count: 2), 0);
    expect(nextHostGoneCount(0, status: 'in', amHost: false, count: 1), 2);
    expect(nextHostGoneCount(1, status: 'in', amHost: false, count: 1), 0);
  });
}
