# Rencana Integrasi Bahasa Indonesia untuk Cicada

> **Status:** Target subtitle Bahasa Indonesia dan jalur ASR oMLX untuk subtitle serta ucapan keluar sudah diimplementasikan di macOS; uji runtime belum selesai.
> **Terakhir diperbarui:** 8 Desember 2026
> **Perangkat sasaran:** Mac mini Apple M2 Pro, unified memory 16 GB
> **Aplikasi acuan:** [wquguru/cicada](https://github.com/wquguru/cicada) (macOS)
> **Penanggung jawab:** Pengguna dan asisten pengembang

Dokumen ini adalah rujukan hidup untuk perencanaan, keputusan, hasil uji, dan perkembangan proyek. Temuan dari riset atau kode upstream perlu diverifikasi lagi terhadap versi yang benar-benar digunakan sebelum implementasi.

## Handoff untuk AI agent

- Baca `AGENTS.md` dan instruksi yang berlaku, lalu gunakan dokumen ini untuk pekerjaan integrasi Bahasa Indonesia. Instruksi sistem, pengembang, dan permintaan terbaru pengguna tetap diutamakan; jangan menganggap rencana sebagai izin untuk seluruh tahap.
- **Status saat ini:** fork sudah di-clone; branch lokal `feat/bahasa-indonesia` dan remote `origin`/`upstream` telah disiapkan. Dokumen ini dan perubahan rujukan di `AGENTS.md` belum tentu sudah di-commit atau di-push; periksa status Git. Periksa status implementasi dan validasi terbaru di checklist dan log; benchmark belum dilakukan.
- Mulai dari permintaan pengguna saat ini: periksa kode, status Git, dan hasil yang relevan sebelum bertindak. Langkah lanjutan yang direncanakan adalah inventaris macOS, oMLX, model, dan versi Cicada; jangan menganggapnya sudah diperiksa.
- Minta persetujuan sebelum menginstal atau mengunduh model/dependensi, mengubah konfigurasi sistem atau layanan, mengirim audio/teks ke layanan eksternal, atau menimbulkan biaya. Perubahan kode dan langkah lain mengikuti cakupan permintaan terbaru pengguna; jangan melakukan commit, push, atau deploy tanpa permintaan eksplisit.
- `origin` adalah fork **publik**. Jangan menaruh API key, rekaman, transkrip sensitif, atau data pribadi di repo, log, atau contoh. Jangan beralih ke cloud secara diam-diam.
- Bedakan fakta kode, asumsi, dan hasil uji; verifikasi versi dan dukungan model. Jangan menjanjikan akurasi atau latensi yang belum diukur. Catat hasil, kendala, keputusan, dan langkah berikutnya pada bagian yang sesuai; centang hanya pekerjaan yang benar-benar selesai.

## 1. Latar belakang

Cicada menyediakan subtitle dan interpretasi suara untuk meeting tanpa memasukkan bot ke panggilan. Pengguna ingin memakainya dalam percakapan dengan lawan bicara berbahasa Inggris:

1. Ucapan lawan bicara dalam bahasa Inggris ditampilkan sebagai subtitle berbahasa Indonesia.
2. Pengguna berbicara dalam bahasa Indonesia; lawan bicara mendengar hasilnya sebagai suara berbahasa Inggris melalui aplikasi meeting.

Bahasa Indonesia yang dipakai dapat bersifat tidak baku, menggunakan slang, dan bercampur dengan istilah Inggris, terutama istilah teknis. Kecepatan dan akurasi adalah prioritas; gratis lebih baik apabila hasilnya memadai. Pengguna telah memiliki oMLX, tetapi versi, konfigurasi, model, dan kemampuannya belum diperiksa.

## 2. Tujuan dan kriteria keberhasilan

### Tujuan utama

- Menyediakan subtitle Inggris → Indonesia yang cepat dan mudah dibaca.
- Menyediakan interpretasi suara Indonesia → Inggris ke lawan bicara di meeting.
- Menguji serta meningkatkan kemampuan mengenali dan menerjemahkan bahasa Indonesia informal dan campuran istilah Inggris.
- Memungkinkan pemilihan atau penggantian model per komponen berdasarkan hasil pengujian.
- Mengutamakan solusi lokal dan gratis selama kecepatan dan kualitasnya memenuhi kebutuhan.
- Menjaga kompatibilitas dengan fitur Cicada yang sudah ada dan memudahkan pembaruan dari upstream.

### Kriteria penerimaan awal

Kriteria berikut adalah sasaran yang harus dibuktikan, **bukan klaim bahwa sistem sudah mampu memenuhinya**:

- Subtitle Inggris → Indonesia muncul dalam urutan yang benar dan terjemahannya dapat dipahami; teks sementara boleh diperbarui.
- Ucapan Indonesia dapat dikenali, diterjemahkan ke bahasa Inggris, disuarakan, dan diterima oleh peserta lain pada meeting percobaan.
- Tidak ada teks asli atau terjemahan yang gagal dikirim sebagai suara secara diam-diam; masalah ditampilkan kepada pengguna.
- Kesalahan dan jeda diuji dengan ucapan formal, informal, campuran bahasa, angka, tanggal, nama, dan istilah teknis.
- Saat diuji bersamaan dengan aplikasi meeting, penggunaan memori dan respons sistem tetap dapat diterima oleh pengguna.
- Model dan layanan yang dipakai, data yang dikirim keluar perangkat, serta biaya yang mungkin timbul diketahui dan dikonfigurasi secara eksplisit.

**Batas latensi dan ambang akurasi numerik belum ditetapkan.** Tentukan bersama setelah baseline diukur pada perangkat dan skenario pengguna; jangan menjanjikan hasil seketika atau akurasi sempurna.

## 3. Kondisi awal dan temuan kode

Temuan berikut berasal dari pemeriksaan dokumentasi GitHub dan file pada branch `main` serta daftar bahasa di tag `v1.11.0`. Belum ada pengujian runtime pada Mac pengguna. Periksa ulang versi dan commit yang akan dikerjakan.

- [`Languages.swift`](https://github.com/wquguru/cicada/blob/v1.11.0/Sources/Cicada/Languages.swift) mendefinisikan `sourceLanguages` dan `targetLanguages`; Bahasa Indonesia tidak tercantum dalam daftar tersebut, sementara bahasa Inggris tersedia.
- [`LanguageSettings.swift`](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/LanguageSettings.swift) menggunakan daftar itu untuk pilihan bahasa. Menu tujuan subtitle dan tujuan suara berbagi `targetLanguages` dalam kode yang diperiksa.
- Opsi mengikuti bahasa sistem menghasilkan kode bahasa berdasarkan preferensi sistem. **Kemungkinan** subtitle ke Indonesia dapat bekerja melalui opsi ini tanpa perubahan kode, tetapi belum divalidasi dan tidak boleh dianggap pasti.
- [`Translator.swift`](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/Translator.swift) meneruskan kode bahasa tujuan ke jalur terjemahan Google; jalur Apple memeriksa ketersediaan pasangan bahasa. Hasil aktual untuk `id`, pilihan provider, dan fallback perlu diuji.
- [`SpeakEngine.swift`](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/SpeakEngine.swift) menggunakan bahasa sumber untuk mempersiapkan pengenalan suara, mengumpulkan audio, menerjemahkan hasilnya, lalu menyuarakannya melalui perangkat output virtual. Menambah entri bahasa saja belum membuktikan pengenalan Indonesia dapat digunakan.
- [`Recognition.swift`](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/Recognition.swift) memilih backend dan memeriksa ketersediaan model Apple. Dukungan Dictation umum pada macOS tidak otomatis membuktikan ketersediaan locale pada API dan versi macOS yang digunakan Cicada.
- [`Ling.swift`](https://github.com/wquguru/cicada/blob/main/Sources/Cicada/Ling.swift) memiliki fungsi transkripsi melalui endpoint kompatibel `audio/transcriptions`. Kesesuaian endpoint tertentu serta pemakaiannya untuk ucapan keluar perlu diverifikasi; jangan mengasumsikan perubahan provider otomatis mengubah jalur interpretasi pengguna.
- Cicada menyediakan mekanisme keluaran suara ke panggilan melalui BlackHole pada Mac. Pengujian sebenarnya tetap perlu memastikan aplikasi meeting menggunakan mikrofon virtual yang benar.

### Koreksi asumsi yang penting

- Bahasa untuk **mengenali ucapan**, **tujuan subtitle**, dan **keluaran suara** adalah kemampuan yang berbeda.
- Model yang mendukung bahasa tertentu tidak otomatis tersedia melalui UI, backend, atau mode streaming yang dipakai Cicada.
- Model lokal tidak otomatis lebih cepat atau lebih akurat daripada cloud. Ukur pada kondisi nyata.
- Aplikasi gratis tidak berarti semua layanan AI atau API yang bisa dihubungkan juga gratis.

## 4. Ruang lingkup

### Termasuk

- macOS Apple silicon, dengan perangkat pengguna sebagai lingkungan uji utama.
- Subtitle masuk Inggris → Indonesia.
- Interpretasi keluar Indonesia → Inggris yang dikirim ke meeting.
- Bahasa Indonesia formal dan informal, serta istilah Inggris dalam percakapan.
- Eksperimen model lokal, integrasi oMLX jika cocok, dan layanan cloud hanya sebagai opsi atau pembanding yang disetujui.
- Dokumentasi konfigurasi, privasi, uji, hasil, dan keputusan.

### Di luar ruang lingkup awal

- Implementasi Windows, Linux, Android, dan iOS.
- Voice cloning atau meniru suara pengguna.
- Menjamin terjemahan tanpa jeda atau tanpa kesalahan.
- Menambahkan semua bahasa atau membuat produk terjemahan umum.
- Pengiriman data ke cloud secara otomatis tanpa pemberitahuan dan persetujuan.
- Distribusi installer publik, perubahan lisensi, atau kontribusi upstream sebelum diputuskan.

## 5. Arsitektur target awal

```text
MASUK: LAWAN BICARA → PENGGUNA
Audio meeting bahasa Inggris
  → pengenalan ucapan Apple/Cicada
  → terjemahan Inggris → Indonesia
  → subtitle parsial/final di layar

KELUAR: PENGGUNA → LAWAN BICARA
Mikrofon bahasa Indonesia
  → pengenalan suara Indonesia
  → terjemahan Indonesia → Inggris
  → sintesis suara Inggris
  → BlackHole / mikrofon virtual
  → aplikasi meeting
```

Arsitektur ini adalah hipotesis awal, bukan keputusan final. Pertahankan jalur Cicada yang sudah berfungsi sedapat mungkin. Jika alternatif audio-ke-audio atau jalur gabungan ternyata lebih baik dalam pengujian, evaluasi dengan kriteria yang sama.

### Subtitle masuk

- Pertahankan pengenalan bahasa Inggris bawaan Cicada pada Apple silicon sebagai baseline.
- Uji tujuan Bahasa Indonesia melalui pengaturan yang tersedia; jika tidak memadai, tambahkan opsi khusus subtitle dengan kode `id`.
- Evaluasi terjemahan parsial yang cepat dan terjemahan final yang dapat memperbaiki teks sementara.
- Hindari menjanjikan dukungan keluaran suara Bahasa Indonesia hanya karena pilihan subtitle Indonesia ditambahkan ke daftar bersama.

### Interpretasi keluar

- Tambahkan bahasa sumber Indonesia dan jalur pengenalan yang benar-benar mendukungnya.
- Pertimbangkan jalur transkripsi terpisah untuk `id-ID` apabila backend Apple yang ada tidak mendukungnya; periksa alur persiapan `SpeakEngine` agar kegagalan menyiapkan pengenal Apple tidak menghentikan jalur alternatif.
- Gunakan teks terjemahan bahasa Inggris dan mekanisme sintesis suara serta mikrofon virtual Cicada bila memadai.
- Pertahankan perilaku aman: jangan mengirim ucapan yang tidak diterjemahkan ketika terjemahan gagal; beri tahu pengguna jika hasil tidak dikirim.
- Mulai dengan **push-to-talk sebagai kandidat MVP**, tetapi pilihan push-to-talk versus hands-free belum dikonfirmasi oleh pengguna. Hands-free dan streaming suara diperluas setelah baseline terbukti.

### Pemisahan komponen

Rancang batas antarmuka untuk pengenalan suara, penerjemahan, dan sintesis suara agar alternatif dapat dibandingkan atau diganti tanpa menulis ulang seluruh alur. Tidak semua model atau server memiliki kontrak, format respons, dan semantik streaming yang sama; adapter tambahan mungkin diperlukan. Hindari abstraksi besar sebelum kebutuhan integrasi nyata diketahui.

## 6. Kandidat teknologi dan keputusan yang belum final

| Komponen | Kandidat awal | Hal yang harus diverifikasi |
| --- | --- | --- |
| ASR Inggris masuk | Apple Speech yang sudah digunakan Cicada | Kualitas aksen dan latensi pada versi macOS pengguna |
| ASR Indonesia keluar | Qwen3-ASR 0.6B / 1.7B; Whisper multilingual | Kualitas bahasa informal dan code-switching, latensi, RAM, endpoint, dukungan streaming dalam implementasi yang dipilih |
| Terjemahan | LLM lokal melalui oMLX; jalur terjemahan Cicada; layanan lain sebagai pembanding | Kualitas dua arah, latensi cold/warm, perilaku istilah teknis, privasi, biaya |
| Suara Inggris | Suara bawaan macOS; alternatif jika diperlukan | Kejelasan, waktu sampai audio pertama, stabilitas |
| Routing ke meeting | BlackHole dan mekanisme Cicada | Perangkat meeting benar, output terdengar oleh peserta, tidak terjadi echo/loop |

[Qwen3-ASR](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) mencantumkan bahasa Indonesia dan mode offline/streaming pada level model. Ini **tidak membuktikan** implementasi atau server yang akan dipakai memiliki API streaming yang kompatibel.

### oMLX

- Pengguna sudah memiliki oMLX. Versi terpasang, endpoint, model tersedia, dan kondisi layanan **belum diperiksa**.
- oMLX dapat dievaluasi untuk penerjemahan teks jika endpoint dan model yang tersedia cocok.
- Jangan mengasumsikan oMLX terpasang dapat melayani `audio/transcriptions`: informasi publik yang diperiksa berasal dari versi/waktu yang berbeda. Verifikasi kemampuan versi lokal. Bila tidak tersedia, evaluasi layanan ASR lokal terpisah.
- Jangan mengunduh model, mengubah konfigurasi, menjalankan server, atau melakukan panggilan API sebelum ada izin untuk tahap eksekusi.

### Lokal, cloud, dan privasi

Prioritas awal adalah lokal dan gratis **jika hasil memenuhi target**. Jika lokal tidak cukup cepat atau akurat, usulkan cloud sebagai opsi atau pembanding, dengan rincian biaya, kebutuhan API key, data yang dikirim, dan provider sebelum diaktifkan. Jangan membuat fallback diam-diam dari lokal ke cloud. Untuk seluruh komponen, bedakan transkripsi lokal dari terjemahan atau sintesis suara yang mungkin menggunakan layanan eksternal.

## 7. Strategi kecepatan dan reliability

- Ukur waktu per tahap dan waktu end-to-end; jangan menyimpulkan dari kecepatan inferensi model saja.
- Pertimbangkan model selalu siap di memori, tetapi uji tekanan unified memory 16 GB bersama aplikasi meeting. Pertimbangkan cold start, pergantian model, dan swap.
- Subtitle parsial boleh berubah. Batasi pengiriman suara terjemahan pada frasa yang cukup stabil karena audio yang sudah didengar lawan bicara tidak dapat ditarik kembali.
- Uji pemotongan frasa, jeda alami, urutan keluaran, pembatalan, tumpang tindih, echo, dan ucapan pendek.
- Tampilkan status mendengarkan, mentranskripsi, menerjemahkan, berbicara, dan kegagalan sesuai UI Cicada. Evaluasi tampilan transkrip asli dan hasil terjemahan agar pengguna dapat mendeteksi kesalahan.
- Pertimbangkan mode pemeriksaan sebelum pengiriman untuk kalimat penting, angka, tanggal, dan nama; ini usulan lanjutan, belum keputusan MVP.
- Jangan mengklaim model tertentu dapat memahami semua slang, dialek, atau konteks. Buat korpus uji dari gaya bicara pengguna dengan persetujuannya.

## 8. Rencana pengujian

### 8.1 Baseline dan lingkungan

Catat tanggal, commit/tag Cicada, versi macOS, versi oMLX, model/kuantisasi, aplikasi meeting, kondisi jaringan, mode daya, dan apakah model sudah hangat. Catat penggunaan RAM dan swap sebelum dan selama uji. Jangan mencatat API key, isi rapat rahasia, atau sampel pribadi tanpa persetujuan.

### 8.2 Dataset uji

Siapkan contoh yang diizinkan pengguna untuk kategori berikut:

- Indonesia formal dan percakapan sehari-hari.
- Slang atau kalimat tidak baku: misalnya “kayaknya yang kemarin belum ke-push deh”.
- Campuran Indonesia–Inggris dan istilah teknis yang relevan dengan pekerjaan.
- Angka, mata uang, tanggal, nama orang, nama produk, dan singkatan.
- Frasa pendek, kalimat panjang, jeda, koreksi diri, aksen, dan suara latar.
- Ucapan bahasa Inggris dari beberapa sumber/aksen untuk subtitle masuk.

Bandingkan transkrip dengan referensi manusia; untuk terjemahan, nilai makna, negasi, angka, istilah, dan kealamian. Jangan hanya mengandalkan satu metrik otomatis atau contoh yang dibuat-buat.

### 8.3 Pengukuran

- **Subtitle masuk:** waktu dari ucapan/frasa hingga subtitle pertama dan subtitle final; catat revisi yang mengubah makna.
- **Suara keluar:** waktu dari akhir frasa hingga transkrip, terjemahan, audio pertama, dan audio diterima peserta. Catat juga panjang jeda/frasa dan cara pengukuran.
- Catat median, sebaran dan kasus lambat, bukan hanya waktu terbaik. Bandingkan cold start dan model sudah dimuat.
- Catat kesalahan bermakna, transkrip kosong/halusinasi, kegagalan API, data duplikat, keluaran terpotong, dan urutan audio.
- Uji bersamaan dengan Zoom/Meet atau aplikasi target, bukan hanya benchmark terisolasi.
- Uji putus jaringan jika ada komponen online dan pastikan tidak ada fallback yang melanggar pilihan privasi.

### 8.4 Uji penerimaan manusia

Lakukan panggilan percobaan dengan peserta kedua yang dapat memastikan bahwa suara Inggris terdengar dan maknanya benar. Periksa bahwa ucapan asli Indonesia tidak ikut terkirim tanpa sengaja, kecuali memang diinginkan. Jangan memakai sistem untuk meeting penting sebelum uji selesai dan hasilnya diterima pengguna.

## 9. Tahapan pekerjaan

### Tahap 0 — Persiapan repository dan inventaris

- [x] Clone fork ke subfolder `cicada_mumtaz/` dan pindahkan dokumen ke `docs/` di dalam clone tanpa menimpa file.
- [x] Buat branch `feat/bahasa-indonesia` dan tambahkan remote `upstream` ke repo asli.
- [x] Catat versi macOS, arsitektur/RAM, versi oMLX, serta commit/tag Cicada tanpa mengubah konfigurasi.
- [ ] Verifikasi model oMLX yang tersedia tanpa menjalankan layanan atau mengubah konfigurasi.
- [x] Baca petunjuk repository dan periksa ruang lingkup serta status perubahan pengguna.

### Tahap 1 — Baseline Cicada dan subtitle Indonesia

- [ ] Uji jalur subtitle bawaan dan kemungkinan target melalui bahasa sistem, jika disetujui.
- [x] Tambahkan pilihan target Indonesia khusus subtitle tanpa menambahkannya ke target keluaran suara.
- [x] Tambahkan Bahasa Indonesia sebagai bahasa sumber untuk jalur pengenalan yang mendukungnya; tes unit untuk pemetaan locale dan pilihan bahasa telah ditambahkan.
- [ ] Ukur kualitas dan jeda subtitle Inggris → Indonesia serta fallback terjemahan.
- [ ] Catat apakah jalur penerjemahan lokal/online dan data yang dibagikan.

### Tahap 2 — Evaluasi model dan provider

- [ ] Verifikasi endpoint serta model oMLX yang berjalan; uji kompatibilitas aktual server dan identifikasi kebutuhan sumber daya.
- [x] Tambahkan pilihan ASR oMLX terpisah dari provider penerjemah, menggunakan endpoint lokal `http://localhost:8000/v1/audio/transcriptions` dan model yang dapat diedit.
- [ ] Pilih dan uji kandidat ASR Indonesia, misalnya Qwen3-ASR dan Whisper, sesuai izin dan sumber daya.
- [ ] Bandingkan penerjemah lokal dan baseline yang tersedia.
- [ ] Ukur akurasi, latensi, memori, dan perilaku concurrent; catat konfigurasi yang dapat direproduksi.
- [ ] Putuskan kombinasi awal dan cadangan yang disetujui pengguna.

### Tahap 3 — Implementasi MVP interpretasi

- [ ] Setujui interaksi awal push-to-talk atau alternatif sebelum implementasi.
- [x] Tambahkan pilihan sumber Indonesia dan hubungkan jalur ASR yang dipilih ke penerjemah tanpa mengubah target keluaran suara.
- [x] Hubungkan ASR oMLX pada ucapan keluar ke penerjemah dan keluaran suara Cicada/BlackHole; validasi end-to-end masih tertunda.
- [x] Tambahkan pemetaan bahasa Whisper serta tes unit untuk bahasa dan request multipart ASR; eksekusi tes masih menunggu toolchain SwiftPM.
- [ ] Uji meeting nyata dengan peserta kedua.

### Tahap 4 — Optimasi dan tindak lanjut

- [ ] Evaluasi streaming, segmentasi, model hangat, dan perubahan model berdasarkan hasil ukur.
- [ ] Evaluasi hands-free, tampilan koreksi, pilihan provider, dan fallback eksplisit jika dibutuhkan.
- [ ] Uji regresi fitur Cicada dan pembaruan upstream.
- [ ] Dokumentasikan cara menjalankan, dependensi, izin, privasi, dan pemulihan masalah setelah implementasi stabil.

## 10. Strategi repository

Fork publik pengguna telah di-clone ke `cicada_mumtaz/`. Branch kerja lokal adalah `feat/bahasa-indonesia`; remote `origin` menunjuk ke `https://github.com/haikalmumtaz/cicada_mumtaz.git`, sedangkan `upstream` menunjuk ke `https://github.com/wquguru/cicada.git`. Dokumen ini berada di dalam clone. Pembaruan upstream perlu ditinjau sebelum digabungkan; perubahan lokal belum di-commit atau di-push.

Perhatikan lisensi [Apache-2.0 Cicada](https://github.com/wquguru/cicada/blob/main/LICENSE), lisensi model dan dependensi terpilih, serta lisensi BlackHole yang didistribusikan terpisah. Jika versi akan didistribusikan, tinjau kewajiban lisensi dan merek sebelum merilis.

## 11. Pertanyaan terbuka

1. Apa versi macOS dan oMLX yang terpasang? Model apa yang sudah tersedia?
2. Apakah prioritas interaksi awal **push-to-talk** atau **hands-free**?
3. Aplikasi meeting apa yang utama, dan apakah akan memakai headphone?
4. Seberapa besar jeda yang masih dapat diterima untuk subtitle dan suara? Tetapkan setelah baseline.
5. Apakah layanan cloud boleh dipakai sebagai pembanding atau fallback bila lokal belum memenuhi kebutuhan? Jika ya, berapa batas biaya dan data apa yang boleh dikirim?
6. Apakah subtitle sementara boleh direvisi dan apakah pengguna ingin memeriksa terjemahan sebelum suara dikirim?
7. Apakah ada istilah domain, slang daerah, atau pasangan bahasa lain yang wajib diuji?
8. Kapan perubahan dokumentasi dan implementasi siap di-commit serta di-push ke fork publik?

## 12. Catatan keputusan

| Tanggal | Keputusan / kesepakatan | Status |
| --- | --- | --- |
| 2026-12-02 | Target awal: Mac mini M2 Pro 16 GB; prioritas kecepatan dan akurasi, solusi gratis lebih baik jika memadai. | Dikonfirmasi pengguna |
| 2026-12-02 | Model boleh disesuaikan berdasarkan hasil pengujian; komponen diupayakan dapat dibandingkan secara terpisah. | Disepakati sebagai arah |
| 2026-12-02 | Gunakan fork publik pengguna dengan branch kerja lokal khusus dan remote upstream. | Disetujui dan disiapkan |
| 2026-12-02 | Memulai dengan lokal-first dan mempertimbangkan cloud hanya secara eksplisit. | Usulan; pilihan cloud dan biaya belum diputuskan |

## 13. Log perkembangan

| Tanggal | Kegiatan | Hasil / tindak lanjut |
| --- | --- | --- |
| 2026-12-02 | Membuat rencana awal berdasarkan diskusi dan peninjauan sumber publik. | Belum ada instalasi, perubahan kode Cicada, benchmark, atau pengujian di perangkat. |
| 2026-12-02 | Clone fork, buat branch kerja, tambahkan upstream, dan pindahkan dokumen ke clone. | Dokumentasi belum di-commit atau di-push; inventaris dan pengujian belum dilakukan. |
| 2026-12-02 | Inventaris lokal hanya-baca dan pemeriksaan repository. | macOS 27.2.1, arm64, RAM 16 GiB, oMLX 0.8.2, HEAD `c85cab9` tanpa tag tepat. Model oMLX belum diperiksa; Toolchain aktif berasal dari Command Line Tools (`xcodebuild` tidak tersedia melalui `xcode-select`), sehingga perintah tes/build SwiftPM gagal membaca `swiftLanguageModes` pada `Package.swift`. |
| 2026-12-02 | Tambahkan Bahasa Indonesia sebagai target subtitle macOS. | Pilihan `id` muncul pada pengaturan subtitle, menu utama, dan onboarding; tetap terpisah dari target suara dan bahasa sumber. Pemetaan system locale `id-ID` ditambahkan ke tes. `swiftc -frontend -parse`, `scripts/check-agents.py`, dan pemeriksaan komentar lulus. Uji runtime terjemahan belum dilakukan; `scripts/test.sh --filter LanguageTests` dan `scripts/lint.py` terhenti pada error manifest SwiftPM, bukan kegagalan tes kode. Interpretasi Indonesia → Inggris menunggu pemilihan backend ASR serta persetujuan interaksi/provider. |
| 2026-12-03 | Tambahkan Bahasa Indonesia sebagai sumber dan sediakan ASR oMLX yang terpisah dari provider penerjemah. | Pilihan sumber `id-ID`, pemetaan label bahasa Whisper, pengaturan model oMLX, dan request multipart ke `localhost:8000/v1/audio/transcriptions` ditambahkan beserta tes unit. Teks hasil ASR diteruskan ke provider penerjemah yang sedang dipilih. Endpoint/model belum diuji terhadap server oMLX yang berjalan; hasil tes/build SwiftPM masih terhalang toolchain yang tidak menerima `swiftLanguageModes: [.v5]`. |
| 2026-12-03 | Review jalur ASR dan fallback lokal. | Mode otomatis tidak lagi memaksa bahasa dari segmen sebelumnya. Rate limit ASR berlaku pada antrean server ASR, dan fallback Mac kembali memeriksa status Dictation. Endpoint lokal `/v1/models` merespons HTTP 401 tanpa key; transkripsi nyata belum diverifikasi. |
| 2026-12-03 | Perbaiki hasil audit lima commit dan sambungkan ASR oMLX ke ucapan keluar. | Saat oMLX ASR dipilih, ucapan direkam lokal dan ditranskripsikan setelah frasa selesai tanpa meminta model Apple atau mengirim audio ke Ming. Hasil teks melalui penerjemah dan jalur suara yang ada; jika ASR atau terjemahan gagal, tidak ada suara yang dikirim. Jika oMLX dipilih sebagai penerjemah, Google hanya digunakan untuk subtitle parsial. Uji dengan server terautentikasi dan peserta kedua masih diperlukan. |
| 2026-12-07 | Build menggunakan Xcode dan perbaiki argumen timeout yang hilang pada transkripsi ucapan keluar. | `scripts/build.sh` berhasil menghasilkan `build/Cicada.app`; `scripts/test.sh` lulus 390 tes dalam 55 suite, dengan tes mikrofon dan evaluasi tertentu dilewati. Uji runtime aplikasi, ASR oMLX, dan meeting nyata belum dilakukan. |
| 2026-12-08 | Tambahkan tes eksplisit koneksi ASR oMLX di pengaturan. | Pemeriksaan membaca katalog localhost tanpa audio dan memerlukan metadata `audio_stt`; metadata yang tidak tersedia dilaporkan belum terverifikasi. Tes unit Ling lulus; transkripsi nyata dan tampilan aplikasi belum diuji. |
| 2026-12-08 | Tambahkan pengelolaan key pada pengaturan ASR oMLX. | Key opsional disimpan di `AIKey` oMLX yang sama dengan layanan AI, tanpa menampilkan key tersimpan atau menjalankan tes saat menyimpan. Pengubahan dan penghapusan juga memengaruhi layanan AI oMLX; pemeriksaan koneksi tetap eksplisit. `scripts/test.sh --filter LingTests` lulus 49 tes dan format keempat file lokalisasi lulus `plutil`. `scripts/strings.py` gagal pada kompilasi iOS karena simbol ChatGPT tidak ditemukan; skrip itu tanpa disadari memulai build iOS dan menghapus lalu membuat ulang `ios/build/Cicada.app` sebelum gagal. Bundle Mac tidak dibangun. Uji tampilan dan transkripsi nyata masih diperlukan. |
| 2026-12-08 | Diagnosa pencocokan model ASR oMLX. | oMLX terpasang 0.8.2; GET katalog localhost tanpa key menghasilkan 401, sehingga ID katalog aktual tidak diketahui. Kode server menampilkan alias dalam katalog dan resolver transkripsi menerima penghapusan satu prefix. Pemeriksaan Cicada sekarang mendahulukan ID persis lalu mencoba tanpa satu prefix, tanpa menebak alias; contoh kolom bukan bukti model terpasang. `scripts/test.sh --filter LingTests` lulus 50 tes; keempat lokalisasi dan JSON changelog valid. Tidak membaca key, mengirim audio, mengubah server, menjalankan `scripts/strings.py`, atau membangun bundle; pemeriksaan katalog bukan bukti transkripsi nyata. |
| 2026-12-08 | Hapus rincian debug dari hasil tes koneksi oMLX. | UI hanya menampilkan hasil ringkas tes koneksi; pengumpulan dan tampilan HTTP/katalog model dihapus. Pencocokan prefix tetap ada. 50 tes Ling dan build macOS lulus; transkripsi audio belum diuji ulang. |
| 2026-12-08 | Uji ulang katalog ASR lokal saat pengaturan AI dibuka. | Jika ASR oMLX aktif, layar AI Service menguji katalog localhost otomatis; mengaktifkannya juga langsung memicu tes. Tidak ada audio yang direkam. Status tetap bersifat sementara dan diperiksa ulang saat layar dibuka lagi. |
| 2026-12-08 | Audit pemilihan provider setelah Try it gagal menerjemahkan Indonesia → Inggris. | Tes stream tiruan mereproduksi kegagalan pembacaan respons ChatGPT, lalu lulus setelah pemisah event dipertahankan. ChatGPT menerjemahkan teks tanpa Ling key; ASR terpisah dan suara sistem tidak bergantung pada koneksi ChatGPT. Uji akun aktif, suara nyata, dan meeting belum dilakukan. |

### Cara memperbarui dokumen

Setelah setiap tahap yang disetujui, perbarui status checklist dan tambahkan entri log yang menyebut tanggal, kegiatan, hasil nyata, keterbatasan, serta langkah berikutnya. Untuk keputusan yang mengubah arah, tambahkan baris pada **Catatan keputusan** beserta alasan. Rekam versi/konfigurasi uji yang diperlukan untuk reproduksi, tetapi jangan menyimpan API key, transkrip sensitif, atau data pribadi dalam dokumen.

## 14. Referensi

- [Cicada — repositori dan README](https://github.com/wquguru/cicada)
- [Cicada — situs dan panduan penggunaan](https://cicada.indaloop.app/en/)
- [Cicada — arsitektur proyek](https://github.com/wquguru/cicada/blob/main/AGENTS.md)
- [Cicada v1.11.0 — daftar bahasa](https://github.com/wquguru/cicada/blob/v1.11.0/Sources/Cicada/Languages.swift)
- [Apple — ketersediaan fitur macOS](https://www.apple.com/macos/feature-availability/)
- [Qwen3-ASR — model dan bahasa yang didukung](https://huggingface.co/Qwen/Qwen3-ASR-1.7B)
- [oMLX — issue historis dukungan endpoint transkripsi](https://github.com/jundot/omlx/issues/301)
