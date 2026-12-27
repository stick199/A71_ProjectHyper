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
  <a href="https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4"><b>&#x2B07;&#xFE0F; Download Latest Release</b></a>
  &#x2022;
  <a href="#-installation-guide"><b>Installation</b></a>
  &#x2022;
  <a href="#-status--known-caveats"><b>Status &amp; Caveats</b></a>
  &#x2022;
  <a href="#-build-your-own"><b>Build Your Own</b></a>
  &#x2022;
  <a href="#-turkce"><b>Türkçe Rehber</b></a>
</p>

---

## &#x2728; Overview

**Project Hyper** brings Xiaomi's **HyperOS 3.0 (Android 16)** from **Xiaomi.eu `GARNET` (`OS3.0.307.0.WNRCNXM`)** to the **Samsung Galaxy A71 4G (`SM-A715F` / `a71`)**, built cleanly on top of the **LineageOS 23.2 (Android 16)** `boot`, `dtbo`, `vendor`, and `odm` stack.

### Key Highlights
- **Matched Android 16 base &amp; donor**: LineageOS 23.2 (`a71`) hardware stack paired with Snapdragon 7-series HyperOS 3.0 (`GARNET`) system partitions — lighter and better aligned for Snapdragon 730 (`sm7150`) than flagship dumps.
- **Native `mi_ext` merge**: Integrates Xiaomi's `mi_ext` content directly into `product` and `system` (merging `build.prop` without clobbering donor properties) so Galaxy A71's stock `fstab` mounts unchanged.
- **Kernel 4.14-safe `ext4` repacking**: Uses matched AOSP `mke2fs` (with an AOSP-compatible `mke2fs.conf`, avoiding incompatible features such as `orphan_file` / `metadata_csum_seed`), `e2fsdroid -e`, normalized `canned_fs_config` root &amp; `lost+found` entries, and `resize2fs -f -M` shrinking.
- **Multi-language &amp; debloated**: Built from Xiaomi.eu with telemetry/ad bloat removed (`MSA`, `Analytics`, `BugReport`, `CatchLog`, etc.), 60 Hz AMOLED refresh-rate lock, `420` DPI, and incompatible `MiuiCamera` stripped in favor of GCam.
- **Safe streaming recovery installer**: Pure POSIX `sh` `update-binary` checks device identity (`a71` / `SM-A715*`), validates `/dev/block/by-name/super` capacity via `blockdev --getsize64`, verifies SHA-256 checksums of every chunk **before writing**, and streams compressed chunks straight into `super` with zero temp storage overhead.
- **Reproducible GitHub Actions pipeline**: Supports `payload.bin`, `sdat/brotli`, `super.img.zst`, split sparse `super.img.N`, single `super.img`, and standalone `images/*.img(.zst)` archives.

---

## &#x1F4E6; Latest Build &amp; Partition Layout

| Field | Value |
| --- | --- |
| **Release** | [`a71-hyperos3-garnet-ext4`](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4) |
| **Device** | Samsung Galaxy A71 4G (`SM-A715F` / `a71` / `sm7150`) |
| **Base ROM** | LineageOS 23.2 (`lineage-23.2-20261223-nightly-a71-signed.zip`) |
| **Donor ROM** | Xiaomi.eu HyperOS 3.0 `GARNET` (`OS3.0.307.0.WNRCNXM`, Android 16) |
| **Filesystem** | `ext4` (4096-byte aligned, kernel 4.14 safe) |
| **Super Profile** | `extended_10.3gb` (`10,385,096,704` bytes / `9904 MiB`) |
| **Output Size** | `4,656,665,569` bytes (~4.34 GiB, split into 3 GitHub Release parts) |

| Logical Partition | Source | Size |
| --- | --- | ---: |
| `system` | HyperOS 3.0 `GARNET` | `1,505.59 MiB` |
| `system_ext` | HyperOS 3.0 `GARNET` | `1,463.08 MiB` |
| `product` *(+ `mi_ext`)* | HyperOS 3.0 `GARNET` | `5,184.76 MiB` |
| `vendor` | LineageOS 23.2 (`a71`) | `670.74 MiB` |
| `odm` | LineageOS 23.2 (`a71`) | `1.62 MiB` |
| **Total Used** | | **`8,825.79 MiB`** |
| **Free Headroom** | *(limit: `9,900.00 MiB`)* | **`1,074.21 MiB`** |

---

## &#x1F50D; Status &amp; Known Caveats

> [!WARNING]
> This is an experimental cross-brand port. Back up your data before flashing — you are responsible for your device. First-boot feedback and `logcat` / `pstore` reports are welcome in **Issues**.

| Component | Status | Notes |
| --- | --- | --- |
| Build / Repack / Super Check | ✅ **Verified** | Built green on GitHub Actions; `BUDGET CHECK: OK` |
| Recovery Flasher Safety | ✅ **Included** | Device check, `super` size check, pre-flash SHA-256 |
| SELinux / AVB Bring-up | 🛠️ **Permissive** | `vbmeta` AVB disabled (`flags=2`), `boot` patched permissive + ADB enabled |
| Boot / UI / Connectivity | 🔬 **Testing** | Initial hardware testing in progress (report logs in Issues) |
| Camera | 📷 **Use GCam** | Donor `MiuiCamera` removed; install a Snapdragon 730 GCam port |
| Optical Fingerprint (FOD) | ⚠️ **Disabled** | `ro.hardware.fp.fod=false` (Samsung optical HAL mismatch) |
| VoLTE / IMS | ⚠️ **Expected Caveat** | Closed-source Samsung IMS stack typically does not work cross-brand |
| Physical `super` Size | ⚠️ **10.3 GB Profile** | Devices with a 7.55 GB PIT layout are safely rejected by the installer |

---

## &#x1F680; Installation Guide

### 1. Prerequisites
- **Samsung Galaxy A71 4G** (`SM-A715F`, `SM-A715F/DS`, `SM-A715F/DSN`, `SM-A715F/DSM`)
- **Unlocked bootloader**
- Official **Android 13** stock firmware installed (matching bootloader/modem base)
- **TWRP** or **OrangeFox Recovery**

### 2. Download All Release Parts
Download all **4 files** from the [**Latest Release**](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4) into the same folder:
- `HyperOS3-a71-20261227-ext4.zip.001`
- `HyperOS3-a71-20261227-ext4.zip.002`
- `HyperOS3-a71-20261227-ext4.zip.003`
- `SHA256SUMS.txt`

*(GitHub Releases caps single assets at 2 GiB, so the flashable archive is split cleanly.)*

### 3. Reassemble &amp; Verify Checksum

**Windows (CMD):**
```cmd
copy /b HyperOS3-a71-20261227-ext4.zip.001+HyperOS3-a71-20261227-ext4.zip.002+HyperOS3-a71-20261227-ext4.zip.003 HyperOS3-a71-20261227-ext4.zip
certutil -hashfile HyperOS3-a71-20261227-ext4.zip SHA256
```

**Windows (PowerShell):**
```powershell
$out = [IO.File]::Create("$PWD\HyperOS3-a71-20261227-ext4.zip")
Get-ChildItem "HyperOS3-a71-20261227-ext4.zip.00*" | Sort-Object Name | ForEach-Object {
    $fs = [IO.File]::OpenRead($_.FullName); $fs.CopyTo($out); $fs.Dispose()
}
$out.Dispose()
Get-FileHash HyperOS3-a71-20261227-ext4.zip -Algorithm SHA256
```

**Linux / macOS:**
```bash
cat HyperOS3-a71-20261227-ext4.zip.* > HyperOS3-a71-20261227-ext4.zip
sha256sum -c SHA256SUMS.txt
```

### 4. Flash in Recovery
1. Boot into **TWRP / OrangeFox**.
2. Flash **`HyperOS3-a71-20261227-ext4.zip`**.
   - The installer verifies your device model, `super` partition size, and every chunk's SHA-256 **before** touching any block device.
3. On **first install**, perform **`Wipe → Format Data`** (type `yes`) **before rebooting**.
4. Reboot to system. First boot may take several minutes.

---

## &#x1F3D7;&#xFE0F; Porting Architecture

```mermaid
flowchart LR
    Base["LineageOS 23.2 (a71)<br/>boot, dtbo, vendor, odm"] --> Fetch["01 Fetch &amp; Extract"]
    Donor["Xiaomi.eu HyperOS 3 (GARNET)<br/>system, system_ext, product, mi_ext"] --> Fetch
    Fetch --> Unpack["02 Unpack EROFS/EXT4<br/>+ fs_config/file_contexts"]
    Unpack --> Patch["03 Patch Port<br/>mi_ext merge, debloat, props,<br/>SELinux strip, AVB, boot cmdline"]
    Patch --> Repack["04 Repack &amp; Zip<br/>AOSP mke2fs + e2fsdroid -e<br/>lpmake + gzip chunks + SHA-256"]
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
└── tests/               # Unit tests (props, sdat2img, fs_config, SELinux, LF checks)
```

---

## &#x2699;&#xFE0F; Build Your Own

1. **Fork** this repository and ensure **Settings → Actions → General → Workflow permissions** is set to **Read and write permissions**.
2. Go to **Actions → Port HyperOS 3 for Galaxy A71 → Run workflow**.
3. Provide direct download links for `base_rom_url` (LineageOS 23 `a71`) and `donor_rom_url` (Snapdragon FHD+ Android 16 HyperOS 3 ROM).
4. Optional toggles: `fs_type` (`ext4` / `erofs`), `super_size_profile` (`safe_7.5gb` / `extended_10.3gb`), `selinux_permissive`, `remove_miui_camera`, `publish_release`.

---

<a id="-turkce"></a>
<details>
<summary><b>&#x1F1F9;&#x1F1F7; Türkçe Kurulum ve Kullanım Rehberi (açmak için tıkla)</b></summary>

<br/>

### Gereksinimler
- **Samsung Galaxy A71 4G** (`SM-A715F`) — bootloader açık ve resmi **Android 13** firmware üzerinde olmalı
- **TWRP** veya **OrangeFox Recovery**

### İndirme ve Birleştirme
1. [Releases sayfasından](https://github.com/stick199/A71_ProjectHyper/releases/tag/a71-hyperos3-garnet-ext4) 4 dosyanın tamamını aynı klasöre indirin (`.001`, `.002`, `.003`, `SHA256SUMS.txt`).
2. **Windows CMD**'de tek `.zip` haline getirin:
   ```cmd
   copy /b HyperOS3-a71-20261227-ext4.zip.001+HyperOS3-a71-20261227-ext4.zip.002+HyperOS3-a71-20261227-ext4.zip.003 HyperOS3-a71-20261227-ext4.zip
   certutil -hashfile HyperOS3-a71-20261227-ext4.zip SHA256
   ```
3. **TWRP / OrangeFox** ile oluşan `.zip` dosyasını flaşlayın. Installer cihazı, `/dev/block/by-name/super` boyutunu ve tüm chunk SHA-256 özetlerini yazmadan önce kontrol eder.
4. **İlk kurulumda reboot etmeden önce**: `Wipe → Format Data` (`yes`) yapın.

### Sorun Giderme &amp; Bilinen Notlar
- İlk açılışta takılırsa `adb logcat` (ADB ve `selinux=permissive` açık derlendi) veya TWRP içinden `/sys/fs/pstore/` günlüklerini alıp **Issues** bölümünde paylaşın.
- `MiuiCamera` uyumsuz olduğu için çıkarıldı; Snapdragon 730 uyumlu bir **GCam** portu kurabilirsiniz.
- Çapraz-marka portlarda **VoLTE/IMS** ve **ekran içi optik parmak izi (FOD)** genelde çalışmaz (`ro.hardware.fp.fod=false`).
- Cihazınızın fiziksel `super` bölümü 7.55 GB ise installer veriye dokunmadan boyutu reddeder; bu durumda `safe_7.5gb` profili için `device/a71/debloat.list` genişletilmelidir.

</details>

---

## &#x1F64F; Credits &amp; Disclaimer

- **LineageOS** &amp; **Haky86** — Samsung Galaxy A71 (`a71`) Android 16 base, kernel &amp; vendor stack
- **Xiaomi.eu** — HyperOS 3.0 (`GARNET`) multi-language donor ROM
- **toraidl/HyperOS-Port-Python** — Prebuilt `e2fsdroid` / `mke2fs` toolchain reference
- **Rprop/aosp15_partition_tools**, **ssut/payload-dumper-go**, **topjohnwu/Magisk** (`magiskboot`)

Maintained by **[@stick199](https://github.com/stick199)**. Released under the [MIT License](LICENSE).
Samsung, Galaxy A71, Xiaomi, and HyperOS are trademarks of their respective owners. This project is not affiliated with Samsung Electronics or Xiaomi Corporation.
