# UnduhKu — Download Manager iOS

Download manager ala IDM untuk iPhone/iPad, dibangun dengan SwiftUI (iOS 16+).
Bahasa antarmuka: Bahasa Indonesia.

## Fitur

- **Tab Unduhan** — daftar unduhan aktif/antre/selesai/gagal, progress bar,
  kecepatan, ETA, ukuran terunduh/total, jeda/lanjut/batal/hapus, tambah URL
  manual (bisa tempel dari clipboard), antrean dengan batas unduhan bersamaan
  (default 3, atur 1–5 di Pengaturan).
- **Mesin multi-koneksi ala IDM** — server yang mendukung HTTP Range diunduh
  paralel dalam segmen (default 4 koneksi, atur 1–8), lalu digabung jadi satu
  file. Bila Range tidak didukung, otomatis jatuh ke satu koneksi. Jeda/lanjut
  mempertahankan progres tiap segmen (state tersimpan di disk, resume memakai
  Range dari posisi terakhir). Redirect, nama file dari
  `Content-Disposition`/URL, dan deteksi ukuran total ditangani.
- **Tab Browser** — WKWebView dengan address bar, back/forward/reload.
  Tautan file (zip, rar, 7z, pdf, mp4, mkv, mp3, apk, iso, dmg, exe, docx,
  xlsx, dll) dan respons `Content-Disposition: attachment` / MIME non-HTML
  ditawarkan untuk diunduh lewat mesin UnduhKu. Tekan lama tautan →
  **Unduh tautan**.
- **Tab File** — penjelajah folder unduhan aplikasi (folder + subfolder),
  buat folder, ganti nama, hapus, pindah, urutkan (nama/ukuran/tanggal),
  cari, buka file (QuickLook), putar video/audio (AVPlayer), lihat gambar,
  ekstrak `.zip`, bagikan lewat share sheet. File juga terlihat di aplikasi
  **Files** (`UIFileSharingEnabled`).
- **Tab Pengaturan** — koneksi per file, unduhan bersamaan, tema
  gelap/terang/sistem, tentang aplikasi.
- Notifikasi lokal saat unduhan selesai/gagal.

## Cara pasang (sideload)

IPA di [Release](https://github.com/sansandyy162-stack/unduhku/releases)
tidak ditandatangani (unsigned), jadi dipasang lewat sideload dengan Apple ID
gratis:

1. Unduh `UnduhKu.ipa` dari halaman Release.
2. Pasang lewat **AltStore** atau **Sideloadly** dari komputer, masuk dengan
   Apple ID kamu.
3. Di iPhone: **Pengaturan → Umum → VPN & Manajemen Perangkat** → percayai
   profil pengembang Apple ID kamu.
4. **Kedaluwarsa 7 hari**: aplikasi dari Apple ID gratis berhenti jalan
   setelah 7 hari dan harus di-refresh (AltStore bisa refresh otomatis saat
   satu Wi-Fi dengan komputer; Sideloadly pasang ulang manual). Data unduhan
   tidak hilang saat refresh selama aplikasi tidak dihapus.

## Batasan (jujur)

- **Tidak bisa menyegat unduhan Safari/aplikasi lain** seperti IDM di Windows.
  iOS mengunci itu; unduhan hanya berjalan dari dalam UnduhKu (tab Browser
  atau tempel URL).
- **Video streaming HLS (`m3u8`) tidak didukung** di v1. File video langsung
  (mp4/mkv/dll) bisa diunduh.
- **Background terbatas**: unduhan multi-segmen berjalan selama aplikasi
  aktif dan selama jatah background-task iOS (beberapa menit setelah aplikasi
  diminimalkan). Ini bukan background `URLSession` penuh karena tidak
  kompatibel dengan segmentasi manual. Untuk file besar, biarkan aplikasi
  terbuka.
- Situs yang butuh login/cookie khusus mungkin menolak unduhan langsung.

## Cara build

Proyek Xcode dibuat dengan [XcodeGen](https://github.com/yonaskolb/XcodeGen)
dari `project.yml`. Dependensi SPM: ZIPFoundation (ekstrak zip).

```bash
brew install xcodegen
xcodegen generate
open UnduhKu.xcodeproj
```

CI GitHub Actions (`.github/workflows/build.yml`, runner macOS) menjalankan
unit test di simulator, build Release `iphoneos` tanpa code signing, mengemas
`Payload/UnduhKu.ipa`, dan menerbitkannya ke GitHub Release.

Bundle ID: `com.masdien.unduhku` · Versi: 1.0.0

## Versi PWA (tanpa sideload)

Selain aplikasi native, ada versi PWA yang bisa langsung dipasang dari
browser tanpa komputer dan tanpa kedaluwarsa 7 hari:

**https://sansandyy162-stack.github.io/unduhku/**

Cara pasang di iPhone:

1. Buka URL di atas di **Safari**.
2. Ketuk tombol **Bagikan** (ikon kotak dengan panah ke atas).
3. Pilih **Tambahkan ke Layar Utama** → **Tambah**.
4. UnduhKu muncul di layar utama seperti aplikasi biasa.

Fitur PWA: tempel URL, progress + kecepatan + ETA, jeda/lanjut memakai
Range bila server mengizinkan, antrean unduhan, simpan/bagikan file selesai.
Kode sumbernya ada di folder `pwa/` dan di-deploy ke GitHub Pages lewat
`.github/workflows/pages.yml`.

Batasan PWA (jujur):

- **CORS**: browser melarang PWA mengambil file dari situs lain kecuali
  situsnya mengizinkan, dan hampir semua situs file/video tidak
  mengizinkan — tempel URL dari situs seperti itu akan gagal. Untuk
  unduhan dari situs mana pun, pakai aplikasi native di atas.
- **Harus tetap terbuka**: iOS menghentikan PWA di background, jadi
  aplikasi harus tetap terbuka di layar selama unduhan berjalan.
- **File sangat besar bisa gagal** karena batas memori dan kuota
  penyimpanan browser di iOS.
