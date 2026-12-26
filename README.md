# Computer Vision

Aplikasi Flutter untuk merekam atau memilih video, lalu menjalankan deteksi objek
YOLO secara lokal melalui LiteRT/TensorFlow Lite. Input stream CCTV/HLS tidak
tersedia; fitur rekam dan upload video tetap tersedia.

## Riwayat project Firebase

Setelah analisis video selesai, tekan ikon simpan di halaman pemutar, ubah nama
project bila diperlukan, lalu pilih **Simpan data ke Firebase**. Aplikasi hanya
menyimpan teks metadata di Cloud Firestore (nama, durasi, akselerator, dan
jumlah objek per kelas); file video tetap berada di perangkat dan tidak dapat
diputar kembali dari riwayat. Halaman riwayat menyediakan detail deteksi, ubah
nama, dan hapus data project.

Untuk mengaktifkannya pada project Firebase `cv-vidio`:

1. Aktifkan Cloud Firestore di Firebase Console.
2. Aktifkan metode **Anonymous** pada Authentication.
3. Terapkan aturan yang hanya memberi akses pada data milik UID sesi anonim:

Firestore membuat dokumen dan collection secara otomatis saat project pertama
kali disimpan; collection tidak perlu dibuat manual.

Aturan Cloud Firestore:

```text
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{userId}/projects/{projectId} {
      allow read, write: if request.auth != null && request.auth.uid == userId;
    }
  }
}
```

Data disimpan dalam `users/{uid}/projects`. Sesi anonim tidak memiliki pemulihan
akun; menghapus data aplikasi atau berganti instalasi dapat membuat riwayat sesi
lama tidak lagi dapat diakses.

## Struktur utama

- `lib/models/` - data hasil deteksi dan koordinat bounding box
- `lib/services/` - pemuatan model YOLO dan pemrosesan frame
- `lib/screens/` - halaman pemilihan dan pemutaran video
- `lib/widgets/` - widget untuk menggambar bounding box
- `assets/models/` - model TFLite dan daftar label

## Model dan runtime

Model ada di `assets/models/model.tflite` dan membutuhkan LiteRT 2.3.0 atau yang
lebih baru. Android build memaksa `tflite_flutter` memakai LiteRT 2.4.1 agar
runtime sesuai dengan model.

Daftar label yang sesuai dengan model ada di `assets/models/labels.txt`. Model
tidak dapat mengenali kelas yang tidak dipelajari saat pelatihan; mengganti atau
menambah teks label saja tidak menambah kemampuan model. Untuk meningkatkan
akurasi sungguhan atau menambah kelas, gunakan model yang dilatih/di-fine-tune
dengan dataset yang sesuai dan pasangkan label dalam urutan yang tepat. Model
harus menerima input gambar YOLO yang didukung aplikasi dan menghasilkan tensor
deteksi dengan 4 nilai koordinat diikuti skor kelas, sehingga jumlah kanal
output sama dengan `4 + jumlah label`. Aplikasi memeriksa kecocokan jumlah label
dan bentuk output saat model dimuat.

Untuk mengurangi salah deteksi sementara, objek berlabel `orang` harus muncul
pada minimal dua sampel sebelum ditampilkan. Label lain yang hanya muncul
sekali harus memiliki confidence minimal 0,75. Ini menyaring sebagian false
positive, tetapi tidak menggantikan model yang dilatih dengan baik; objek nyata
yang hanya tampak sesaat juga dapat tidak ditampilkan.

Deteksi video menganalisis maksimal 300 sampel per video. Laju awal 3 frame per
detik menyesuaikan antara 2-5 frame per detik; pada video panjang, sampel
disebar lebih renggang untuk menjaga penggunaan RAM. Setiap sampel diproses
satu per satu, memakai ukuran input model. Karena sampling terbatas, objek yang
hanya muncul di antara sampel dapat terlewat. Confidence bukan jaminan akurasi;
hasil tetap bergantung pada model, ukuran objek, pencahayaan, dan kualitas
video.

Inferensi menggunakan CPU dengan dua thread secara default agar tidak
mengalokasikan interpreter CPU dan GPU sekaligus. GPU dapat diaktifkan kembali
di konfigurasi layar pemutar, dengan konsekuensi penggunaan memori yang lebih
tinggi.

WorkManager tidak digunakan oleh alur aplikasi, jadi inisialisasi otomatisnya
dinonaktifkan untuk menghindari crash startup dari dependensi LiteRT pada
perangkat tertentu. Untuk APK Android yang lebih kecil, buat paket khusus ABI:

```sh
flutter build apk --release --split-per-abi
```

Jika model diekspor ulang, pastikan versi LiteRT minimum model tetap didukung
oleh dependensi Android. Kemudian jalankan:

```sh
flutter pub get
flutter analyze
flutter test
flutter run
```
# computer-vision
