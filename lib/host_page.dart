// Halaman Host Sony Meet (aplikasi).
// Memakai api.php yang SAMA dengan versi web:
//   hostauth {password}                       -> cek password host
//   create   {password,title,mode,passcode,waiting,code,scheduled} -> {code, hostToken}
//   join     {room,name,passcode,hostToken,password}               -> masuk sebagai host
// Password host TIDAK disimpan di HP (hanya di memori selama aplikasi terbuka).
// Kunci host (hostToken) ruang yang dibuat dari HP ini disimpan lokal, sama seperti versi web.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'meeting_page.dart';

const _blue = Color(0xFF0B5CFF);
const _kRooms = 'host_rooms';

/// Password host hanya diingat selama aplikasi terbuka.
String _sessionPassword = '';

class HostRoom {
  HostRoom({
    required this.code,
    required this.title,
    required this.token,
    required this.passcode,
    required this.mode,
    required this.created,
  });
  final String code;
  final String title;
  final String token;
  final String passcode;
  final String mode;
  final int created; // milidetik

  Map<String, dynamic> toJson() =>
      {'code': code, 'title': title, 'token': token, 'passcode': passcode, 'mode': mode, 'created': created};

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
    );
  }
}

class HostPage extends StatefulWidget {
  const HostPage({super.key, required this.server, this.defaultName = ''});
  final String server;
  final String defaultName;
  @override
  State<HostPage> createState() => _HostPageState();
}

class _HostPageState extends State<HostPage> {
  final _pw = TextEditingController();
  final _hostName = TextEditingController();
  final _title = TextEditingController();
  final _code = TextEditingController();
  final _passcode = TextEditingController();
  final _existing = TextEditingController();
  bool _waiting = false;
  String _mode = 'class';
  bool _busy = false;
  String? _err;
  List<HostRoom> _rooms = [];

  @override
  void initState() {
    super.initState();
    _pw.text = _sessionPassword;
    _load();
  }

  @override
  void dispose() {
    _pw.dispose();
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
    // Ruang hanya berlaku sampai pukul 00.00 WIB, jadi yang sudah lewat tanggalnya dibuang.
    final now = DateTime.now().millisecondsSinceEpoch;
    final today = list.where((r) => sameWibDay(r.created, now)).toList();
    if (today.length != list.length) await _saveRooms(today, p);
    if (!mounted) return;
    setState(() {
      _hostName.text = saved.isNotEmpty ? saved : (widget.defaultName.isNotEmpty ? widget.defaultName : 'Kak Sony');
      _rooms = today;
    });
  }

  Future<void> _saveRooms(List<HostRoom> rooms, [SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString(_kRooms, jsonEncode(rooms.map((r) => r.toJson()).toList()));
  }

  /// Validasi isian dasar; mengembalikan pesan galat atau null.
  String? _check() {
    if (_pw.text.isEmpty) return 'Isi password host.';
    if (_hostName.text.trim().isEmpty) return 'Isi nama host.';
    return null;
  }

  Future<void> _rememberCommon() async {
    _sessionPassword = _pw.text;
    final p = await SharedPreferences.getInstance();
    await p.setString('host_name', _hostName.text.trim());
  }

  Future<void> _createAndStart() async {
    final e = _check();
    if (e != null) {
      setState(() => _err = e);
      return;
    }
    final code = _code.text.trim().toLowerCase();
    if (code.isNotEmpty && !validRoomCode(code)) {
      setState(() => _err = errorText('bad_code'));
      return;
    }
    final title = _title.text.trim().isEmpty ? 'Kelas Kak Sony' : _title.text.trim();
    final passcode = _passcode.text.trim();
    setState(() {
      _busy = true;
      _err = null;
    });
    final api = SmApi(widget.server);
    try {
      final r = await api.call('create', {
        'password': _pw.text,
        'title': title,
        'mode': _mode,
        'passcode': passcode,
        'waiting': _waiting,
        'code': code,
        'scheduled': 0,
      });
      final room = HostRoom(
        code: r['code'].toString(),
        title: title,
        token: (r['hostToken'] ?? '').toString(),
        passcode: passcode,
        mode: _mode,
        created: DateTime.now().millisecondsSinceEpoch,
      );
      _rooms = [room, ..._rooms.where((x) => x.code != room.code)];
      await _saveRooms(_rooms);
      await _rememberCommon();
      _title.clear();
      _code.clear();
      _passcode.clear();
      if (!mounted) return;
      setState(() {});
      await _enter(room.code, room.token, room.passcode);
    } on ApiError catch (err) {
      if (mounted) setState(() => _err = errorText(err.code));
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Mulai ruang yang sudah ada (dari daftar, atau kode yang diketik).
  Future<void> _start(String rawCode, {String token = '', String passcode = ''}) async {
    final e = _check();
    if (e != null) {
      setState(() => _err = e);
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
    });
    final api = SmApi(widget.server);
    try {
      await api.call('hostauth', {'password': _pw.text});
      // Kunci host tersimpan di HP ini bila ruang dibuat dari aplikasi ini.
      final saved = _rooms.where((r) => r.code == code).toList();
      final tok = token.isNotEmpty ? token : (saved.isNotEmpty ? saved.first.token : '');
      final pc = passcode.isNotEmpty ? passcode : (saved.isNotEmpty ? saved.first.passcode : '');
      await _rememberCommon();
      if (!mounted) return;
      await _enter(code, tok, pc);
    } on ApiError catch (err) {
      if (mounted) setState(() => _err = errorText(err.code));
    } finally {
      api.close();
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
        hostPassword: _pw.text,
      ),
    ));
  }

  Future<void> _forget(HostRoom r) async {
    setState(() => _rooms = _rooms.where((x) => x.code != r.code).toList());
    await _saveRooms(_rooms);
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 12);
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
                  controller: _pw,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password host', border: OutlineInputBorder()),
                ),
                gap,
                TextField(
                  controller: _hostName,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nama host', border: OutlineInputBorder()),
                ),
                if (_err != null) ...[
                  gap,
                  Text(_err!, style: const TextStyle(color: Colors.red)),
                ],
                if (_rooms.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('Ruang hari ini (dibuat dari HP ini)', style: TextStyle(fontWeight: FontWeight.bold)),
                  for (final r in _rooms)
                    Card(
                      child: ListTile(
                        title: Text(r.title),
                        subtitle: Text('ID ${r.code}${r.passcode.isNotEmpty ? ' · sandi ${r.passcode}' : ''}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'Hapus dari daftar',
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: _busy ? null : () => _forget(r),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: _blue),
                            onPressed: _busy ? null : () => _start(r.code, token: r.token, passcode: r.passcode),
                            child: const Text('Mulai'),
                          ),
                        ]),
                      ),
                    ),
                ],
                const SizedBox(height: 20),
                const Text('Buat ruang baru', style: TextStyle(fontWeight: FontWeight.bold)),
                gap,
                TextField(
                  controller: _title,
                  decoration: const InputDecoration(
                      labelText: 'Judul (mis. Manajemen Ritel A)', border: OutlineInputBorder()),
                ),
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
                FilledButton.icon(
                  onPressed: _busy ? null : _createAndStart,
                  style: FilledButton.styleFrom(backgroundColor: _blue, minimumSize: const Size.fromHeight(50)),
                  icon: _busy
                      ? const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.video_call),
                  label: const Text('Buat & Mulai', style: TextStyle(fontSize: 16)),
                ),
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
