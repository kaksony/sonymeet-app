// Tampilan presentasi FILE (PDF / Word / Excel / PowerPoint) yang dibagikan host dari versi web.
// Berkas diunduh sekali lalu dirender di HP (bukan video), memakai halaman slideview.html milik server.
// Halaman rapat mengirim status slide ke sini (ruang → page) dan halaman yang berpindah seketika (data-packet).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class SlideView extends StatefulWidget {
  const SlideView({super.key, required this.base, required this.auth, required this.slide});

  /// Alamat server berakhiran '/', mis. https://dosenmarsono.estate/sonymeet/
  final String base;

  /// {room, pid, token} milik peserta ini.
  final Map<String, dynamic> auth;

  /// Status slide dari server: {id, name, page, pages}.
  final Map<String, dynamic> slide;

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
      }))
      ..loadRequest(Uri.parse('${widget.base}slideview.html#$frag'));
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
