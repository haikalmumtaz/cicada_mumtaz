# Tahapan Pengujian Cicada Sebelum Meeting

Dokumen ini adalah panduan kerja dan catatan hasil untuk menguji Cicada secara bertahap sebelum digunakan dalam meeting sebenarnya. Kerjakan satu tahap pada satu waktu; keberhasilan build dan tes otomatis tidak membuktikan bahwa audio, terjemahan, atau routing sudah berfungsi secara end-to-end.

Rencana integrasi dan catatan perkembangan proyek tersedia di [rencana-integrasi-bahasa-indonesia.md](rencana-integrasi-bahasa-indonesia.md).

## Tujuan

- Menguji subtitle bahasa Inggris ke Bahasa Indonesia.
- Menguji ucapan Bahasa Indonesia yang ditranskripsikan, diterjemahkan ke bahasa Inggris, dan disuarakan.
- Memastikan jalur mikrofon virtual dapat direkam secara lokal sebelum digunakan dalam aplikasi meeting.
- Mengetahui komponen yang gagal, data yang dikirim, dan batasan yang masih ada.

## Aturan Sebelum Mulai

- Gunakan hanya sampel dan ucapan yang tidak sensitif dan telah disetujui pengguna. Jangan mencatat API key, rekaman pribadi, atau transkrip rahasia dalam dokumen ini, repo, atau log.
- Jangan mengunduh model, memasang BlackHole, mengubah konfigurasi sistem atau layanan, menjalankan server, atau mengirim audio/teks ke layanan eksternal tanpa persetujuan pengguna untuk tindakan tersebut.
- Pengenalan lokal tidak otomatis berarti terjemahan atau suara juga lokal. Periksa setiap provider dan kemungkinan data yang dikirim sebelum pengujian.
- Jangan menganggap koneksi ke oMLX, kemampuan model, kualitas terjemahan, atau routing audio telah terbukti sebelum diuji.
- Jangan gunakan fitur interpretasi untuk meeting penting sebelum pengujian dan pemeriksaan manusia selesai.
- Jika hasil berbeda dari yang diharapkan, catat gejalanya dan hentikan tahap terkait. Jangan diam-diam beralih ke provider cloud atau meneruskan pengujian dengan konfigurasi yang tidak diketahui.
- Izin mikrofon, audio sistem, Input Monitoring, dan instalasi driver diminta hanya saat diperlukan dan harus disetujui oleh pengguna.

## Status Awal

- [x] Xcode terpasang dan dipilih sebagai toolchain.
- [x] Build pengembangan berhasil: `build/Cicada.app`, dengan nama **Cicada Dev**.
- [x] `scripts/test.sh` lulus 390 tes dalam 55 suite; beberapa tes mikrofon dan evaluasi dilewati.
- [ ] Aplikasi dan seluruh tahapan runtime di bawah ini telah diuji.

Hasil di atas dicatat pada 7 Desember 2026. Ulangi build bila kode berubah sebelum pengujian. Build ini ditandatangani secara ad hoc dan bukan installer rilis.

## Catatan Sesi

Isi seperlunya sebelum setiap sesi dan hindari data sensitif.

| Informasi | Hasil |
| --- | --- |
| Tanggal dan penguji | Belum diisi |
| Versi/commit Cicada dan status perubahan kode | Belum diisi |
| Versi macOS dan perangkat | Belum diisi |
| Versi oMLX dan status server | Belum diperiksa |
| Model ASR dan kuantisasi, jika tersedia | Belum diperiksa |
| Provider/model terjemahan | Belum diperiksa |
| Sumber suara/output dan headphone | Belum diperiksa |
| Izin yang diberikan atau ditolak | Belum diperiksa |
| Data yang keluar perangkat dan tujuan | Belum diperiksa |

## Tahap 1: Periksa Konfigurasi

**Tujuan:** memastikan aplikasi dan pilihan yang dibutuhkan tersedia sebelum merekam atau mengirim data.

### Langkah

1. [x] Pastikan hasil build terbaru ada di `cicada_mumtaz/build/Cicada.app`; buka **Cicada Dev** melalui Finder.
2. [x] Periksa apakah aplikasi terbuka dan onboarding atau menu dapat diakses. Catat pesan error tanpa menyalin rahasia.
3. [ ] Periksa pilihan target subtitle dan pastikan Bahasa Indonesia tersedia. Periksa juga pilihan bahasa sumber untuk ucapan keluar dan bahasa Inggris sebagai target suara.
4. [ ] Catat provider terjemahan yang dipilih dan apakah endpoint-nya lokal atau eksternal. Jangan mengirim permintaan percobaan sampai tujuan dan persetujuannya jelas.
5. [x] Periksa pilihan pengenalan suara oMLX, alamat server, dan ID model yang dikonfigurasi. Catat ID model jika bukan informasi sensitif; jangan menyalin API key.
6. [x] Dengan persetujuan yang sesuai, periksa apakah server dan model ASR yang sudah tersedia siap digunakan. Jika server belum berjalan atau model belum ada, catat sebagai kendala; jangan menjalankan server atau mengunduh model secara diam-diam.
7. [ ] Periksa perangkat mikrofon, output suara, dan status BlackHole tanpa mengubah perangkat default sistem.
8. [ ] Catat izin yang diminta. Pengguna dapat menolak izin; tandai pengujian yang terpengaruh sebagai tertunda.

**Lulus jika:** aplikasi terbuka, pilihan bahasa yang diperlukan terlihat, dan provider serta status prasyarat dipahami. Server atau model yang belum tersedia harus dicatat sebagai kendala untuk tahap yang membutuhkannya, bukan dianggap lulus.

**Hasil dan kendala (8 Desember 2026):** aplikasi terbuka dan konfigurasi ASR oMLX dapat dites. Tombol **Test connection** memperoleh HTTP 200 dan katalog berisi 3 model. ID yang disimpan di Cicada adalah `mlx-community/whisper-large-v3-turbo-asr-8bit`; oMLX mencantumkan `whisper-large-v3-turbo-asr-8bit` dengan tipe `audio_stt`, sehingga koneksi dan jenis model terverifikasi setelah penanganan prefix. Ini hanya verifikasi katalog, bukan transkripsi audio. Bahasa subtitle terlihat Bahasa Indonesia pada screenshot sebelumnya, tetapi bagian Interpreting masih `English → English`; provider terjemahan, tujuan datanya, dan perangkat audio belum diperiksa. Tahap 1 **sebagian selesai**.

## Tahap 2: Subtitle Inggris ke Indonesia

**Tujuan:** memeriksa jalur audio masuk, pengenalan bahasa Inggris, dan subtitle Indonesia tanpa aplikasi meeting.

### Persiapan

- [ ] Pilih sampel audio bahasa Inggris yang tidak sensitif dan boleh dipakai; catat sumber serta teks referensinya jika tersedia.
- [ ] Pastikan pengguna menyetujui provider dan tujuan data untuk pengenalan serta terjemahan. Pengaturan lokal untuk satu tahap tidak menjamin tahap lain juga lokal.
- [ ] Pilih bahasa Inggris sebagai sumber atau mode yang sesuai, dan Bahasa Indonesia sebagai target subtitle.
- [ ] Berikan izin audio sistem hanya jika diperlukan dan disetujui.

### Langkah

1. [ ] Mulai fitur mendengarkan di Cicada, lalu putar satu kalimat pendek dari sampel melalui audio sistem.
2. [ ] Catat apakah teks sumber dan subtitle Indonesia muncul, serta apakah maknanya benar. Jangan menyimpan isi sensitif.
3. [ ] Ulangi dengan kalimat lebih panjang, jeda alami, istilah teknis, angka, dan nama yang tidak sensitif.
4. [ ] Perhatikan apakah subtitle sementara berubah, kalimat hilang atau muncul dua kali, dan hasil akhirnya tetap berurutan.
5. [ ] Ukur perkiraan jeda dari akhir ucapan hingga subtitle pertama dan final; tuliskan cara pengukuran dan apakah model sudah siap atau baru dimuat.
6. [ ] Hentikan pemutaran dan fitur mendengarkan setelah selesai.

**Lulus jika:** subtitle muncul berurutan dan dapat dipahami untuk sampel yang diuji; kesalahan penting dan jeda dicatat. Belum ada ambang numerik yang disepakati, jadi jangan menyimpulkan latensi memenuhi target hanya dari satu sampel.

**Hasil dan kendala:** Belum diuji.

## Tahap 3: Pengenalan Suara Indonesia

**Tujuan:** memeriksa transkrip Bahasa Indonesia sebelum menilai terjemahan dan suara.

### Persiapan

- [ ] Pastikan server oMLX dan model ASR yang mendukung Bahasa Indonesia tersedia dan siap, setelah tindakan yang diperlukan disetujui pengguna.
- [ ] Pilih mikrofon yang akan digunakan dan berikan izin hanya jika disetujui.
- [ ] Tentukan cara melihat transkrip melalui antarmuka atau alat uji yang tersedia. Bila transkrip tidak dapat diperiksa secara terpisah, catat keterbatasannya; jangan menganggap terjemahan sebagai bukti transkrip benar.
- [ ] Siapkan beberapa kalimat yang boleh diucapkan dan dicatat, termasuk kalimat formal, santai, istilah teknis, dan angka.

### Langkah

1. [ ] Ucapkan satu kalimat pendek dalam Bahasa Indonesia dan tunggu hasil transkripsi.
2. [ ] Bandingkan transkrip dengan kalimat yang diucapkan. Catat kata yang hilang, ditambah, atau salah terutama negasi dan angka.
3. [ ] Ulangi dengan gaya santai, misalnya: “Kayaknya perubahan yang kemarin belum di-push.”
4. [ ] Uji kalimat campuran Indonesia–Inggris, jeda di tengah kalimat, dan frasa yang lebih panjang.
5. [ ] Catat perkiraan waktu dari akhir ucapan hingga transkrip tersedia, termasuk kondisi model baru dimuat atau sudah siap.
6. [ ] Periksa apakah transkrip kosong, terpotong, berulang, atau muncul ketika tidak ada ucapan.

**Lulus jika:** transkrip dapat diperiksa dan cukup benar untuk sampel yang diuji, dengan kesalahan dan jeda dicatat. Kualitas slang, aksen, dan kondisi lain di luar sampel tetap belum terbukti.

**Hasil dan kendala:** Belum diuji.

## Tahap 4: Interpretasi Dan Mikrofon Virtual

**Tujuan:** mendengar hasil Indonesia → Inggris dan, bila tersedia, merekam jalur mikrofon virtual secara lokal tanpa peserta meeting.

### Persiapan

- [ ] Selesaikan atau pahami kendala Tahap 3; pastikan ASR, penerjemah, dan suara yang dipilih diketahui serta disetujui.
- [ ] Periksa apakah BlackHole sudah terpasang. Jika belum, minta persetujuan sebelum memasangnya; instalasi dapat meminta kata sandi administrator. Jangan mengunduh atau memasang driver tanpa persetujuan.
- [ ] Pilih aplikasi perekam lokal dan pastikan input perekam yang dipilih adalah mikrofon virtual, bukan mikrofon fisik. Jangan mengubah input default sistem tanpa persetujuan.
- [ ] Gunakan headphone bila memungkinkan untuk mengurangi suara output masuk kembali ke mikrofon.
- [ ] Tentukan tempat penyimpanan sementara rekaman yang tidak sensitif dan hapus rekaman uji hanya dengan persetujuan pengguna.

### Langkah

1. [ ] Pilih Bahasa Indonesia sebagai bahasa bicara dan bahasa Inggris sebagai target interpretasi.
2. [ ] Jika tersedia, uji dulu keluaran suara pada perangkat yang dapat didengar tanpa mikrofon virtual. Catat apabila jalur ini tidak tersedia atau memerlukan konfigurasi tambahan.
3. [ ] Konfigurasikan keluaran interpretasi ke BlackHole sesuai panduan aplikasi dan pilih BlackHole sebagai input perekam lokal.
4. [ ] Mulai perekaman, ucapkan kalimat uji, lalu hentikan perekaman setelah suara selesai.
5. [ ] Putar rekaman melalui headphone atau speaker. Periksa bahwa suara bahasa Inggris terdengar, lengkap, berurutan, dan sesuai makna.
6. [ ] Ulangi dengan kalimat pendek, panjang, jeda, angka, dan istilah teknis. Catat waktu dari akhir ucapan hingga suara pertama dan apakah ada audio terpotong.
7. [ ] Periksa apakah suara Indonesia asli ikut terekam. Bila terdengar, hentikan dan telusuri routing; jangan menyatakan jalur aman sampai penyebabnya dipahami.
8. [ ] Hentikan perekaman dan kembalikan perubahan perangkat yang memang dibuat untuk pengujian, dengan tetap mempertahankan konfigurasi awal pengguna.

**Lulus jika:** rekaman lokal dari input virtual berisi terjemahan Inggris yang dapat dipahami dan tidak memuat ucapan asli yang tidak diinginkan untuk sampel yang diuji. Ini belum membuktikan konfigurasi di aplikasi meeting.

**Hasil dan kendala:** Belum diuji.

## Tahap 5: Kegagalan Dan Privasi

**Tujuan:** memastikan kegagalan terlihat dan tidak ada ucapan asli yang dikirim sebagai pengganti terjemahan.

### Langkah

1. [ ] Catat konfigurasi yang sedang bekerja dan pastikan tidak ada meeting atau rekaman penting yang aktif.
2. [ ] Dengan persetujuan pengguna, buat satu kegagalan yang dapat dipulihkan, misalnya hentikan server lokal yang memang dijalankan untuk pengujian. Jangan menghentikan layanan lain yang sedang digunakan.
3. [ ] Ucapkan kalimat uji tidak sensitif sambil merekam input virtual secara lokal, jika Tahap 4 sudah siap.
4. [ ] Catat status atau pesan kesalahan pada Cicada. Putar rekaman untuk memeriksa bahwa ucapan asli tidak dikirim sebagai pengganti terjemahan.
5. [ ] Periksa provider yang digunakan dan apakah ada permintaan keluar perangkat atau fallback; gunakan hanya cara pemeriksaan yang telah disetujui dan jangan mencatat isi sensitif atau kredensial.
6. [ ] Pulihkan hanya layanan atau pengaturan yang diubah untuk pengujian, dengan persetujuan yang diperlukan, dan pastikan konfigurasi kembali sesuai kondisi awal.
7. [ ] Bila aman dan disetujui, ulangi dengan kegagalan penerjemah secara terpisah. Jangan sengaja mengirim data ke provider lain untuk membuat kegagalan.

**Lulus jika:** kegagalan yang diuji terdeteksi atau terlihat, tidak ada suara asli yang menggantikan terjemahan, dan tidak ada fallback yang tidak disetujui. Catat secara spesifik kegagalan yang diuji; hasil ini tidak membuktikan semua kemungkinan kegagalan aman.

**Hasil dan kendala:** Belum diuji.

## Tahap 6: Simulasi Percakapan Lokal

**Tujuan:** menggabungkan jalur masuk dan keluar dalam urutan percakapan tanpa aplikasi meeting atau peserta lain.

### Langkah

1. [ ] Pastikan Tahap 2 sampai 5 telah dilakukan atau batasannya dipahami, serta semua provider dan izin disetujui.
2. [ ] Gunakan headphone dan siapkan beberapa pasang kalimat Inggris dan jawaban Indonesia yang tidak sensitif.
3. [ ] Mulai rekaman input virtual lokal, lalu putar kalimat Inggris melalui audio sistem.
4. [ ] Perhatikan subtitle Indonesia. Setelah pemutaran selesai, jawab dalam Bahasa Indonesia menggunakan mode bicara yang dipilih.
5. [ ] Tunggu interpretasi selesai; ulangi untuk beberapa giliran dengan variasi panjang kalimat, jeda, angka, dan istilah teknis.
6. [ ] Hentikan rekaman, putar hasilnya, dan bandingkan urutan serta makna jawaban Inggris dengan ucapan asli yang diingat atau referensi yang diizinkan.
7. [ ] Catat jeda subtitle dan suara, kesalahan penting, suara yang hilang atau terpotong, duplikasi, echo, serta apakah ucapan asli ikut terkirim.
8. [ ] Hentikan aplikasi/layanan yang khusus dijalankan untuk uji jika disetujui, dan pulihkan konfigurasi sementara.

**Lulus jika:** beberapa giliran simulasi berjalan sesuai urutan, hasil dapat dipahami, dan batasan serta masalah tercatat. Hasil ini belum membuktikan peserta meeting lain akan mendengar audio dengan benar; itu memerlukan panggilan percobaan terpisah dengan peserta kedua.

**Hasil dan kendala:** Belum diuji.

## Ringkasan Hasil

| Tahap | Status | Tanggal | Hasil, kendala, atau langkah berikutnya |
| --- | --- | --- | --- |
| 1. Konfigurasi | Sebagian | 2026-12-08 | Aplikasi terbuka; oMLX mengembalikan HTTP 200 dan katalog 3 model. Model ASR ditemukan sebagai `whisper-large-v3-turbo-asr-8bit` (`audio_stt`), sedangkan nilai Cicada memiliki prefix `mlx-community/`. Belum memeriksa provider/tujuan data terjemahan, pasangan bahasa Interpreting (masih English → English), perangkat audio, dan izin. Katalog hijau belum membuktikan transkripsi audio. |
| 2. Subtitle Inggris → Indonesia | Belum diuji | — | — |
| 3. Pengenalan Bahasa Indonesia | Belum diuji | — | — |
| 4. Interpretasi dan mikrofon virtual | Belum diuji | — | — |
| 5. Kegagalan dan privasi | Belum diuji | — | — |
| 6. Simulasi percakapan lokal | Belum diuji | — | — |

Gunakan status **Lulus**, **Sebagian**, **Gagal**, atau **Tertunda** berdasarkan hasil nyata. Catat juga keterbatasan dan langkah berikutnya di dokumen rencana integrasi bila ada temuan yang memengaruhi keputusan proyek.
