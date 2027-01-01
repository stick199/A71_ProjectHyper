<p align="center">
  <img src="assets/banner.svg" alt="Project Hyper — HyperOS 3.0 for Samsung Galaxy A71" width="100%"/>
</p>

<p align="center">
  <b>Xiaomi HyperOS 3.0 (Android 16) port &amp; reproducible build pipeline for Samsung Galaxy A71 4G (<code>SM-A715F</code> / <code>a71</code>).</b>
</p>

<p align="center">
  <a href="https://github.com/stick199/A71_ProjectHyper/releases/latest">
    <img src="https://img.shields.io/github/v/release/stick199/A71_ProjectHyper?style=for-the-badge&color=38bdf8" alt="Latest Release"/>
  </a>
  <a href="https://github.com/stick199/A71_ProjectHyper/releases">
    <img src="https://img.shields.io/github/downloads/stick199/A71_ProjectHyper/total?style=for-the-badge&color=22c55e" alt="Total Downloads"/>
  </a>
  <a href="https://github.com/stick199/A71_ProjectHyper/actions/workflows/ci-verify.yml">
    <img src="https://img.shields.io/github/actions/workflow/status/stick199/A71_ProjectHyper/ci-verify.yml?style=for-the-badge&label=CI" alt="CI Status"/>
  </a>
  <img src="https://img.shields.io/badge/Android-16-3DDC84?style=for-the-badge&logo=android&logoColor=white" alt="Android 16"/>
  <img src="https://img.shields.io/badge/HyperOS-3.0-FF6900?style=for-the-badge&logo=xiaomi&logoColor=white" alt="HyperOS 3.0"/>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-blue?style=for-the-badge" alt="MIT License"/>
  </a>
</p>

<p align="center">
  <a href="https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-lite-plus"><b>&#x2B07;&#xFE0F; Download Lite+ (EROFS + HyperKernel v1.3)</b></a>
  &#x2022;
  <a href="https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4-7.5gb"><b>Lite (7.5 GB EXT4)</b></a>
  &#x2022;
  <a href="https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4"><b>Standard (10.3 GB EXT4)</b></a>
  &#x2022;
  <a href="https://github.com/stick199/HyperKernel_A71"><b>HyperKernel</b></a>
  &#x2022;
  <a href="#-installation-guide"><b>Installation</b></a>
  &#x2022;
  <a href="#-turkce"><b>Türkçe Rehber</b></a>
</p>

---

## &#x2728; Overview

**Project Hyper** brings Xiaomi's **HyperOS 3.0 (Android 16)** from **Xiaomi.eu `GARNET` (`OS3.0.307.0.WNRCNXM`)** to the **Samsung Galaxy A71 4G (`SM-A715F` / `a71`)**, built cleanly on top of the **LineageOS 23.2 (Android 16)** `boot`, `dtbo`, `vendor`, and `odm` stack with **[`HyperKernel v1.3`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71)** bundled across all three editions.

### Key Highlights
- **ROM tuning (`20270101`)**: Grants `system:system` `0664` permissions on `/dev/stune/top-app/schedtune.boost` for `libperfmgr` foreground boosts and sets `vm.page-cluster=0` for snappier ZRAM paging.
- **Calling &amp; flashlight fixes (`20261231` / `v1.3`)**: Preserves genuine `product/app/LyraSdkApp` (removing the incomplete `continuity_sdk_app` stub override that crashed `com.android.phone` on `ServiceName$Builder`), and exposes `/sys/class/leds/flashlight/brightness` via `leds-s2mu106.c` with `system:system` `0664` permissions for HyperOS quick-toggle torch.
- **Matched Android 16 base &amp; donor**: LineageOS 23.2 (`a71`) hardware stack paired with Snapdragon 7-series HyperOS 3.0 (`GARNET`) system partitions — lighter and better aligned for Snapdragon 730 (`sm7150`) than flagship dumps.
- **Display, RIL, SELinux &amp; stability fixes (`20261230`)**: Patches LineageOS `composer@2.4-service` for HyperOS 3 SurfaceFlinger compatibility, registers missing QTI UCE shared libraries (`hyper_missing_libs.xml`), preserves all SELinux domains in `strip_cil_file`, disables early `zram0` double-init, and guards `/dev/pmsg0` alongside `HyperKernel` `zsmalloc` + `CONFIG_PSTORE_PMSG_SSPLOG` fixes.
- **Native `mi_ext` merge**: Integrates Xiaomi's `mi_ext` content directly into `product` and `system` (merging `build.prop` without clobbering donor properties) so Galaxy A71's stock `fstab` mounts cleanly.
- **Lite+ `EROFS` (`lz4hc,9`)**: Packs `system`, `system_ext`, and `product` as `EROFS` (31% smaller footprint with faster reads) and patches `fstab.qcom` in both `vendor.img` and boot ramdisk.
- **Kernel 4.14-safe `ext4` repacking (`Lite` &amp; `Standard`)**: Uses matched AOSP `mke2fs` (avoiding incompatible features such as `orphan_file` / `metadata_csum_seed`), `e2fsdroid -e`, normalized `canned_fs_config` root &amp; `lost+found` entries, and `resize2fs -f -M` shrinking.
- **Multi-language &amp; debloated**: Built from Xiaomi.eu with telemetry/ad bloat and Play Auto Installs (`autoinstalls`, `GooglePartnerSetup`, `GoogleOneTimeInitializer`, `AutoRegistration`) removed, 60 Hz AMOLED refresh-rate lock, `420` DPI, and incompatible `MiuiCamera` stripped in favor of GCam.
- **Safe streaming recovery installer with Volume-Key Kernel Selector**: Pure POSIX `sh` `update-binary` checks device identity (`a71` / `SM-A715*`), validates `/dev/block/by-name/super` capacity via `blockdev --getsize64`, verifies SHA-256 checksums before writing, streams compressed chunks straight into `super`, and lets you pick between bundled HyperKernel profiles using the volume buttons (`Vol+` cycles, `Vol-` confirms, 15s timeout picks `v1.3 Stable`).
- **Reproducible GitHub Actions pipeline**: Supports `payload.bin`, `sdat/brotli`, `super.img.zst`, split sparse `super.img.N`, single `super.img`, and standalone `images/*.img(.zst)` archives.

---

## &#x1F4E6; Available Releases &amp; Partition Layout

All three editions (`20270101`) share the same patched pipeline and bundle **[`HyperKernel v1.3-hyper-a71`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71)** (`4.14.357-openela-HyperKernel-gf4324da37630`):

| Edition | FS / Kernel | Super Profile | Used / Limit | Download Size | Parts | Link |
| --- | --- | --- | ---: | ---: | :---: | --- |
| **Lite+** *(EROFS, Recommended)* | `erofs` / [`HyperKernel v1.3`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71) | `safe_7.5gb` | `3,857.30 / 7,196.00 MiB` | `~2.96 GiB` | `2` | [**`a71-hyperos3-garnet-lite-plus`**](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-lite-plus) |
| **Lite** *(Safe EXT4)* | `ext4` / [`HyperKernel v1.3`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71) | `safe_7.5gb` | `5,614.14 / 7,196.00 MiB` | `~2.84 GiB` | `2` | [**`a71-hyperos3-garnet-ext4-7.5gb`**](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4-7.5gb) |
| **Standard** *(Full EXT4)* | `ext4` / [`HyperKernel v1.3`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71) | `extended_10.3gb` | `8,974.71 / 9,900.00 MiB` | `~4.32 GiB` | `3` | [**`a71-hyperos3-garnet-ext4`**](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4) |

- **Base ROM**: LineageOS 23.2 (`lineage-23.2-20261223-nightly-a71-signed.zip` — `boot`, `dtbo`, `vendor`, `odm`)
- **Donor ROM**: Xiaomi.eu HyperOS 3.0 `GARNET` (`OS3.0.307.0.WNRCNXM`, Android 16)
- **Custom Kernel (All Editions)**: [`HyperKernel v1.3-hyper-a71`](https://github.com/stick199/HyperKernel_A71/releases/tag/v1.3-hyper-a71) (`4.14.357-openela-HyperKernel-gf4324da37630`, Google Clang + ThinLTO, GPLv2 source branch `hyper-16`)
- **Lite / Lite+ editions** remove incompatible on-device AI models (`taiyi`, `MiAICR`, `AIService`), 3D Super Wallpapers, and replaceable consumer bloat while keeping core HyperOS UI, `LyraSdkApp` (`continuity_sdk_app` for calling), and **Google Play** (`GmsCore`, `Phonesky`, `WebView`, `Gboard`) intact.

| Logical Partition | Source | Lite+ (`EROFS` / `7.5 GB`) | Lite (`EXT4` / `7.5 GB`) | Standard (`EXT4` / `10.3 GB`) |
| --- | --- | ---: | ---: | ---: |
| `system` | HyperOS 3.0 `GARNET` | `810.17 MiB` | `1,317.49 MiB` | `1,505.59 MiB` |
| `system_ext` | HyperOS 3.0 `GARNET` | `765.18 MiB` | `1,269.78 MiB` | `1,463.12 MiB` |
| `product` *(+ `mi_ext`)* | HyperOS 3.0 `GARNET` | `1,620.07 MiB` | `2,364.98 MiB` | `5,177.92 MiB` |
| `vendor` | LineageOS 23.2 (`a71`) | `660.27 MiB` | `660.27 MiB` | `826.45 MiB` |
| `odm` | LineageOS 23.2 (`a71`) | `1.62 MiB` | `1.62 MiB` | `1.62 MiB` |
| **Total Used** | | **`3,857.30 MiB`** | **`5,614.14 MiB`** | **`8,974.71 MiB`** |
| **Free Headroom** | | **`3,338.70 MiB`** | **`1,581.86 MiB`** | **`925.29 MiB`** |

### HyperKernel Options (Built-In Volume-Key Selector)
All three editions include a volume-key kernel menu during flashing (`Vol+` next, `Vol-` confirm, 15s timeout selects `[1]`):
1. **`HyperKernel v1.3 Stable`** (`hyper-16`, `f4324da`) — default balanced/battery profile.
2. **`HyperKernel v1.4 Profile A`** (`test-profile-a`, `e018f44`) — `CONFIG_HZ=300`, light `devfreq_boost` / `cpu_input_boost`, `adreno_idler` enabled.
3. **`HyperKernel v1.4 Profile B`** (`test-profile-b`, `9d936c1`) — `CONFIG_HZ=300`, higher `devfreq_boost` / `cpu_input_boost`, `adreno_idler` off, `CONFIG_IRQ_SBALANCE` enabled.

### HyperKernel `v1.3` Controls (TrustZone-Safe — No OC)
- **Torch fix (`v1.3`)**: Exposes `/sys/class/leds/flashlight/brightness` (`led_classdev`) backed by calibrated `s2mu106_fled` torch levels for HyperOS quick-toggle flashlight.
- **Stability fixes (`v1.2`)**: Fixed `mm/zsmalloc.c` `g_pool` use-after-free panic on `zram0` reset (`g_pool_lock`, `cancel_work_sync`); disabled buggy Samsung `CONFIG_PSTORE_PMSG_SSPLOG` hook to avoid `memcpy` overflow on large `pmsg` writes.
- **Qualcomm Sound Control** (`/sys/kernel/sound_control/`): `headphone_gain`, `mic_gain`, `speaker_gain`, `high_perf_mode` (`LOHIFI`)
- **KCAL Display Calibration**: `/sys/devices/platform/kcal_ctrl.0/` &amp; `/sys/module/msm_drm/parameters/kcal_*`
- **Boeffla Wakelock Blocker**: `/sys/class/misc/boeffla_wakelock_blocker/`
- **USB Fast Charge &amp; Bypass**: `/sys/kernel/fast_charge/force_fast_charge` (default `900 mA`, AICL/thermal safe) + Samsung native `batt_slate_mode` / `store_mode`
- **Network / I/O / Root**: **TCP BBR** default, `fq_codel`, **WireGuard**, **ZRAM `zstd`**, **BFQ / Kyber / mq-deadline**, tuned `schedutil` (`500`/`20000` us), `WQ_POWER_EFFICIENT_DEFAULT=y`, in-tree **KernelSU-Next + SuSFS**

---

## &#x1F50D; Status &amp; Known Caveats

> [!WARNING]
> This is an experimental cross-brand port. Back up your data before flashing — you are responsible for your device. Bug reports with `logcat` / `dmesg` / recovery logs are welcome in **Issues**.

| Component | Status | Notes |
| --- | --- | --- |
| Build / Repack / Super Check | ✅ **Verified** | All 3 editions built green on GitHub Actions; `BUDGET CHECK: OK` |
| Recovery Flasher Safety | ✅ **Included** | Device check, `super` size check, pre-flash SHA-256 |
| Boot &amp; 60 Hz AMOLED Display | ✅ **Verified (SM-A715F)** | Live-verified with `composer@2.4` HWC patch on Lite+; Lite &amp; Standard rebuilt on the same pipeline |
| Baseband &amp; Calling | ✅ **Confirmed (v1.3)** | `A715FXXSBDXB1`; calling restored by keeping `LyraSdkApp` (minor setup delay / `audioserver` `setMode` timeout under investigation) |
| Flashlight Quick-Toggle | ✅ **Confirmed (v1.3)** | Quick toggle works via `/sys/class/leds/flashlight/brightness` (`leds-s2mu106.c`; long-press/Dynamic Bar state sync pending) |
| NFC / WPA-WPA2 Wi-Fi | 🔬 **Investigating** | `mNfcAdapter=null`; Wi-Fi works with `WPA2-PSK Only` router mode (mixed handshake fails with `reason=23`) |
| System Services &amp; Bloatware | ✅ **Fixed** | 52 SELinux domains restored; Play Auto Installs (`autoinstalls` / `GooglePartnerSetup`) stripped |
| SELinux / AVB Bring-up | 🛠️ **Permissive** | `vbmeta` AVB disabled (`flags=2`), `boot` patched permissive |
| Camera | 📷 **Use GCam** | Donor `MiuiCamera` removed; install a Snapdragon 730 GCam port |
| Optical Fingerprint (FOD) | ⚠️ **Disabled** | `ro.hardware.fp.fod=false` (Samsung optical HAL mismatch) |
| VoLTE / IMS | ⚠️ **Expected Caveat** | Closed-source Samsung IMS stack typically does not work cross-brand |
| Physical `super` Size | ✅ **Both Covered** | Use **Lite+ / Lite (`safe_7.5gb`)** on 7.55 GB PIT layouts, or **Standard (`10.3gb`)** if supported |

---

## &#x1F680; Installation Guide

### 1. Prerequisites
- **Samsung Galaxy A71 4G** (`SM-A715F`, `SM-A715F/DS`, `SM-A715F/DSN`, `SM-A715F/DSM`)
- **Unlocked bootloader**
- Official **Android 13** stock firmware installed (matching bootloader/modem base)
- **TWRP** or **OrangeFox Recovery**

### 2. Download All Release Parts
Download every file from your chosen release into the same folder:
- **Lite+ (EROFS + HyperKernel v1.3):** [`.001`, `.002` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-lite-plus)
- **Lite (7.5 GB Safe Super EXT4 + HyperKernel v1.3):** [`.001`, `.002` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4-7.5gb)
- **Standard (10.3 GB Full EXT4 + HyperKernel v1.3):** [`.001`, `.002`, `.003` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4)

*(GitHub Releases caps single assets at 2 GiB, so the flashable archive is split cleanly.)*

### 3. Reassemble &amp; Verify Checksum

**Windows (CMD) — Lite+ (EROFS + HyperKernel v1.3):**
```cmd
copy /b HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip.001+HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip.002 HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip
certutil -hashfile HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip SHA256
```

**Windows (CMD) — Lite (7.5 GB EXT4 + HyperKernel v1.3):**
```cmd
copy /b HyperOS3-a71-20270101-ext4-7.5gb.zip.001+HyperOS3-a71-20270101-ext4-7.5gb.zip.002 HyperOS3-a71-20270101-ext4-7.5gb.zip
certutil -hashfile HyperOS3-a71-20270101-ext4-7.5gb.zip SHA256
```

**Windows (CMD) — Standard (10.3 GB EXT4 + HyperKernel v1.3):**
```cmd
copy /b HyperOS3-a71-20270101-ext4-10.3gb.zip.001+HyperOS3-a71-20270101-ext4-10.3gb.zip.002+HyperOS3-a71-20270101-ext4-10.3gb.zip.003 HyperOS3-a71-20270101-ext4-10.3gb.zip
certutil -hashfile HyperOS3-a71-20270101-ext4-10.3gb.zip SHA256
```

**Linux / macOS:**
```bash
# Lite+ (EROFS + HyperKernel v1.3)
cat HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip.* > HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip
# Lite (7.5 GB EXT4 + HyperKernel v1.3)
cat HyperOS3-a71-20270101-ext4-7.5gb.zip.* > HyperOS3-a71-20270101-ext4-7.5gb.zip
# Standard (10.3 GB EXT4 + HyperKernel v1.3)
cat HyperOS3-a71-20270101-ext4-10.3gb.zip.* > HyperOS3-a71-20270101-ext4-10.3gb.zip
sha256sum -c SHA256SUMS.txt
```

### 4. Flash in Recovery
1. Boot into **TWRP / OrangeFox**.
2. Flash the reassembled **`HyperOS3-a71-20270101-*.zip`** for your chosen edition.
   - The installer verifies your device model, `super` partition size, and every chunk's SHA-256 **before** touching any block device.
   - When the kernel selector prints in TWRP, press **Vol+** to cycle (`v1.3 Stable`, `v1.4 Profile A`, `v1.4 Profile B`) and **Vol-** to confirm. Leaving it alone for 15 seconds flashes `v1.3 Stable`.
3. On **first install**, perform **`Wipe → Format Data`** (type `yes`) **before rebooting**. When upgrading from an older Project Hyper build, dirty flash and wipe Cache/Dalvik only.
4. Reboot to system. First boot takes ~60–120 seconds for ART compilation.

---

## &#x1F3D7;&#xFE0F; Porting Architecture

```mermaid
flowchart LR
    Base["LineageOS 23.2 (a71)<br/>boot, dtbo, vendor, odm"] --> Fetch["01 Fetch &amp; Extract"]
    Donor["Xiaomi.eu HyperOS 3 (GARNET)<br/>system, system_ext, product, mi_ext"] --> Fetch
    Fetch --> Unpack["02 Unpack EROFS/EXT4<br/>+ fs_config/file_contexts"]
    Unpack --> Patch["03 Patch Port<br/>mi_ext merge, debloat, props,<br/>composer@2.4, RIL libs, SELinux, AVB"]
    Patch --> Repack["04 Repack &amp; Zip<br/>EROFS (lz4hc,9) / AOSP mke2fs<br/>lpmake + gzip chunks + SHA-256"]
    Repack --> Rel["GitHub Release<br/>Split Flashable ZIP"]
```

### Repository Structure
```text
.
├── .github/workflows/   # Automated ROM port & CI verification workflows
├── assets/              # Project Hyper banner artwork
├── config/a71.conf      # Device codename, super size profiles, packing defaults
├── device/a71/          # Debloat list, system/product props, SELinux strip list
├── flasher/             # POSIX sh recovery installer (META-INF/.../update-binary)
├── scripts/             # 00–04 pipeline scripts & stdlib Python helpers
└── tests/               # Unit tests (props, sdat2img, fs_config, SELinux, composer, LF checks)
```

---

## &#x2699;&#xFE0F; Build Your Own

1. **Fork** this repository and ensure **Settings → Actions → General → Workflow permissions** is set to **Read and write permissions**.
2. Go to **Actions → Port HyperOS 3 for Galaxy A71 → Run workflow**.
3. Provide direct download links for `base_rom_url` (LineageOS 23 `a71`) and `donor_rom_url` (Snapdragon FHD+ Android 16 HyperOS 3 ROM).
4. Optional toggles: `fs_type` (`ext4` / `erofs`), `super_size_profile` (`safe_7.5gb` / `extended_10.3gb`), `custom_kernel_url` (HyperKernel `boot-bundle.tar.gz`), `selinux_permissive`, `remove_miui_camera`, `publish_release`.

---

<a id="-turkce"></a>
<details>
<summary><b>&#x1F1F9;&#x1F1F7; Türkçe Kurulum ve Kullanım Rehberi (açmak için tıkla)</b></summary>

<br/>

### Gereksinimler
- **Samsung Galaxy A71 4G** (`SM-A715F`) — bootloader açık ve resmi **Android 13** firmware üzerinde olmalı
- **TWRP** veya **OrangeFox Recovery**

### İndirme ve Birleştirme
1. Sürümünüzü seçip aynı klasöre tüm parçaları ve `SHA256SUMS.txt` dosyasını indirin (üç sürüm de **HyperKernel v1.3** ve arama/el feneri düzeltmelerini içerir):
   - **Lite+ (EROFS + HyperKernel v1.3):** [`.001`, `.002` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-lite-plus)
   - **Lite (7.5 GB Güvenli Super EXT4 + HyperKernel v1.3):** [`.001`, `.002` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4-7.5gb)
   - **Standard (10.3 GB Tam EXT4 + HyperKernel v1.3):** [`.001`, `.002`, `.003` + `SHA256SUMS.txt`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4)
2. **Windows CMD**'de tek `.zip` haline getirin:
   ```cmd
   REM Lite+ (EROFS + HyperKernel v1.3)
   copy /b HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip.001+HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip.002 HyperOS3-a71-20270101-erofs-7.5gb-liteplus.zip

   REM Lite (7.5 GB EXT4 + HyperKernel v1.3)
   copy /b HyperOS3-a71-20270101-ext4-7.5gb.zip.001+HyperOS3-a71-20270101-ext4-7.5gb.zip.002 HyperOS3-a71-20270101-ext4-7.5gb.zip

   REM Standard (10.3 GB EXT4 + HyperKernel v1.3)
   copy /b HyperOS3-a71-20270101-ext4-10.3gb.zip.001+HyperOS3-a71-20270101-ext4-10.3gb.zip.002+HyperOS3-a71-20270101-ext4-10.3gb.zip.003 HyperOS3-a71-20270101-ext4-10.3gb.zip
   ```
3. **TWRP / OrangeFox** ile oluşan `.zip` dosyasını flaşlayın. Installer cihazı, `/dev/block/by-name/super` boyutunu ve tüm chunk SHA-256 özetlerini yazmadan önce kontrol eder.
4. **İlk kurulumda reboot etmeden önce**: `Wipe → Format Data` (`yes`) yapın.

### Sorun Giderme &amp; Bilinen Notlar
- İlk açılışta takılırsa `adb logcat`, `dmesg` veya TWRP içinden `/sys/fs/pstore/` günlüklerini alıp **Issues** bölümünde paylaşın.
- `MiuiCamera` uyumsuz olduğu için çıkarıldı; Snapdragon 730 uyumlu bir **GCam** portu kurabilirsiniz.
- Çapraz-marka portlarda **VoLTE/IMS** ve **ekran içi optik parmak izi (FOD)** genelde çalışmaz (`ro.hardware.fp.fod=false`).
- Cihazınızın fiziksel `super` bölümü 7.55 GB ise **Lite+** veya **Lite (`safe_7.5gb`)** sürümünü kullanın; **Standard (`10.3gb`)** kurulumda boyutu reddedip verilerinize dokunmadan durur.

</details>

---

## &#x1F64F; Credits &amp; Disclaimer

- **LineageOS** &amp; **Haky86** — Samsung Galaxy A71 (`a71`) Android 16 base, kernel &amp; vendor stack
- **pascua28** — `PrimeKernel` base for [`HyperKernel_A71`](https://github.com/stick199/HyperKernel_A71)
- **Xiaomi.eu** — HyperOS 3.0 (`GARNET`) multi-language donor ROM
- **toraidl/HyperOS-Port-Python** — Prebuilt `e2fsdroid` / `mke2fs` / `mkfs.erofs` toolchain reference
- **Rprop/aosp15_partition_tools**, **ssut/payload-dumper-go**, **topjohnwu/Magisk** (`magiskboot`)

Maintained by **[@stick199](https://github.com/stick199)**. Released under the [MIT License](LICENSE).
Samsung, Galaxy A71, Xiaomi, and HyperOS are trademarks of their respective owners. This project is not affiliated with Samsung Electronics or Xiaomi Corporation.
