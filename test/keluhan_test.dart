// Uji perbaikan keluhan mahasiswa 1 Des 2026:
//  - pembuatan ruang tidak gagal karena sinyal putus sesaat (percobaan ulang otomatis)
//  - kesalahan isian (password salah) langsung dilaporkan, tidak diulang diam-diam
//  - pesan konfirmasi host saat membisukan / mematikan kamera
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sonymeet/api.dart';
import 'package:sonymeet/host_page.dart';

http.Response _json(Map<String, dynamic> m, [int status = 200]) =>
    http.Response(jsonEncode(m), status, headers: {'content-type': 'application/json'});

void main() {
  Duration noDelay(int _) => Duration.zero;

  test('isTransient: gangguan sesaat vs kesalahan isian', () {
    expect(ApiError('network').isTransient, isTrue);
    expect(ApiError('bad_response', 502).isTransient, isTrue);
    expect(ApiError('error', 503).isTransient, isTrue);
    expect(ApiError('rate_limited', 429).isTransient, isTrue);
    expect(ApiError('bad_password', 403).isTransient, isFalse);
    expect(ApiError('code_taken', 409).isTransient, isFalse);
    expect(ApiError('throttled', 429).isTransient, isFalse);
  });

  test('buat ruang: server sibuk 2x lalu berhasil → tetap berhasil', () async {
    var n = 0;
    final api = SmApi('https://x.test/', client: MockClient((req) async {
      n++;
      expect(req.url.queryParameters['a'], 'create');
      if (n < 3) return http.Response('<html>503</html>', 503);
      return _json({'ok': true, 'code': '1234567890', 'hostToken': 'tok'});
    }));
    final r = await createRoomWithRetry(api, {'code': ''}, delay: noDelay);
    expect(r['code'], '1234567890');
    expect(n, 3);
  });

  test('buat ruang: password salah → langsung gagal, tidak diulang', () async {
    var n = 0;
    final api = SmApi('https://x.test/', client: MockClient((req) async {
      n++;
      return _json({'ok': false, 'error': 'bad_password'}, 403);
    }));
    await expectLater(
      createRoomWithRetry(api, {'code': ''}, delay: noDelay),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'bad_password')),
    );
    expect(n, 1);
  });

  test('buat ruang: gagal terus → berhenti setelah 3 percobaan', () async {
    var n = 0;
    final api = SmApi('https://x.test/', client: MockClient((req) async {
      n++;
      return http.Response('busy', 500);
    }));
    await expectLater(createRoomWithRetry(api, {'code': ''}, delay: noDelay), throwsA(isA<ApiError>()));
    expect(n, 3);
  });

  test('buat ruang: kode sendiri "sudah dipakai" setelah sinyal putus → pesan khusus', () async {
    var n = 0;
    final api = SmApi('https://x.test/', client: MockClient((req) async {
      n++;
      if (n == 1) return http.Response('gateway', 504);
      return _json({'ok': false, 'error': 'code_taken'}, 409);
    }));
    await expectLater(
      createRoomWithRetry(api, {'code': 'kelas-a-011226'}, delay: noDelay),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'code_taken_retry')),
    );
    expect(errorText('code_taken_retry'), contains('kosongkan kode ruang'));
  });

  test('kode sendiri sudah dipakai pada percobaan pertama → pesan biasa', () async {
    final api = SmApi('https://x.test/', client: MockClient((req) async {
      return _json({'ok': false, 'error': 'code_taken'}, 409);
    }));
    await expectLater(
      createRoomWithRetry(api, {'code': 'kelas-a'}, delay: noDelay),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'code_taken')),
    );
  });

  test('pesan konfirmasi host', () {
    expect(hostCtlDoneText('mute', all: true), 'Semua peserta dibisukan.');
    expect(hostCtlDoneText('mute', all: false), 'Peserta dibisukan.');
    expect(hostCtlDoneText('camoff', all: true), 'Kamera semua peserta dimatikan.');
    expect(hostCtlDoneText('admit', all: true), isNull);
  });

  test('pesan throttled menyebut sisa detik dari server, bukan menit', () {
    expect(errorText('throttled'), isNot(contains('menit')));
    expect(apiErrorText(ApiError('throttled', 429, 18)), contains('18 detik'));
    expect(apiErrorText(ApiError('throttled', 429)), isNot(contains('menit')));
    expect(apiErrorText(ApiError('bad_password', 403)), 'Password host salah.');
  });

  test('balasan throttled dari server terbaca lengkap dengan sisa detiknya', () async {
    final api = SmApi('https://x.test/', client: MockClient((req) async => _json({'ok': false, 'error': 'throttled', 'retry': 12}, 429)));
    await expectLater(api.call('hostauth', {'password': 'x'}),
        throwsA(isA<ApiError>().having((e) => e.retry, 'retry', 12).having((e) => e.isTransient, 'transient', isFalse)));
  });
}
