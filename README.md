# Sony Meet — Aplikasi Native (Android & iOS)

Aplikasi peserta (mahasiswa/dosen tamu) untuk **Sony Meet** milik Kak Sony.
Aplikasi ini **memakai server yang sudah ada**: `api.php` di `dosenmarsono.estate/sonymeet/`
(ruang, ruang tunggu, chat, absensi) dan **LiveKit di VPS** `live.dosenmarsono.estate` (video/audio).
Tidak ada server baru, dan versi web tetap berjalan seperti biasa.

## Masalah yang diselesaikan

| # | Keluhan | Penyelesaian |
|---|---------|--------------|
| 1, 7 | >25 peserta terpental, jaringan terasa berat | Aplikasi polling ke hosting tiap 5 detik (web 1,5–3,5 dtk); perintah penting lewat LiveKit. Server web: polling 2,5/5 dtk, batas timeout 120 dtk |
| 2, 9 | Android/iPhone non-host tidak bisa berbagi PPT | Android: berbagi layar native (MediaProjection + layanan latar depan) — buka PPT/WPS/PDF lalu presentasikan |
| 3 | Kamera iPhone pipih / Android wajah kebesaran | Video ditampilkan utuh (`contain`), tidak dipotong — di aplikasi & di web |
| 4 | Aplikasi tertutup sendiri | Layar dijaga menyala (wakelock), sambung ulang otomatis + token baru |
| 5 | Host tidak bisa membisukan / mematikan kamera | Bisukan & "Kamera Off" kini dieksekusi **server LiveKit** (seketika, tidak bergantung HP peserta) |
| 6 | Mikrofon menyala sendiri | Bug web diperbaiki (pemulihan audio dulu membuat mic baru dalam keadaan ON). Di aplikasi, mic hanya menyala bila ditekan |

## Perbaikan keluhan 1 Desember 2026

| # | Keluhan | Penyelesaian |
|---|---|---|
| 1 | Wajah di kamera kebesaran | Kamera direkam 4:3 (sudut pandang penuh sensor), bukan 16:9 yang memotong kiri-kanan saat HP tegak |
| 2 | Suara noise / pecah | High-pass filter + peredam bising + voice isolation; DTX dimatikan (awal kata tidak terpotong); RED aktif; audio prioritas bandwidth tertinggi |
| 3 | Lag saat banyak yang masuk; host bisukan/matikan kamera | Polling dengan jeda acak (tidak serentak), tampilan digambar ulang maks. 4x/detik; bisukan & kamera off tetap dieksekusi server LiveKit + konfirmasi ke host |
| 4 | Buat ruang gagal | Percobaan ulang otomatis 3x saat sinyal putus/server sibuk; cek password ganda saat "Mulai" dihapus; password salah langsung diberi tahu |

## Cara build APK gratis (GitHub Actions)

Mahasiswa **tidak pernah** berurusan dengan GitHub. Mereka cukup membuka
**https://dosenmarsono.estate/sonymeet/app/** → Unduh → Instal.

Langkah untuk Bapak (sekali saja):
1. github.com → **New repository** → nama `sonymeet-app` → pilih **Public** → Create.
   (Publik agar hosting bisa mengambil APK tanpa kata sandi. Kunci APK tidak ada di repo, jadi aman.)
2. Klik **uploading an existing file** → seret **seluruh isi** folder ini (termasuk `.github`) → **Commit changes**.
3. **Settings → Secrets and variables → Actions → New repository secret**
   Name: `SM_KEYSTORE_B64` · Secret: tempel seluruh isi file `KUNCI-APK-SonyMeet.txt` → Add secret.
4. Tab **Actions** → *Build Sony Meet* → **Run workflow** (±10–15 menit sampai centang hijau).
5. Selesai. Halaman unduh di hosting otomatis menyalin APK terbaru dari GitHub (`sync.php`, tiap 10 menit).
   Setiap ada perbaikan kode berikutnya, APK di halaman unduh ikut diperbarui sendiri.

Simpan `KUNCI-APK-SonyMeet.txt` baik-baik (jangan dibagikan). Tanpa kunci yang sama,
HP mahasiswa tidak bisa memperbarui aplikasi tanpa uninstall dulu.

Jika langkah build gagal (tanda silang merah), buka langkah yang merah, salin log terakhirnya, dan kirim ke Claude.

## Pembaruan kecil tanpa unduh ulang APK (Shorebird)

Perubahan **kode Dart** (menu, tampilan, logika) dikirim sebagai *patch* berukuran KB lewat
[Shorebird](https://shorebird.dev). Aplikasi mengunduhnya diam-diam saat dibuka, lalu muncul pop-up
**"Pembaruan kecil sudah siap"** → *Terapkan* → aplikasi tertutup → buka lagi, pembaruan aktif.

**Penting:** patch hanya bisa masuk ke APK yang dibuat dengan `shorebird release`. APK yang sekarang
terpasang di HP mahasiswa (dibuat dengan `flutter build apk`) **tidak bisa** menerima patch, jadi
mahasiswa perlu memasang **satu kali lagi** APK lengkap (rilis Shorebird pertama). Pop-up
"Segera update firmware" di aplikasi lama akan mengarahkan mereka. Setelah itu cukup patch.

Langkah untuk Bapak (sekali saja):
1. Pasang Shorebird CLI (PowerShell):
   `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser; iwr -UseBasicParsing 'https://raw.githubusercontent.com/shorebirdtech/install/main/install.ps1' | iex`
2. `shorebird login` (masuk dengan akun Google/GitHub).
3. Di folder proyek: `shorebird init` → membuat `shorebird.yaml` dan menambahkannya ke `assets` di `pubspec.yaml`.
   Tambahkan baris `auto_update: false` ke `shorebird.yaml` (aplikasi yang mengatur unduhan & pop-up-nya sendiri).
   Commit `shorebird.yaml` dan `pubspec.yaml` (`app_id` di dalamnya bukan rahasia).
4. console.shorebird.dev → Settings organisasi → **Service accounts** → buat akun (peran Developer) → **Create key**.
   GitHub → Settings → Secrets and variables → Actions → secret baru `SHOREBIRD_TOKEN` = kunci tadi.
   (Token lama dari `shorebird login:ci` sudah tidak berlaku sejak 1 Oktober 2026.)
5. Push ke main. Run pertama otomatis membuat **APK baru** (rilis Shorebird pertama, tag `v1.0.N`).

Sesudahnya:
| Jenis perubahan | Cara |
|---|---|
| Kode Dart saja (`lib/`) | Push ke main → otomatis jadi **patch** (KB) |
| Tambah/ubah plugin, izin, `ci/patch_platform.py`, folder android, aset/ikon, versi Flutter | Actions → Run workflow → **mode: release** (APK baru) |

Bila sebuah push ternyata mengubah bagian native, langkah patch berhenti dengan galat (aman, tidak ada
yang terkirim) — jalankan ulang dengan mode *release*.
Paket gratis Shorebird: 5.000 pemasangan patch per bulan (1 patch × 1 HP = 1 pemasangan).
APK rilis Shorebird berisi arm + arm64 dalam satu berkas (lebih besar dari APK arm64 lama, tapi hanya sekali).

## iPhone / iPad
Apple tidak mengizinkan aplikasi dipasang di luar App Store/TestFlight tanpa **Apple Developer Program**
(berbayar per tahun). Workflow tetap menyediakan build iOS tanpa tanda tangan (Actions → Run workflow → centang *ios*),
tetapi file itu baru bisa dipasang setelah ada akun Apple Developer. Sementara itu, pengguna iPhone/iPad
masuk lewat Safari seperti biasa (presentasi dari iPad lewat Safari sudah berjalan).

## Catatan teknis
- Alamat server diambil aplikasi dari `https://dosenmarsono.estate/sonymeet/app/server.json`.
  Pindah VPS = ubah satu baris di file itu; aplikasi di semua HP ikut otomatis.
- Ganti server manual (darurat): tekan lama logo di halaman Gabung.
- `server/lk-bridge.php` = salinan file yang sudah terpasang di hosting (jembatan api.php → LiveKit).
