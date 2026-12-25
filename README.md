<a name="atas"></a>

![Hanasou! — Bantu kamu ngobrol multibahasa](Documentation/Images/banner-id.png)

<h1 align="center">Hanasou!</h1>

<p align="center"><a href="https://github.com/xdevaja/Hanasou/releases/download/v1.0.0/Hanasou-1.0.0-arm64.dmg">Unduh Hanasou</a> · <a href="Distribution/Hanasou-Installation.pdf">Panduan instalasi</a> · <a href="https://github.com/xdevaja/Hanasou/releases/tag/v1.0.0">Catatan rilis</a></p>

<p align="center"><strong>Bahasa Indonesia</strong> · <a href="README.en.md">English</a></p>

## “Suaraku kedengeran, nggak?”

Kamu lagi ngobrol sama teman onlinemu terus bingung cara ngomongnya gimana?<br>Tahan <kbd>Option Kanan</kbd>, ucapkan kalimatnya, dan tada!

![Kamu bilang “Halo, suaraku kedengeran, nggak?” dan Hanasou! menampilkan “もしもし、声ちゃんと聞こえる？” beserta romaji “Moshimoshi, koe chanto kikoeru?”](Documentation/Images/demo-id.png)

Kamu bisa langsung baca terjemahannya tanpa perlu ganti aplikasi.

[Fitur](#apa-saja-yang-bisa-kamu-lakukan) · [Instalasi](#instalasi) · [Penyiapan awal](#pertama-kali-buka-hanasou) · [Shortcut](#shortcut) · [Tanya jawab](#tanya-jawab)

## Apa saja yang bisa kamu lakukan?

Hanasou! adalah aplikasi penerjemah gratis yang bisa kamu buka dari bar menu Mac. Kamu bisa langsung bicara atau mengetik.

- **Baca romaji.** Belum lancar baca huruf Jepang? Lihat cara bacanya di bawah terjemahan. Kalau lebih nyaman baca romaji dulu, kamu bisa memindahkannya ke atas.
- **Ganti gaya bicara.** Pakai preset santai saat ngobrol sama teman. Kalau perlu bahasa yang lebih sopan, tinggal ganti preset.
- **Cek ucapanmu.** Terjemahannya terasa aneh? Cek dulu apakah transkripnya sesuai dengan ucapanmu. Kamu juga bisa mengedit transkrip sebelum menerjemahkannya.
- **Lihat lagi hasilnya.** Terjemahannya keburu hilang? Tekan <kbd>Option Kiri</kbd> + <kbd>R</kbd> untuk menampilkannya lagi.

**Bisa untuk bahasa lain juga?** Bisa. Pilih bahasa Indonesia, Jepang, Inggris, Korea, Mandarin, Spanyol, Prancis, Jerman, Thai, Vietnam, dan Portugis.

## Instalasi

Kamu perlu Mac dengan **Apple silicon** (M1 atau lebih baru) dan **macOS 14 Sonoma** atau lebih baru.

1. Unduh Hanasou! 1.0, lalu buka file DMG.
2. Seret **Hanasou!** ke folder **Applications**.
3. Buka Hanasou! dari folder Applications.

<p align="center"><img src="Documentation/Images/installer.png" width="468" alt="Seret Hanasou! ke folder Applications di Finder"></p>

Sudah pakai Beta 1? Tutup Hanasou! dulu, lalu ganti aplikasi lama lewat Finder. Pengaturan dan riwayat tetap tersimpan.

Versi ini belum dinotarisasi oleh Apple. Kalau macOS tidak bisa memverifikasi aplikasi, ikuti langkah di [panduan instalasi](Distribution/Hanasou-Installation.pdf).

## Pertama kali buka Hanasou!

Pilih bahasa aplikasi, lalu tentukan bahasa asal dan bahasa tujuan. Misalnya, kalau kamu mau ngobrol seperti contoh di atas, pilih **Indonesia → Jepang**.

### 1. Pilih layanan terjemahan

Butuh terjemahan cepat saat ngobrol? Coba **Groq** dulu. Kalau mau menerjemahkan tanpa internet, pilih **Ollama**.

| Layanan | Biaya | Cara mulai |
| --- | --- | --- |
| **Groq (cloud)** | Gratis terbatas | Buat [API key di Groq](https://console.groq.com/keys). Klik **Hubungkan Groq…**, paste API key, pilih model, lalu klik **Simpan & gunakan**. |
| **Google Gemini (cloud)** | Gratis terbatas | Buat API key di [Google AI Studio](https://aistudio.google.com/apikey). Hubungkan Gemini, paste API key, lalu klik **Uji & lanjutkan**. |
| **Ollama (offline)** | Gratis | Instal dan buka [Ollama](https://ollama.com/download/mac). Klik **Kelola model…** untuk mengunduh model yang disarankan (sekitar 2,5 GB). |

Kuota gratis tergantung layanan, model, dan akunmu. Kalau sudah punya akun Cloudflare atau OpenRouter, kamu bisa memilihnya lewat **Penyedia lain**. Kamu juga bisa menambahkan layanan yang kompatibel dengan API OpenAI.

### 2. Mau bicara atau mengetik?

- **WhisperKit** bisa mendeteksi bahasa secara otomatis. Ukuran modelnya 648,4 MB.
- **Apple Speech** tersedia di macOS 26 atau lebih baru. Pilih bahasa asal yang didukung, lalu unduh modelnya kalau diminta.
- Pilih **Ketik saja** kalau kamu mau langsung mencoba tanpa mengunduh model suara.

<p align="center">
  <img src="Documentation/Images/translation-id.png" width="48%" alt="Pilihan layanan terjemahan">
  <img src="Documentation/Images/voice-id.png" width="48%" alt="Pilihan input suara dan Ketik saja">
</p>

### 3. Coba terjemahkan satu kalimat

Klik **Mulai menerjemahkan**. Coba ketik *“Tunggu sebentar, ya.”* lalu tekan <kbd>Return</kbd>. Kalau mau coba pakai suara, tutup kolom ketik dulu dengan <kbd>Esc</kbd>, lalu tahan <kbd>Option Kanan</kbd> sambil bicara.

Saat pertama kali pakai suara, macOS akan meminta izin mikrofon. Setelah memberi izin, tahan lagi <kbd>Option Kanan</kbd> untuk mulai bicara.

## Shortcut

| Fungsi | Shortcut bawaan |
| --- | --- |
| Terjemahkan ucapan | Tahan <kbd>Option Kanan</kbd> saat bicara, lalu lepas |
| Buka kolom ketik | <kbd>Option Kiri</kbd> + <kbd>Spasi</kbd> atau klik ikon あ di bar menu |
| Terjemahkan teks | <kbd>Return</kbd> untuk menerjemahkan, <kbd>Shift</kbd> + <kbd>Return</kbd> untuk baris baru |
| Lihat hasil terakhir | <kbd>Option Kiri</kbd> + <kbd>R</kbd> |
| Buka pengaturan | Klik kanan ikon あ di bar menu, lalu pilih **Pengaturan** |

Shortcut bentrok dengan aplikasi lain? Ganti lewat **Pengaturan → Pintasan**. Di sana kamu juga bisa mengatur tombol untuk merekam tanpa harus menahannya.

## Tanya jawab

<details>
<summary>Hanasou! sudah dibuka, kok nggak muncul di Dock?</summary>

Hanasou! ada di bar menu, di bagian atas layar Mac. Cari ikon balon percakapan berisi huruf あ. Klik untuk mengetik atau klik kanan untuk membuka menu.

</details>

<details>
<summary>Bisa dipakai tanpa internet?</summary>

Bisa. Pakai WhisperKit untuk mengenali ucapan dan Ollama untuk menerjemahkan. Unduh kedua modelnya dulu. Kalau cuma mengetik, kamu cukup mengunduh model Ollama.

</details>

<details>
<summary>Gimana caranya menampilkan transkrip di bawah terjemahan?</summary>

Buka **Pengaturan → Tampilan → Pop-up**, lalu aktifkan **Tampilkan transkrip di bawah terjemahan**. Teks ini hanya muncul kalau kamu pakai suara.

</details>

<details>
<summary>Kalau tadi pilih “Ketik saja”, nanti masih bisa pakai suara?</summary>

Bisa. Buka **Pengaturan → Suara**, lalu pilih WhisperKit atau Apple Speech kalau tersedia.

</details>

<details>
<summary>Kenapa riwayatnya hilang setelah aplikasi ditutup?</summary>

Kalau pengaturannya belum kamu ubah, Hanasou! menghapus riwayat saat kamu keluar dari aplikasi. Untuk menyimpan hingga 100 hasil terakhir, aktifkan **Simpan riwayat setelah keluar** di **Pengaturan → Umum**.

</details>

## Ikut berkontribusi

Ketemu bug atau punya ide fitur baru? [Buka issue](https://github.com/xdevaja/Hanasou/issues) dan ceritakan di sana. Kalau kamu melaporkan bug, tulis juga versi macOS dan versi Hanasou! yang kamu pakai, beserta langkah untuk memunculkan bug itu lagi.

Sebelum ikut menulis kode, baca [panduan kontribusi](CONTRIBUTING.md) dulu.

## Lisensi

Kode Hanasou! menggunakan [lisensi MIT](LICENSE). Terima kasih kepada tim [WhisperKit dan ArgmaxCore](Vendor/WhisperKit/LICENSE). Lisensi dan [pemberitahuan pihak ketiga](Vendor/WhisperKit/NOTICES) ikut disertakan dalam aplikasi.

---

<p align="center">
  <img src="Documentation/Images/icon.png" width="48" alt=""><br>
  <strong>Hanasou!</strong> oleh devaja<br>
  <a href="#atas">Kembali ke atas ↑</a>
</p>
