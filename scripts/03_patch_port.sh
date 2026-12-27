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

if [[ "${SUPER_SIZE_PROFILE}" == "safe_7.5gb" && -f "${DEVICE_DIR}/debloat_lite.list" ]]; then
  log "Partition sizes before lite debloat:"
  sudo du -sh "${EXTRACTED_DIR}/system" "${EXTRACTED_DIR}/system_ext" "${EXTRACTED_DIR}/product" || true
  apply_debloat_file "${DEVICE_DIR}/debloat_lite.list"
  log "Partition sizes after lite debloat:"
  sudo du -sh "${EXTRACTED_DIR}/system" "${EXTRACTED_DIR}/system_ext" "${EXTRACTED_DIR}/product" || true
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

# 6. Build AVB-disabled vbmeta.img (flags=2 disables dm-verity + verification).
log "Generating AVB-disabled vbmeta.img..."
avbtool make_vbmeta_image \
  --flags 2 \
  --padding_size 4096 \
  --output "${BASE_DIR}/vbmeta.img"

# 7. Optionally patch boot.img cmdline to androidboot.selinux=permissive.
if [[ "${SELINUX_PERMISSIVE}" == "true" ]]; then
  log "Patching boot.img cmdline for SELinux permissive mode..."
  BOOT_WORK="${REPO_ROOT}/work/boot_patch"
  rm -rf "${BOOT_WORK}"
  mkdir -p "${BOOT_WORK}"
  cp -f "${BASE_DIR}/boot.img" "${BOOT_WORK}/boot.img"
  (
    cd "${BOOT_WORK}"
    magiskboot unpack -h boot.img
    if [[ ! -f header ]]; then
      echo "ERROR: magiskboot did not emit header file; cannot safely patch cmdline" >&2
      exit 1
    fi
    python3 - <<'PY'
from pathlib import Path
import re

header_path = Path("header")
text = header_path.read_text(encoding="utf-8")
if re.search(r"^cmdline=.*androidboot\.selinux=", text, flags=re.M):
    text = re.sub(
        r"androidboot\.selinux=\S+",
        "androidboot.selinux=permissive",
        text,
    )
elif re.search(r"^cmdline=", text, flags=re.M):
    text = re.sub(
        r"^(cmdline=.*)$",
        r"\1 androidboot.selinux=permissive",
        text,
        count=1,
        flags=re.M,
    )
else:
    text = text.rstrip("\n") + "\ncmdline=androidboot.selinux=permissive\n"
header_path.write_bytes(text.encode("utf-8"))
PY
    magiskboot repack boot.img new_boot.img
  )
  mv -f "${BOOT_WORK}/new_boot.img" "${BASE_DIR}/boot.img"
  rm -rf "${BOOT_WORK}"
fi

log "Patch stage complete."
