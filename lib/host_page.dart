// Halaman Host Sony Meet (aplikasi).
// Memakai api.php yang SAMA dengan versi web:
//   hostauth {password}                       -> cek password host
//   create   {password,title,mode,passcode,waiting,code,scheduled} -> {code, hostToken}
//   join     {room,name,passcode,hostToken,password}               -> masuk sebagai host
// Alur: tombol Host -> minta password (gerbang) -> halaman Host dengan pilihan
//   "Langsung" (buat & mulai sekarang) atau "Jadwalkan" (tanggal + jam, tersimpan di daftar
//   jadwal dengan tombol Mulai dan Hapus; dihapus otomatis 24 jam setelah waktunya).
// Password host TIDAK disimpan di HP (hanya di memori selama halaman Host terbuka).
// Kunci host (hostToken) ruang yang dibuat dari HP ini disimpan lokal, sama seperti versi web.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'meeting_page.dart';

const _blue = Color(0xFF0B5CFF);
const _kRooms = 'host_rooms';

/// Gerbang password host. Mengembalikan password bila benar, atau null bila dibatalkan.
Future<String?> askHostPassword(BuildContext context, String server) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordDialog(server: server),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.server});
  final String server;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _pw = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pw.text.isEmpty) {
      setState(() => _err = 'Isi password host.');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final api = SmApi(widget.server);
    try {
      await api.call('hostauth', {'password': _pw.text});
      if (mounted) Navigator.of(context).pop(_pw.text);
    } on ApiError catch (e) {
      if (mounted) setState(() => _err = apiErrorText(e));
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Masuk sebagai Host'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Khusus dosen / host yang diizinkan.', style: TextStyle(fontSize: 13, color: Colors.black54)),
        const SizedBox(height: 12),
        TextField(
          controller: _pw,
          obscureText: true,
          autofocus: true,
          enabled: !_busy,
          onSubmitted: (_) => _busy ? null : _submit(),
          decoration: const InputDecoration(labelText: 'Password host', border: OutlineInputBorder()),
        ),
        if (_err != null) ...[
          const SizedBox(height: 10),
          Text(_err!, style: const TextStyle(color: Colors.red)),
        ],
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Batal')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _blue),
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('Masuk'),
        ),
      ],
    );
  }
}

class HostRoom {
  HostRoom({
    required this.code,
    required this.title,
    required this.token,
    required this.passcode,
    required this.mode,
    required this.created,
    this.sched = 0,
  });
  final String code;
  final String title;
  final String token;
  final String passcode;
  final String mode;
  final int created; // milidetik
  final int sched; // milidetik; 0 = ruang langsung (bukan jadwal)

  Map<String, dynamic> toJson() => {
        'code': code,
        'title': title,
        'token': token,
        'passcode': passcode,
        'mode': mode,
        'created': created,
        'sched': sched,
      };

  static HostRoom? fromJson(Object? j) {
    if (j is! Map) return null;
    final code = (j['code'] ?? '').toString();
    if (code.isEmpty) return null;
    return HostRoom(
      code: code,
      title: (j['title'] ?? '').toString(),
      token: (j['token'] ?? '').toString(),
      passcode: (j['passcode'] ?? '').toString(),
      mode: (j['mode'] ?? 'class').toString(),
      created: (j['created'] as num?)?.toInt() ?? 0,
      sched: (j['sched'] as num?)?.toInt() ?? 0,
    );
  }
}

class HostPage extends StatefulWidget {
  const HostPage({super.key, required this.server, required this.password, this.defaultName = ''});
  final String server;
  final String password; // sudah diverifikasi lewat gerbang password
  final String defaultName;
  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  final _hostName = TextEditingController();
  final _title = TextEditingController();
  final _code = TextEditingController();
  final _passcode = TextEditingController();
  final _existing = TextEditingController();
  bool _waiting = false;
  String _mode = 'class';
  bool _busy = false;
  String? _err;
  String? _info;
  List<HostRoom> _rooms = [];
  bool _schedule = false; // false = Langsung, true = Jadwalkan
  DateTime _when = _defaultWhen();

  static DateTime _defaultWhen() {
    final n = DateTime.now().add(const Duration(hours: 1));
    return DateTime(n.year, n.month, n.day, n.hour);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _hostName.dispose();
    _title.dispose();
    _code.dispose();
    _passcode.dispose();
    _existing.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString('host_name') ?? '';
    final list = <HostRoom>[];
    try {
      final d = jsonDecode(p.getString(_kRooms) ?? '[]');
      if (d is List) {
        for (final e in d) {
          final r = HostRoom.fromJson(e);
          if (r != null) list.add(r);
        }
      }
    } catch (_) {}
    // Ruang langsung berlaku sampai 00.00 WIB; jadwal dihapus otomatis 24 jam setelah waktunya.
    final now = DateTime.now().millisecondsSinceEpoch;
    final keep = list.where((r) => r.sched > 0 ? !scheduleExpired(r.sched, now) : sameWibDay(r.created, now)).toList();
    if (keep.length != list.length) await _saveRooms(keep, p);
    if (!mounted) return;
    setState(() {
      _hostName.text = saved.isNotEmpty ? saved : (widget.defaultName.isNotEmpty ? widget.defaultName : 'Kak Sony');
      _rooms = keep;
    });
  }

  Future<void> _saveRooms(List<HostRoom> rooms, [SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(_kRooms, jsonEncode(rooms.map((r) => r.toJson()).toList()));
  }

  Future<void> _rememberName() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('host_name', _hostName.text.trim());
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _when.isBefore(now) ? now : _when,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2, 12, 31),
    );
    if (d == null || !mounted) return;
    setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _when.hour, minute: _when.minute),
      builder: (ctx, child) =>
          MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child ?? const SizedBox()),
    );
    if (t == null || !mounted) return;
    setState(() => _when = DateTime(_when.year, _when.month, _when.day, t.hour, t.minute));
  }

  /// Membuat ruang di server. [sched] = detik epoch untuk jadwal, 0 untuk langsung.
  /// Mengembalikan ruang yang dibuat, atau null bila gagal (pesan galat sudah ditampilkan).
  Future<HostRoom?> _create({required int schedMs}) async {
    if (_hostName.text.trim().isEmpty) {
      setState(() => _err = 'Isi nama host.');
      return null;
    }
    final code = _code.text.trim().toLowerCase();
    if (code.isNotEmpty && !validRoomCode(code)) {
      setState(() => _err = errorText('bad_code'));
      return null;
    }
    if (schedMs > 0 && schedMs <= DateTime.now().millisecondsSinceEpoch) {
      setState(() => _err = errorText('past_time'));
      return null;
    }
    final title = _title.text.trim().isEmpty ? 'Kelas Kak Sony' : _title.text.trim();
    final passcode = _passcode.text.trim();
    setState(() {
      _busy = true;
      _err = null;
      _info = null;
    });
    final api = SmApi(widget.server);
    try {
      final r = await createRoomWithRetry(api, {
        'password': widget.password,
        'title': title,
        'mode': _mode,
        'passcode': passcode,
        'waiting': _waiting,
        'code': code,
        'scheduled': schedMs > 0 ? schedMs ~/ 1000 : 0,
      });
      final room = HostRoom(
        code: r['code'].toString(),
        title: title,
        token: (r['hostToken'] ?? '').toString(),
        passcode: passcode,
        mode: _mode,
        created: DateTime.now().millisecondsSinceEpoch,
        sched: schedMs,
      );
      _rooms = [room, ..._rooms.where((x) => x.code != room.code)];
      await _saveRooms(_rooms);
      await _rememberName();
      _title.clear();
      _code.clear();
      _passcode.clear();
      return room;
    } on ApiError catch (err) {
      if (mounted) setState(() => _err = apiErrorText(err));
      return null;
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createAndStart() async {
    final room = await _create(schedMs: 0);
    if (room == null || !mounted) return;
    setState(() {});
    await _enter(room.code, room.token, room.passcode);
  }

  Future<void> _saveSchedule() async {
    final room = await _create(schedMs: _when.millisecondsSinceEpoch);
    if (room == null || !mounted) return;
    setState(() {
      _info = 'Jadwal tersimpan: ${room.title} · ${formatSchedule(room.sched)} · ID ${room.code}';
      _when = _defaultWhen();
    });
  }

  /// Mulai ruang yang sudah ada (dari daftar, atau kode yang diketik).
  Future<void> _start(String rawCode, {String token = '', String passcode = ''}) async {
    if (_hostName.text.trim().isEmpty) {
      setState(() => _err = 'Isi nama host.');
      return;
    }
    final code = extractCode(rawCode);
    if (code.isEmpty) {
      setState(() => _err = 'Isi kode ruang.');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
      _info = null;
    });
    // Password sudah diverifikasi di gerbang Host dan dikirim lagi saat 'join'. Cek 'hostauth' kedua
    // dihapus: satu permintaan lebih sedikit = satu titik gagal lebih sedikit saat sinyal lemah.
    try {
      // Kunci host tersimpan di HP ini bila ruang dibuat dari aplikasi ini.
      final saved = _rooms.where((r) => r.code == code).toList();
      final tok = token.isNotEmpty ? token : (saved.isNotEmpty ? saved.first.token : '');
      final pc = passcode.isNotEmpty ? passcode : (saved.isNotEmpty ? saved.first.passcode : '');
      await _rememberName();
      if (!mounted) return;
      setState(() => _busy = false);
      await _enter(code, tok, pc);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enter(String code, String token, String passcode) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => MeetingPage(
        server: widget.server,
        code: code,
        name: _hostName.text.trim(),
        passcode: passcode,
        isHost: true,
        hostToken: token,
        hostPassword: widget.password,
      ),
    ));
  }

  Future<void> _delete(HostRoom r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus dari daftar?'),
        content: Text(r.sched > 0 ? '${r.title}\n${formatSchedule(r.sched)}' : r.title),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _rooms = _rooms.where((x) => x.code != r.code).toList());
    await _saveRooms(_rooms);
  }

  Widget _roomTile(HostRoom r) {
    final sub = StringBuffer();
    if (r.sched > 0) sub.write('${formatSchedule(r.sched)} · ');
    sub.write('ID ${r.code}');
    if (r.passcode.isNotEmpty) sub.write(' · sandi ${r.passcode}');
    return Card(
      child: ListTile(
        title: Text(r.title),
        subtitle: Text(sub.toString()),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: 'Hapus',
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            onPressed: _busy ? null : () => _delete(r),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _blue),
            onPressed: _busy ? null : () => _start(r.code, token: r.token, passcode: r.passcode),
            child: const Text('Mulai'),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
    final schedRooms = _rooms.where((r) => r.sched > 0).toList()..sort((a, b) => a.sched.compareTo(b.sched));
    final liveRooms = _rooms.where((r) => r.sched == 0).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Host · Sony Meet')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _hostName,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nama host', border: OutlineInputBorder()),
                ),
                gap,
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Langsung'), icon: Icon(Icons.video_call)),
                    ButtonSegment(value: true, label: Text('Jadwalkan'), icon: Icon(Icons.event)),
                  ],
                  selected: {_schedule},
                  onSelectionChanged: (s) => setState(() {
                    _schedule = s.first;
                    _err = null;
                    _info = null;
                  }),
                ),
                gap,
                TextField(
                  controller: _title,
                  decoration: const InputDecoration(
                      labelText: 'Judul (mis. Manajemen Ritel A)', border: OutlineInputBorder()),
                ),
                if (_schedule) ...[
                  gap,
                  Row(children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _pickDate,
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                        icon: const Icon(Icons.calendar_today, size: 18),
                        label: Text('${_when.day} ${_bulanPanjang[_when.month - 1]} ${_when.year}'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _pickTime,
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                      icon: const Icon(Icons.access_time, size: 18),
                      label: Text(
                          '${_when.hour.toString().padLeft(2, '0')}.${_when.minute.toString().padLeft(2, '0')}'),
                    ),
                  ]),
                ],
                gap,
                TextField(
                  controller: _code,
                  decoration: const InputDecoration(
                      labelText: 'Kode ruang (opsional)',
                      helperText: 'Kosongkan agar dibuat otomatis. 4–30 huruf kecil/angka/tanda hubung.',
                      border: OutlineInputBorder()),
                ),
                gap,
                TextField(
                  controller: _passcode,
                  decoration: const InputDecoration(labelText: 'Kode sandi rapat (opsional)', border: OutlineInputBorder()),
                ),
                gap,
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'class', label: Text('Kelas'), icon: Icon(Icons.school)),
                    ButtonSegment(value: 'meeting', label: Text('Rapat'), icon: Icon(Icons.groups)),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ruang tunggu (peserta diizinkan host)'),
                  value: _waiting,
                  onChanged: (v) => setState(() => _waiting = v),
                ),
                if (_err != null) ...[
                  Text(_err!, style: const TextStyle(color: Colors.red)),
                  gap,
                ],
                if (_info != null) ...[
                  Text(_info!, style: const TextStyle(color: Color(0xFF1B7F3B))),
                  gap,
                ],
                FilledButton.icon(
                  onPressed: _busy ? null : (_schedule ? _saveSchedule : _createAndStart),
                  style: FilledButton.styleFrom(backgroundColor: _blue, minimumSize: const Size.fromHeight(50)),
                  icon: _busy
                      ? const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Icon(_schedule ? Icons.event_available : Icons.video_call),
                  label: Text(_schedule ? 'Simpan Jadwal' : 'Buat & Mulai', style: const TextStyle(fontSize: 16)),
                ),
                if (schedRooms.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const Text('Jadwal saya', style: TextStyle(fontWeight: FontWeight.bold)),
                  const Text('Dihapus otomatis 24 jam setelah waktunya.',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                  for (final r in schedRooms) _roomTile(r),
                ],
                if (liveRooms.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('Ruang hari ini (dibuat dari HP ini)', style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final r in liveRooms) _roomTile(r),
                ],
                const SizedBox(height: 24),
                const Text('Mulai ruang yang sudah ada', style: TextStyle(fontWeight: FontWeight.bold)),
                gap,
                TextField(
                  controller: _existing,
                  decoration: const InputDecoration(labelText: 'Kode ruang', border: OutlineInputBorder()),
                ),
                gap,
                OutlinedButton(
                  onPressed: _busy ? null : () => _start(_existing.text),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  child: const Text('Mulai sebagai Host'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Ruang yang dibuat di laptop/web menyimpan kunci host di perangkat itu. '
                  'Bila aplikasi tidak mengenali Anda sebagai host, buat ruang baru di sini.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

const _bulanPanjang = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
  'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
];

/// Membuat ruang dengan percobaan ulang otomatis (maks. 3x) bila gagal karena gangguan sesaat
/// (sinyal putus, server sibuk). Kesalahan isian (password salah, kode dipakai) langsung dilaporkan.
/// Kode kosong = server membuat kode baru tiap percobaan, jadi pengulangan selalu aman.
/// Kode buatan sendiri yang mendadak "sudah dipakai" pada percobaan ulang berarti percobaan sebelumnya
/// sebenarnya berhasil tetapi balasannya hilang di jalan — dilaporkan dengan pesan khusus.
Future<Map<String, dynamic>> createRoomWithRetry(
  SmApi api,
  Map<String, dynamic> body, {
  int attempts = 3,
  Duration Function(int attempt)? delay,
}) async {
  final wait = delay ?? _createRetryDelay;
  for (var i = 0;; i++) {
    try {
      return await api.call('create', body);
    } on ApiError catch (e) {
      final custom = (body['code'] ?? '').toString().isNotEmpty;
      if (e.code == 'code_taken' && i > 0 && custom) throw ApiError('code_taken_retry', e.status);
      if (!e.isTransient || i >= attempts - 1) rethrow;
      await Future<void>.delayed(wait(i));
    }
  }
}

Duration _createRetryDelay(int attempt) => Duration(milliseconds: 700 * (attempt + 1));
