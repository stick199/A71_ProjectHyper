#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${REPO_ROOT}/config/a71.conf"

export PATH="${REPO_ROOT}/tools/bin:${PATH}"

BASE_DIR="${REPO_ROOT}/work/images/base"
EXTRACTED_DIR="${REPO_ROOT}/work/extracted"
DEVICE_DIR="${REPO_ROOT}/device/a71"

REMOVE_MIUI_CAMERA="${REMOVE_MIUI_CAMERA:-true}"
SELINUX_PERMISSIVE="${SELINUX_PERMISSIVE:-true}"
SUPER_SIZE_PROFILE="${SUPER_SIZE_PROFILE:-safe_7.5gb}"
FS_TYPE="${FS_TYPE:-${DEFAULT_FS_TYPE}}"
CUSTOM_KERNEL_URL="${CUSTOM_KERNEL_URL:-}"
EXTRA_KERNELS="${EXTRA_KERNELS:-}"

apply_debloat_file() {
  local list_file="$1"
  [[ -f "${list_file}" ]] || return 0
  log "Applying $(basename "${list_file}")..."
  while IFS= read -r raw_line || [[ -n "${raw_line}" ]]; do
    line="${raw_line%%#*}"
    line="$(echo "${line}" | xargs || true)"
    [[ -z "${line}" ]] && continue
    target="${EXTRACTED_DIR}/${line}"
    if [[ -e "${target}" ]]; then
      log "Removing bloat: ${line}"
      sudo rm -rf "${target}"
    fi
  done < "${list_file}"
}

log() {
  echo "[03_patch_port] $*"
}

# 1. Merge mi_ext into product and system so stock A71 fstab mounts cleanly.
if [[ -d "${EXTRACTED_DIR}/mi_ext" ]]; then
  log "Merging mi_ext into product and system..."
  ORIG_PROD_PROP="${REPO_ROOT}/work/meta/orig_product_build.prop"
  ORIG_SYS_PROP="${REPO_ROOT}/work/meta/orig_system_build.prop"
  SYS_BUILD_PROP="${EXTRACTED_DIR}/system/system/build.prop"
  if [[ ! -f "${SYS_BUILD_PROP}" && -f "${EXTRACTED_DIR}/system/build.prop" ]]; then
    SYS_BUILD_PROP="${EXTRACTED_DIR}/system/build.prop"
  fi
  rm -f "${ORIG_PROD_PROP}" "${ORIG_SYS_PROP}"

  if [[ -f "${EXTRACTED_DIR}/product/etc/build.prop" ]]; then
    sudo cp -af "${EXTRACTED_DIR}/product/etc/build.prop" "${ORIG_PROD_PROP}"
  fi
  if [[ -f "${SYS_BUILD_PROP}" ]]; then
    sudo cp -af "${SYS_BUILD_PROP}" "${ORIG_SYS_PROP}"
  fi

  if [[ -d "${EXTRACTED_DIR}/mi_ext/product" ]]; then
    sudo cp -af "${EXTRACTED_DIR}/mi_ext/product/." "${EXTRACTED_DIR}/product/"
  fi
  if [[ -d "${EXTRACTED_DIR}/mi_ext/system" ]]; then
    if [[ -d "${EXTRACTED_DIR}/system/system" ]]; then
      sudo cp -af "${EXTRACTED_DIR}/mi_ext/system/." "${EXTRACTED_DIR}/system/system/"
    else
      sudo cp -af "${EXTRACTED_DIR}/mi_ext/system/." "${EXTRACTED_DIR}/system/"
    fi
  fi

  # Restore original donor build.prop files before merging mi_ext props so cp -af never clobbers them.
  if [[ -f "${ORIG_PROD_PROP}" ]]; then
    sudo cp -af "${ORIG_PROD_PROP}" "${EXTRACTED_DIR}/product/etc/build.prop"
  fi
  if [[ -f "${ORIG_SYS_PROP}" ]]; then
    sudo cp -af "${ORIG_SYS_PROP}" "${SYS_BUILD_PROP}"
  fi

  for mi_prop in "${EXTRACTED_DIR}/mi_ext/etc/build.prop" "${EXTRACTED_DIR}/mi_ext/product/etc/build.prop"; do
    if [[ -f "${mi_prop}" && -f "${EXTRACTED_DIR}/product/etc/build.prop" ]]; then
      log "Merging ${mi_prop} into product/etc/build.prop"
      sudo python3 "${REPO_ROOT}/scripts/prop_patcher.py" merge \
        "${EXTRACTED_DIR}/product/etc/build.prop" \
        "${mi_prop}" \
        "${EXTRACTED_DIR}/product/etc/build.prop"
    fi
  done
  if [[ -f "${EXTRACTED_DIR}/mi_ext/system/build.prop" && -f "${SYS_BUILD_PROP}" ]]; then
    log "Merging mi_ext/system/build.prop into ${SYS_BUILD_PROP}"
    sudo python3 "${REPO_ROOT}/scripts/prop_patcher.py" merge \
      "${SYS_BUILD_PROP}" \
      "${EXTRACTED_DIR}/mi_ext/system/build.prop" \
      "${SYS_BUILD_PROP}"
  fi
  rm -f "${ORIG_PROD_PROP}" "${ORIG_SYS_PROP}"
  sudo rm -rf "${EXTRACTED_DIR}/mi_ext"
else
  log "No mi_ext directory present; skipping merge."
fi

# 2. Debloat unnecessary HyperOS apps/telemetry.
apply_debloat_file "${DEVICE_DIR}/debloat.list"

# Remove donor nosdcard RRO overlays so microSD storage works on Galaxy A71.
for nosd in "${EXTRACTED_DIR}"/product/overlay/*__nosdcard__* "${EXTRACTED_DIR}"/system_ext/overlay/*__nosdcard__*; do
  if [[ -e "${nosd}" ]]; then
    log "Removing donor nosdcard overlay: ${nosd}"
    sudo rm -rf "${nosd}"
  fi
done

if [[ "${SUPER_SIZE_PROFILE}" == "safe_7.5gb" && -f "${DEVICE_DIR}/debloat_lite.list" ]]; then
  log "Partition sizes before lite debloat:"
  sudo du -sh "${EXTRACTED_DIR}/system" "${EXTRACTED_DIR}/system_ext" "${EXTRACTED_DIR}/product" || true
  apply_debloat_file "${DEVICE_DIR}/debloat_lite.list"
  log "Partition sizes after lite debloat:"
  sudo du -sh "${EXTRACTED_DIR}/system" "${EXTRACTED_DIR}/system_ext" "${EXTRACTED_DIR}/product" || true
fi

if [[ -f "${DEVICE_DIR}/debloat_extreme.list" ]]; then
  apply_debloat_file "${DEVICE_DIR}/debloat_extreme.list"
fi

if [[ "${REMOVE_MIUI_CAMERA}" == "true" ]]; then
  log "Removing incompatible donor MiuiCamera..."
  for cam_dir in \
    "${EXTRACTED_DIR}/product/priv-app/MiuiCamera" \
    "${EXTRACTED_DIR}/product/app/MiuiCamera" \
    "${EXTRACTED_DIR}/product/priv-app/MiCamera" \
    "${EXTRACTED_DIR}/system/system/priv-app/MiuiCamera" \
    "${EXTRACTED_DIR}/system/system/app/MiuiCamera"; do
    if [[ -e "${cam_dir}" ]]; then
      log "Removing ${cam_dir}"
      sudo rm -rf "${cam_dir}"
    fi
  done
fi

# 3. Merge A71 property overrides.
SYS_PROP="${EXTRACTED_DIR}/system/system/build.prop"
if [[ ! -f "${SYS_PROP}" && -f "${EXTRACTED_DIR}/system/build.prop" ]]; then
  SYS_PROP="${EXTRACTED_DIR}/system/build.prop"
fi
if [[ -f "${SYS_PROP}" && -f "${DEVICE_DIR}/props_system.prop" ]]; then
  log "Patching ${SYS_PROP}..."
  sudo python3 "${REPO_ROOT}/scripts/prop_patcher.py" merge \
    "${SYS_PROP}" "${DEVICE_DIR}/props_system.prop" "${SYS_PROP}"
fi

PROD_PROP="${EXTRACTED_DIR}/product/etc/build.prop"
if [[ -f "${PROD_PROP}" && -f "${DEVICE_DIR}/props_product.prop" ]]; then
  log "Patching ${PROD_PROP}..."
  sudo python3 "${REPO_ROOT}/scripts/prop_patcher.py" merge \
    "${PROD_PROP}" "${DEVICE_DIR}/props_product.prop" "${PROD_PROP}"
fi

if [[ -f "${DEVICE_DIR}/props_extreme.prop" ]]; then
  for ext_target in "${SYS_PROP}" "${PROD_PROP}"; do
    if [[ -f "${ext_target}" ]]; then
      log "Merging Extreme overrides into ${ext_target}..."
      sudo python3 "${REPO_ROOT}/scripts/prop_patcher.py" merge \
        "${ext_target}" "${DEVICE_DIR}/props_extreme.prop" "${ext_target}"
    fi
  done
fi

# 4. Copy optional user overlays if provided under device/a71/overlay/<part>/.
for part in system system_ext product; do
  ov_dir="${DEVICE_DIR}/overlay/${part}"
  if [[ -d "${ov_dir}" && -d "${EXTRACTED_DIR}/${part}" ]]; then
    log "Applying overlay files for ${part}..."
    sudo cp -af "${ov_dir}/." "${EXTRACTED_DIR}/${part}/"
  fi
done

# 5. Strip conflicting donor SELinux rules/contexts and mi_ext init hooks.
for se_dir in \
  "${EXTRACTED_DIR}/system_ext/etc/selinux" \
  "${EXTRACTED_DIR}/product/etc/selinux"; do
  if [[ -d "${se_dir}" ]]; then
    log "Stripping conflicting SELinux entries in ${se_dir}..."
    sudo python3 "${REPO_ROOT}/scripts/selinux_vintf_patcher.py" strip-selinux \
      --dir "${se_dir}" --patterns "${DEVICE_DIR}/selinux_strip.list"
  fi
done

# 5b. Patch base vendor_sepolicy.cil for HyperOS 3.0 secilc compatibility
# (and allow init early-init permissive switch when SELINUX_PERMISSIVE=true).
VENDOR_CIL="${EXTRACTED_DIR}/vendor/etc/selinux/vendor_sepolicy.cil"
VENDOR_VERS="${EXTRACTED_DIR}/vendor/etc/selinux/plat_sepolicy_vers.txt"
if [[ ! -f "${VENDOR_CIL}" ]]; then
  echo "ERROR: ${VENDOR_CIL} missing; cannot patch vendor SELinux CIL" >&2
  exit 1
fi
VENDOR_CIL_ARGS=(--cil "${VENDOR_CIL}" --vers-file "${VENDOR_VERS}")
if [[ -f "${EXTRACTED_DIR}/vendor/etc/selinux/vendor_property_contexts" ]]; then
  VENDOR_CIL_ARGS+=(--prop-contexts "${EXTRACTED_DIR}/vendor/etc/selinux/vendor_property_contexts")
fi
if [[ "${SELINUX_PERMISSIVE}" == "true" ]]; then
  VENDOR_CIL_ARGS+=(--permissive)
fi
log "Patching ${VENDOR_CIL} (permissive=${SELINUX_PERMISSIVE})..."
sudo python3 "${REPO_ROOT}/scripts/selinux_vintf_patcher.py" patch-vendor-cil "${VENDOR_CIL_ARGS[@]}"

if [[ "${SELINUX_PERMISSIVE}" == "true" && -d "${EXTRACTED_DIR}/product/etc/init" ]]; then
  log "Installing product/etc/init/init.hyper_selinux.rc (early-init enforcing=0)..."
  sudo tee "${EXTRACTED_DIR}/product/etc/init/init.hyper_selinux.rc" >/dev/null <<'EOF'
on early-init
    write /sys/fs/selinux/enforce 0
EOF
  sudo chmod 0644 "${EXTRACTED_DIR}/product/etc/init/init.hyper_selinux.rc"
fi

for init_dir in \
  "${EXTRACTED_DIR}/system/system/etc/init" \
  "${EXTRACTED_DIR}/system_ext/etc/init" \
  "${EXTRACTED_DIR}/product/etc/init"; do
  if [[ -d "${init_dir}" ]]; then
    log "Patching mi_ext triggers in ${init_dir}..."
    sudo python3 "${REPO_ROOT}/scripts/selinux_vintf_patcher.py" patch-init \
      --dir "${init_dir}"
  fi
done

# 6. Patch vendor fstab for EROFS mounts when FS_TYPE=erofs.
if [[ "${FS_TYPE}" == "erofs" ]]; then
  log "Patching unpacked vendor fstab files for EROFS logical mounts..."
  VENDOR_EROFS_COUNT=0
  if [[ ! -d "${EXTRACTED_DIR}/vendor/etc" ]]; then
    echo "ERROR: ${EXTRACTED_DIR}/vendor/etc missing; cannot patch fstab for EROFS" >&2
    exit 1
  fi
  for fstab_file in "${EXTRACTED_DIR}/vendor/etc"/fstab.*; do
    [[ -f "${fstab_file}" ]] || continue
    if grep -qE '^(system|system_ext|product)[[:space:]]' "${fstab_file}"; then
      log "Patching ${fstab_file}..."
      sudo python3 "${REPO_ROOT}/scripts/fstab_patcher.py" patch-erofs "${fstab_file}"
      c="$(grep -cE '^(system|system_ext|product)[[:space:]]+[^[:space:]]+[[:space:]]+erofs[[:space:]]' "${fstab_file}" || true)"
      VENDOR_EROFS_COUNT=$((VENDOR_EROFS_COUNT + c))
    fi
  done
  if [[ "${VENDOR_EROFS_COUNT}" -eq 0 ]]; then
    echo "ERROR: Zero erofs lines present in vendor/etc/fstab.* after patching" >&2
    exit 1
  fi
  log "Vendor fstab EROFS patching complete (${VENDOR_EROFS_COUNT} erofs entries total)."
fi

# 7. Add ZRAM ZSTD init hook when bundling HyperKernel and disable early fstab zram0
#    so HyperOS system_perf_init initializes zram0 cleanly once (avoids zsmalloc g_pool UAF).
if [[ -n "${CUSTOM_KERNEL_URL}" && -d "${EXTRACTED_DIR}/product/etc/init" ]]; then
  log "Installing product/etc/init/init.hyper_zram.rc (lz4)..."
  sudo tee "${EXTRACTED_DIR}/product/etc/init/init.hyper_zram.rc" >/dev/null <<'EOF'
on init
    write /sys/block/zram0/comp_algorithm lz4
EOF
  sudo chmod 0644 "${EXTRACTED_DIR}/product/etc/init/init.hyper_zram.rc"
fi

if [[ -d "${EXTRACTED_DIR}/vendor/etc" ]]; then
  for fstab_file in "${EXTRACTED_DIR}/vendor/etc"/fstab.*; do
    [[ -f "${fstab_file}" ]] || continue
    if grep -qE '^[[:space:]]*/dev/block/zram0[[:space:]]' "${fstab_file}"; then
      log "Disabling early zram0 swap in ${fstab_file}..."
      sudo python3 "${REPO_ROOT}/scripts/fstab_patcher.py" disable-zram "${fstab_file}"
    fi
  done
fi

# 7b. Install BPF filter + /dev/pmsg0 guard (skips incompatible vendor osrtpPolicy.o
#     and avoids Samsung CONFIG_PSTORE_PMSG_SSPLOG memcpy overflow on large JSON logs).
if [[ -d "${EXTRACTED_DIR}/vendor/bin" && -d "${EXTRACTED_DIR}/vendor/etc/init" ]]; then
  log "Installing vendor/bin/hyper_bpffix.sh and vendor/etc/init/init.hyper_bpffix.rc..."
  sudo tee "${EXTRACTED_DIR}/vendor/bin/hyper_bpffix.sh" >/dev/null <<'EOF'
#!/vendor/bin/sh
TB=/vendor/bin/toybox_vendor
if [ -e /dev/pmsg0 ]; then
    $TB rm -f /dev/pmsg0
    echo "hyper_bpffix: removed /dev/pmsg0" > /dev/kmsg
fi
SRC=/apex/com.android.tethering/etc/bpf/netd_shared
DST=/dev/hyper_bpf_netd
if [ -d "$SRC" ] && [ -f "$SRC/osrtpPolicy.o" ]; then
    $TB mkdir -p "$DST"
    for f in "$SRC"/*.o; do
        [ -f "$f" ] || continue
        base="${f##*/}"
        case "$base" in
            osrtpPolicy.o|mi_*.o|*miui*.o) continue ;;
        esac
        $TB cp -a "$f" "$DST/$base"
    done
    $TB chmod 0755 "$DST"
    $TB chmod 0644 "$DST"/*.o 2>/dev/null || true
    $TB chown 0:0 "$DST" "$DST"/*.o 2>/dev/null || true
    $TB mount -o bind "$DST" "$SRC"
    echo "hyper_bpffix: bind-mounted $DST -> $SRC" > /dev/kmsg
fi
EOF
  sudo chmod 0755 "${EXTRACTED_DIR}/vendor/bin/hyper_bpffix.sh"

  sudo tee "${EXTRACTED_DIR}/vendor/etc/init/init.hyper_bpffix.rc" >/dev/null <<'EOF'
on init
    rm /dev/pmsg0

on post-fs
    rm /dev/pmsg0

on post-fs-data
    rm /dev/pmsg0
    exec u:r:init:s0 root root -- /vendor/bin/sh /vendor/bin/hyper_bpffix.sh

on early-boot
    rm /dev/pmsg0

on boot
    chown system system /sys/class/leds/flashlight/brightness
    chmod 0664 /sys/class/leds/flashlight/brightness
    chown system system /dev/stune/top-app/schedtune.boost
    chmod 0664 /dev/stune/top-app/schedtune.boost
    write /proc/sys/vm/page-cluster 0
    start nfc_hal_service

on property:sys.boot_completed=1
    chown system system /dev/stune/top-app/schedtune.boost
    chmod 0664 /dev/stune/top-app/schedtune.boost
    write /proc/sys/vm/page-cluster 0
EOF
  sudo chmod 0644 "${EXTRACTED_DIR}/vendor/etc/init/init.hyper_bpffix.rc"

  log "Installing vendor/bin/hyper_extreme.sh and vendor/etc/init/init.hyper_extreme.rc..."
  sudo tee "${EXTRACTED_DIR}/vendor/bin/hyper_extreme.sh" >/dev/null <<'EOF'
#!/vendor/bin/sh
# Extreme Edition runtime tuner (runs once at boot_completed; remove FDE.AI to avoid conflicts).

w() {
    [ -w "$1" ] && echo "$2" > "$1" 2>/dev/null || true
}

# CPU schedutil tuning (Little cpu0 + Big cpu6)
for cpu in cpu0 cpu6; do
    gov="/sys/devices/system/cpu/${cpu}/cpufreq/schedutil"
    if [ -d "$gov" ]; then
        w "${gov}/up_rate_limit_us" 0
        w "${gov}/down_rate_limit_us" 50000
        w "${gov}/hispeed_load" 75
    fi
done

# Schedtune top-app & foreground boost
w /dev/stune/top-app/schedtune.boost 25
w /dev/stune/top-app/schedtune.prefer_idle 1
w /dev/stune/foreground/schedtune.prefer_idle 1

# Adreno 618 KGSL tuning (keeps hardware safety nap available)
w /sys/class/kgsl/kgsl-3d0/idle_timer 150
w /sys/class/kgsl/kgsl-3d0/throttling 0
w /sys/class/kgsl/kgsl-3d0/force_no_nap 0
w /sys/class/kgsl/kgsl-3d0/bus_split 0

# UFS I/O queue tuning
w /sys/block/sda/queue/scheduler deadline
w /sys/block/sda/queue/read_ahead_kb 256
w /sys/block/sda/queue/iostats 0
w /sys/block/sda/queue/add_random 0
w /sys/block/sda/queue/nr_requests 128

# VM / ZRAM tuning
w /proc/sys/vm/page-cluster 0
w /proc/sys/vm/swappiness 60
w /proc/sys/vm/vfs_cache_pressure 80
w /proc/sys/vm/stat_interval 15

# One-time 0.5x HyperOS animation scale initialization
if [ "$(getprop persist.hyper.extreme_anim_init 2>/dev/null)" != "1" ]; then
    /system/bin/settings put global window_animation_scale 0.5 >/dev/null 2>&1 || true
    /system/bin/settings put global transition_animation_scale 0.5 >/dev/null 2>&1 || true
    /system/bin/settings put global animator_duration_scale 0.5 >/dev/null 2>&1 || true
    setprop persist.hyper.extreme_anim_init 1 2>/dev/null || true
fi

echo "hyper_extreme: applied Extreme Edition tuning" > /dev/kmsg
EOF
  sudo chmod 0755 "${EXTRACTED_DIR}/vendor/bin/hyper_extreme.sh"

  sudo tee "${EXTRACTED_DIR}/vendor/etc/init/init.hyper_extreme.rc" >/dev/null <<'EOF'
on property:sys.boot_completed=1
    exec u:r:init:s0 root root -- /vendor/bin/sh /vendor/bin/hyper_extreme.sh
EOF
  sudo chmod 0644 "${EXTRACTED_DIR}/vendor/etc/init/init.hyper_extreme.rc"
fi

# 7b2. Relax soft CPU/GPU thermal throttling thresholds (+5 C) while preserving critical shutdown/hotplug/battery limits.
if [[ -d "${EXTRACTED_DIR}/vendor/etc" ]]; then
  for tconf in "${EXTRACTED_DIR}/vendor/etc"/thermal-engine*.conf; do
    [[ -f "${tconf}" ]] || continue
    log "Applying safe +5 C soft thermal relaxation to ${tconf}..."
    sudo python3 - "${tconf}" <<'PY'
import re
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8", errors="replace")
skip_tokens = ("shutdown", "hotplug", "battery", "skin_crit")

lines = text.splitlines()
out = []
cur_section = ""
changed = 0

for ln in lines:
    stripped = ln.strip()
    m_sec = re.match(r"^\[([^\]]+)\]", stripped)
    if m_sec:
        cur_section = m_sec.group(1).lower()
        out.append(ln)
        continue
    if any(tok in cur_section for tok in skip_tokens):
        out.append(ln)
        continue
    m_thr = re.match(r"^(\s*(?:thresholds|thresholds_clr)\s+)(.+)$", ln)
    if m_thr:
        prefix, vals = m_thr.group(1), m_thr.group(2)
        new_parts = []
        for tok in vals.split():
            if tok.isdigit():
                v = int(tok)
                if 40000 <= v <= 75000:
                    new_parts.append(str(v + 5000))
                    changed += 1
                    continue
            new_parts.append(tok)
        out.append(prefix + " ".join(new_parts))
    else:
        out.append(ln)

if changed > 0:
    p.write_bytes(("\n".join(out) + "\n").encode("utf-8"))
print(f"thermal-engine soft thresholds relaxed: {changed} value(s) in {p}")
PY
  done
fi

# 7c. Patch LineageOS composer@2.4-service to skip unknown QTI vendor HWC commands (0x8000000).
COMPOSER_BIN="${EXTRACTED_DIR}/vendor/bin/hw/android.hardware.graphics.composer@2.4-service"
if [[ -f "${COMPOSER_BIN}" ]]; then
  log "Patching ${COMPOSER_BIN} for HyperOS 3 SurfaceFlinger compatibility..."
  sudo python3 "${REPO_ROOT}/scripts/patch_composer.py" "${COMPOSER_BIN}"
fi

# 7c2. Patch LineageOS audio@6.0-impl.sm6150.so to skip infinite vendor.calls.slot_id0 spin loop in PrimaryDevice::setMode.
AUDIO_HAL_BIN="${EXTRACTED_DIR}/vendor/lib/hw/android.hardware.audio@6.0-impl.sm6150.so"
if [[ -f "${AUDIO_HAL_BIN}" ]]; then
  log "Patching ${AUDIO_HAL_BIN} to prevent PrimaryDevice::setMode call delay timeout..."
  sudo python3 "${REPO_ROOT}/scripts/patch_audio_hal.py" "${AUDIO_HAL_BIN}"
fi

# 7c3. Relax wpa_supplicant PMF/RSN overriding for mixed WPA/WPA2-PSK routers (avoids reason=23 handshake failure).
for wpa_conf in \
  "${EXTRACTED_DIR}/vendor/etc/wifi/wpa_supplicant.conf" \
  "${EXTRACTED_DIR}/vendor/etc/wifi/wpa_supplicant_overlay.conf"; do
  if [[ -f "${wpa_conf}" ]]; then
    log "Patching ${wpa_conf} (pmf=0, rsn_overriding=0)..."
    sudo python3 - "${wpa_conf}" <<'PY'
import re
import sys
from pathlib import Path

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
text = re.sub(r"^pmf=1$", "pmf=0", text, flags=re.M)
text = re.sub(r"^rsn_overriding=1$", "rsn_overriding=0", text, flags=re.M)
p.write_bytes(text.encode("utf-8"))
PY
  fi
done

# 7d. Register missing shared libraries required by TeleService/IMS/Bluetooth apps.
if [[ -d "${EXTRACTED_DIR}/vendor/etc/permissions" && -d "${EXTRACTED_DIR}/system_ext/framework" ]]; then
  log "Generating vendor/etc/permissions/hyper_missing_libs.xml..."
  sudo python3 - "${EXTRACTED_DIR}" <<'PY'
import sys
from pathlib import Path

ext_dir = Path(sys.argv[1])
fw_dir = ext_dir / "system_ext" / "framework"
out_xml = ext_dir / "vendor" / "etc" / "permissions" / "hyper_missing_libs.xml"

libs = [
    ("com.qualcomm.qti.uceservice-V2.0-java", "com.qualcomm.qti.uceservice-V2.0-java.jar"),
    ("com.qualcomm.qti.uceservice-V2.1-java", "com.qualcomm.qti.uceservice-V2.1-java.jar"),
    ("com.qualcomm.qti.uceservice-V2.2-java", "com.qualcomm.qti.uceservice-V2.2-java.jar"),
    ("com.qualcomm.qti.uceservice-V2.3-java", "com.qualcomm.qti.uceservice-V2.3-java.jar"),
    ("vendor.qti.ims.uceaidlservice-V1-java", "vendor.qti.ims.uceaidlservice-V1-java.jar"),
]
entries = [
    f'    <library name="{name}"\n             file="/system_ext/framework/{jar}"/>'
    for name, jar in libs
    if (fw_dir / jar).is_file()
]
if entries:
    body = '<?xml version="1.0" encoding="utf-8"?>\n<permissions>\n' + "\n".join(entries) + "\n</permissions>\n"
    out_xml.write_bytes(body.encode("utf-8"))
    print(f"Registered {len(entries)} shared libraries in {out_xml}")
else:
    print("No matching missing shared library jars found.")
PY
  [[ -f "${EXTRACTED_DIR}/vendor/etc/permissions/hyper_missing_libs.xml" ]] && \
    sudo chmod 0644 "${EXTRACTED_DIR}/vendor/etc/permissions/hyper_missing_libs.xml"
fi

# 8. Build AVB-disabled vbmeta.img (flags=2 disables dm-verity + verification).
log "Generating AVB-disabled vbmeta.img..."
avbtool make_vbmeta_image \
  --flags 2 \
  --padding_size 4096 \
  --output "${BASE_DIR}/vbmeta.img"

# 9. Unified boot.img / dtbo.img patch (custom kernel, cmdline, EROFS ramdisk fstab).
repack_boot_variant() {
  local src_boot="$1"
  local kernel_url="$2"
  local out_boot="$3"
  local out_dtbo="$4"
  local out_rel_file="$5"
  local boot_work k_dir req new_boot_size

  boot_work="$(mktemp -d "${REPO_ROOT}/work/boot_patch.XXXXXX")"

  if [[ -n "${kernel_url}" ]]; then
    k_dir="${boot_work}/kernel_bundle"
    mkdir -p "${k_dir}"
    log "Downloading custom kernel bundle: ${kernel_url}"
    curl -fsSL -L "${kernel_url}" -o "${k_dir}/bundle.tar.gz"
    tar -xzf "${k_dir}/bundle.tar.gz" -C "${k_dir}"
    for req in Image dtb dtbo.img; do
      if [[ ! -s "${k_dir}/${req}" ]]; then
        echo "ERROR: Custom kernel bundle missing ${req}" >&2
        rm -rf "${boot_work}"
        exit 1
      fi
    done
    if [[ -s "${k_dir}/kernel.release" ]]; then
      mkdir -p "$(dirname "${out_rel_file}")"
      cp -f "${k_dir}/kernel.release" "${out_rel_file}"
      log "Custom kernel release: $(cat "${k_dir}/kernel.release")"
    fi
    cp -f "${k_dir}/dtbo.img" "${out_dtbo}"
    log "Replaced $(basename "${out_dtbo}") ($(stat -c%s "${out_dtbo}") bytes)."
  fi

  cp -f "${src_boot}" "${boot_work}/boot.img"
  (
    cd "${boot_work}"
    magiskboot unpack -h boot.img
    ls -lh
    if [[ ! -f header ]]; then
      echo "ERROR: magiskboot did not emit header file; cannot safely patch boot.img" >&2
      exit 1
    fi

    if [[ -n "${kernel_url}" ]]; then
      log "Injecting custom Image and dtb into boot.img..."
      cp -f "${boot_work}/kernel_bundle/Image" kernel
      if [[ -f kernel_dtb ]]; then
        cp -f "${boot_work}/kernel_bundle/dtb" kernel_dtb
      elif [[ -f dtb ]]; then
        cp -f "${boot_work}/kernel_bundle/dtb" dtb
      else
        echo "WARNING: boot.img did not contain kernel_dtb or dtb; placing kernel_dtb"
        cp -f "${boot_work}/kernel_bundle/dtb" kernel_dtb
      fi
    fi

    # Patch cmdline flags: strip android.is_aosp (keeps HyperKernel CONFIG_FAKE_UNAME_5_10
    # active for bpfloader/netbpfload/netd/uprobestats) and set selinux permissive if requested.
    SELINUX_PERMISSIVE="${SELINUX_PERMISSIVE}" \
    python3 - <<'PY'
import os
import re
from pathlib import Path

header_path = Path("header")
text = header_path.read_text(encoding="utf-8")

def set_cmdline_flag(hdr: str, key: str, value: str) -> str:
    pair = f"{key}={value}"
    pat = rf"(^cmdline=.*){re.escape(key)}=\S+"
    if re.search(pat, hdr, flags=re.M):
        return re.sub(rf"{re.escape(key)}=\S+", pair, hdr)
    if re.search(r"^cmdline=", hdr, flags=re.M):
        return re.sub(r"^(cmdline=.*)$", rf"\1 {pair}", hdr, count=1, flags=re.M)
    return hdr.rstrip("\n") + f"\ncmdline={pair}\n"

def strip_cmdline_flag(hdr: str, key: str) -> str:
    lines = []
    for ln in hdr.splitlines():
        if ln.startswith("cmdline="):
            val = re.sub(rf"(^|\s){re.escape(key)}=\S+", "", ln[len("cmdline="):])
            val = re.sub(r"\s{2,}", " ", val).strip()
            lines.append(f"cmdline={val}")
        else:
            lines.append(ln)
    return "\n".join(lines) + "\n"

text = strip_cmdline_flag(text, "android.is_aosp")
if os.environ.get("SELINUX_PERMISSIVE") == "true":
    text = set_cmdline_flag(text, "androidboot.selinux", "permissive")

header_path.write_bytes(text.encode("utf-8"))
for ln in text.splitlines():
    if ln.startswith("cmdline="):
        print(f"Updated boot header {ln}")
PY

    if [[ -f ramdisk.cpio ]]; then
      log "Scanning boot ramdisk.cpio for fstab files to patch..."
      magiskboot cpio ramdisk.cpio "ls" 2>/dev/null | head -n 60 || true
      RD_FSTAB_FOUND=0
      for cand in fstab.qcom first_stage_ramdisk/fstab.qcom system/etc/fstab.qcom vendor/etc/fstab.qcom; do
        tmp_fstab="${boot_work}/rd_$(basename "${cand}")"
        rm -f "${tmp_fstab}"
        if magiskboot cpio ramdisk.cpio "extract ${cand} ${tmp_fstab}" 2>/dev/null && [[ -s "${tmp_fstab}" ]]; then
          modified=0
          if [[ "${FS_TYPE}" == "erofs" ]] && grep -qE '^(system|system_ext|product)[[:space:]]' "${tmp_fstab}"; then
            log "Patching ramdisk ${cand} for EROFS..."
            python3 "${REPO_ROOT}/scripts/fstab_patcher.py" patch-erofs "${tmp_fstab}"
            modified=1
          fi
          if grep -qE '^[[:space:]]*/dev/block/zram0[[:space:]]' "${tmp_fstab}"; then
            log "Disabling early zram0 swap in ramdisk ${cand}..."
            python3 "${REPO_ROOT}/scripts/fstab_patcher.py" disable-zram "${tmp_fstab}"
            modified=1
          fi
          if [[ "${modified}" -eq 1 ]]; then
            magiskboot cpio ramdisk.cpio "add 0644 ${cand} ${tmp_fstab}"
            RD_FSTAB_FOUND=$((RD_FSTAB_FOUND + 1))
          fi
        fi
      done
      log "Ramdisk fstab files patched: ${RD_FSTAB_FOUND}"
    fi

    magiskboot repack boot.img new_boot.img
  )

  new_boot_size="$(stat -c%s "${boot_work}/new_boot.img")"
  log "Repacked boot.img size: ${new_boot_size} bytes (limit: 67108864 bytes)"
  if [[ "${new_boot_size}" -gt 67108864 ]]; then
    echo "ERROR: Repacked boot.img (${new_boot_size} bytes) exceeds 64 MiB A71 boot partition limit" >&2
    rm -rf "${boot_work}"
    exit 1
  fi
  mkdir -p "$(dirname "${out_boot}")"
  mv -f "${boot_work}/new_boot.img" "${out_boot}"
  rm -rf "${boot_work}"
}

if [[ -n "${CUSTOM_KERNEL_URL}" || -n "${EXTRA_KERNELS}" || "${SELINUX_PERMISSIVE}" == "true" || "${FS_TYPE}" == "erofs" ]]; then
  log "Patching boot.img (custom_kernel=$([[ -n "${CUSTOM_KERNEL_URL}" ]] && echo yes || echo no), extra_kernels=$([[ -n "${EXTRA_KERNELS}" ]] && echo yes || echo no), selinux_permissive=${SELINUX_PERMISSIVE}, fs_type=${FS_TYPE})..."
  ORIG_BOOT="${REPO_ROOT}/work/orig_boot.img"
  cp -f "${BASE_DIR}/boot.img" "${ORIG_BOOT}"

  if [[ -n "${CUSTOM_KERNEL_URL}" || "${SELINUX_PERMISSIVE}" == "true" || "${FS_TYPE}" == "erofs" ]]; then
    repack_boot_variant \
      "${ORIG_BOOT}" \
      "${CUSTOM_KERNEL_URL}" \
      "${BASE_DIR}/boot.img" \
      "${BASE_DIR}/dtbo.img" \
      "${REPO_ROOT}/work/meta/kernel.release"
  fi

  if [[ -n "${EXTRA_KERNELS}" ]]; then
    EXTRA_K_DIR="${REPO_ROOT}/work/extra_kernels"
    rm -rf "${EXTRA_K_DIR}"
    mkdir -p "${EXTRA_K_DIR}"
    : > "${EXTRA_K_DIR}/kernels.list"
    while IFS= read -r raw_kline || [[ -n "${raw_kline}" ]]; do
      kline="${raw_kline//$'\r'/}"
      kline="$(echo "${kline}" | xargs || true)"
      [[ -z "${kline}" || "${kline}" == \#* ]] && continue
      IFS='|' read -r k_id k_label k_url <<< "${kline}"
      k_id="$(echo "${k_id:-}" | xargs || true)"
      k_label="$(echo "${k_label:-}" | xargs || true)"
      k_url="$(echo "${k_url:-}" | xargs || true)"
      if [[ ! "${k_id}" =~ ^[a-z0-9_-]+$ || "${k_id}" == "default" ]]; then
        echo "ERROR: Invalid extra kernel id '${k_id}'" >&2
        rm -f "${ORIG_BOOT}"
        exit 1
      fi
      if [[ -z "${k_label}" || -z "${k_url}" ]]; then
        echo "ERROR: Malformed EXTRA_KERNELS line '${kline}' (expected id|label|url)" >&2
        rm -f "${ORIG_BOOT}"
        exit 1
      fi
      var_dir="${EXTRA_K_DIR}/${k_id}"
      mkdir -p "${var_dir}"
      log "Building extra kernel variant '${k_id}' (${k_label})..."
      repack_boot_variant \
        "${ORIG_BOOT}" \
        "${k_url}" \
        "${var_dir}/boot.img" \
        "${var_dir}/dtbo.img" \
        "${var_dir}/kernel.release"
      gzip -6 -f "${var_dir}/boot.img"
      gzip -6 -f "${var_dir}/dtbo.img"
      k_rel=""
      if [[ -s "${var_dir}/kernel.release" ]]; then
        k_rel="$(cat "${var_dir}/kernel.release")"
      fi
      rm -f "${var_dir}/kernel.release"
      printf '%s|%s|%s\n' "${k_id}" "${k_label}" "${k_rel}" >> "${EXTRA_K_DIR}/kernels.list"
    done <<< "${EXTRA_KERNELS}"
  fi

  rm -f "${ORIG_BOOT}"
fi

log "Patch stage complete."
