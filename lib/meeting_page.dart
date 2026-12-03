// Halaman rapat Sony Meet (native).
// - Status ruang, ruang tunggu, chat, angkat tangan: lewat api.php (sama dengan versi web).
// - Video/audio/berbagi layar: lewat LiveKit (server VPS). Perintah host (bisukan / kamera off / chat)
//   juga diterima seketika lewat data-packet LiveKit topic 'sm' yang dikirim lk-bridge.php.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show Helper;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/livekit_client.dart' as lkp show Priority;
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'presence.dart';
import 'slide_view.dart';

const _blue = Color(0xFF0B5CFF);

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _isIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

// KAMERA: 4:3 (720x540), bukan 16:9. Sensor kamera depan HP berbentuk 4:3; meminta 16:9 membuat gambar
// DIPOTONG kiri-kanan saat HP tegak sehingga wajah tampak "kebesaran". 4:3 memakai sudut pandang penuh
// sensor (paling lebar), jadi proporsi badan di depan kamera pas seperti Zoom. Kuota tetap hemat (±600 kbps).
// SUARA: peredam bising + echo cancellation + AGC + high-pass filter (dengung kipas/AC) + voice isolation.
// Opus 48 kbps, DTX dimatikan (awal kata tidak terpotong), RED aktif (paket hilang di data seluler ditambal),
// dan audio diberi prioritas bandwidth tertinggi — bila sinyal turun, video yang dikorbankan, bukan suara.
// Layar 1080p 15fps (slide tajam), simulcast + dynacast + adaptive stream (hemat beban saat 30–50 peserta).
// iOS: opsi audio disederhanakan (tanpa RED/voice isolation) agar suara iPhone terkirim ke peserta lain.
final _roomOptions = RoomOptions(
  adaptiveStream: true,
  dynacast: true,
  defaultCameraCaptureOptions: CameraCaptureOptions(params: VideoParametersPresets.h540_43),
  defaultVideoPublishOptions: VideoPublishOptions(simulcast: true),
  defaultAudioCaptureOptions: _isIOS
? const AudioCaptureOptions(noiseSuppression: true, echoCancellation: true, autoGainControl: true)
: const AudioCaptureOptions(
    noiseSuppression: true,
    echoCancellation: true,
    autoGainControl: true,
    highPassFilter: true,
    voiceIsolation: true,
    typingNoiseDetection: true,
  ),
  defaultAudioPublishOptions: AudioPublishOptions(
    dtx: false,
    red: !_isIOS,
    encoding: AudioEncoding(
      maxBitrate: 48000,
      bitratePriority: lkp.Priority.high,
      networkPriority: lkp.Priority.high,
    ),
  ),
);

final _rnd = math.Random();

class ChatMsg {
  ChatMsg(this.name, this.text, {this.mine = false, this.priv = false});
  final String name;
  final String text;
  final bool mine;
  final bool priv;
}

class MeetingPage extends StatefulWidget {
  const MeetingPage({
    super.key,
    required this.server,
    required this.code,
    required this.name,
    this.passcode = '',
    this.isHost = false,
    this.hostToken = '',
    this.hostPassword = '',
  });
  final String server;
  final String code;
  final String name;
  final String passcode;
  final bool isHost; // masuk lewat menu Host
  final String hostToken;
  final String hostPassword;
  @override
  State<MeetingPage> createState() => _MeetingPageState();
}

class _MeetingPageState extends State<MeetingPage> {
  late final SmApi _api = SmApi(widget.server);

  // identitas sesi dari api.php
  String _pid = '';
  String _token = '';
  String _roomCode = '';
  String _status = 'joining'; // joining | waiting | in
  Map<String, dynamic> _roomInfo = {};
  final GlobalKey<SlideViewState> _slideKey = GlobalKey<SlideViewState>();
  bool _slideHost = false; // host membuka panel "Bagi File" (sebelum/sesudah ada berkas)

  // Presentasi FILE (PDF/Word/Excel/PowerPoint) dari web: bila ada, ditampilkan di panggung utama.
  Map<String, dynamic>? get _slide {
    final v = _roomInfo['slide'];
    if (v is! Map) return null;
    final m = Map<String, dynamic>.from(v);
    return (m['id'] ?? '').toString().isEmpty ? null : m;
  }
  /// Pemilik presentasi berkas (pid pengunggah). Kosong bila server lama atau tidak ada presentasi.
  String get _slideOwner => '${_slide?['owner'] ?? ''}';

  /// Boleh membagikan/mengendalikan berkas: host, atau peserta bila host mengizinkan berbagi dan tidak ada presentasi orang lain.
  bool get _canSlide {
    if (_amHost) return true;
    if ((_roomInfo['allow_share'] ?? 1).toString() == '0') return false;
    return _slide == null || _slideOwner == _pid;
  }

  List<Map<String, dynamic>> _peers = [];
  int _since = 0;
  int _pv = -1;
  final Set<int> _seenMsg = {};

  // LiveKit
  Room? _room;
  EventsListener<RoomEvent>? _listener;
  bool _connecting = false;
  int _reconnectTries = 0;

  // status lokal (DEFAULT MATI — tidak pernah dinyalakan otomatis)
  bool _mic = false;
  bool _cam = false;
  bool _share = false;
  bool _hand = false;
  bool _bgOn = false;

  Timer? _pollTimer;
  bool _polling = false;
  int _authFails = 0;
  int _pollFails = 0; // gagal poll berturut-turut (banner baru muncul setelah 2x)
  String? _banner;
  bool _ended = false;
  bool _leaving = false;
  int _hostGoneCount = 0; // poll berturut-turut tanpa host (host menutup tab tanpa menekan Akhiri)
  String? _scrOwner; // pemilik layar presentasi terakhir (dipertahankan saat track berganti sesaat)
  DateTime? _scrGoneAt;

  final ValueNotifier<List<ChatMsg>> _chat = ValueNotifier<List<ChatMsg>>([]);
  int _unread = 0;
  bool _chatOpen = false;

  Map<String, dynamic> get _auth => {'room': _roomCode, 'pid': _pid, 'token': _token};

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _join();
  }

  @override
  void dispose() {
    _ended = true;
    _leaving = true;
    _pollTimer?.cancel();
    _scrWatch?.cancel();
    _uiTimer?.cancel();
    _disposeRoom();
    _stopBackground();
    WakelockPlus.disable();
    _api.close();
    _chat.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- alur api.php
  Future<void> _join() async {
    try {
      final r = await _api.call('join', {
        'room': widget.code,
        'name': widget.name,
        'passcode': widget.passcode,
        if (widget.isHost) 'hostToken': widget.hostToken,
        if (widget.isHost) 'password': widget.hostPassword,
      });
      _pid = r['pid'].toString();
      _token = r['token'].toString();
      _roomCode = (r['room'] is Map && (r['room'] as Map)['code'] != null)
          ? (r['room'] as Map)['code'].toString()
          : widget.code;
      _since = (r['since'] as num?)?.toInt() ?? 0;
      if (r['room'] is Map) _roomInfo = Map<String, dynamic>.from(r['room'] as Map);
      final st = (r['status'] ?? 'in').toString();
      if (!mounted || _ended) return;
      setState(() => _status = st == 'waiting' ? 'waiting' : 'in');
      if (_status == 'in') await _connectLk();
      _schedulePoll(immediate: true);
    } on ApiError catch (e) {
      _finish('Tidak bisa bergabung', apiErrorText(e), callLeave: false);
    }
  }

  void _schedulePoll({bool immediate = false}) {
    _pollTimer?.cancel();
    if (_ended) return;
    // Saat di dalam rapat, perintah penting (bisukan, kamera off, chat) datang seketika lewat LiveKit,
    // jadi polling cukup jarang: peserta ±6–7,5 dtk, host ±3–4,5 dtk (agar ruang tunggu cepat terlihat).
    // Jeda acak membuat 30–50 HP yang masuk bersamaan tidak menembak server pada detik yang sama.
    final base = _status == 'waiting' ? 3000 : (_amHost ? 3000 : 6000);
    final ms = immediate ? 50 : base + _rnd.nextInt(1500);
    _pollTimer = Timer(Duration(milliseconds: ms), () async {
      await _poll();
      _schedulePoll();
    });
  }

  Future<void> _poll() async {
    if (_polling || _ended || _pid.isEmpty) return;
    _polling = true;
    try {
      final r = await _api.call('poll', {..._auth, 'since': _since, 'pv': _pv});
      if (_ended || !mounted) return;
      _authFails = 0;
      _pollFails = 0;
      if (r['room'] is Map) _roomInfo = Map<String, dynamic>.from(r['room'] as Map);
      if (r['peers'] is List) {
        _peers = (r['peers'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _pv = (r['ver'] as num?)?.toInt() ?? _pv;
        _checkHostRole();
      }
      if (r['msgs'] is List) {
        for (final m in (r['msgs'] as List).whereType<Map>()) {
          _handleMsg(
            id: (m['id'] as num?)?.toInt() ?? 0,
            type: (m['type'] ?? '').toString(),
            from: (m['from'] ?? '').toString(),
            to: m['to']?.toString(),
            body: (m['body'] ?? '').toString(),
          );
        }
        final last = (r['last'] as num?)?.toInt();
        if (last != null) _since = math.max(_since, last);
      }
      final st = (r['status'] ?? '').toString();
      if (st == 'ended') {
        // Host menekan "Akhiri untuk semua": server menandai semua peserta 'ended'.
        _finish('Rapat selesai', 'Host telah mengakhiri rapat.', callLeave: false);
        return;
      }
      // Host menutup tab/menghilang tanpa "Akhiri": keluar otomatis bila host tidak ada ~1 menit.
      _hostGoneCount = nextHostGoneCount(r['hostLive'], status: _status, amHost: _amHost, count: _hostGoneCount);
      if (_hostGoneCount >= hostGonePolls && _status == 'in' && !_amHost) {
        _finish('Rapat selesai', 'Host sudah tidak berada di ruang ini, sehingga rapat ditutup.', callLeave: true);
        return;
      }
      if (st == 'in' && _status != 'in') {
        setState(() => _status = 'in');
        await _connectLk();
      } else if (st == 'waiting' && _status != 'waiting') {
        setState(() => _status = 'waiting');
      } else if (st == 'removed') {
        _finish('Anda dikeluarkan', 'Host mengeluarkan Anda dari ruang ini.', callLeave: false);
        return;
      } else if (st == 'left') {
        _finish('Sesi berakhir', 'Sesi Anda telah berakhir.', callLeave: false);
        return;
      }
      _ensureScreenSubscribed();
      _scrWatch ??= Timer.periodic(const Duration(seconds: 2), (_) => _watchScreen());
      if (_banner != null && _banner!.startsWith('Server kelas')) _banner = null;
      if (mounted) setState(() {});
    } on ApiError catch (e) {
      if (e.code == 'room_ended') {
        _finish('Rapat selesai', 'Host telah mengakhiri rapat.', callLeave: false);
      } else if (e.isNetwork || e.status >= 500 || e.status == 0 || e.code == 'rate_limited') {
        // Gangguan sesaat tidak perlu ditampilkan: banner baru muncul bila gagal 2x berturut-turut.
        if (++_pollFails >= 2 && mounted) setState(() => _banner = 'Server kelas lambat merespons — mencoba lagi…');
      } else if (++_authFails >= 3) {
        _finish('Sesi berakhir', apiErrorText(e), callLeave: false);
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _pushState() async {
    if (_status != 'in' || _pid.isEmpty) return;
    try {
      await _api.call('state', {
        ..._auth,
        // Web menganggap 'video' = ada gambar yang dikirim (kamera ATAU layar); tanpa ini layar HP tak ditampilkan.
        'state': {'audio': _mic, 'video': _cam || _share, 'share': _share},
        'hand': _hand,
      });
    } on ApiError catch (e) {
      if (e.code == 'share_not_allowed' && _share) {
        _toast(apiErrorText(e));
        await _setShare(false);
      }
    }
  }

  void _handleMsg({required int id, required String type, required String from, String? to, required String body}) {
    if (_ended) return;
    if (id > 0) {
      if (_seenMsg.contains(id)) return;
      _seenMsg.add(id);
      // _since hanya dinaikkan oleh hasil polling, agar tidak ada pesan terlewat.
    }
    if (from == _pid) return;
    Map<String, dynamic> b = {};
    try {
      final d = jsonDecode(body);
      if (d is Map) b = Map<String, dynamic>.from(d);
    } catch (_) {}
    if (type == 'chat') {
      _chat.value = [..._chat.value, ChatMsg((b['name'] ?? '?').toString(), (b['text'] ?? '').toString(), priv: to != null)];
      if (!_chatOpen && mounted) setState(() => _unread++);
    } else if (type == 'react') {
      _toast('${b['name'] ?? ''} ${b['emoji'] ?? ''}');
    } else if (type == 'ctl') {
      final cmd = (b['cmd'] ?? '').toString();
      if (cmd == 'mute') {
        if (_mic) {
          _setMic(false);
          _toast('Host membisukan mikrofon Anda.');
        }
      } else if (cmd == 'camoff') {
        if (_cam) {
          _setCam(false);
          _toast('Host mematikan kamera Anda.');
        }
      } else if (cmd == 'notice') {
        final text = (b['text'] ?? '').toString();
        _chat.value = [..._chat.value, ChatMsg('Host', '📢 $text')];
        _notice(text);
      }
    }
  }

  // ---------------------------------------------------------------- LiveKit
  Future<void> _connectLk() async {
    if (_connecting || _ended) return;
    _connecting = true;
    try {
      final r = await _api.call('lk', _auth);
      final url = r['url'].toString();
      final token = r['token'].toString();
      await _disposeRoom();
      final room = Room(roomOptions: _roomOptions);
      final listener = room.createListener();
      _bindEvents(listener);
      room.addListener(_onRoomChanged);
      _room = room;
      _listener = listener;
      await room.connect(url, token);
      _reconnectTries = 0;
      // Suara keluar dari speaker HP (bukan earpiece), seperti Zoom.
      try {
        // ignore: deprecated_member_use
        await Hardware.instance.setSpeakerphoneOn(true);
      } catch (_) {}
      // Setelah (re)connect semua perangkat lokal MATI — mikrofon tidak pernah menyala sendiri.
      _mic = false;
      _cam = false;
      _share = false;
      if (mounted) setState(() => _banner = null);
      unawaited(_pushState());
    } on ApiError catch (e) {
      if (mounted) setState(() => _banner = apiErrorText(e));
      _retryConnect();
    } catch (e) {
      if (mounted) setState(() => _banner = 'Gagal tersambung ke server video — mencoba lagi…');
      _retryConnect();
    } finally {
      _connecting = false;
    }
  }

  Timer? _scrWatch;
  String _scrDiag = ''; // keterangan teknis layar presentasi (tampil saat menyambung ulang)
  int _scrBad = 0;
  DateTime? _lastScrHeal;

  /// Pengawas layar presentasi (tiap 2 dtk). Kasus: host menekan F5 di PowerPoint → layar yang dikirim
  /// berubah ukuran/diterbitkan ulang → di HP publikasi layar ada tetapi track-nya hilang ("Menyambung ulang…"
  /// tanpa akhir). Pemulihan bertahap: ±4 dtk berlangganan ulang publikasi itu, ±10 dtk sambungkan ulang
  /// ke server video (maks. sekali per 30 dtk).
  void _watchScreen() {
    final room = _room;
    if (!mounted || _ended || room == null || _status != 'in' || _connecting || _share) {
      _scrBad = 0;
      return;
    }
    RemoteTrackPublication? broken;
    var good = false;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source != TrackSource.screenShareVideo) continue;
        if (pub.track != null) {
          good = true;
        } else {
          broken ??= pub;
        }
      }
    }
    final serverSaysShare = _peers.any((p) => p['id'].toString() != _pid && _peerFlag(p, 'share'));
    if (good || (broken == null && !serverSaysShare)) {
      _scrBad = 0;
      if (_scrDiag.isNotEmpty) {
        _scrDiag = '';
        setState(() {});
      }
      return;
    }
    _scrBad++;
    final diag = broken == null
        ? 'layar belum diterbitkan ke server video (${_scrBad * 2} dtk)'
        : 'layar terdaftar, gambar belum masuk · berlangganan=${broken.subscribed} · senyap=${broken.muted} (${_scrBad * 2} dtk)';
    if (diag != _scrDiag) {
      _scrDiag = diag;
      setState(() {});
    }
    if (broken != null && (_scrBad == 2 || _scrBad == 4)) {
      final pub = broken;
      unawaited(() async {
        try {
          await pub.unsubscribe();
          await pub.subscribe();
        } catch (_) {}
      }());
    }
    final now = DateTime.now();
    if (_scrBad >= 5 && (_lastScrHeal == null || now.difference(_lastScrHeal!).inSeconds > 30)) {
      _scrBad = 0;
      _lastScrHeal = now;
      unawaited(_connectLk());
    }
  }

  /// Layar presentasi yang diterbitkan ulang (host F5/resize) harus ikut berlangganan lagi.
  void _ensureScreenSubscribed() {
    final room = _room;
    if (room == null) return;
    for (final p in room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo && !pub.subscribed) {
          try {
            unawaited(pub.subscribe());
          } catch (_) {}
        }
      }
    }
  }

  void _retryConnect() {
    if (_ended || _leaving) return;
    _reconnectTries++;
    final secs = math.min(20, 2 * _reconnectTries);
    Timer(Duration(seconds: secs), () {
      if (!_ended && !_leaving && _status == 'in') _connectLk();
    });
  }

  void _bindEvents(EventsListener<RoomEvent> l) {
    l
      ..on<DataReceivedEvent>((e) {
        if (e.topic == 'sm-slide') {
          try {
            _slideKey.currentState?.pushData(utf8.decode(e.data));
          } catch (_) {}
          return;
        }
        if (e.topic == 'sm-mute') {
          // Bisukan semua (paket data instan dari host, dikirim web & aplikasi). Hanya dipercaya bila pengirimnya host.
          try {
            final d = jsonDecode(utf8.decode(e.data));
            final from = e.participant?.identity ?? '';
            final hostSender = _peers.any((p) => (p['host'] ?? 0).toString() == '1' && p['id'].toString() == from);
            if (d is Map && d['cmd'] == 'mute' && !_amHost && hostSender && _mic) {
              _setMic(false);
              _toast('Host membisukan mikrofon Anda.');
            }
          } catch (_) {}
          return;
        }
        if (e.topic != null && e.topic != 'sm') return;
        try {
          final d = jsonDecode(utf8.decode(e.data));
          if (d is! Map) return;
          _handleMsg(
            id: (d['id'] as num?)?.toInt() ?? 0,
            type: (d['type'] ?? '').toString(),
            from: (d['from'] ?? '').toString(),
            to: d['to']?.toString(),
            body: (d['body'] ?? '').toString(),
          );
        } catch (_) {}
      })
      ..on<TrackMutedEvent>((e) {
        // Dibisukan oleh server (host) → samakan tampilan & status.
        if (e.participant is LocalParticipant) {
          if (e.publication.source == TrackSource.microphone && _mic) {
            _mic = false;
            unawaited(_pushState());
          } else if (e.publication.source == TrackSource.camera && _cam) {
            _cam = false;
            unawaited(_pushState());
          }
        }
        _onRoomChanged();
      })
      ..on<LocalTrackUnpublishedEvent>((e) {
        // Berbagi layar dihentikan dari notifikasi / sistem Android.
        if (e.publication.source == TrackSource.screenShareVideo && _share) {
          _share = false;
          _stopBackground();
          unawaited(_pushState());
        }
        _onRoomChanged();
      })
      ..on<RoomReconnectingEvent>((_) {
        if (mounted) setState(() => _banner = 'Jaringan terganggu — menyambung kembali…');
      })
      ..on<RoomReconnectedEvent>((_) {
        if (mounted) setState(() => _banner = null);
      })
      ..on<RoomDisconnectedEvent>((_) {
        if (_leaving || _ended) return;
        _mic = false;
        _cam = false;
        _share = false;
        _stopBackground();
        if (mounted) setState(() => _banner = 'Terputus — menyambung ulang…');
        _retryConnect();
      })
      ..on<ParticipantConnectedEvent>((_) => _onRoomChanged())
      ..on<ParticipantDisconnectedEvent>((_) => _onRoomChanged())
      ..on<TrackPublishedEvent>((e) {
        // Host menerbitkan ulang layar (mis. setelah F5): langsung berlangganan & gambar ulang.
        if (e.publication.source == TrackSource.screenShareVideo) _ensureScreenSubscribed();
        _onRoomChanged();
      })
      ..on<TrackUnpublishedEvent>((_) => _onRoomChanged())
      ..on<TrackSubscribedEvent>((_) => _onRoomChanged())
      ..on<TrackUnsubscribedEvent>((_) => _onRoomChanged())
      ..on<TrackUnmutedEvent>((_) => _onRoomChanged())
      ..on<ActiveSpeakersChangedEvent>((_) => _onRoomChanged());
  }

  // Saat 30–50 peserta masuk/berbicara, LiveKit mengirim puluhan event per detik. Menggambar ulang layar
  // setiap event membuat HP kelas menengah tersendat. Event digabung: layar digambar ulang maks. 4x per detik.
  Timer? _uiTimer;
  void _onRoomChanged() {
    if (!mounted || _ended || _uiTimer != null) return;
    _uiTimer = Timer(const Duration(milliseconds: 250), () {
      _uiTimer = null;
      if (mounted && !_ended) setState(() {});
    });
  }

  Future<void> _disposeRoom() async {
    final room = _room;
    final l = _listener;
    _room = null;
    _listener = null;
    room?.removeListener(_onRoomChanged);
    try {
      await l?.dispose();
    } catch (_) {}
    try {
      await room?.disconnect();
      await room?.dispose();
    } catch (_) {}
  }

  // ---------------------------------------------------------------- kontrol
  /// Bisukan semua: selain jalur server, kirim paket data 'sm-mute' (instan, diulang 3x) seperti di web.
  void _muteAllPkt() {
    void send() {
      try {
        final lp = _room?.localParticipant;
        if (lp == null) return;
        unawaited(lp
            .publishData(utf8.encode(jsonEncode({'cmd': 'mute', 'all': 1})), reliable: true, topic: 'sm-mute')
            .catchError((Object _) {}));
      } catch (_) {}
    }

    send();
    Timer(const Duration(milliseconds: 1500), send);
    Timer(const Duration(milliseconds: 4000), send);
  }

  /// Kabar dari panel host "Bagi File": halaman berpindah → kirim seketika ke peserta; berhenti → tutup panel.
  void _onSlideHost(Map<String, dynamic> ev) {
    if (ev['t'] == 'pg' && ev['d'] is Map) {
      final lp = _room?.localParticipant;
      if (lp == null) return;
      unawaited(lp
          .publishData(utf8.encode(jsonEncode(ev['d'])), reliable: true, topic: 'sm-slide')
          .catchError((Object _) {}));
    } else if (ev['t'] == 'off') {
      if (!mounted) return;
      setState(() {
        _slideHost = false;
        _roomInfo = Map<String, dynamic>.from(_roomInfo)..remove('slide');
      });
    }
  }

  Future<void> _setMic(bool on) async {
    final lp = _room?.localParticipant;
    if (lp == null) return;
    if (on && _isAndroid && !(await Permission.microphone.request()).isGranted) {
      _toast('Izin mikrofon ditolak. Aktifkan di Pengaturan > Aplikasi > Sony Meet.');
      return;
    }
    try {
      await lp.setMicrophoneEnabled(on);
      _mic = on;
    } catch (e) {
      _toast('Mikrofon gagal: $e');
    }
    if (mounted) setState(() {});
    unawaited(_pushState());
  }

  Future<void> _setCam(bool on) async {
    final lp = _room?.localParticipant;
    if (lp == null) return;
    if (on && _isAndroid && !(await Permission.camera.request()).isGranted) {
      _toast('Izin kamera ditolak. Aktifkan di Pengaturan > Aplikasi > Sony Meet.');
      return;
    }
    try {
      await lp.setCameraEnabled(on);
      _cam = on;
    } catch (e) {
      _toast('Kamera gagal: $e');
    }
    if (mounted) setState(() {});
    unawaited(_pushState());
  }

  Future<void> _setShare(bool on) async {
    final lp = _room?.localParticipant;
    if (lp == null) return;
    if (!on) {
      try {
        await lp.setScreenShareEnabled(false);
      } catch (_) {}
      _share = false;
      await _stopBackground();
      if (mounted) setState(() {});
      unawaited(_pushState());
      return;
    }
    if ((_roomInfo['allow_share'] ?? 1).toString() == '0') {
      _toast(errorText('share_not_allowed'));
      return;
    }
    if (_isIOS) {
      _notice('Berbagi layar dari iPhone/iPad memerlukan versi App Store/TestFlight (akun Apple Developer). '
          'Untuk sementara presentasi dari iPad/iPhone gunakan Safari di dosenmarsono.estate/sonymeet.');
      return;
    }
    if (_isAndroid) {
      final granted = await Helper.requestCapturePermission();
      if (!granted) return;
      if (!await _startBackground()) {
        _toast('Layanan berbagi layar tidak bisa dijalankan. Izinkan notifikasi & nonaktifkan penghemat baterai untuk Sony Meet.');
        return;
      }
    }
    // Daftarkan dulu ke server (agar host & peserta lain langsung berlangganan layar kita).
    _share = true;
    try {
      await _api.call('state', {
        ..._auth,
        'state': {'audio': _mic, 'video': true, 'share': true},
        'hand': _hand,
      });
    } on ApiError catch (e) {
      _share = false;
      await _stopBackground();
      _toast(apiErrorText(e));
      if (mounted) setState(() {});
      return;
    }
    try {
      await lp.setScreenShareEnabled(true, captureScreenAudio: false).timeout(const Duration(seconds: 25));
      // Pastikan layar benar-benar terkirim (bukan hanya tombol yang menyala).
      final published = lp.videoTrackPublications.any((p) => p.source == TrackSource.screenShareVideo);
      if (!published) throw 'layar belum terkirim ke server video';
      _toast('Layar Anda sedang dibagikan. Buka PowerPoint/WPS/PDF lalu presentasikan.');
    } catch (e) {
      _share = false;
      try {
        await lp.setScreenShareEnabled(false);
      } catch (_) {}
      await _stopBackground();
      unawaited(_pushState());
      _shareFailed('$e');
    }
    if (mounted) setState(() {});
  }

  Future<bool> _startBackground() async {
    if (!_isAndroid) return true;
    if (_bgOn) return true;
    try {
      await Permission.notification.request();
      final cfg = FlutterBackgroundAndroidConfig(
        notificationTitle: 'Sony Meet',
        notificationText: 'Sedang berbagi layar ke kelas',
        notificationImportance: AndroidNotificationImportance.normal,
        notificationIcon: AndroidResource(name: 'ic_launcher', defType: 'mipmap'),
      );
      var ok = await FlutterBackground.initialize(androidConfig: cfg);
      if (!ok) {
        await Future<void>.delayed(const Duration(seconds: 1));
        ok = await FlutterBackground.initialize(androidConfig: cfg);
      }
      if (!ok) return false;
      _bgOn = await FlutterBackground.enableBackgroundExecution();
      return _bgOn;
    } catch (_) {
      return false;
    }
  }

  Future<void> _stopBackground() async {
    if (!_isAndroid || !_bgOn) return;
    _bgOn = false;
    try {
      await FlutterBackground.disableBackgroundExecution();
    } catch (_) {}
  }

  Future<void> _toggleHand() async {
    _hand = !_hand;
    setState(() {});
    await _pushState();
  }

  Future<void> _sendChat(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    try {
      final r = await _api.call('send', {..._auth, 'type': 'chat', 'body': {'text': t}});
      final id = (r['id'] as num?)?.toInt();
      if (id != null) _seenMsg.add(id);
      _chat.value = [..._chat.value, ChatMsg(widget.name, t, mine: true)];
    } on ApiError catch (e) {
      _toast(apiErrorText(e));
    }
  }

  Future<void> _leave() async {
    if (_amHost) return _leaveAsHost();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari rapat?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Keluar')),
        ],
      ),
    );
    if (ok != true) return;
    await _cleanup(callLeave: true);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _cleanup({required bool callLeave}) async {
    _leaving = true;
    _ended = true;
    _pollTimer?.cancel();
    _scrWatch?.cancel();
    if (callLeave && _pid.isNotEmpty) {
      try {
        await _api.call('leave', _auth);
      } catch (_) {}
    }
    await _disposeRoom();
    await _stopBackground();
  }

  Future<void> _finish(String title, String msg, {required bool callLeave}) async {
    if (_ended) return;
    await _cleanup(callLeave: callLeave);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(msg),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  void _toast(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(s), duration: const Duration(seconds: 4)));
  }

  void _shareFailed(String detail) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Berbagi layar gagal'),
        content: SingleChildScrollView(
          child: Text('Layar belum bisa dibagikan.\n\n'
              'Di HP Xiaomi/Redmi/POCO: buka Pengaturan > Aplikasi > Sony Meet, lalu (1) Hemat baterai: Tanpa batasan, '
              '(2) Izin lainnya: aktifkan "Tampilkan pop-up saat berjalan di latar belakang", (3) aktifkan Notifikasi. '
              'Kemudian coba Bagikan lagi.\n\nRincian: $detail'),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  void _notice(String s) {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('📢 Pengumuman'),
        content: Text(s),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  // ---------------------------------------------------------------- kontrol host
  bool _hostWarned = false;

  Map<String, dynamic>? get _me {
    for (final p in _peers) {
      if (p['id'].toString() == _pid) return p;
    }
    return null;
  }

  /// Host bila server menandai sesi ini sebagai host (bendera 'host' = 1).
  bool get _amHost {
    final me = _me;
    if (me == null) return widget.isHost;
    return (me['host'] ?? 0).toString() == '1';
  }

  List<Map<String, dynamic>> get _waitingPeers =>
      _peers.where((p) => (p['status'] ?? '').toString() == 'waiting').toList();

  void _checkHostRole() {
    if (!widget.isHost || _hostWarned || _me == null) return;
    _hostWarned = true;
    if (!_amHost) {
      _notice('Anda masuk sebagai peserta biasa, bukan host. Ruang ini dibuat dari perangkat lain, '
          'sehingga kunci host-nya tidak tersimpan di HP ini. Buat ruang baru dari menu Host di aplikasi.');
    }
  }

  Future<void> _hostAct(String action, [Map<String, dynamic> extra = const {}, String? okText]) async {
    try {
      await _api.call(action, {..._auth, ...extra});
      if (okText != null) _toast(okText);
      _pv = -1; // minta daftar peserta terbaru
      _schedulePoll(immediate: true);
    } on ApiError catch (e) {
      _toast(apiErrorText(e));
    }
  }

  /// Perintah host. 'mute' & 'camoff' dieksekusi SERVER LiveKit (lk-bridge.php) seketika,
  /// tidak bergantung pada HP peserta — peserta web maupun aplikasi ikut terbisukan.
  Future<void> _hostCtl(String cmd, {String? to, String? text}) => _hostAct(
        'send',
        {
          'type': 'ctl',
          if (to != null) 'to': to,
          'body': {'cmd': cmd, if (text != null) 'text': text},
        },
        hostCtlDoneText(cmd, all: to == null),
      );

  Future<void> _openHostMenu() async {
    final waiting = _waitingPeers.length;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        void run(Future<void> Function() f) {
          Navigator.pop(ctx);
          unawaited(f());
        }

        return SafeArea(
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('Menu Host · ID ${widget.code}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            ListTile(
              leading: const Icon(Icons.how_to_reg),
              title: Text('Izinkan semua yang menunggu ($waiting)'),
              enabled: waiting > 0,
              onTap: () => run(() => _hostAct('admit', {'target': 'all'})),
            ),
            ListTile(
              leading: const Icon(Icons.mic_off),
              title: const Text('Bisukan semua peserta'),
              onTap: () => run(() {
                _muteAllPkt();
                return _hostCtl('mute');
              }),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_off),
              title: const Text('Matikan kamera semua peserta'),
              onTap: () => run(() => _hostCtl('camoff')),
            ),
            ListTile(
              leading: const Icon(Icons.campaign),
              title: const Text('Kirim pengumuman'),
              onTap: () => run(_sendNotice),
            ),
            ListTile(
              leading: const Icon(Icons.stop_circle, color: Colors.red),
              title: const Text('Akhiri rapat untuk semua', style: TextStyle(color: Colors.red)),
              onTap: () => run(() => _endForAll(confirm: true)),
            ),
          ]),
        );
      },
    );
  }

  Future<void> _sendNotice() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pengumuman ke semua peserta'),
        content: TextField(controller: c, maxLines: 3, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Kirim')),
        ],
      ),
    );
    c.dispose();
    final t = (text ?? '').trim();
    if (t.isEmpty) return;
    await _hostCtl('notice', text: t);
  }

  Future<void> _endForAll({required bool confirm}) async {
    if (confirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Akhiri rapat untuk semua?'),
          content: const Text('Semua peserta akan dikeluarkan dari ruang ini.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Akhiri')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await _api.call('end', _auth);
    } on ApiError catch (e) {
      _toast(apiErrorText(e));
      return;
    }
    await _cleanup(callLeave: false);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _leaveAsHost() async {
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari rapat?'),
        content: const Text('Pilih "Akhiri untuk semua" bila kelas sudah selesai.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'leave'), child: const Text('Keluar saja')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, 'end'),
              child: const Text('Akhiri untuk semua')),
        ],
      ),
    );
    if (v == 'end') {
      await _endForAll(confirm: false);
    } else if (v == 'leave') {
      await _cleanup(callLeave: true);
      if (mounted) Navigator.of(context).pop();
    }
  }

  Widget _peerMenu(Map<String, dynamic> p) {
    final id = p['id'].toString();
    final waiting = (p['status'] ?? '').toString() == 'waiting';
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, size: 20),
      onSelected: (v) {
        Navigator.of(context).pop(); // tutup daftar peserta
        switch (v) {
          case 'admit':
            unawaited(_hostAct('admit', {'target': id}));
          case 'remove':
            unawaited(_hostAct('remove', {'target': id}));
          case 'mute':
            unawaited(_hostCtl('mute', to: id));
          case 'camoff':
            unawaited(_hostCtl('camoff', to: id));
        }
      },
      itemBuilder: (_) => [
        if (waiting) const PopupMenuItem(value: 'admit', child: Text('Izinkan masuk')),
        if (!waiting) const PopupMenuItem(value: 'mute', child: Text('Bisukan')),
        if (!waiting) const PopupMenuItem(value: 'camoff', child: Text('Matikan kamera')),
        PopupMenuItem(value: 'remove', child: Text(waiting ? 'Tolak' : 'Keluarkan')),
      ],
    );
  }

  // ---------------------------------------------------------------- tampilan
  Set<String> get _hostIds =>
      _peers.where((p) => (p['host'] ?? 0).toString() == '1').map((p) => p['id'].toString()).toSet();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF111111),
        body: SafeArea(child: _status == 'in' ? _meetingView() : _waitingView()),
      ),
    );
  }

  Widget _waitingView() {
    final joining = _status == 'joining';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(color: Colors.white),
          const SizedBox(height: 24),
          Text(joining ? 'Menghubungkan…' : 'Menunggu host mengizinkan Anda masuk…',
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18)),
          const SizedBox(height: 8),
          Text('ID rapat: ${widget.code}', style: const TextStyle(color: Colors.white54)),
          const SizedBox(height: 28),
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _leave,
            child: const Text('Batal'),
          ),
        ]),
      ),
    );
  }

  Widget _meetingView() {
    final room = _room;
    final remotes = room?.remoteParticipants.values.toList() ?? <RemoteParticipant>[];
    final hosts = _hostIds;

    // 1) presentasi (layar dibagikan) selalu jadi panggung utama, layar penuh
    VideoTrack? stage;
    String stageLabel = '';
    bool stageIsScreen = false;
    String? stageOwner;
    // Publikasi layar dipertahankan selama masih ada, walau track-nya sesaat null/muted
    // (host menekan F5 / memperbesar jendela → browser menerbitkan ulang layar). Tanpa ini panggung
    // jatuh ke kamera dan presentasi tidak kembali.
    bool stageWaiting = false;
    for (final p in remotes) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source != TrackSource.screenShareVideo) continue;
        final t = pub.track;
        if (t is VideoTrack) {
          stage = t;
        } else {
          stageWaiting = true; // track baru belum tiba: tampilkan "menyambung ulang", bukan kamera
        }
        stageLabel = '${_label(p)} sedang presentasi';
        stageIsScreen = true;
        stageOwner = p.identity;
        _scrOwner = p.identity;
        break;
      }
      if (stageIsScreen) break;
    }
    if (stageIsScreen) {
      _scrGoneAt = null;
    } else if (_scrOwner != null) {
      // publikasi layar hilang sesaat (diterbitkan ulang): tahan 10 detik sebelum kembali ke kamera
      _scrGoneAt ??= DateTime.now();
      if (DateTime.now().difference(_scrGoneAt!).inSeconds < 10) {
        stageIsScreen = true;
        stageOwner = _scrOwner;
        stageLabel = 'Presentasi';
      } else {
        _scrOwner = null;
        _scrGoneAt = null;
      }
    }
    // 2) tanpa presentasi: kamera host (dosen)
    if (stage == null && !stageIsScreen) {
      final ordered = [
        ...remotes.where((p) => hosts.contains(p.identity)),
        ...remotes.where((p) => !hosts.contains(p.identity)),
      ];
      for (final p in ordered) {
        final t = _camTrack(p);
        if (t != null) {
          stage = t;
          stageLabel = _label(p);
          stageOwner = p.identity;
          break;
        }
      }
    }

    // film strip: semua kamera lain yang menyala (+ kamera sendiri)
    final strip = <Widget>[];
    final lp = room?.localParticipant;
    if (lp != null) {
      final myCam = _camTrack(lp);
      if (myCam != null) strip.add(_tile(myCam, 'Anda', mirror: true));
    }
    for (final p in remotes) {
      if (p.identity == stageOwner && !stageIsScreen) continue;
      final t = _camTrack(p);
      if (t != null) strip.add(_tile(t, _label(p), speaking: p.isSpeaking));
    }

    final count = math.max(_peers.length, remotes.length + 1);
    final title = (_roomInfo['title'] ?? '').toString();

    return Column(children: [
      // bar atas: ID rapat selalu terlihat
      Container(
        color: Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          const Icon(Icons.verified_user, color: Colors.greenAccent, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(title.isEmpty ? 'ID: ${widget.code}' : '$title · ID: ${widget.code}',
                overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
          const Icon(Icons.people, color: Colors.white70, size: 16),
          const SizedBox(width: 4),
          Text('$count', style: const TextStyle(color: Colors.white70)),
        ]),
      ),
      if (_banner != null)
        Container(
          width: double.infinity,
          color: Colors.orange.shade800,
          padding: const EdgeInsets.all(6),
          child: Text(_banner!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
      if (strip.isNotEmpty && stageIsScreen)
        SizedBox(height: 86, child: ListView(scrollDirection: Axis.horizontal, children: strip)),
      Expanded(
        child: (_slide != null || (_canSlide && _slideHost))
            ? SlideView(
                key: _slideKey,
                base: _api.base,
                auth: _auth,
                slide: _slide ?? const <String, dynamic>{},
                host: _canSlide,
                onHostEvent: _onSlideHost,
              )
            : stage != null
            ? Stack(children: [
                Positioned.fill(
                  child: stageIsScreen
                      // geser/cubit untuk memperbesar slide
                      ? InteractiveViewer(
                          maxScale: 5,
                          child: VideoTrackRenderer(stage, key: ValueKey('scr-${stage.sid}'), fit: VideoViewFit.contain))
                      : VideoTrackRenderer(stage, fit: VideoViewFit.contain),
                ),
                Positioned(left: 8, bottom: 8, child: _nameChip(stageLabel)),
                if (stageWaiting)
                  Positioned(top: 8, left: 0, right: 0, child: Center(child: _nameChip('Menyambung ulang layar presentasi…'))),
              ])
            : stageIsScreen
            ? Center(
                child: Text('Menyambung ulang layar presentasi…${_scrDiag.isEmpty ? '' : '\n$_scrDiag'}',
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)))
            : Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_share ? Icons.screen_share : Icons.videocam_off, color: Colors.white38, size: 56),
                  const SizedBox(height: 10),
                  Text(_share ? 'Anda sedang membagikan layar' : (_amHost ? 'Anda host — nyalakan kamera atau bagikan layar' : 'Menunggu video host…'),
                      style: const TextStyle(color: Colors.white54)),
                ]),
              ),
      ),
      if (strip.isNotEmpty && !stageIsScreen)
        SizedBox(height: 110, child: ListView(scrollDirection: Axis.horizontal, children: strip)),
      _controls(),
    ]);
  }

  String _label(Participant p) {
    final n = p.name.isNotEmpty ? p.name : p.identity;
    return _hostIds.contains(p.identity) ? '$n (Host)' : n;
  }

  VideoTrack? _camTrack(Participant p) {
    for (final pub in p.videoTrackPublications) {
      if (pub.source == TrackSource.camera && pub.track != null && !pub.muted) {
        return pub.track as VideoTrack;
      }
    }
    return null;
  }

  Widget _tile(VideoTrack t, String label, {bool mirror = false, bool speaking = false}) {
    return Container(
      width: 140,
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: speaking ? Colors.greenAccent : Colors.white12, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        Positioned.fill(
          child: VideoTrackRenderer(t,
              fit: VideoViewFit.contain, mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off),
        ),
        Positioned(left: 4, bottom: 4, right: 4, child: _nameChip(label, small: true)),
      ]),
    );
  }

  Widget _nameChip(String s, {bool small = false}) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 4 : 8, vertical: 2),
        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
        child: Text(s,
            overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: small ? 10 : 12)),
      );

  Widget _controls() {
    Widget btn(IconData icon, String label, VoidCallback onTap, {Color? color, int badge = 0}) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                child: Icon(icon, color: color ?? Colors.white, size: 26),
              ),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10)),
            ]),
          ),
        ),
      );
    }

    return Container(
      color: Colors.black,
      child: Row(children: [
        btn(_mic ? Icons.mic : Icons.mic_off, _mic ? 'Bisukan' : 'Mikrofon', () => _setMic(!_mic),
            color: _mic ? Colors.white : Colors.redAccent),
        btn(_cam ? Icons.videocam : Icons.videocam_off, _cam ? 'Kamera' : 'Kamera', () => _setCam(!_cam),
            color: _cam ? Colors.white : Colors.redAccent),
        btn(_share ? Icons.stop_screen_share : Icons.screen_share, _share ? 'Stop Layar' : 'Bagikan',
            () => _setShare(!_share),
            color: _share ? Colors.greenAccent : Colors.white),
        if (_canSlide)
          btn(Icons.slideshow, 'File', () => setState(() => _slideHost = !_slideHost),
              color: (_slideHost || _slide != null) ? Colors.greenAccent : Colors.white),
        btn(Icons.back_hand, _hand ? 'Turunkan' : 'Tangan', _toggleHand,
            color: _hand ? Colors.amber : Colors.white),
        btn(Icons.chat_bubble, 'Chat', _openChat, badge: _unread),
        btn(Icons.people, 'Peserta', _openPeople, badge: _amHost ? _waitingPeers.length : 0),
        if (_amHost) btn(Icons.admin_panel_settings, 'Host', _openHostMenu, color: Colors.amber),
        btn(Icons.call_end, 'Keluar', _leave, color: Colors.redAccent),
      ]),
    );
  }

  Future<void> _openChat() async {
    setState(() {
      _chatOpen = true;
      _unread = 0;
    });
    final input = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Chat', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            Expanded(
              child: ValueListenableBuilder<List<ChatMsg>>(
                valueListenable: _chat,
                builder: (_, list, __) => ListView.builder(
                  reverse: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final m = list[list.length - 1 - i];
                    return ListTile(
                      dense: true,
                      title: Text(m.mine ? 'Anda' : (m.priv ? '${m.name} (pribadi)' : m.name),
                          style: TextStyle(fontWeight: FontWeight.bold, color: m.mine ? _blue : null)),
                      subtitle: Text(m.text),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (v) {
                      _sendChat(v);
                      input.clear();
                    },
                    decoration: const InputDecoration(hintText: 'Tulis pesan…', border: OutlineInputBorder()),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: _blue),
                  onPressed: () {
                    _sendChat(input.text);
                    input.clear();
                  },
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
    input.dispose();
    if (mounted) setState(() => _chatOpen = false);
  }

  Future<void> _openPeople() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final list = [..._peers]..sort((a, b) =>
            ((b['hand'] ?? 0) as num).compareTo((a['hand'] ?? 0) as num));
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text('Peserta (${list.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          ),
          for (final p in list)
            ListTile(
              dense: true,
              leading: Icon((p['host'] ?? 0).toString() == '1' ? Icons.star : Icons.person),
              title: Text('${p['name']}${p['id'].toString() == _pid ? ' (Anda)' : ''}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if ((p['hand'] ?? 0).toString() == '1') const Icon(Icons.back_hand, color: Colors.amber, size: 18),
                Icon(_peerFlag(p, 'audio') ? Icons.mic : Icons.mic_off, size: 18),
                Icon(_peerFlag(p, 'video') ? Icons.videocam : Icons.videocam_off, size: 18),
                if (_peerFlag(p, 'share')) const Icon(Icons.screen_share, size: 18, color: Colors.green),
                if (_amHost && p['id'].toString() != _pid) _peerMenu(p),
              ]),
            ),
        ]);
      },
    );
  }

  bool _peerFlag(Map<String, dynamic> p, String k) {
    final s = p['state'];
    return s is Map && s[k] == true;
  }
}
