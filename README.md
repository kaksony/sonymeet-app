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
