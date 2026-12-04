import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'host_page.dart';
import 'meeting_page.dart';
import 'update.dart';
import 'update_ui.dart';

const kBlue = Color(0xFF0B5CFF);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SonyMeetApp());
}

class SonyMeetApp extends StatelessWidget {
  const SonyMeetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sony Meet',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: kBlue), useMaterial3: true),
      home: const JoinPage(),
    );
  }
}

class JoinPage extends StatefulWidget {
  const JoinPage({super.key});
  @override
  State<JoinPage> createState() => _JoinPageState();
}

class _JoinPageState extends State<JoinPage> with WidgetsBindingObserver {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _pass = TextEditingController();
  String _server = kDefaultServer;
  bool _busy = false;
  bool _needPass = false;
  String? _title;
  String? _err;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    UpdateController.instance.check(); // cek update firmware begitu aplikasi dibuka
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Kembali ke aplikasi (mis. setelah mengunduh): segarkan status update bila data sudah lama.
    if (state == AppLifecycleState.resumed) UpdateController.instance.onResume();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final manual = p.getBool('server_manual') ?? false;
    setState(() {
      _name.text = p.getString('name') ?? '';
      _code.text = p.getString('code') ?? '';
      _server = p.getString('server') ?? kDefaultServer;
    });
    if (manual) return;
    // Ikuti alamat server terbaru dari hosting (mis. setelah pindah VPS).
    final s = await fetchServerPointer();
    if (s != null && mounted) {
      await p.setString('server', s);
      setState(() => _server = s);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _code.dispose();
    _name.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final code = extractCode(_code.text);
    final name = _name.text.trim();
    if (code.isEmpty || name.isEmpty) {
      setState(() => _err = 'Isi kode rapat dan nama Anda.');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final api = SmApi(_server);
    try {
      final info = await api.call('info', {'room': code});
      final needs = info['needsPasscode'] == true;
      _title = (info['title'] ?? '').toString();
      if (needs && _pass.text.trim().isEmpty) {
        setState(() {
          _needPass = true;
          _err = 'Rapat "${_title ?? code}" memerlukan kode sandi.';
        });
        return;
      }
      final p = await SharedPreferences.getInstance();
      await p.setString('name', name);
      await p.setString('code', code);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MeetingPage(server: _server, code: code, name: name, passcode: _pass.text.trim()),
      ));
    } on ApiError catch (e) {
      setState(() => _err = errorText(e.code));
    } finally {
      api.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openHost() async {
    // Gerbang: wajib password host dulu, supaya mahasiswa tidak bisa membuat rapat.
    final pw = await askHostPassword(context, _server);
    if (pw == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => HostPage(server: _server, password: pw, defaultName: _name.text.trim()),
    ));
  }

  Future<void> _editServer() async {
    final c = TextEditingController(text: _server);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Alamat server Sony Meet'),
        content: TextField(controller: c, decoration: const InputDecoration(hintText: kDefaultServer)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, kDefaultServer), child: const Text('Bawaan')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Simpan')),
        ],
      ),
    );
    if (v == null) return;
    final p = await SharedPreferences.getInstance();
    if (v.trim() == kDefaultServer) {
      // "Bawaan" = kembali mengikuti papan penunjuk otomatis
      await p.setBool('server_manual', false);
      _load();
      return;
    }
    final s = normalizeServer(v);
    await p.setBool('server_manual', true);
    await p.setString('server', s);
    setState(() => _server = s);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GestureDetector(
                      onLongPress: _editServer, // tekan lama logo untuk mengganti server
                      child: Container(
                        height: 84,
                        width: 84,
                        alignment: Alignment.center,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(color: kBlue, borderRadius: BorderRadius.circular(22)),
                        child: const Icon(Icons.videocam_rounded, color: Colors.white, size: 48),
                      ),
                    ),
                    const Text('Sony Meet',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                    const Text('Ruang Kelas Live · Kak Sony',
                        textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
                    const SizedBox(height: 28),
                    TextField(
                      controller: _code,
                      decoration: const InputDecoration(
                          labelText: 'Kode rapat atau tautan undangan', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(labelText: 'Nama Anda (Nama - NIM)', border: OutlineInputBorder()),
                    ),
                    if (_needPass) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _pass,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'Kode sandi rapat', border: OutlineInputBorder()),
                      ),
                    ],
                    if (_err != null) ...[
                      const SizedBox(height: 12),
                      Text(_err!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _busy ? null : _join,
                      style: FilledButton.styleFrom(backgroundColor: kBlue, minimumSize: const Size.fromHeight(52)),
                      icon: _busy
                          ? const SizedBox(
                              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.login),
                      label: const Text('Gabung', style: TextStyle(fontSize: 17)),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _openHost,
                      style: OutlinedButton.styleFrom(
                          foregroundColor: kBlue,
                          side: const BorderSide(color: kBlue),
                          minimumSize: const Size.fromHeight(48)),
                      icon: const Icon(Icons.admin_panel_settings_outlined),
                      label: const Text('Host', style: TextStyle(fontSize: 16)),
                    ),
                    const SizedBox(height: 16),
                    const Text('Mikrofon & kamera mati saat masuk. Nyalakan sendiri bila diminta dosen.',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.black45)),
                    // Versi terpasang + nomor patch Shorebird (memudahkan cek apakah HP sudah diperbarui).
                    ListenableBuilder(
                      listenable: UpdateController.instance,
                      builder: (context, _) {
                        final v = UpdateController.instance.installedLabel;
                        if (v.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text('Versi $v',
                              key: const Key('version-label'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11, color: Colors.black38)),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Tombol Pengaturan (pojok kanan atas) — bertitik merah bila ada update firmware.
        const SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(padding: EdgeInsets.all(6), child: SettingsButton()),
          ),
        ),
        // Pop-up pemberitahuan di tepi atas (ala Dynamic Island) — paling atas dari semua tampilan.
        UpdateIsland(onOpen: () => showSettingsSheet(context)),
      ]),
    );
  }
}
