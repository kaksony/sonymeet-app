// Tampilan "Update Firmware": tombol Pengaturan bertanda merah, pop-up ala Dynamic Island di tepi atas layar,
// dan lembar Pengaturan berisi menu Update Firmware.
import 'dart:async';

import 'package:flutter/material.dart';

import 'update.dart';

const _blue = Color(0xFF0B5CFF);

/// Titik merah di pojok ikon (penanda ada pembaruan).
class UpdateBadge extends StatelessWidget {
  const UpdateBadge({super.key, required this.show, required this.child});
  final bool show;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!show) return child;
    return Stack(clipBehavior: Clip.none, children: [
      child,
      Positioned(
        top: -1,
        right: -1,
        child: Container(
          key: const Key('update-badge'),
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            color: Colors.red,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 1.5),
          ),
        ),
      ),
    ]);
  }
}

/// Tombol Pengaturan (ikon roda gigi) — bertitik merah bila ada update firmware.
class SettingsButton extends StatelessWidget {
  const SettingsButton({super.key});

  @override
  Widget build(BuildContext context) {
    final u = UpdateController.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) => IconButton(
        tooltip: 'Pengaturan',
        icon: UpdateBadge(show: u.available || u.patchReady, child: const Icon(Icons.settings_outlined, size: 26)),
        onPressed: () => showSettingsSheet(context),
      ),
    );
  }
}

/// Lembar "Pengaturan" dari bawah layar. Memeriksa pembaruan otomatis bila data sudah lama.
Future<void> showSettingsSheet(BuildContext context) {
  final u = UpdateController.instance;
  u.check(); // lewati bila baru saja diperiksa
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListenableBuilder(
        listenable: u,
        builder: (ctx, _) {
          final l = u.latest;
          final has = u.available;
          final String sub;
          if (has && l != null) {
            sub = 'Versi baru ${l.name} tersedia (terpasang: ${u.installedLabel}).';
          } else if (u.patchStage == PatchStage.downloading) {
            sub = 'Mengunduh pembaruan kecil…';
          } else if (u.patchReady) {
            sub = 'Pembaruan kecil sudah diunduh. Buka ulang aplikasi untuk menerapkannya.';
          } else if (u.checking) {
            sub = 'Memeriksa pembaruan…';
          } else if (u.failed) {
            sub = 'Belum bisa memeriksa. Periksa koneksi internet lalu coba lagi.';
          } else {
            sub = 'Aplikasi sudah versi terbaru${u.installedLabel.isEmpty ? '' : ' (${u.installedLabel})'}.';
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Pengaturan', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: UpdateBadge(
                    show: has || u.patchReady, child: const Icon(Icons.system_update_alt, color: _blue, size: 30)),
                title: const Text('Update Firmware', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(sub),
                trailing: u.checking
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : IconButton(
                        tooltip: 'Periksa pembaruan',
                        icon: const Icon(Icons.refresh),
                        onPressed: () => u.check(force: true),
                      ),
              ),
              if (has) ...[
                const SizedBox(height: 4),
                if (u.stage == InstallStage.downloading) ...[
                  LinearProgressIndicator(value: u.percent > 0 ? u.percent / 100 : null),
                  const SizedBox(height: 8),
                  Text('Mengunduh pembaruan… ${u.percent}%', style: const TextStyle(fontWeight: FontWeight.w600)),
                ] else if (u.stage == InstallStage.installing) ...[
                  const Text('Layar pemasang Android terbuka — ketuk "Instal", lalu buka lagi Sony Meet.',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ] else ...[
                  if (u.stage == InstallStage.error)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(u.installError, style: const TextStyle(color: Colors.red)),
                    ),
                  FilledButton.icon(
                    onPressed: u.install,
                    style: FilledButton.styleFrom(backgroundColor: _blue, minimumSize: const Size.fromHeight(48)),
                    icon: const Icon(Icons.download),
                    label: const Text('Update sekarang'),
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Segera perbarui firmware agar kelas live berjalan lancar. Pertama kali, Android meminta izin '
                  '"Izinkan dari sumber ini" — aktifkan, lalu ketuk Instal. Tanda merah hilang otomatis setelah terpasang.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                if (!u.busy)
                  TextButton(
                    onPressed: () => u.install(full: true),
                    child: const Text('HP lama / gagal terpasang? Unduh versi lengkap'),
                  ),
              ],
              if (!has && u.patchReady) ...[
                const SizedBox(height: 4),
                FilledButton.icon(
                  onPressed: u.applyPatch,
                  style: FilledButton.styleFrom(backgroundColor: _blue, minimumSize: const Size.fromHeight(48)),
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Terapkan sekarang'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Aplikasi akan tertutup. Buka lagi Sony Meet — pembaruan langsung aktif, tanpa unduh ulang aplikasi.',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ]),
          );
        },
      ),
    ),
  );
}

/// Pop-up pemberitahuan ala Dynamic Island: turun dari tepi atas layar (di bawah poni/kamera/Dynamic Island),
/// otomatis hilang setelah [stay]. Ketuk = buka Pengaturan; "Update" = langsung unduh & pasang; "Nanti" = tutup
/// sampai aplikasi dibuka lagi (selama update belum terpasang, pop-up ini muncul setiap aplikasi dibuka).
/// Letakkan sebagai anak TERAKHIR dari sebuah Stack agar berada di atas semua tampilan lain.
class UpdateIsland extends StatefulWidget {
  const UpdateIsland({super.key, required this.onOpen, this.stay = const Duration(seconds: 15)});
  final VoidCallback onOpen;
  final Duration stay;

  @override
  State<UpdateIsland> createState() => _UpdateIslandState();
}

class _UpdateIslandState extends State<UpdateIsland> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    reverseDuration: const Duration(milliseconds: 300),
  );
  late final Animation<Offset> _slide = Tween<Offset>(begin: const Offset(0, -1.6), end: Offset.zero)
      .animate(CurvedAnimation(parent: _ctl, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn));
  UpdateController get _u => UpdateController.instance;
  bool _announced = false; // satu kali per pembukaan aplikasi
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _u.addListener(_maybeShow);
    _maybeShow();
  }

  @override
  void dispose() {
    _u.removeListener(_maybeShow);
    _hide?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  void _maybeShow() {
    if (_announced || !(_u.shouldAnnounce() || _u.shouldAnnouncePatch())) return;
    if (!mounted) return;
    _announced = true;
    _ctl.forward();
    _hide?.cancel();
    _hide = Timer(widget.stay, _close);
  }

  void _close() {
    _hide?.cancel();
    if (mounted) _ctl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top; // tinggi poni / lubang kamera / Dynamic Island
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (context, _) {
          if (_ctl.isDismissed) return const SizedBox.shrink(); // tidak ada apa pun di layar saat tersembunyi
          final name = _u.latest?.name ?? '';
          final full = _u.available; // APK baru diutamakan; selain itu = patch kecil siap
          return IgnorePointer(
            ignoring: _ctl.status == AnimationStatus.reverse,
            child: FadeTransition(
              opacity: _ctl,
              child: SlideTransition(
                position: _slide,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, top + 6, 16, 0),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Material(
                        color: Colors.black,
                        elevation: 10,
                        borderRadius: BorderRadius.circular(30),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            _close();
                            widget.onOpen();
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                            child: Row(children: [
                              const UpdateBadge(
                                  show: true, child: Icon(Icons.system_update_alt, color: Colors.white, size: 26)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(full ? 'Segera update firmware HP Anda' : 'Pembaruan kecil sudah siap',
                                        style: const TextStyle(
                                            color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                                    Text(
                                        full
                                            ? 'Versi $name tersedia · ketuk untuk memperbarui'
                                            : 'Ketuk Terapkan, lalu buka lagi Sony Meet',
                                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  _u.snooze();
                                  _close();
                                },
                                child: const Text('Nanti', style: TextStyle(color: Colors.white70)),
                              ),
                              FilledButton(
                                onPressed: () {
                                  _close();
                                  if (full) {
                                    _u.install();
                                    widget.onOpen();
                                  } else {
                                    _u.applyPatch();
                                  }
                                },
                                style: FilledButton.styleFrom(
                                    backgroundColor: Colors.red, visualDensity: VisualDensity.compact),
                                child: Text(full ? 'Update' : 'Terapkan'),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
