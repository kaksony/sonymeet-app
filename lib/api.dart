// Klien API Sony Meet — memakai api.php yang SAMA dengan versi web (tidak ada server baru).
// Kontrak: POST api.php?a=<aksi>, body JSON, balasan {ok:true,...} atau {ok:false,error:'kode'}.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

const String kDefaultServer = 'https://dosenmarsono.estate/sonymeet/';

/// "Papan penunjuk" di hosting: berisi alamat server Sony Meet yang aktif (VPS).
/// Saat pindah VPS cukup ubah file ini — aplikasi di HP mahasiswa ikut otomatis, tanpa instal ulang.
const String kServerPointer = 'https://dosenmarsono.estate/sonymeet/app/server.json';

/// Baca alamat server dari papan penunjuk. Mengembalikan null bila gagal (pakai alamat terakhir).
Future<String?> fetchServerPointer({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(Uri.parse('$kServerPointer?t=${DateTime.now().millisecondsSinceEpoch}'))
        .timeout(const Duration(seconds: 6));
    if (r.statusCode != 200) return null;
    final d = jsonDecode(utf8.decode(r.bodyBytes));
    if (d is Map && d['server'] is String && (d['server'] as String).startsWith('http')) {
      return normalizeServer(d['server'] as String);
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

class ApiError implements Exception {
  ApiError(this.code, [this.status = 0, this.retry = 0]);
  final String code;
  final int status;
  final int retry; // detik; diisi server pada 'throttled'
  bool get isNetwork => code == 'network' || code == 'bad_response';

  /// Gangguan sesaat (sinyal putus, server sibuk/5xx) — aman dicoba ulang otomatis.
  /// Kesalahan isian (password salah, kode dipakai, dll.) BUKAN gangguan sesaat.
  bool get isTransient => isNetwork || status >= 500 || code == 'rate_limited';
  @override
  String toString() => code;
}

class SmApi {
  SmApi(String base, {http.Client? client})
      : base = normalizeServer(base),
        _c = client ?? http.Client();
  final String base;
  final http.Client _c;

  // Aksi yang aman diulang sekali bila koneksi terputus mendadak (mis. koneksi menganggur ditutup hosting).
  static const _safeRetry = {'poll', 'state', 'lk', 'config', 'hostauth', 'info'};

  Future<Map<String, dynamic>> call(String action, [Map<String, dynamic> body = const {}]) async {
    try {
      return await _once(action, body);
    } on ApiError catch (e) {
      if (_safeRetry.contains(action) && (e.code == 'network' || e.code == 'bad_response')) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return _once(action, body);
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _once(String action, Map<String, dynamic> body) async {
    http.Response r;
    try {
      r = await _c
          .post(Uri.parse('${base}api.php?a=$action'),
              headers: const {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw ApiError('network');
    }
    Map<String, dynamic> j;
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is! Map) throw const FormatException();
      j = Map<String, dynamic>.from(d);
    } catch (_) {
      throw ApiError('bad_response', r.statusCode);
    }
    if (j['ok'] != true) {
      throw ApiError((j['error'] ?? 'error').toString(), r.statusCode, (j['retry'] as num?)?.toInt() ?? 0);
    }
    return j;
  }

  void close() => _c.close();
}

/// Pastikan alamat server berakhiran '/' dan memakai https.
String normalizeServer(String s) {
  var t = s.trim();
  if (t.isEmpty) t = kDefaultServer;
  if (!t.startsWith('http://') && !t.startsWith('https://')) t = 'https://$t';
  if (!t.endsWith('/')) t = '$t/';
  return t;
}

/// Ambil kode rapat dari tautan undangan (…/sonymeet/?m=KODE) atau dari kode yang diketik.
String extractCode(String input) {
  final t = input.trim();
  if (t.isEmpty) return '';
  if (t.contains('://') || t.contains('?')) {
    final uri = Uri.tryParse(t.contains('://') ? t : 'https://x/$t');
    if (uri != null) {
      for (final k in const ['m', 'room', 'r', 'code']) {
        final v = uri.queryParameters[k];
        if (v != null && v.trim().isNotEmpty) return v.trim();
      }
    }
  }
  return t;
}

/// Kode ruang buatan sendiri: 4–30 karakter huruf kecil, angka, atau tanda hubung (aturan api.php).
bool validRoomCode(String c) => RegExp(r'^[a-z0-9-]{4,30}$').hasMatch(c);

/// Apakah dua waktu (milidetik) jatuh di tanggal yang sama menurut WIB (UTC+7).
/// Ruang Sony Meet berlaku sampai pukul 00.00 WIB.
bool sameWibDay(int aMs, int bMs) {
  const off = 7 * 3600 * 1000;
  const day = 24 * 3600 * 1000;
  return (aMs + off) ~/ day == (bMs + off) ~/ day;
}

const _kBulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
const _kHari = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

/// Tanggal & jam jadwal (waktu perangkat), mis. "Sel, 1 Des 2026 · 09.00".
String formatSchedule(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String p(int n) => n.toString().padLeft(2, '0');
  return '${_kHari[d.weekday - 1]}, ${d.day} ${_kBulan[d.month - 1]} ${d.year} · ${p(d.hour)}.${p(d.minute)}';
}

/// Jadwal dihapus otomatis 24 jam setelah waktu mulai yang dijadwalkan.
bool scheduleExpired(int schedMs, int nowMs) => schedMs > 0 && nowMs >= schedMs + 24 * 3600 * 1000;

/// Pesan galat dalam Bahasa Indonesia untuk kode galat api.php.
String errorText(String code) {
  switch (code) {
    case 'network':
      return 'Tidak tersambung ke server. Periksa koneksi internet Anda.';
    case 'bad_response':
      return 'Server sedang sibuk. Coba lagi sebentar.';
    case 'room_not_found':
      return 'Kode rapat tidak ditemukan. Periksa kembali kodenya.';
    case 'room_ended':
      return 'Rapat ini sudah berakhir.';
    case 'wrong_passcode':
      return 'Kode sandi rapat salah.';
    case 'locked':
      return 'Rapat sedang dikunci oleh host.';
    case 'host_absent':
      return 'Host belum memulai rapat. Coba lagi setelah host masuk.';
    case 'full':
      return 'Ruang rapat sudah penuh.';
    case 'name_required':
      return 'Nama wajib diisi.';
    case 'chat_disabled':
      return 'Host menonaktifkan chat.';
    case 'share_not_allowed':
      return 'Host belum mengizinkan peserta berbagi layar.';
    case 'rate_limited':
      return 'Terlalu cepat mengirim pesan. Tunggu sebentar.';
    case 'past_time':
      return 'Pilih tanggal dan jam yang belum lewat.';
    case 'bad_password':
      return 'Password host salah.';
    case 'throttled':
      return 'Terlalu banyak salah password. Tunggu beberapa detik lalu coba lagi.';
    case 'default_password':
      return 'Password host bawaan belum diganti di config.php server.';
    case 'code_taken':
      return 'Kode ruang sudah dipakai. Tambahkan tanggal, mis. kelas-a-301126.';
    case 'code_taken_retry':
      return 'Sinyal sempat putus saat membuat ruang. Ruang dengan kode ini kemungkinan sudah terbuat — '
          'kosongkan kode ruang lalu tekan Buat & Mulai lagi.';
    case 'bad_code':
      return 'Kode ruang harus 4–30 karakter: huruf kecil, angka, atau tanda hubung.';
    case 'max_live_rooms':
      return 'Batas kelas yang berjalan bersamaan sudah tercapai. Tunggu salah satu kelas selesai, atau hubungi admin.';
    case 'forbidden':
      return 'Tindakan ini hanya untuk host.';
    case 'auth':
      return 'Sesi tidak valid. Silakan masuk lagi.';
    case 'lk_not_configured':
      return 'Server video belum dikonfigurasi.';
    default:
      return 'Terjadi kesalahan ($code).';
  }
}

/// Pesan konfirmasi untuk host setelah perintah berhasil dikirim (null = tanpa pesan).
String? hostCtlDoneText(String cmd, {required bool all}) {
  switch (cmd) {
    case 'mute':
      return all ? 'Semua peserta dibisukan.' : 'Peserta dibisukan.';
    case 'camoff':
      return all ? 'Kamera semua peserta dimatikan.' : 'Kamera peserta dimatikan.';
    case 'notice':
      return 'Pengumuman terkirim.';
    default:
      return null;
  }
}

/// Pesan galat untuk ditampilkan; 'throttled' menyebut sisa detik dari server (mis. "Coba lagi dalam 18 detik").
String apiErrorText(ApiError e) {
  if (e.code == 'throttled' && e.retry > 0) {
    return 'Terlalu banyak salah password. Coba lagi dalam ${e.retry} detik.';
  }
  return errorText(e.code);
}
