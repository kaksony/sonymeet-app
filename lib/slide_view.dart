// Tampilan presentasi FILE (PDF / Word / Excel / PowerPoint) yang dibagikan host dari versi web.
// Berkas diunduh sekali lalu dirender di HP (bukan video), memakai halaman slideview.html milik server.
// Halaman rapat mengirim status slide ke sini (ruang → page) dan halaman yang berpindah seketika (data-packet).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'slide_host_html.dart';

class SlideView extends StatefulWidget {
  const SlideView({
    super.key,
    required this.base,
    required this.auth,
    required this.slide,
    this.host = false,
    this.onHostEvent,
  });

  /// Alamat server berakhiran '/', mis. https://dosenmarsono.estate/sonymeet/
  final String base;

  /// {room, pid, token} milik peserta ini.
  final Map<String, dynamic> auth;

  /// Status slide dari server: {id, name, page, pages}.
  final Map<String, dynamic> slide;

  /// Mode host: bisa memilih berkas, mengunggah, memindah halaman dan menghentikan presentasi.
  final bool host;

  /// Kabar dari halaman host: {t:'pg', d:{id,page[,sc]}} atau {t:'off'}.
  final void Function(Map<String, dynamic> event)? onHostEvent;

  @override
  State<SlideView> createState() => SlideViewState();
}

class SlideViewState extends State<SlideView> {
  late final WebViewController _c;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    final a = widget.auth;
    final frag = 'room=${Uri.encodeComponent('${a['room'] ?? ''}')}'
        '&pid=${Uri.encodeComponent('${a['pid'] ?? ''}')}'
        '&token=${Uri.encodeComponent('${a['token'] ?? ''}')}';
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0B0B0D))
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
        _ready = true;
        _push(widget.slide);
      }));
    if (widget.host) {
      _c.addJavaScriptChannel('SmHost', onMessageReceived: (m) {
        try {
          final d = jsonDecode(m.message);
          if (d is Map) widget.onHostEvent?.call(Map<String, dynamic>.from(d));
        } catch (_) {}
      });
      final pc = _c.platform;
      if (pc is AndroidWebViewController) {
        unawaited(pc.setOnShowFileSelector(_pickFile));
      }
      unawaited(_c.loadHtmlString(kSlideHostHtml.replaceAll('__QS__', '$frag&host=1'), baseUrl: '${widget.base}slideview.html'));
    } else {
      unawaited(_c.loadRequest(Uri.parse('${widget.base}slideview.html#$frag')));
    }
  }

  /// Pemilih berkas untuk <input type=file> di halaman host.
  Future<List<String>> _pickFile(FileSelectorParams params) async {
    try {
      final r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'docx', 'xlsx', 'pptx'],
      );
      final path = r?.files.single.path;
      if (path == null) return const [];
      return [Uri.file(path).toString()];
    } catch (_) {
      return const [];
    }
  }

  @override
  void didUpdateWidget(SlideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && !mapEquals(oldWidget.slide, widget.slide)) _push(widget.slide);
  }

  void _run(String js) {
    unawaited(_c.runJavaScript(js).catchError((Object _) {}));
  }

  void _push(Map<String, dynamic> s) => _run('window.smSync&&window.smSync(${jsonEncode(s)});');

  /// Paket halaman/gulir yang diterima seketika dari host (topic 'sm-slide').
  void pushData(String raw) {
    if (!_ready) return;
    _run('window.smData&&window.smData(${jsonEncode(raw)});');
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _c);
}
