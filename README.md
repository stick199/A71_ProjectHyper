# Galaxy A71 4G (`SM-A715F` / `a71`) — HyperOS 3 (Android 16) Automated Port Pipeline

Bu depo, **Samsung Galaxy A71 4G (`SM-A715F` / `a71`)** için **LineageOS 23 (Android 16)** tabanı üzerine **Xiaomi HyperOS 3 (Android 16)** sistem partition'larını GitHub Actions üzerinde otomatik portlayan ve recovery'den flaşlanabilir `.zip` üreten araç zincirini içerir.

## Neden HyperOS 3 + LineageOS 23?
- **Android 16 uyumu**: A71 için resmi/güncel **LineageOS 23** (`boot.img`, `dtbo.img`, `vbmeta.img`, `vendor.img`, `odm.img`) doğrudan Android 16 tabanlıdır. HyperOS 3 de Android 16 üzerinde çalıştığı için framework/vendor uyuşmazlığı HyperOS 4 (Android 17) ile kıyasla çok daha düşüktür.
- **`ext4` dosya sistemi**: A71'in 4.14 kernel'i varsayılan olarak `ext4` kullanır (`erofs` yalnızca özel kernel ile önerilir).
- **`mi_ext` birleştirme**: A71'in stok `fstab` dosyasına dokunmadan açılması için donörün `mi_ext` içeriği otomatik olarak `product` ve `system` içine birleştirilir.

## Donör ROM Seçim Kriterleri
İyi sonuç için `donor_rom_url` olarak aşağıdakileri sağlayan **doğrudan indirilebilir** bir Xiaomi HyperOS 3 Recovery (`.zip` / `payload.bin`) veya Fastboot (`.tgz` / `super.img`) bağlantısı kullanın:
- **Android 16 / HyperOS 3**
- **Snapdragon** işlemci ailesi (MediaTek seçmeyin)
- **FHD+ (1080x2400)** ekran çözünürlüğü (A71 ile aynı yoğunluk/oran)
- Mümkünse orta segment bir Redmi/POCO modeli (daha küçük `system`/`product` boyutu → `safe_7.5gb` limitine daha rahat sığar)

## GitHub Actions ile Kullanım
1. GitHub'da yeni bir repository oluşturun ve `a71-hyperos3-port` klasörünü pushlayın:
   ```bash
   cd a71-hyperos3-port
   git add .
   git commit -m "Initial A71 HyperOS 3 port pipeline"
   git branch -M main
   git remote add origin https://github.com/<KULLANICI>/<REPO>.git
   git push -u origin main
   ```
2. GitHub'da **Actions → Port HyperOS 3 for Galaxy A71 → Run workflow** bölümünü açın.
3. Alanları doldurun:
   - **`base_rom_url`**: LineageOS 23 (`a71`) ROM `.zip` indirme linki
   - **`donor_rom_url`**: Xiaomi Snapdragon HyperOS 3 Recovery `.zip` veya Fastboot `.tgz` indirme linki
   - **`fs_type`**: `ext4` (önerilen) veya özel kernel kullanıyorsanız `erofs`
   - **`super_size_profile`**: `safe_7.5gb` (varsayılan, tüm SM-A715F PIT düzenleriyle güvenli) veya `extended_10.3gb` (LineageOS `a71-common` limiti)
   - **`selinux_permissive`**: İlk boot testleri için `true` bırakın
   - **`remove_miui_camera`**: `true` (A71'de GCam kullanılması önerilir)
4. Build bittiğinde parçalanmış dosyalar (`*.zip.001`, `*.zip.002`, ...) ve `SHA256SUMS.txt` **Releases** sekmesine yüklenir (GitHub Release 2 GiB dosya limiti nedeniyle).

## Parçaları Birleştirme ve Kurulum
1. Tüm `HyperOS3-a71-*.zip.00*` dosyalarını ve `SHA256SUMS.txt` dosyasını aynı klasöre indirin.
2. Tek `.zip` haline getirin:
   - **Windows CMD**:
     ```cmd
     copy /b HyperOS3-a71-*.zip.001+HyperOS3-a71-*.zip.002 HyperOS3-a71.zip
     ```
   - **Linux / macOS**:
     ```bash
     cat HyperOS3-a71-*.zip.* > HyperOS3-a71.zip
     ```
3. İsterseniz `SHA256SUMS.txt` ile doğruluğunu kontrol edin.
4. Cihazın resmi **Android 13** stok firmware (modem/bootloader) üzerinde olduğundan ve bootloader'ın açık olduğundan emin olun.
5. **TWRP / OrangeFox** üzerinden `.zip` dosyasını flaşlayın. Installer otomatik olarak:
   - Cihaz kodunu (`a71` / `SM-A715*`) doğrular,
   - `/dev/block/by-name/super` boyutunu kontrol eder,
   - Tüm gzip parçalarının SHA-256 doğrulamasını flaşlama **öncesinde** yapar,
   - `super.img` parçalarını geçici alan harcamadan doğrudan `super` bölümüne yazar ve `boot`, `dtbo` (varsa), AVB kapalı `vbmeta` flaşlar.
6. **İlk kurulumda reboot etmeden önce**: `Wipe → Format Data` (`yes`) yapın.

## Bilinen Çapraz-Marka Kısıtlamaları ve Sorun Giderme
- **VoLTE / IMS**: Samsung'un kapalı kaynak IMS yığını nedeniyle çalışmayabilir.
- **Ekran içi parmak izi (FOD)**: A71'in optik Goodix/Synaptics sensörü HyperOS FOD katmanıyla eşleşmediği için varsayılan olarak kapalıdır (`ro.hardware.fp.fod=false`).
- **Kamera**: Donör `MiuiCamera` uyumsuz olduğu için çıkarılır; Snapdragon 730 uyumlu bir **GCam** portu kurun.
- **Açılışta takılma (Bootloop)**:
  - `props_system.prop` içinde `persist.sys.usb.config=mtp,adb`, `ro.adb.secure=0`, `ro.debuggable=1` açıktır → bilgisayardan `adb logcat` ile hatayı yakalayın.
  - Kernel çökmesi varsa TWRP içinden `/sys/fs/pstore/` günlüklerini inceleyin.
  - Önceki adımlarda boyut aşımı alırsanız `device/a71/debloat.list` içine ek uygulamalar ekleyin veya `extended_10.3gb` profilini (cihazınızın `super` boyutu yetiyorsa) deneyin.

## Dizin Yapısı
- `config/a71.conf` — `SM-A715F` super boyutları ve paketleme ayarları
- `device/a71/` — `debloat.list`, `props_system.prop`, `props_product.prop`, `selinux_strip.list` ve isteğe bağlı `overlay/`
- `scripts/` — `00`–`04` Bash pipeline ve Python yardımcıları (`sdat2img.py`, `prop_patcher.py`, `fs_config_sync.py`, `selinux_vintf_patcher.py`)
- `flasher/` — POSIX `sh` recovery installer (`META-INF/com/google/android/update-binary`)
- `.github/workflows/` — Otomatik portlama ve CI doğrulama iş akışları
- `tests/` — Python yardımcı scriptleri için birim testleri
