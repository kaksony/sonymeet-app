/// Jumlah poll berturut-turut tanpa host sebelum peserta keluar otomatis.
/// Peserta polling ±6–7,5 detik, dan server baru menganggap host hilang setelah 25 detik,
/// jadi total ±50 detik — cukup lama agar host yang menekan F5 / koneksi putus sebentar tidak memicu keluar.
const int hostGonePolls = 4;

/// Hitung ulang penghitung "host hilang". [hostLive] dari `poll`: true/false (atau 1/0);
/// null = server lama tanpa data ini, tidak dihitung.
int nextHostGoneCount(Object? hostLive, {required String status, required bool amHost, required int count}) {
  if (hostLive == null || amHost || status != 'in') return 0;
  final live = hostLive == true || hostLive == 1 || hostLive == '1';
  return live ? 0 : count + 1;
}
